// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import Foundation
import LibVanguard
import MainAssembly4Darwin
import Shared
import SwiftExtension

// MARK: - DebuggableBenchmarkError

enum DebuggableBenchmarkError: LocalizedError {
  case missingRequestPath
  case invalidRequest(String)
  case invalidCase(Int, String)
  case unsupportedKeyboardParser(Int)
  case unableToReadRequest(String)
  case unableToWriteReport(String)

  // MARK: Internal

  var errorDescription: String? {
    switch self {
    case .missingRequestPath:
      return "A JSON benchmark request path is required (--request PATH)."
    case let .invalidRequest(message):
      return "Invalid benchmark request: \(message)"
    case let .invalidCase(index, message):
      return "Invalid benchmark case #\(index): \(message)"
    case let .unsupportedKeyboardParser(rawValue):
      return "readingChain input supports keyboardParser 0 (Standard / Dachen) only; got \(rawValue). Use keys for other parsers."
    case let .unableToReadRequest(message):
      return "Unable to read benchmark request: \(message)"
    case let .unableToWriteReport(message):
      return "Unable to write benchmark report: \(message)"
    }
  }
}

// MARK: - DebuggableBenchmarkRequest

struct DebuggableBenchmarkRequest: Decodable {
  struct Case: Decodable {
    let id: String?
    let group: String?
    let context: String?
    let expected: String
    let readingChain: [String]?
    let keys: String?
    /// 每鍵之後的固定等待（毫秒）；未指定時沿用 request 層級之值，皆未指定則為 0。
    let interKeyDelayMilliseconds: Int?
    /// 逐鍵覆寫等待（毫秒）：索引 i 表示第 i 鍵之後的等待，長度須與 events 相同。
    let keyDelaysMilliseconds: [Int]?
  }

  struct FlexibleInt: Decodable {
    // MARK: Lifecycle

    init(from decoder: Decoder) throws {
      let container = try decoder.singleValueContainer()
      if let value = try? container.decode(Int.self) {
        self.value = value
        return
      }
      if let value = try? container.decode(String.self) {
        if let parsed = Int(value) {
          self.value = parsed
          return
        }
        if let parser = KeyboardParser.allCases.first(where: {
          let symbol = String(describing: $0)
          let short = symbol.hasPrefix("of") ? String(symbol.dropFirst(2)) : symbol
          return symbol.caseInsensitiveCompare(value) == .orderedSame
            || short.caseInsensitiveCompare(value) == .orderedSame
        }) {
          self.value = parser.rawValue
          return
        }
      }
      throw DecodingError.dataCorruptedError(
        in: container,
        debugDescription: "keyboardParser must be an integer raw value or a KeyboardParser name"
      )
    }

    // MARK: Internal

    let value: Int
  }

  enum PreferenceValue: Decodable {
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case strings([String])
    case boolMap([String: Bool])

    // MARK: Lifecycle

    init(from decoder: Decoder) throws {
      let container = try decoder.singleValueContainer()
      if let value = try? container.decode(Bool.self) {
        self = .bool(value)
      } else if let value = try? container.decode(Int.self) {
        self = .int(value)
      } else if let value = try? container.decode(Double.self) {
        self = .double(value)
      } else if let value = try? container.decode(String.self) {
        self = .string(value)
      } else if let value = try? container.decode([String].self) {
        self = .strings(value)
      } else if let value = try? container.decode([String: Bool].self) {
        self = .boolMap(value)
      } else {
        throw DecodingError.dataCorruptedError(
          in: container,
          debugDescription: "unsupported preference value"
        )
      }
    }

    // MARK: Internal

    var anyValue: Any {
      switch self {
      case let .bool(value): return value
      case let .int(value): return value
      case let .double(value): return value
      case let .string(value): return value
      case let .strings(value): return value
      case let .boolMap(value): return value
      }
    }
  }

