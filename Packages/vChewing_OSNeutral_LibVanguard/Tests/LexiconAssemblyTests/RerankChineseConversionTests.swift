// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import Homa
import HomaSharedTestComponents
import Shared
import Testing

@testable import LexiconAssembly

// MARK: - RerankChineseConversionTests

/// P423：送交 DOTF 模型前的繁簡文字轉換（主流轉換整串 context 與候選完整 text）。
struct RerankChineseConversionTests {
  // MARK: Internal

  @Test("Traditional model converts whole context and candidate text in Simplified mode")
  func p423TraditionalModelConvertsWholeStrings() throws {
    let prefs = makeEnabledPrefs()
    prefs.externalRerankerChineseModeBehavior = 3
    let fixture = try MultiSentenceFixture()
    let recorder = ConversionRecorder()
    let converter = LXAssembly.RerankTextConverter { text, conversion in
      recorder.append(text, conversion)
      return "T:" + text
    }
    let backend = FakeRerankBackend(mode: .batches([fixture.firstScores, fixture.secondScores]))
    let session = LXAssembly.RerankSession(
      backend: backend,
      prefs: prefs,
      textConverter: converter
    )
    let before = fixture.assembler.assembledSentence

    guard case let .ready(snapshot) = session.prepare(
      fixture.assembler,
      context: "前文",
      inputMode: .imeModeCHS
    ) else {
      Issue.record("expected a ready snapshot")
      return
    }
    #expect(snapshot.textConversion == .simplifiedToTraditional)
    #expect(snapshot.context == "前文")
    let firstRequestTexts = snapshot.tasks[0].requestCandidates.map(\.text)

    let computation = session.compute(snapshot)
    #expect(computation.result == .selectedBatch([fixture.firstTarget, fixture.secondTarget]))
    let outcome = session.apply(
      computation,
      to: fixture.assembler,
      expectedGeneration: snapshot.generation
    )
    #expect(outcome == .applied(selected: fixture.firstTarget))
    #expect(fixture.assembler.assembledSentence.values.joined() == fixture.expectedAppliedText)
    #expect(!fixture.assembler.assembledSentence.values.joined().contains("T:"))
    #expect(fixture.assembler.assembledSentence != before)

    let requests = backend.requests
    #expect(requests.count == 2)
    let candidateCount = snapshot.tasks.reduce(0) { $0 + $1.requestCandidates.count }
    let calls = recorder.calls
    #expect(calls.count == requests.count + candidateCount)
    #expect(calls.allSatisfy { $0.conversion == .simplifiedToTraditional })
    // context 為「snapshot.context + before」整串一次轉換；第二段 before 來自第一段原始選定字。
    let contextInputs = [
      "前文",
      "前文你郝。",
    ]
    for input in contextInputs {
      #expect(calls.contains { $0.text == input }, "整串 context 應以一段傳入轉換器：\(input)")
    }
    for (index, request) in requests.enumerated() {
      let task = snapshot.tasks[index]
      #expect(request.context == "T:" + contextInputs[index])
      #expect(request.readingChain == task.readingChain)
      #expect(request.candidates.count == task.requestCandidates.count)
      #expect(
        request.candidates.map(\.text)
          == task.requestCandidates.map { "T:" + $0.text }
      )
      #expect(request.candidates.map(\.readingKeys) == task.requestCandidates.map(\.readingKeys))
      #expect(request.candidates.map(\.score) == task.requestCandidates.map(\.score))
      // 每個候選完整 text 只呼叫轉換器一次（不逐 gram 呼叫）。
      for path in task.requestCandidates {
        let occurrences = calls.filter { $0.text == path.text }.count
        #expect(occurrences >= 1)
      }
    }
    // 本夾具每候選均為多 gram 路徑，確認轉換輸入是整串而非單 gram。
    #expect(snapshot.tasks.flatMap(\.requestCandidates).contains { $0.grams.count > 1 })

