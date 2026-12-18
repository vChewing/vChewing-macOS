// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

#if !os(Windows)
  import Foundation
  import Homa

  #if canImport(Security)
    import Security
  #endif

  // MARK: - LXAssembly.ProcessRerankBackend

  extension LXAssembly {
    /// 以 stdio MCP JSON-RPC 與外部模型溝通。所有阻塞 I/O 都在專用佇列上，
    /// 不佔主執行緒；內部以鎖序列化每一次 request。
    public final class ProcessRerankBackend: RerankBackend, @unchecked Sendable {
      // MARK: Lifecycle

      nonisolated public init(
        manifestURL: URL,
        executableURL: URL,
        requireSignature: Bool = true,
        timeout: TimeInterval = 0.1,
        warmupTimeout: TimeInterval = 2.0,
        maxConsecutiveFailures: Int = 3,
        executableValidator: (@Sendable (URL) throws -> ())? = nil
      ) throws {
        let manifest = try RerankManifest.load(from: manifestURL)
        let rootURL = manifestURL.deletingLastPathComponent()
        try manifest.validate(rootURL: rootURL)
        guard FileManager.default.isExecutableFile(atPath: executableURL.path) else {
          throw RerankBackendError.processFailedToStart
        }
        if requireSignature { try Self.verifyCodeSignature(executableURL) }
        if let executableValidator { try executableValidator(executableURL) }
        self.manifest = manifest
        self.rootURL = rootURL
        self.manifestURL = manifestURL
        self.executableURL = executableURL
        self.timeout = timeout
        self.warmupTimeout = warmupTimeout
        self.maxConsecutiveFailures = max(1, maxConsecutiveFailures)
      }

      // MARK: Public

      public let manifest: RerankManifest

      nonisolated public var policy: RerankPolicy {
        manifest.policy
      }

      nonisolated public var isDisabled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isDisabled
      }

      nonisolated public var consecutiveFailureCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return _consecutiveFailureCount
      }

      nonisolated public var isPrepared: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isPrepared
      }

      nonisolated public func prepare() throws {
        lock.lock()
        defer { lock.unlock() }
        guard !_isDisabled else { throw RerankBackendError.disabled }
        guard !_isPrepared else { return }
        do {
          try startIfNeeded()
          _isPrepared = true
        } catch {
          _isPrepared = false
          throw error
        }
      }

      nonisolated public func take(
        _ request: Homa.RerankRequest,
        generation: Int
      ) throws
        -> RerankJob {
        lock.lock()
        defer { lock.unlock() }
        guard _isPrepared, !_isDisabled else { throw RerankBackendError.notPrepared }
        guard request.candidates.count <= manifest.maxCandidates else {
          throw RerankBackendError.tooManyCandidates(
            max: manifest.maxCandidates,
            actual: request.candidates.count
          )
        }
        guard (manifest.minSyllables ... manifest.maxSyllables).contains(request.readingChain.count)
        else {
          throw RerankBackendError.syllableCountOutOfRange(
            min: manifest.minSyllables,
            max: manifest.maxSyllables,
            actual: request.readingChain.count
          )
        }
        let context = String(request.context.prefix(manifest.contextRunes))
        let truncated = Homa.RerankRequest(
          context: context,
          readingChain: request.readingChain,
          candidates: request.candidates
        )
        return RerankJob(request: truncated, generation: generation)
      }

      nonisolated public func run(_ job: RerankJob) throws -> RerankResult {
        lock.lock()
        defer { lock.unlock() }
        guard _isPrepared, !_isDisabled else { throw RerankBackendError.notPrepared }
        do {
          try startIfNeeded()
          let response = try sendRequest(
            method: "tools/call",
            params: [
              "name": "rerank",
              "arguments": try encodeArguments(job),
            ],
            timeout: timeout
          )
          guard let result = response["result"] as? [String: Any],
                (result["isError"] as? Bool) != true,
                let object = Self.toolPayload(from: result)
          else {
            throw RerankBackendError.invalidOutput
          }
          guard let generation = object["generation"] as? Int,
                let rawScores = object["scores"] as? [NSNumber]
          else {
            throw RerankBackendError.invalidOutput
          }
          guard generation == job.generation else {
            throw RerankBackendError.generationMismatch(
              expected: job.generation,
              actual: generation
            )
          }
          let scores = try job.request.validatedScores(rawScores.map(\.doubleValue))
          _consecutiveFailureCount = 0
          return RerankResult(generation: generation, scores: scores)
        } catch {
          recordFailure()
          throw error
        }
      }

      nonisolated public func apply(_ result: RerankResult, to job: RerankJob) throws -> [Double] {
        lock.lock()
        defer { lock.unlock() }
        guard !_isDisabled else { throw RerankBackendError.disabled }
        guard result.generation == job.generation else {
          throw RerankBackendError.generationMismatch(
            expected: job.generation,
            actual: result.generation
          )
        }
        return try job.request.validatedScores(result.scores)
      }

      nonisolated public func cancel() {
        lock.lock()
        defer { lock.unlock() }
        terminate()
        _isPrepared = false
      }

      nonisolated public func free() {
        cancel()
      }

      // MARK: Private

      private final class IOBox: @unchecked Sendable {
        nonisolated(unsafe) var result: Result<Data, Error>?
      }

      nonisolated private static let mcpProtocolVersion = "2025-06-18"

      private let rootURL: URL
      private let manifestURL: URL
      private let executableURL: URL
      private let timeout: TimeInterval
      private let warmupTimeout: TimeInterval
      private let maxConsecutiveFailures: Int
      private let ioQueue = DispatchQueue(label: "org.vchewing.rerank.process.io")
      private let lock = NSLock()
      nonisolated(unsafe) private var _isDisabled = false
      nonisolated(unsafe) private var _consecutiveFailureCount = 0
      nonisolated(unsafe) private var _isPrepared = false
      nonisolated(unsafe) private var nextRequestID = 0
      nonisolated(unsafe) private var process: Process?
      nonisolated(unsafe) private var inputHandle: FileHandle?
      nonisolated(unsafe) private var outputHandle: FileHandle?

      nonisolated private static func verifyCodeSignature(_ url: URL) throws {
        #if canImport(Security)
          var code: SecStaticCode?
          let createStatus = SecStaticCodeCreateWithPath(url as CFURL, [], &code)
          guard createStatus == errSecSuccess, let code else {
            throw RerankBackendError.signatureInvalid
          }
          let checkStatus = SecStaticCodeCheckValidity(code, [], nil)
          guard checkStatus == errSecSuccess else {
            throw RerankBackendError.signatureInvalid
          }
        #else
          throw RerankBackendError.signatureInvalid
        #endif
      }

      nonisolated private static func intValue(_ value: Any?) -> Int? {
        if let value = value as? Int { return value }
        if let value = value as? NSNumber { return value.intValue }
        return nil
      }

      nonisolated private static func toolPayload(from result: [String: Any]) -> [String: Any]? {
        if let structured = result["structuredContent"] as? [String: Any] {
          return structured
        }
        guard let content = result["content"] as? [[String: Any]],
              let text = content.first(where: { ($0["type"] as? String) == "text" })?["text"] as? String,
              let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return object
      }

      nonisolated private func encodeArguments(_ job: RerankJob) throws -> [String: Any] {
        let candidates: [[String: Any]] = job.request.candidates.map {
          [
            "text": $0.text,
            "score": $0.score,
            "readingKeys": $0.readingKeys,
          ]
        }
        return [
          "generation": job.generation,
          "context": job.request.context,
          "readingChain": job.request.readingChain,
          "candidates": candidates,
        ]
      }

      nonisolated private func sendRequest(
        method: String,
        params: [String: Any]? = nil,
        timeout: TimeInterval
      ) throws
        -> [String: Any] {
        nextRequestID += 1
        let requestID = nextRequestID
        var object: [String: Any] = [
          "jsonrpc": "2.0",
          "id": requestID,
          "method": method,
        ]
        if let params { object["params"] = params }
        let payload = try JSONSerialization.data(withJSONObject: object)
        guard let data = try dispatch(payload, timeout: timeout, expectingResponseID: requestID),
              let response = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
          throw RerankBackendError.invalidOutput
        }
        if let error = response["error"], !(error is NSNull) {
          throw RerankBackendError.invalidOutput
        }
        return response
      }

      nonisolated private func sendNotification(method: String, timeout: TimeInterval) throws {
        let object: [String: Any] = [
          "jsonrpc": "2.0",
          "method": method,
        ]
        let payload = try JSONSerialization.data(withJSONObject: object)
        _ = try dispatch(payload, timeout: timeout, expectingResponseID: nil)
      }

      nonisolated private func startIfNeeded() throws {
        guard !_isDisabled else { throw RerankBackendError.disabled }
        if let process, process.isRunning { return }
        terminate()

        let process = Process()
        process.launchPath = executableURL.path
        process.currentDirectoryPath = rootURL.path
        var environment = ProcessInfo.processInfo.environment
        environment["DOTF_MANIFEST"] = manifestURL.path
        process.environment = environment
        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        if let nullDevice = FileHandle(forWritingAtPath: "/dev/null") {
          process.standardError = nullDevice
        }
        process.launch()
        guard process.isRunning else {
          _consecutiveFailureCount += 1
          if _consecutiveFailureCount >= maxConsecutiveFailures { _isDisabled = true }
          throw RerankBackendError.processFailedToStart
        }
        self.process = process
        inputHandle = stdinPipe.fileHandleForWriting
        outputHandle = stdoutPipe.fileHandleForReading
        nextRequestID = 0

        do {
          let initialize = try sendRequest(
            method: "initialize",
            params: [
              "protocolVersion": Self.mcpProtocolVersion,
              "capabilities": [String: Any](),
              "clientInfo": [
                "name": "vChewing",
                "version": "1",
              ],
            ],
            timeout: warmupTimeout
          )
          guard let initializeResult = initialize["result"] as? [String: Any],
                initializeResult["protocolVersion"] is String
          else {
            throw RerankBackendError.invalidOutput
          }
          try sendNotification(method: "notifications/initialized", timeout: warmupTimeout)
          let listing = try sendRequest(method: "tools/list", timeout: warmupTimeout)
          guard let result = listing["result"] as? [String: Any],
                let tools = result["tools"] as? [[String: Any]],
                tools.contains(where: { ($0["name"] as? String) == "rerank" })
          else {
            throw RerankBackendError.invalidOutput
          }
        } catch {
          terminate()
          _consecutiveFailureCount += 1
          if _consecutiveFailureCount >= maxConsecutiveFailures { _isDisabled = true }
          throw error
        }
      }

      nonisolated private func terminate() {
        inputHandle?.closeFile()
        outputHandle?.closeFile()
        if let process, process.isRunning { process.terminate() }
        inputHandle = nil
        outputHandle = nil
        process = nil
      }

      nonisolated private func recordFailure() {
        _consecutiveFailureCount += 1
        terminate()
        if _consecutiveFailureCount >= maxConsecutiveFailures {
          _isDisabled = true
          _isPrepared = false
        }
      }

      nonisolated private func dispatch(
        _ payload: Data,
        timeout: TimeInterval,
        expectingResponseID: Int?
      ) throws
        -> Data? {
        guard let inputHandle, let outputHandle else {
          throw RerankBackendError.processFailedToStart
        }
        let box = IOBox()
        let semaphore = DispatchSemaphore(value: 0)
        ioQueue.async {
          do {
            inputHandle.write(payload + Data([0x0A]))
            guard let expectingResponseID else {
              box.result = .success(Data())
              semaphore.signal()
              return
            }
            while true {
              var data = Data()
              while true {
                let chunk = outputHandle.readData(ofLength: 1)
                guard !chunk.isEmpty else {
                  throw RerankBackendError.processExited
                }
                if chunk.first == 0x0A { break }
                data.append(chunk)
                if data.count > 1_048_576 { throw RerankBackendError.invalidOutput }
              }
              guard !data.isEmpty else { continue }
              guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                    object["jsonrpc"] as? String == "2.0"
              else {
                throw RerankBackendError.invalidOutput
              }
              guard Self.intValue(object["id"]) == expectingResponseID else {
                continue
              }
              box.result = .success(data)
              semaphore.signal()
              return
            }
          } catch {
            box.result = .failure(error)
            semaphore.signal()
          }
        }
        if semaphore.wait(timeout: .now() + timeout) == .timedOut {
          terminate()
          throw RerankBackendError.timeout
        }
        guard let result = box.result else { throw RerankBackendError.invalidOutput }
        let data = try result.get()
        return expectingResponseID == nil ? nil : data
      }
    }
  }
#endif