  let schema: String
  let name: String?
  let language: String?
  let inputMode: String?
  let keyboardParser: FlexibleInt?
  let furiousTyping: String?
  let useExternalReranker: Bool?
  /// 節奏模擬：每鍵之後的固定等待（毫秒），供重現依賴停手 debounce 的行為。
  let interKeyDelayMilliseconds: Int?
  /// 模擬 PCB（浮動組字窗）客體：開啟 SecurityHardenedCompositionBuffer（clientMitigationLevel = 2），
  /// 觸發超過 20 鍵時的「一邊吃一邊屙」溢出遞交路徑。
  let pcb: Bool?
  let manifestPath: String?
  let effectivenessRate: Int?
  let chineseModeBehavior: Int?
  /// 舊版基準請求相容欄位；讀取時以 `chineseModeBehavior` 為先。
  let chineseModeLimit: Int?
  let rerankTimeoutMilliseconds: Int?
  let preferences: [String: PreferenceValue]?
  let cases: [Case]
}

// MARK: - DebuggableBenchmarkReport

struct DebuggableBenchmarkReport: Encodable {
  struct RequestSummary: Encodable {
    let name: String?
    let language: String
    let keyboardParser: Int
    let keyboardParserName: String
    let furiousTyping: String
    let useExternalReranker: Bool
    let pcb: Bool
    let manifestPath: String
    let effectivenessRate: Int
    let chineseModeBehavior: Int
    let rerankTimeoutMilliseconds: Int
    let caseCount: Int
  }

  struct ManifestSummary: Encodable {
    let identifier: String
    let weight: Double
    let margin: Double
    let tau: Double
    let maxCandidates: Int
    let minCandidates: Int
    let modelMargin: Double
    let minModelSpread: Double
  }

  struct EnvironmentSummary: Encodable {
    let bundleIdentifier: String
    let bundleVersion: String
    let osVersion: String
    let defaultsIsolation: String
    let debugDefaultsSuite: String
    let applicationSupportPath: String
    let importedDOTFDirectoryPath: String
    let coreLexiconVisible: Bool
    let manifest: ManifestSummary?
  }

  struct GroupSummary: Encodable {
    let total: Int
    let dpCorrect: Int
    let correct: Int
    let errors: Int
  }

  struct Summary: Encodable {
    let total: Int
    let correct: Int
    let incorrect: Int
    let accuracy: Double
    let dpCorrect: Int
    let dpAccuracy: Double
    let changedFromDP: Int
    let correctedByRerank: Int
    let regressedByRerank: Int
    let errors: Int
    let rerankScheduledCases: Int
    let rerankTimedOutCases: Int
    let elapsedMilliseconds: Double
    let meanInputMilliseconds: Double
    let maxInputMilliseconds: Double
    let meanTotalMilliseconds: Double
    let maxTotalMilliseconds: Double
    let groups: [String: GroupSummary]
  }

  struct SegmentDiagnostic: Encodable {
    let keyRangeStart: Int
    let keyRangeEnd: Int
    let candidateCount: Int
    let baselineText: String
    let dpScores: [Double]
    let modelScores: [Double]?
    let fusedScores: [Double]?
    let fusedGap: Double?
    let selectedIndex: Int
    let selectedText: String
    let skippedByTau: Bool
    let skipReason: String
    let failure: String?
  }

  struct CaseReport: Encodable {
    let index: Int
    let id: String?
    let group: String?
    let context: String
    let expected: String
    let readingChain: [String]?
    let keys: String?
    let dpText: String
    let displayedText: String
    let committedText: String
    let evaluatedText: String
    let dpCorrect: Bool
    let correct: Bool
    let changedFromDP: Bool
    let correctedByRerank: Bool
    let regressedByRerank: Bool
    let stateType: String
    let candidateCount: Int
    let rerankScheduled: Bool
    let rerankTimedOut: Bool
    let rerankOutcome: String?
    let rerankDiagnostics: [SegmentDiagnostic]?
    let inputMilliseconds: Double
    let rerankWaitMilliseconds: Double
    let totalMilliseconds: Double
    let error: String?
  }

  let schema: String
  let name: String?
  let generatedAt: String
  let request: RequestSummary
  let environment: EnvironmentSummary
  let summary: Summary
  let cases: [CaseReport]
}

// MARK: - DachenReadingChainConverter

enum DachenReadingChainConverter {
  // MARK: Internal