    // 診斷仍舊使用宿主原字串，不含轉換後的文字。
    for (index, diagnostics) in computation.diagnostics.enumerated() {
      let task = snapshot.tasks[index]
      #expect(diagnostics.baselineText == task.candidates[0].text)
      #expect(diagnostics.selectedText == task.candidates[task.candidates.count > 1 ? 1 : 0].text)
      #expect(!diagnostics.baselineText.contains("T:"))
      #expect(!diagnostics.selectedText.contains("T:"))
    }
    // 宿主快照與原候選未被改寫。
    #expect(snapshot.tasks[0].requestCandidates.map(\.text) == firstRequestTexts)
    #expect(snapshot.tasks[0].candidates.map(\.text) == fixture.firstHostTexts)
  }

  @Test("Simplified model converts Traditional text in Traditional mode and leaves Simplified untouched")
  func p423SimplifiedModelDirectionAndNoConversionSide() throws {
    let fixture = try MultiSentenceFixture()
    // 繁體模式：繁 → 簡。
    do {
      let prefs = makeEnabledPrefs()
      prefs.externalRerankerChineseModeBehavior = 4
      let recorder = ConversionRecorder()
      let converter = LXAssembly.RerankTextConverter { text, conversion in
        recorder.append(text, conversion)
        return "S:" + text
      }
      let backend = FakeRerankBackend(
        mode: .batches([fixture.firstScores, fixture.secondScores])
      )
      let session = LXAssembly.RerankSession(
        backend: backend,
        prefs: prefs,
        textConverter: converter
      )
      guard case let .ready(snapshot) = session.prepare(
        fixture.assembler,
        context: "前文",
        inputMode: .imeModeCHT
      ) else {
        Issue.record("expected a ready snapshot")
        return
      }
      #expect(snapshot.textConversion == .traditionalToSimplified)
      let computation = session.compute(snapshot)
      #expect(computation.result == .selectedBatch([fixture.firstTarget, fixture.secondTarget]))
      #expect(backend.requests.map(\.context) == ["S:前文", "S:前文你郝。"])
      #expect(recorder.calls.allSatisfy { $0.conversion == .traditionalToSimplified })
      #expect(recorder.calls.count == 2 + snapshot.tasks.flatMap(\.requestCandidates).count)
    }
    // 簡體模式：不轉換，轉換器一次也不呼叫。
    do {
      let prefs = makeEnabledPrefs()
      prefs.externalRerankerChineseModeBehavior = 4
      let recorder = ConversionRecorder()
      let converter = LXAssembly.RerankTextConverter { text, conversion in
        recorder.append(text, conversion)
        return "S:" + text
      }
      let backend = FakeRerankBackend(
        mode: .batches([fixture.firstScores, fixture.secondScores])
      )
      let session = LXAssembly.RerankSession(
        backend: backend,
        prefs: prefs,
        textConverter: converter
      )
      guard case let .ready(snapshot) = session.prepare(
        fixture.assembler,
        context: "前文",
        inputMode: .imeModeCHS
      ) else {
        Issue.record("expected a ready snapshot")
        return
      }
      #expect(snapshot.textConversion == .none)
      _ = session.compute(snapshot)
      #expect(recorder.calls.isEmpty)
      #expect(backend.requests.map(\.context) == ["前文", "前文你郝。"])
      #expect(backend.requests.allSatisfy { request in
        !request.candidates.contains { $0.text.hasPrefix("S:") }
      })
    }
  }

  @Test("Mode gate and conversion direction are decided per input mode in the snapshot")
  func p423ModeGateAndSnapshotDirection() throws {
    let fixture = try MultiSentenceFixture()
    let cases: [(Int, Shared.InputMode, Bool, UserDef.RerankTextConversion)] = [
      (0, .imeModeCHS, true, .none),
      (0, .imeModeCHT, true, .none),
      (0, .imeModeNULL, true, .none),
      (1, .imeModeCHT, true, .none),
      (1, .imeModeCHS, false, .none),
      (2, .imeModeCHS, true, .none),
      (2, .imeModeCHT, false, .none),
      (3, .imeModeCHS, true, .simplifiedToTraditional),
      (3, .imeModeCHT, true, .none),
      (3, .imeModeNULL, false, .none),
      (4, .imeModeCHT, true, .traditionalToSimplified),
      (4, .imeModeCHS, true, .none),
      (4, .imeModeNULL, false, .none),
    ]
    for (behavior, mode, allowed, expectedConversion) in cases {
      let prefs = makeEnabledPrefs()
      prefs.externalRerankerChineseModeBehavior = behavior
      let backend = FakeRerankBackend(mode: .scores([]))
      let session = LXAssembly.RerankSession(backend: backend, prefs: prefs)
      let preparation = session.prepare(
        fixture.assembler,
        context: "",
        inputMode: mode
      )
      let label = "behavior=\(behavior), mode=\(mode.rawValue)"
      switch preparation {
      case let .ready(snapshot):
        #expect(allowed, "\(label) 應允許")
        #expect(snapshot.textConversion == expectedConversion, "\(label) 方向不符")
      case let .skip(outcome):
        #expect(!allowed, "\(label) 應被閘門擋下")
        #expect(outcome == .disabled, "\(label) 應回 disabled")
      }
    }
  }

  @Test("Unavailable converter fails the rerank with diagnostic instead of sending wrong script")
  func p423ConversionUnavailableFailsClosed() throws {
    let prefs = makeEnabledPrefs()
    prefs.externalRerankerChineseModeBehavior = 3
    let fixture = try MultiSentenceFixture()
    let backend = FakeRerankBackend(mode: .scores([10, 0, 0]))
    let session = LXAssembly.RerankSession(
      backend: backend,
      prefs: prefs,
      textConverter: LXAssembly.RerankTextConverter { _, _ in nil }
    )
    let before = fixture.assembler.assembledSentence

    guard case let .ready(snapshot) = session.prepare(
      fixture.assembler,
      context: "前文",
      inputMode: .imeModeCHS
    ) else {
      Issue.record("expected a ready snapshot")
      return
    }
    let computation = session.compute(snapshot)
    #expect(computation.result == .failed(.conversionUnavailable))
    #expect(computation.diagnostics.first?.failure == .conversionUnavailable)
    #expect(computation.diagnostics.first?.baselineText == snapshot.tasks[0].candidates[0].text)
    #expect(backend.runCount == 0)
    #expect(backend.requests.isEmpty)

    let outcome = session.apply(
      computation,
      to: fixture.assembler,
      expectedGeneration: snapshot.generation
    )
    #expect(outcome == .failed(.conversionUnavailable))
    #expect(fixture.assembler.assembledSentence == before)
  }

  @Test("Conversion runs before the backend's contextRunes suffix trim")
  func p423ConversionRunsBeforeBackendContextTrim() throws {
    let prefs = makeEnabledPrefs()
    prefs.externalRerankerChineseModeBehavior = 3
    let fixture = try SingleSegmentFixture()
    let backend = TruncatingRerankBackend(suffixRunes: 4)
    let session = LXAssembly.RerankSession(
      backend: backend,
      prefs: prefs,
      textConverter: LXAssembly.RerankTextConverter { text, _ in "T:" + text }
    )
    guard case let .ready(snapshot) = session.prepare(
      fixture.assembler,
      context: "很長的原始前文",
      inputMode: .imeModeCHS
    ) else {
      Issue.record("expected a ready snapshot")
      return
    }
    _ = session.compute(snapshot)
    let taken = try #require(backend.lastRequest)
    // 若先截尾再轉換，前綴 "T:" 會留存；先轉換再截尾則前綴已被截掉。
    #expect(taken.context.hasSuffix("原始前文"))
    #expect(!taken.context.contains("T:"))
  }

  // MARK: Private

  private func makeEnabledPrefs() -> PrefMgr {
    let prefs = PrefMgr(store: InMemoryDefaultsStore())
    prefs.useExternalReranker = true
    return prefs
  }
}

