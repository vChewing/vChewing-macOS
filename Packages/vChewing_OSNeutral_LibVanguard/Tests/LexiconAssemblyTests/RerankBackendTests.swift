// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

#if !os(Windows)
  import Foundation
  import Homa
  import Testing

  @testable import LexiconAssembly

  // MARK: - RerankBackendTests

  struct RerankBackendTests {
    @Test("Manifest round-trips and computes effective weight")
    func testManifestEffectiveWeight() throws {
      let fixture = try Fixture(script: Fixture.identityScript(generation: 7))
      let manifest = try LXAssembly.RerankManifest.load(from: fixture.manifestURL)
      #expect(manifest.schema == LXAssembly.RerankManifest.schemaName)
      #expect(manifest.contextRunes == 62)
      #expect(abs((manifest.effectiveWeight ?? 0) - 1.8) < 1e-9)

      let lnFixture = try Fixture(
        script: Fixture.identityScript(generation: 7),
        scoreBase: "ln"
      )
      let lnManifest = try LXAssembly.RerankManifest.load(from: lnFixture.manifestURL)
      #expect(abs((lnManifest.effectiveWeight ?? 0) - 1.8 / log(10.0)) < 1e-9)

      let log2Fixture = try Fixture(
        script: Fixture.identityScript(generation: 7),
        scoreBase: "log2"
      )
      let log2Manifest = try LXAssembly.RerankManifest.load(from: log2Fixture.manifestURL)
      #expect(abs((log2Manifest.effectiveWeight ?? 0) - 1.8 * log(2.0) / log(10.0)) < 1e-9)
    }

    @Test("Manifest rejects missing score_base")
    func testManifestMissingScoreBase() throws {
      let fixture = try Fixture(script: Fixture.identityScript(generation: 7))
      var object = try #require(
        JSONSerialization.jsonObject(with: Data(contentsOf: fixture.manifestURL)) as? [String: Any]
      )
      object.removeValue(forKey: "score_base")
      try JSONSerialization.data(withJSONObject: object).write(to: fixture.manifestURL)
      #expect(throws: LXAssembly.RerankManifestError.malformedJSON) {
        try LXAssembly.RerankManifest.load(from: fixture.manifestURL)
      }
    }

    @Test("Manifest rejects unsupported score base")
    func testManifestUnsupportedScoreBase() throws {
      let fixture = try Fixture(
        script: Fixture.identityScript(generation: 7),
        scoreBase: "log3"
      )
      let manifest = try LXAssembly.RerankManifest.load(from: fixture.manifestURL)
      #expect(throws: LXAssembly.RerankManifestError.unsupportedScoreBase("log3")) {
        try manifest.validate(rootURL: fixture.root)
      }
    }

    @Test("Manifest rejects model CRC mismatch")
    func testManifestModelHashMismatch() throws {
      let fixture = try Fixture(script: Fixture.identityScript(generation: 7))
      try Data("tampered".utf8).write(to: fixture.modelURL)
      let manifest = try LXAssembly.RerankManifest.load(from: fixture.manifestURL)
      #expect(throws: LXAssembly.RerankManifestError.self) {
        try manifest.validate(rootURL: fixture.root)
      }
    }

    @Test("CRC32 matches the standard check value")
    func testCRC32CheckValue() throws {
      let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("vchewing-crc32-\(UUID().uuidString)")
      try Data("123456789".utf8).write(to: url)
      defer { try? FileManager.default.removeItem(at: url) }
      #expect(try LXAssembly.RerankManifest.crc32(of: url) == "cbf43926")
    }

    @Test("Manifest confidence fields default, round-trip, and validate")
    func testManifestConfidenceFields() throws {
      let fixture = try Fixture(script: Fixture.identityScript(generation: 7))
      var manifest = try LXAssembly.RerankManifest.load(from: fixture.manifestURL)
      #expect(manifest.minCandidates == 2)
      #expect(manifest.modelMargin == 0)
      #expect(manifest.minModelSpread == 0)
      #expect(manifest.policy.minCandidates == 2)
      #expect(manifest.policy.modelMargin == 0)
      #expect(manifest.policy.minModelSpread == 0)

      var object = try #require(
        JSONSerialization.jsonObject(with: Data(contentsOf: fixture.manifestURL)) as? [String: Any]
      )
      object["min_candidates"] = 3
      object["model_margin"] = 0.5
      object["min_model_spread"] = 1.0
      try JSONSerialization.data(withJSONObject: object).write(to: fixture.manifestURL)
      manifest = try LXAssembly.RerankManifest.load(from: fixture.manifestURL)
      #expect(manifest.minCandidates == 3)
      #expect(manifest.modelMargin == 0.5)
      #expect(manifest.minModelSpread == 1.0)
      #expect(manifest.policy.minCandidates == 3)
      #expect(manifest.policy.modelMargin == 0.5)
      #expect(manifest.policy.minModelSpread == 1.0)
      try manifest.validatePolicy()

      for (key, value, error) in [
        ("min_candidates", 9, LXAssembly.RerankManifestError.invalidMinCandidates),
        ("model_margin", -1.0, LXAssembly.RerankManifestError.invalidModelMargin),
        ("min_model_spread", -1.0, LXAssembly.RerankManifestError.invalidMinModelSpread),
      ] {
        var bad = object
        bad[key] = value
        try JSONSerialization.data(withJSONObject: bad).write(to: fixture.manifestURL)
        let decoded = try LXAssembly.RerankManifest.load(from: fixture.manifestURL)
        #expect(throws: error) { try decoded.validatePolicy() }
      }
    }

    @Test("Process backend runs a valid rerank transaction")
    func testProcessValidRerank() throws {
      let fixture = try Fixture(script: Fixture.identityScript(generation: 7))
      let backend = try LXAssembly.ProcessRerankBackend(
        manifestURL: fixture.manifestURL,
        executableURL: fixture.executableURL,
        requireSignature: false,
        timeout: 0.5
      )
      try backend.prepare()
      let job = try backend.take(Fixture.request, generation: 7)
      let result = try backend.run(job)
      #expect(result.scores == [0, 1, 2])
      #expect(try backend.apply(result, to: job) == [0, 1, 2])
      backend.free()
    }

    @Test("Process backend keeps the most recent context window")
    func testProcessContextTruncatesToSuffix() throws {
      let fixture = try Fixture(script: Fixture.identityScript(generation: 7))
      let backend = try LXAssembly.ProcessRerankBackend(
        manifestURL: fixture.manifestURL,
        executableURL: fixture.executableURL,
        requireSignature: false,
        timeout: 0.5
      )
      try backend.prepare()
      let longContext = "舊句。" + String(repeating: "前文", count: 40) + "尾巴"
      let request = Homa.RerankRequest(
        context: longContext,
        readingChain: Fixture.request.readingChain,
        candidates: Fixture.request.candidates
      )
      let job = try backend.take(request, generation: 7)
      let expected = String(
        String.UnicodeScalarView(Array(longContext.unicodeScalars).suffix(62))
      )
      #expect(job.request.context == expected)
      #expect(job.request.context.hasSuffix("尾巴"))
      backend.free()
    }

    @Test("Process backend rejects a score array with the wrong count")
    func testProcessScoreCountMismatch() throws {
      let fixture = try Fixture(script: Fixture.identityScript(generation: 7, scores: [0, 1]))
      let backend = try LXAssembly.ProcessRerankBackend(
        manifestURL: fixture.manifestURL,
        executableURL: fixture.executableURL,
        requireSignature: false,
        timeout: 0.5
      )
      try backend.prepare()
      let job = try backend.take(Fixture.request, generation: 7)
      #expect(throws: Homa.RerankValidationError.scoreCountMismatch(expected: 3, actual: 2)) {
        try backend.run(job)
      }
      backend.free()
    }

    @Test("Process backend latency stays under budget")
    func testProcessLatency() throws {
      let fixture = try Fixture(script: Fixture.identityScript(generation: 7))
      let backend = try LXAssembly.ProcessRerankBackend(
        manifestURL: fixture.manifestURL,
        executableURL: fixture.executableURL,
        requireSignature: false,
        timeout: 0.5
      )
      try backend.prepare()
      var samples: [Double] = []
      for _ in 0 ..< 60 {
        let job = try backend.take(Fixture.request, generation: 7)
        let start = Date()
        _ = try backend.run(job)
        samples.append(Date().timeIntervalSince(start))
      }
      samples.sort()
      let p50 = samples[samples.count / 2]
      let p95 = samples[Int(Double(samples.count - 1) * 0.95)]
      print("P403 ProcessBackend latency p50=\(p50 * 1_000)ms p95=\(p95 * 1_000)ms")
      #if !DEBUG
        // 共享 CI runner 偶有排程尖峰；本機仍以 0.1s 為硬預算。
        let budget = ProcessInfo.processInfo.environment["CI"] == nil ? 0.1 : 0.5
        #expect(p95 < budget)
      #endif
      backend.free()
    }

    @Test("Process backend rejects stale generation")
    func testProcessStaleGeneration() throws {
      let fixture = try Fixture(script: Fixture.identityScript(generation: 7))
      let backend = try LXAssembly.ProcessRerankBackend(
        manifestURL: fixture.manifestURL,
        executableURL: fixture.executableURL,
        requireSignature: false,
        timeout: 0.5
      )
      try backend.prepare()
      let job = try backend.take(Fixture.request, generation: 8)
      #expect(throws: LXAssembly.RerankBackendError.generationMismatch(
        expected: 8,
        actual: 7
      )) {
        try backend.run(job)
      }
      backend.free()
    }

    @Test("Process backend maps invalid output to invalidOutput")
    func testProcessInvalidOutput() throws {
      let fixture = try Fixture(script: Fixture.invalidScript)
      let backend = try LXAssembly.ProcessRerankBackend(
        manifestURL: fixture.manifestURL,
        executableURL: fixture.executableURL,
        requireSignature: false,
        timeout: 0.5
      )
      try backend.prepare()
      let job = try backend.take(Fixture.request, generation: 7)
      #expect(throws: LXAssembly.RerankBackendError.invalidOutput) {
        try backend.run(job)
      }
      backend.free()
    }

    @Test("Process backend maps crash to processExited")
    func testProcessCrash() throws {
      let fixture = try Fixture(script: Fixture.crashScript)
      let backend = try LXAssembly.ProcessRerankBackend(
        manifestURL: fixture.manifestURL,
        executableURL: fixture.executableURL,
        requireSignature: false,
        timeout: 0.5
      )
      try backend.prepare()
      let job = try backend.take(Fixture.request, generation: 7)
      #expect(throws: LXAssembly.RerankBackendError.processExited) {
        try backend.run(job)
      }
      backend.free()
    }

    @Test("Process backend recovers after a helper exit")
    func testProcessRecoversAfterCrash() throws {
      let fixture = try Fixture(script: Fixture.crashOnceScript)
      let backend = try LXAssembly.ProcessRerankBackend(
        manifestURL: fixture.manifestURL,
        executableURL: fixture.executableURL,
        requireSignature: false,
        timeout: 0.5
      )
      try backend.prepare()
      let firstJob = try backend.take(Fixture.request, generation: 7)
      #expect(throws: LXAssembly.RerankBackendError.processExited) {
        try backend.run(firstJob)
      }
      let secondJob = try backend.take(Fixture.request, generation: 7)
      let result = try backend.run(secondJob)
      #expect(result.generation == 7)
      #expect(result.scores == [0, 1, 2])
      backend.free()
    }

    @Test("Process backend rejects a server that does not advertise the rerank tool")
    func testProcessMissingTool() throws {
      let fixture = try Fixture(script: Fixture.missingToolScript)
      let backend = try LXAssembly.ProcessRerankBackend(
        manifestURL: fixture.manifestURL,
        executableURL: fixture.executableURL,
        requireSignature: false,
        timeout: 0.5
      )
      #expect(throws: LXAssembly.RerankBackendError.invalidOutput) {
        try backend.prepare()
      }
      backend.free()
    }

    @Test("Process backend default timeout tolerates slow inference")
    func testProcessDefaultTimeoutAllowsSlowHelper() throws {
      let fixture = try Fixture(script: Fixture.slowScript)
      let backend = try LXAssembly.ProcessRerankBackend(
        manifestURL: fixture.manifestURL,
        executableURL: fixture.executableURL,
        requireSignature: false
      )
      try backend.prepare()
      let job = try backend.take(Fixture.request, generation: 7)
      let result = try backend.run(job)
      #expect(result.scores == [0, 1, 2])
      backend.free()
    }

    @Test("Process backend times out and disables after consecutive failures")
    func testProcessTimeoutDisables() throws {
      let fixture = try Fixture(script: Fixture.timeoutScript)
      let backend = try LXAssembly.ProcessRerankBackend(
        manifestURL: fixture.manifestURL,
        executableURL: fixture.executableURL,
        requireSignature: false,
        timeout: 0.05,
        maxConsecutiveFailures: 3
      )
      try backend.prepare()
      for _ in 0 ..< 3 {
        let job = try backend.take(Fixture.request, generation: 7)
        #expect(throws: LXAssembly.RerankBackendError.timeout) {
          try backend.run(job)
        }
      }
      #expect(backend.isDisabled)
      #expect(throws: LXAssembly.RerankBackendError.notPrepared) {
        _ = try backend.take(Fixture.request, generation: 7)
      }
      backend.free()
    }

    @Test("Process backend recovers after a failure lockout reset")
    func testProcessRecoversAfterFailureReset() throws {
      let fixture = try Fixture(script: Fixture.crashOnceScript)
      let backend = try LXAssembly.ProcessRerankBackend(
        manifestURL: fixture.manifestURL,
        executableURL: fixture.executableURL,
        requireSignature: false,
        timeout: 0.5,
        maxConsecutiveFailures: 1
      )
      try backend.prepare()
      let firstJob = try backend.take(Fixture.request, generation: 7)
      #expect(throws: LXAssembly.RerankBackendError.processExited) {
        try backend.run(firstJob)
      }
      #expect(backend.isDisabled)
      backend.resetFailureState()
      #expect(!backend.isDisabled)
      try backend.prepare()
      let secondJob = try backend.take(Fixture.request, generation: 7)
      let result = try backend.run(secondJob)
      #expect(result.generation == 7)
      #expect(result.scores == [0, 1, 2])
      backend.free()
    }

    @Test("Process backend requires an executable helper")
    func testProcessMissingHelper() throws {
      let fixture = try Fixture(script: Fixture.identityScript(generation: 7))
      let missingURL = fixture.root.appendingPathComponent("missing-helper")
      #expect(throws: LXAssembly.RerankBackendError.processFailedToStart) {
        _ = try LXAssembly.ProcessRerankBackend(
          manifestURL: fixture.manifestURL,
          executableURL: missingURL,
          requireSignature: false
        )
      }
    }
  }

  // MARK: - Fixture

  private struct Fixture {
    // MARK: Lifecycle

    init(script: String, scoreBase: String = "log10") throws {
      self.root = FileManager.default.temporaryDirectory
        .appendingPathComponent("vchewing-rerank-\(UUID().uuidString)", isDirectory: true)
      try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
      self.modelURL = root.appendingPathComponent("model.bin")
      try Data("model-bytes".utf8).write(to: modelURL)
      self.executableURL = root.appendingPathComponent("rerank.sh")
      try script.write(to: executableURL, atomically: true, encoding: .utf8)
      try FileManager.default.setAttributes(
        [.posixPermissions: 0o755],
        ofItemAtPath: executableURL.path
      )
      let modelCRC = try LXAssembly.RerankManifest.crc32(of: modelURL)
      let object: [String: Any] = [
        "schema": LXAssembly.RerankManifest.schemaName,
        "weight": 1.8,
        "margin": 0.0,
        "tau": 2.0,
        "context_runes": 62,
        "max_candidates": 8,
        "min_syllables": 1,
        "max_syllables": 32,
        "score_base": scoreBase,
        "identifier": "org.vchewing.rerank.test",
        "model": "model.bin",
        "model_crc32": modelCRC,
        "model_version": "test-1",
      ]
      self.manifestURL = root.appendingPathComponent("manifest.json")
      try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        .write(to: manifestURL)
    }

    // MARK: Internal

    static let request: Homa.RerankRequest = {
      let candidates = (0 ..< 3).map { index in
        Homa.CandidatePath(steps: [], grams: [], score: Double(-index))
      }
      return Homa.RerankRequest(
        context: "前文",
        readingChain: ["甲", "乙", "丙"],
        candidates: candidates
      )
    }()

    static let invalidScript = #"""
    #!/bin/sh
    while IFS= read -r line; do
      line=$(printf '%s' "$line" | sed 's#\\/#/#g')
      id=$(printf '%s' "$line" | sed -E -n 's/.*"id":([0-9][0-9]*).*/\1/p')
      case "$line" in
        *'"method":"initialize"'*) printf '{"jsonrpc":"2.0","id":%s,"result":{"protocolVersion":"2025-06-18","capabilities":{"tools":{}},"serverInfo":{"name":"fixture","version":"1"}}}\n' "$id" ;;
        *'"method":"tools/list"'*) printf '{"jsonrpc":"2.0","id":%s,"result":{"tools":[{"name":"rerank","description":"fixture","inputSchema":{"type":"object"}}]}}\n' "$id" ;;
        *'"method":"tools/call"'*) printf 'not-json\n' ;;
      esac
    done
    """#

    static let crashScript = #"""
    #!/bin/sh
    while IFS= read -r line; do
      line=$(printf '%s' "$line" | sed 's#\\/#/#g')
      id=$(printf '%s' "$line" | sed -E -n 's/.*"id":([0-9][0-9]*).*/\1/p')
      case "$line" in
        *'"method":"initialize"'*) printf '{"jsonrpc":"2.0","id":%s,"result":{"protocolVersion":"2025-06-18","capabilities":{"tools":{}},"serverInfo":{"name":"fixture","version":"1"}}}\n' "$id" ;;
        *'"method":"tools/list"'*) printf '{"jsonrpc":"2.0","id":%s,"result":{"tools":[{"name":"rerank","description":"fixture","inputSchema":{"type":"object"}}]}}\n' "$id" ;;
        *'"method":"tools/call"'*) exit 0 ;;
      esac
    done
    """#

    static let crashOnceScript = #"""
    #!/bin/sh
    while IFS= read -r line; do
      line=$(printf '%s' "$line" | sed 's#\\/#/#g')
      id=$(printf '%s' "$line" | sed -E -n 's/.*"id":([0-9][0-9]*).*/\1/p')
      case "$line" in
        *'"method":"initialize"'*) printf '{"jsonrpc":"2.0","id":%s,"result":{"protocolVersion":"2025-06-18","capabilities":{"tools":{}},"serverInfo":{"name":"fixture","version":"1"}}}\n' "$id" ;;
        *'"method":"tools/list"'*) printf '{"jsonrpc":"2.0","id":%s,"result":{"tools":[{"name":"rerank","description":"fixture","inputSchema":{"type":"object"}}]}}\n' "$id" ;;
        *'"method":"tools/call"'*)
          if [ -f .crash-once ]; then
            printf '{"jsonrpc":"2.0","id":%s,"result":{"content":[],"structuredContent":{"generation":7,"scores":[0,1,2]},"isError":false}}\n' "$id"
          else
            touch .crash-once
            exit 0
          fi
          ;;
      esac
    done
    """#

    static let slowScript = #"""
    #!/bin/sh
    while IFS= read -r line; do
      line=$(printf '%s' "$line" | sed 's#\\/#/#g')
      id=$(printf '%s' "$line" | sed -E -n 's/.*"id":([0-9][0-9]*).*/\1/p')
      case "$line" in
        *'"method":"initialize"'*) printf '{"jsonrpc":"2.0","id":%s,"result":{"protocolVersion":"2025-06-18","capabilities":{"tools":{}},"serverInfo":{"name":"fixture","version":"1"}}}\n' "$id" ;;
        *'"method":"tools/list"'*) printf '{"jsonrpc":"2.0","id":%s,"result":{"tools":[{"name":"rerank","description":"fixture","inputSchema":{"type":"object"}}]}}\n' "$id" ;;
        *'"method":"tools/call"'*) sleep 0.25; printf '{"jsonrpc":"2.0","id":%s,"result":{"content":[],"structuredContent":{"generation":7,"scores":[0,1,2]},"isError":false}}\n' "$id" ;;
      esac
    done
    """#

    static let timeoutScript = #"""
    #!/bin/sh
    while IFS= read -r line; do
      line=$(printf '%s' "$line" | sed 's#\\/#/#g')
      id=$(printf '%s' "$line" | sed -E -n 's/.*"id":([0-9][0-9]*).*/\1/p')
      case "$line" in
        *'"method":"initialize"'*) printf '{"jsonrpc":"2.0","id":%s,"result":{"protocolVersion":"2025-06-18","capabilities":{"tools":{}},"serverInfo":{"name":"fixture","version":"1"}}}\n' "$id" ;;
        *'"method":"tools/list"'*) printf '{"jsonrpc":"2.0","id":%s,"result":{"tools":[{"name":"rerank","description":"fixture","inputSchema":{"type":"object"}}]}}\n' "$id" ;;
        *'"method":"tools/call"'*) sleep 1 ;;
      esac
    done
    """#

    static let missingToolScript = #"""
    #!/bin/sh
    while IFS= read -r line; do
      line=$(printf '%s' "$line" | sed 's#\\/#/#g')
      id=$(printf '%s' "$line" | sed -E -n 's/.*"id":([0-9][0-9]*).*/\1/p')
      case "$line" in
        *'"method":"initialize"'*) printf '{"jsonrpc":"2.0","id":%s,"result":{"protocolVersion":"2025-06-18","capabilities":{"tools":{}},"serverInfo":{"name":"fixture","version":"1"}}}\n' "$id" ;;
        *'"method":"tools/list"'*) printf '{"jsonrpc":"2.0","id":%s,"result":{"tools":[]}}\n' "$id" ;;
      esac
    done
    """#

    let root: URL
    let manifestURL: URL
    let modelURL: URL
    let executableURL: URL

    static func identityScript(generation: Int, scores: [Double] = [0, 1, 2]) -> String {
      let scoreList = scores.map { String($0) }.joined(separator: ",")
      let payload = #"{"generation":\#(generation),"scores":[\#(scoreList)]}"#
      let response =
        #"{"jsonrpc":"2.0","id":%s,"result":{"content":[],"structuredContent":\#(payload),"isError":false}}\n"#
      return #"""
      #!/bin/sh
      while IFS= read -r line; do
        line=$(printf '%s' "$line" | sed 's#\\/#/#g')
      id=$(printf '%s' "$line" | sed -E -n 's/.*"id":([0-9][0-9]*).*/\1/p')
        case "$line" in
          *'"method":"initialize"'*) printf '{"jsonrpc":"2.0","id":%s,"result":{"protocolVersion":"2025-06-18","capabilities":{"tools":{}},"serverInfo":{"name":"fixture","version":"1"}}}\n' "$id" ;;
          *'"method":"tools/list"'*) printf '{"jsonrpc":"2.0","id":%s,"result":{"tools":[{"name":"rerank","description":"fixture","inputSchema":{"type":"object"}}]}}\n' "$id" ;;
          *'"method":"tools/call"'*) printf '\#(response)' "$id" ;;
        esac
      done
      """#
    }
  }
#endif