  static func keys(for readingChain: [String]) throws -> String {
    guard !readingChain.isEmpty else {
      throw DebuggableBenchmarkError.invalidRequest("readingChain must not be empty")
    }
    var result = ""
    for syllable in readingChain {
      guard !syllable.isEmpty else {
        throw DebuggableBenchmarkError.invalidRequest("readingChain contains an empty syllable")
      }
      var toneKey: Character?
      for character in syllable {
        if let key = toneToKey[character] {
          guard toneKey == nil else {
            throw DebuggableBenchmarkError.invalidRequest("syllable \(syllable) has multiple tones")
          }
          toneKey = key
        } else if let key = phonabetToKey[character] {
          result.append(key)
        } else {
          throw DebuggableBenchmarkError.invalidRequest(
            "unsupported Zhuyin symbol \(character) in readingChain"
          )
        }
      }
      // First tone uses the space key in Dachen; explicit tones use 6/3/4/7.
      result.append(toneKey ?? " ")
    }
    return result
  }

  // MARK: Private

  private static let phonabetToKey: [Character: Character] = [
    "ㄅ": "1", "ㄆ": "q", "ㄇ": "a", "ㄈ": "z",
    "ㄉ": "2", "ㄊ": "w", "ㄋ": "s", "ㄌ": "x",
    "ㄍ": "e", "ㄎ": "d", "ㄏ": "c",
    "ㄐ": "r", "ㄑ": "f", "ㄒ": "v",
    "ㄓ": "5", "ㄔ": "t", "ㄕ": "g", "ㄖ": "b",
    "ㄗ": "y", "ㄘ": "h", "ㄙ": "n",
    "ㄚ": "8", "ㄛ": "i", "ㄜ": "k", "ㄝ": ",",
    "ㄞ": "9", "ㄟ": "o", "ㄠ": "l", "ㄡ": ".",
    "ㄢ": "0", "ㄣ": "p", "ㄤ": ";", "ㄥ": "/", "ㄦ": "-",
    "ㄧ": "u", "ㄨ": "j", "ㄩ": "m",
  ]

  private static let toneToKey: [Character: Character] = [
    "ˊ": "6", "ˇ": "3", "ˋ": "4", "˙": "7",
  ]
}

// MARK: - DebuggableBenchmark

@MainActor
enum DebuggableBenchmark {
  // MARK: Internal

  static let requestSchema = "vchewing-debug-benchmark-v1"
  static let reportSchema = "vchewing-debug-benchmark-report-v1"
  static let defaultRerankTimeoutMilliseconds = 10_000

  /// 執行完整 benchmark 並回傳（以及可選寫出）JSON 報告字串。
  static func run(requestPath: String, outputPath: String?) async throws -> String {
    guard !requestPath.isEmpty else { throw DebuggableBenchmarkError.missingRequestPath }
    let requestURL = URL(fileURLWithPath: expandPath(requestPath))
    let data: Data
    do {
      data = try Data(contentsOf: requestURL)
    } catch {
      throw DebuggableBenchmarkError.unableToReadRequest(error.localizedDescription)
    }
    let request: DebuggableBenchmarkRequest
    do {
      request = try JSONDecoder().decode(DebuggableBenchmarkRequest.self, from: data)
    } catch {
      throw DebuggableBenchmarkError.invalidRequest(
        "JSON decode failed: \(error.localizedDescription)"
      )
    }
    let report = try await run(request: request, requestURL: requestURL)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    let reportData: Data
    do {
      reportData = try encoder.encode(report)
    } catch {
      throw DebuggableBenchmarkError.unableToWriteReport(
        "JSON encode failed: \(error.localizedDescription)"
      )
    }
    var reportText = String(decoding: reportData, as: UTF8.self)
    if !reportText.hasSuffix("\n") { reportText += "\n" }
    if let outputPath, !outputPath.isEmpty {
      let outputURL = URL(fileURLWithPath: expandPath(outputPath))
      do {
        try FileManager.default.createDirectory(
          at: outputURL.deletingLastPathComponent(),
          withIntermediateDirectories: true
        )
        try reportText.write(to: outputURL, atomically: true, encoding: .utf8)
      } catch {
        throw DebuggableBenchmarkError.unableToWriteReport(error.localizedDescription)
      }
    }
    return reportText.trimmingCharacters(in: .newlines)
  }

  // MARK: Private