// MARK: - SingleSegmentFixture

private struct SingleSegmentFixture {
  // MARK: Lifecycle

  init() throws {
    let mockLX = TestLX(rawData: """
    ㄉㄧㄥ 丁 -1
    ㄐㄧㄚˇ 甲 -1
    ㄐㄧㄚˇ 甲 -1 丁
    ㄧˇ 乙 -1
    ㄅㄧㄥˇ 丙 -1
    ㄅㄧㄥˇ 丁 -2
    ㄅㄧㄥˇ 戊 -3
    """)
    let assembler = Homa.Assembler(gramQuerier: { mockLX.queryGrams($0) })
    try ["ㄉㄧㄥ", "ㄐㄧㄚˇ", "ㄧˇ", "ㄅㄧㄥˇ"].forEach { try assembler.insertKey($0) }
    assembler.assemble()
    self.assembler = assembler
  }

  // MARK: Internal

  let assembler: Homa.Assembler
}

// MARK: - MultiSentenceFixture

private struct MultiSentenceFixture {
  // MARK: Lifecycle

  init() throws {
    let mockLX = TestLX(rawData: """
    ㄋㄧˇ 你 -1
    ㄏㄠˇ 好 -1
    ㄏㄠˇ 郝 -2
    _punct_。 。 -1
    _punct_。 、 -1
    """)
    let assembler = Homa.Assembler(gramQuerier: { mockLX.queryGrams($0) })
    try ["ㄋㄧˇ", "ㄏㄠˇ", "_punct_。", "ㄋㄧˇ", "ㄏㄠˇ", "_punct_。"].forEach {
      try assembler.insertKey($0)
    }
    assembler.assemble()
    let segments = assembler.rerankSegments()
    #expect(segments.count == 2)
    let firstCandidates = try #require(
      assembler.eligibleRerankCandidates(for: segments[0], limit: 16)
    )
    let secondCandidates = try #require(
      assembler.eligibleRerankCandidates(for: segments[1], limit: 16)
    )
    let firstTarget = try #require(firstCandidates.firstIndex { $0.text == "你郝。你好。" })
    let secondTarget = try #require(secondCandidates.firstIndex { $0.text == "你好。你郝。" })
    var firstScores = Array(repeating: 0.0, count: firstCandidates.count)
    firstScores[firstTarget] = 10
    var secondScores = Array(repeating: 0.0, count: secondCandidates.count)
    secondScores[secondTarget] = 10
    self.assembler = assembler
    self.firstScores = firstScores
    self.secondScores = secondScores
    self.firstTarget = firstTarget
    self.secondTarget = secondTarget
    self.firstHostTexts = firstCandidates.map(\.text)
    self.expectedAppliedText = "你郝。你郝。"
  }

  // MARK: Internal

  let assembler: Homa.Assembler
  let firstScores: [Double]
  let secondScores: [Double]
  let firstTarget: Int
  let secondTarget: Int
  let firstHostTexts: [String]
  let expectedAppliedText: String
}