  private static func run(
    request: DebuggableBenchmarkRequest,
    requestURL: URL
  ) async throws
    -> DebuggableBenchmarkReport {
    guard request.schema == requestSchema else {
      throw DebuggableBenchmarkError.invalidRequest(
        "unsupported schema \(request.schema); expected \(requestSchema)"
      )
    }
    guard !request.cases.isEmpty else {
      throw DebuggableBenchmarkError.invalidRequest("cases must not be empty")
    }
    let inputMode = try parseInputMode(request)
    let parserValue = request.keyboardParser?.value ?? 0
    guard KeyboardParser(rawValue: parserValue)?.isZhuyin == true
      || KeyboardParser(rawValue: parserValue)?.isPinyin == true
      || KeyboardParser(rawValue: parserValue)?.isDualpin == true
    else {
      throw DebuggableBenchmarkError.invalidRequest("invalid keyboardParser \(parserValue)")
    }
    let requestDir = requestURL.deletingLastPathComponent()
    let manifestPath = resolveManifestPath(request.manifestPath, relativeTo: requestDir)
    if !manifestPath.isEmpty {
      let manifestURL = URL(fileURLWithPath: manifestPath)
      do {
        let manifest = try LXAssembly.RerankManifest.load(from: manifestURL)
        try manifest.validatePolicy()
        try manifest.validate(rootURL: manifestURL.deletingLastPathComponent())
      } catch {
        throw DebuggableBenchmarkError.invalidRequest(
          "invalid DOTF manifest at \(manifestPath): \(error)"
        )
      }
    }
    let timeoutMilliseconds = max(0, request.rerankTimeoutMilliseconds ?? defaultRerankTimeoutMilliseconds)
    if let preferences = request.preferences {
      let knownKeys = Set(UserDef.allCases.map(\.rawValue))
      for key in preferences.keys where !knownKeys.contains(key) {
        throw DebuggableBenchmarkError.invalidRequest("unknown preference key \(key)")
      }
    }

    let startedAt = DispatchTime.now().uptimeNanoseconds
    let previousStore = OSUtils.defaultsStore
    let isolatedStore = InMemoryDefaultsStore()
    OSUtils.defaultsStore = isolatedStore
    let prefs = PrefMgr(store: isolatedStore)
    var rerankRuntime: LXAssembly.RerankRuntime?
    defer {
      EngineHarness.resetSession()
      rerankRuntime?.free()
      OSUtils.defaultsStore = previousStore
    }

    if let preferences = request.preferences {
      for (key, value) in preferences {
        isolatedStore.set(value.anyValue, forKey: key)
      }
    }
    prefs.mostRecentInputMode = inputMode.rawValue
    if let parser = request.keyboardParser {
      prefs.keyboardParser = parser.value
    }
    if let furious = request.furiousTyping?.lowercased() {
      switch furious {
      case "zhuyin":
        prefs.furiousTypingEnabled4Zhuyin = true
        prefs.furiousTypingEnabled4Pinyin = false
      case "pinyin":
        prefs.furiousTypingEnabled4Zhuyin = false
        prefs.furiousTypingEnabled4Pinyin = true
      case "none", "off":
        prefs.furiousTypingEnabled4Zhuyin = false
        prefs.furiousTypingEnabled4Pinyin = false
      default:
        throw DebuggableBenchmarkError.invalidRequest(
          "invalid furiousTyping \(furious); expected off, zhuyin, or pinyin"
        )
      }
    }
    if let useExternalReranker = request.useExternalReranker {
      prefs.useExternalReranker = useExternalReranker
    }
    if let pcb = request.pcb {
      prefs.securityHardenedCompositionBuffer = pcb
    }
    if !manifestPath.isEmpty {
      prefs.externalRerankerManifestPath = manifestPath
    }
    if let effectivenessRate = request.effectivenessRate {
      prefs.externalRerankerEffectivenessRate = effectivenessRate
    }
    if let chineseModeBehavior = request.chineseModeBehavior ?? request.chineseModeLimit {
      prefs.externalRerankerChineseModeBehavior = chineseModeBehavior
    }
    prefs.fixOddPreferencesCore()

    let runtime = LXAssembly.RerankRuntime(prefs: prefs)
    rerankRuntime = runtime
    EngineHarness.resetSession()
    if let failure = EngineHarness.prepareSession(
      forceRebuild: true,
      preferences: prefs,
      rerankRuntime: runtime
    ) {
      throw DebuggableBenchmarkError.invalidRequest("unable to prepare session: \(failure)")
    }
    guard let session = EngineHarness.session else {
      throw DebuggableBenchmarkError.invalidRequest("session unavailable")
    }
    if session.inputMode != inputMode {
      session.inputMode = inputMode
    }
    session.inputHandler?.ensureKeyboardParserIfNeeded()
    let resolvedParser = prefs.keyboardParser
    let resolvedParserName = KeyboardParser(rawValue: resolvedParser)?.name ?? "Unknown"
    let resolvedFurious: String = {
      if let parser = KeyboardParser(rawValue: resolvedParser),
         parser.isPinyin || parser.isDualpin {
        return prefs.furiousTypingEnabled4Pinyin ? "pinyin" : "off"
      }
      return prefs.furiousTypingEnabled4Zhuyin ? "zhuyin" : "off"
    }()
    if request.cases.contains(where: { $0.keys == nil && ($0.readingChain?.isEmpty ?? true) }) {
      throw DebuggableBenchmarkError.invalidRequest(
        "every case must provide keys or readingChain"
      )
    }
    if request.cases.contains(where: { $0.keys != nil && $0.readingChain != nil }) {
      throw DebuggableBenchmarkError.invalidRequest(
        "a case must not provide both keys and readingChain"
      )
    }

    let clientProxy = EngineHarness.clientProxy
    var caseReports = [DebuggableBenchmarkReport.CaseReport]()
    var groupTotals: [String: (total: Int, dpCorrect: Int, correct: Int, errors: Int)] = [:]
    var totalInputMs = 0.0
    var maxInputMs = 0.0
    var totalCaseMs = 0.0
    var maxCaseMs = 0.0

    for (index, benchmarkCase) in request.cases.enumerated() {
      let caseStart = DispatchTime.now().uptimeNanoseconds
      var dpText = ""
      var displayedText = ""
      var dpCommittedText = ""
      var committedText = ""
      var stateType = ""
      var candidateCount = 0
      var rerankScheduled = false
      var rerankTimedOut = false
      var rerankOutcomeDescription: String?
      var rerankSegmentDiagnostics: [DebuggableBenchmarkReport.SegmentDiagnostic]?
      var inputMs = 0.0
      var waitMs = 0.0
      var caseError: String?

      do {
        session.rerankCoordinator?.cancel()
        session.clearRerankContext()
        session.switchState(.ofAbortion())
        session.settleProvisionalStateIfNeeded()
        session.resetInputHandler(forceComposerCleanup: true, commitExisting: false)
        session.previouslyHandledEvents.removeAll(keepingCapacity: true)
        clientProxy.resetRecording()
        clientProxy.setContext(benchmarkCase.context ?? "")

        let keys: String
        if let explicitKeys = benchmarkCase.keys {
          keys = explicitKeys
        } else {
          guard KeyboardParser(rawValue: resolvedParser) == .ofStandard else {
            throw DebuggableBenchmarkError.unsupportedKeyboardParser(resolvedParser)
          }
          keys = try DachenReadingChainConverter.keys(for: benchmarkCase.readingChain ?? [])
        }
        let events = try makeEvents(for: keys)
        let interKeyDelay = max(
          0,
          benchmarkCase.interKeyDelayMilliseconds ?? request.interKeyDelayMilliseconds ?? 0
        )
        if let delays = benchmarkCase.keyDelaysMilliseconds {
          guard delays.count == events.count else {
            throw DebuggableBenchmarkError.invalidCase(
              index,
              "keyDelaysMilliseconds count \(delays.count) does not match keys count \(events.count)"
            )
          }
          guard delays.allSatisfy({ $0 >= 0 }) else {
            throw DebuggableBenchmarkError.invalidCase(
              index,
              "keyDelaysMilliseconds must be non-negative"
            )
          }
        }
        let scheduledBefore = session.rerankCoordinator?.scheduledCount ?? 0
        let inputStart = DispatchTime.now().uptimeNanoseconds
        for (eventIndex, event) in events.enumerated() {
          autoreleasepool {
            _ = session.handleEvent(event)
          }
          let delayMilliseconds = benchmarkCase.keyDelaysMilliseconds?[eventIndex] ?? interKeyDelay
          if delayMilliseconds > 0 {
            try await Task.sleep(nanoseconds: UInt64(delayMilliseconds) * 1_000_000)
          }
        }
        inputMs = elapsedMilliseconds(since: inputStart)
        let generation = session.inputHandler?.assembler.rerankGeneration ?? 0
        dpText = session.state.displayedText
        dpCommittedText = clientProxy.committedText
        let scheduledAfter = session.rerankCoordinator?.scheduledCount ?? 0
        rerankScheduled = scheduledAfter > scheduledBefore
        let waitStart = DispatchTime.now().uptimeNanoseconds
        if rerankScheduled {
          let waitResult = await waitForRerank(
            session: session,
            generation: generation,
            timeoutMilliseconds: timeoutMilliseconds
          )
          rerankTimedOut = waitResult.timedOut
          if waitResult.completed,
             let coordinator = session.rerankCoordinator,
             coordinator.lastEvaluatedGeneration == generation,
             let outcome = coordinator.lastOutcome {
            rerankOutcomeDescription = describe(outcome)
            rerankSegmentDiagnostics = coordinator.lastDiagnostics.map {
              DebuggableBenchmarkReport.SegmentDiagnostic(
                keyRangeStart: $0.keyRange.lowerBound,
                keyRangeEnd: $0.keyRange.upperBound,
                candidateCount: $0.candidateCount,
                baselineText: $0.baselineText,
                dpScores: $0.dpScores,
                modelScores: $0.modelScores,
                fusedScores: $0.fusedScores,
                fusedGap: $0.fusedGap,
                selectedIndex: $0.selectedIndex,
                selectedText: $0.selectedText,
                skippedByTau: $0.skippedByTau,
                skipReason: describe($0.skipReason),
                failure: $0.failure.map { "\($0)" }
              )
            }
          }
          if waitResult.timedOut {
            caseError = "rerank timed out after \(timeoutMilliseconds)ms"
          }
        }
        waitMs = elapsedMilliseconds(since: waitStart)
        displayedText = session.state.displayedText
        committedText = clientProxy.committedText
        stateType = session.state.type.rawValue
        candidateCount = session.state.candidates.count
      } catch {
        caseError = error.localizedDescription
      }

      let expected = benchmarkCase.expected
      // PCB 溢出會先遞交前段，剩餘組字仍在 displayedText；完整結果為兩者相接。
      let dpEvaluatedText = dpCommittedText + dpText
      let evaluatedText = committedText + displayedText
      let dpCorrect = caseError == nil && dpEvaluatedText == expected
      let correct = caseError == nil && evaluatedText == expected
      let totalMs = elapsedMilliseconds(since: caseStart)
      totalInputMs += inputMs
      maxInputMs = max(maxInputMs, inputMs)
      totalCaseMs += totalMs
      maxCaseMs = max(maxCaseMs, totalMs)
      let groupKey = benchmarkCase.group ?? "default"
      var group = groupTotals[groupKey] ?? (0, 0, 0, 0)
      group.total += 1
      if dpCorrect { group.dpCorrect += 1 }
      if correct { group.correct += 1 }
      if caseError != nil { group.errors += 1 }
      groupTotals[groupKey] = group
      caseReports.append(DebuggableBenchmarkReport.CaseReport(
        index: index,
        id: benchmarkCase.id,
        group: benchmarkCase.group,
        context: benchmarkCase.context ?? "",
        expected: expected,
        readingChain: benchmarkCase.readingChain,
        keys: benchmarkCase.keys,
        dpText: dpText,
        displayedText: displayedText,
        committedText: committedText,
        evaluatedText: evaluatedText,
        dpCorrect: dpCorrect,
        correct: correct,
        changedFromDP: dpEvaluatedText != evaluatedText,
        correctedByRerank: !dpCorrect && correct,
        regressedByRerank: dpCorrect && !correct,
        stateType: stateType,
        candidateCount: candidateCount,
        rerankScheduled: rerankScheduled,
        rerankTimedOut: rerankTimedOut,
        rerankOutcome: rerankOutcomeDescription,
        rerankDiagnostics: rerankSegmentDiagnostics,
        inputMilliseconds: inputMs,
        rerankWaitMilliseconds: waitMs,
        totalMilliseconds: totalMs,
        error: caseError
      ))
    }

    let elapsedMs = elapsedMilliseconds(since: startedAt)
    let total = caseReports.count
    let correctCount = caseReports.filter(\.correct).count
    let dpCorrectCount = caseReports.filter(\.dpCorrect).count
    let errors = caseReports.filter { $0.error != nil }.count
    let correctedByRerank = caseReports.filter(\.correctedByRerank).count
    let regressedByRerank = caseReports.filter(\.regressedByRerank).count
    let changedFromDP = caseReports.filter(\.changedFromDP).count
    let groups = groupTotals.mapValues {
      DebuggableBenchmarkReport.GroupSummary(
        total: $0.total,
        dpCorrect: $0.dpCorrect,
        correct: $0.correct,
        errors: $0.errors
      )
    }
    let manifestSummary = loadManifestSummary(path: manifestPath)
    let bundle = Bundle.main
    let version = ProcessInfo.processInfo.operatingSystemVersion
    let osVersion = "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    let report = DebuggableBenchmarkReport(
      schema: reportSchema,
      name: request.name,
      generatedAt: ISO8601DateFormatter().string(from: Date()),
      request: DebuggableBenchmarkReport.RequestSummary(
        name: request.name,
        language: inputModeName(inputMode),
        keyboardParser: resolvedParser,
        keyboardParserName: resolvedParserName,
        furiousTyping: resolvedFurious,
        useExternalReranker: prefs.useExternalReranker,
        pcb: prefs.securityHardenedCompositionBuffer,
        manifestPath: manifestPath,
        effectivenessRate: prefs.externalRerankerEffectivenessRate,
        chineseModeBehavior: prefs.externalRerankerChineseModeBehavior,
        rerankTimeoutMilliseconds: timeoutMilliseconds,
        caseCount: request.cases.count
      ),
      environment: DebuggableBenchmarkReport.EnvironmentSummary(
        bundleIdentifier: bundle.bundleIdentifier ?? "",
        bundleVersion: (bundle.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "",
        osVersion: osVersion,
        defaultsIsolation: "isolated InMemoryDefaultsStore per benchmark request; IME UserDefaults untouched",
        debugDefaultsSuite: DebuggableEnvironment.defaultsSuiteName,
        applicationSupportPath: DebuggableEnvironment.applicationSupportURL.path,
        importedDOTFDirectoryPath: DebuggableEnvironment.importedDOTFDirectoryURL.path,
        coreLexiconVisible: FactoryDictionary.shared.trie != nil,
        manifest: manifestSummary
      ),
      summary: DebuggableBenchmarkReport.Summary(
        total: total,
        correct: correctCount,
        incorrect: total - correctCount,
        accuracy: total > 0 ? Double(correctCount) / Double(total) : 0,
        dpCorrect: dpCorrectCount,
        dpAccuracy: total > 0 ? Double(dpCorrectCount) / Double(total) : 0,
        changedFromDP: changedFromDP,
        correctedByRerank: correctedByRerank,
        regressedByRerank: regressedByRerank,
        errors: errors,
        rerankScheduledCases: caseReports.filter(\.rerankScheduled).count,
        rerankTimedOutCases: caseReports.filter(\.rerankTimedOut).count,
        elapsedMilliseconds: elapsedMs,
        meanInputMilliseconds: total > 0 ? totalInputMs / Double(total) : 0,
        maxInputMilliseconds: maxInputMs,
        meanTotalMilliseconds: total > 0 ? totalCaseMs / Double(total) : 0,
        maxTotalMilliseconds: maxCaseMs,
        groups: groups
      ),
      cases: caseReports
    )
    return report
  }

  private static func waitForRerank(
    session: InputSession,
    generation: Int,
    timeoutMilliseconds: Int
  ) async
    -> (completed: Bool, timedOut: Bool) {
    if !session.state.hasComposition { return (false, false) }
    // 狂打尚有未結算之前方讀音時，rerank 依閘門刻意延後到讀音結算後；不應等待必然不套用之世代。
    if let handler = session.inputHandler, !handler.isFuriousFrontReadingSettledForRerank {
      return (false, false)
    }
    let deadline = Date().addingTimeInterval(Double(timeoutMilliseconds) / 1_000.0)
    while true {
      if let coordinator = session.rerankCoordinator,
         coordinator.lastEvaluatedGeneration == generation,
         !coordinator.hasInFlightJob {
        return (true, false)
      }
      if Date() >= deadline {
        return (false, true)
      }
      try? await Task.sleep(nanoseconds: 2_000_000)
    }
  }

  private static func makeEvents(for keys: String) throws -> [KBEvent] {
    var events = [KBEvent]()
    events.reserveCapacity(keys.count)
    for (offset, character) in keys.enumerated() {
      guard let entry = EngineHarness.keyCodeMap[character] else {
        throw DebuggableBenchmarkError.invalidRequest(
          "unsupported key character \(character) at offset \(offset)"
        )
      }
      events.append(KBEvent(
        with: .keyDown,
        modifierFlags: entry.flags,
        timestamp: nil,
        windowNumber: 0,
        characters: String(character),
        charactersIgnoringModifiers: String(character),
        isARepeat: false,
        keyCode: entry.code
      ))
    }
    return events
  }