// MARK: - ConversionRecorder

private final class ConversionRecorder: @unchecked Sendable {
  // MARK: Internal

  struct Call: Sendable {
    let text: String
    let conversion: UserDef.RerankTextConversion
  }

  nonisolated var calls: [Call] {
    lock.lock()
    defer { lock.unlock() }
    return storage
  }

  nonisolated func append(_ text: String, _ conversion: UserDef.RerankTextConversion) {
    lock.lock()
    storage.append(Call(text: text, conversion: conversion))
    lock.unlock()
  }

  // MARK: Private

  private let lock = NSLock()
  nonisolated(unsafe) private var storage = [Call]()
}

// MARK: - TruncatingRerankBackend

/// 模擬 `ProcessRerankBackend.take` 的 `contextRunes` 尾端截斷，用於驗證轉換先於截尾。
private final class TruncatingRerankBackend: LXAssembly.RerankBackend, @unchecked Sendable {
  // MARK: Lifecycle

  nonisolated init(suffixRunes: Int) {
    self.suffixRunes = suffixRunes
  }

  // MARK: Internal

  nonisolated let policy = LXAssembly.RerankPolicy(weight: 1.8, margin: 0, tau: 0, scoreBase: "log10")

  nonisolated var lastRequest: Homa.RerankRequest? {
    lock.lock()
    defer { lock.unlock() }
    return storedRequest
  }

  nonisolated func prepare() throws {}

  nonisolated func take(_ request: Homa.RerankRequest, generation: Int) throws -> LXAssembly.RerankJob {
    let scalars = Array(request.context.unicodeScalars)
    let context = scalars.count <= suffixRunes
      ? request.context
      : String(String.UnicodeScalarView(scalars.suffix(suffixRunes)))
    let truncated = Homa.RerankRequest(
      context: context,
      readingChain: request.readingChain,
      candidates: request.candidates
    )
    lock.lock()
    storedRequest = truncated
    lock.unlock()
    return LXAssembly.RerankJob(request: truncated, generation: generation)
  }

  nonisolated func run(_ job: LXAssembly.RerankJob) throws -> LXAssembly.RerankResult {
    LXAssembly.RerankResult(
      generation: job.generation,
      scores: Array(repeating: 0, count: job.request.candidates.count)
    )
  }

  nonisolated func apply(_ result: LXAssembly.RerankResult, to job: LXAssembly.RerankJob) throws -> [Double] {
    try job.request.validatedScores(result.scores)
  }

  nonisolated func cancel() {}
  nonisolated func free() {}

  // MARK: Private

  private let suffixRunes: Int
  private let lock = NSLock()
  nonisolated(unsafe) private var storedRequest: Homa.RerankRequest?
}