  private static func parseInputMode(_ request: DebuggableBenchmarkRequest) throws -> Shared.InputMode {
    let raw = request.inputMode ?? request.language ?? "zh-Hant"
    switch raw.lowercased() {
    case "cht", "hant", "imemodecht", Shared.InputMode.imeModeCHT.rawValue.lowercased(), "traditional", "zh_hant",
         "zh-hant":
      return .imeModeCHT
    case "chs", "hans", "imemodechs", Shared.InputMode.imeModeCHS.rawValue.lowercased(), "simplified", "zh_hans",
         "zh-hans":
      return .imeModeCHS
    default:
      throw DebuggableBenchmarkError.invalidRequest(
        "invalid language/inputMode \(raw); expected zh-Hant or zh-Hans"
      )
    }
  }

  private static func inputModeName(_ mode: Shared.InputMode) -> String {
    switch mode {
    case .imeModeCHS: return "zh-Hans"
    case .imeModeCHT: return "zh-Hant"
    case .imeModeNULL: return ""
    }
  }

  private static func resolveManifestPath(_ path: String?, relativeTo directory: URL) -> String {
    guard let path, !path.isEmpty else { return "" }
    let expanded = expandPath(path)
    if expanded.hasPrefix("/") { return expanded }
    let candidates = [
      directory.appendingPathComponent(expanded).standardizedFileURL,
      DebuggableEnvironment.applicationSupportURL.appendingPathComponent(expanded).standardizedFileURL,
      DebuggableEnvironment.importedDOTFDirectoryURL.appendingPathComponent(expanded)
        .standardizedFileURL,
    ]
    if let existing = candidates.first(where: {
      FileManager.default.fileExists(atPath: $0.path)
    }) {
      return existing.path
    }
    // 保留第一個候選（相對請求檔所在目錄）以便錯誤訊息可對照。
    return candidates[0].path
  }

  private static func expandPath(_ path: String) -> String {
    (path as NSString).expandingTildeInPath
  }

  private static func loadManifestSummary(path: String)
    -> DebuggableBenchmarkReport.ManifestSummary? {
    guard !path.isEmpty,
          let manifest = try? LXAssembly.RerankManifest.load(from: URL(fileURLWithPath: path))
    else { return nil }
    return DebuggableBenchmarkReport.ManifestSummary(
      identifier: manifest.identifier,
      weight: manifest.weight,
      margin: manifest.margin,
      tau: manifest.tau,
      maxCandidates: manifest.maxCandidates,
      minCandidates: manifest.minCandidates,
      modelMargin: manifest.modelMargin,
      minModelSpread: manifest.minModelSpread
    )
  }

  private static func describe(_ outcome: LXAssembly.RerankOutcome) -> String {
    switch outcome {
    case .disabled: return "disabled"
    case .noEligibleCandidates: return "noEligibleCandidates"
    case .skippedByTau: return "skippedByTau"
    case let .applied(selected): return "applied(selected: \(selected))"
    case let .diagnosed(selected): return "diagnosed(selected: \(selected))"
    case let .failed(failure): return "failed(\(failure))"
    }
  }

  private static func describe(_ reason: LXAssembly.RerankSkipReason) -> String {
    switch reason {
    case .none: return "none"
    case let .tau(gap, threshold): return "tau(gap: \(gap), threshold: \(threshold))"
    case .syllableCountOutOfRange: return "syllableCountOutOfRange"
    case .tooManyCandidates: return "tooManyCandidates"
    case let .insufficientCandidates(count): return "insufficientCandidates(\(count))"
    case let .degenerateModelScores(spread): return "degenerateModelScores(\(spread))"
    case let .modelMarginNotMet(gap, threshold):
      return "modelMarginNotMet(gap: \(gap), threshold: \(threshold))"
    }
  }

  private static func elapsedMilliseconds(since start: UInt64) -> Double {
    Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000.0
  }
}
