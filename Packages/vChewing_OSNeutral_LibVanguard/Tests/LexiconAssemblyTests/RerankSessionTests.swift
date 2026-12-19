// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import Homa
import HomaSharedTestComponents
import Shared
import Testing

@testable import LexiconAssembly

// MARK: - RerankSessionTests

struct RerankSessionTests {
  // MARK: Internal

  @Test("Disabled session never calls the lazy backend factory")
  func disabledIsLazy() throws {
    let counter = Counter()
    let prefs = PrefMgr(store: InMemoryDefaultsStore())
    let session = LXAssembly.RerankSession(
      backendFactory: {
        counter.increment()
        return FakeRerankBackend(mode: .scores([0, 0, 0]))
      },
      prefs: prefs
    )
    let assembler = try makeAssembler()

    let outcome = session.rerank(assembler, context: "")

    #expect(outcome == .disabled)
    #expect(counter.value == 0)
    #expect(session.backend == nil)
    #expect(assembler.assembledSentence.values.joined() == "丁甲乙丙")
  }

  @Test("Candidate limit clamps and reaches prepare")
  func candidateLimitClamps() throws {
    let prefs = makeEnabledPrefs()
    let assembler = try makeAssembler()
    let session = LXAssembly.RerankSession(
      backend: FakeRerankBackend(mode: .scores([0, 0, 0])),
      prefs: prefs
    )

    #expect(session.candidateLimit == 8)
    session.candidateLimit = 0
    #expect(session.candidateLimit == 1)
    guard case let .ready(limited) = session.prepare(assembler, context: "") else {
      Issue.record("expected a ready snapshot")
      return
    }
    #expect(limited.candidates.count == 1)

    session.candidateLimit = 17
    #expect(session.candidateLimit == 16)
    guard case let .ready(expanded) = session.prepare(assembler, context: "") else {
      Issue.record("expected a ready snapshot")
      return
    }
    #expect(expanded.candidates.count >= 2)
  }

  @Test("First enabled rerank prepares once and applies the fused selection")
  func preparesOnceAndApplies() throws {
    let prefs = makeEnabledPrefs()
    let assembler = try makeAssembler()
    let candidates = try #require(assembler.eligibleRerankCandidates(limit: 8))
    try #require(candidates.count >= 2)
    #expect(candidates[1].text == "丁甲乙丁")
    var scores = Array(repeating: 0.0, count: candidates.count)
    scores[1] = 10
    let backend = FakeRerankBackend(mode: .scores(scores))
    let session = LXAssembly.RerankSession(backend: backend, prefs: prefs)

    let first = session.rerank(assembler, context: "前文")
    #expect(first == .applied(selected: 1))
    #expect(assembler.assembledSentence.values.joined() == "丁甲乙丁")
    #expect(backend.prepareCount == 1)

    let second = session.rerank(assembler, context: "前文")
    #expect(second == .applied(selected: 1))
    #expect(backend.prepareCount == 1)
  }

  @Test("Equal scores keep the baseline path")
  func zeroKeepsBaseline() throws {
    let prefs = makeEnabledPrefs()
    let assembler = try makeAssembler()
    let count = try #require(assembler.eligibleRerankCandidates(limit: 8)).count
    let backend = FakeRerankBackend(mode: .scores(Array(repeating: 0, count: count)))
    let session = LXAssembly.RerankSession(backend: backend, prefs: prefs)
    assembler.assemble()
    let before = assembler.assembledSentence

    let outcome = session.rerank(assembler, context: "")

    #expect(outcome == .applied(selected: 0))
    #expect(assembler.assembledSentence == before)
  }

  @Test("Malformed score count is rejected without changing the sentence")
  func malformedScoreCountRejected() throws {
    let backend = FakeRerankBackend(mode: .scores([1]))
    let prefs = makeEnabledPrefs()
    let session = LXAssembly.RerankSession(backend: backend, prefs: prefs)
    let assembler = try makeAssembler()
    let before = assembler.assembledSentence

    let outcome = session.rerank(assembler, context: "")

    #expect(outcome == .failed(.rejected))
    #expect(assembler.assembledSentence == before)
  }

  @Test("Margin requires a strict gain over the statistical first choice")
  func marginRequiresStrictGain() throws {
    let prefs = makeEnabledPrefs()
    let assembler = try makeAssembler()
    let candidates = try #require(assembler.eligibleRerankCandidates(limit: 8))
    try #require(candidates.count >= 2)
    var scores = Array(repeating: 0.0, count: candidates.count)
    scores[1] = 10
    let policy = LXAssembly.RerankPolicy(
      weight: 1.8,
      margin: 1_000,
      tau: 0,
      scoreBase: "log10"
    )
    let backend = FakeRerankBackend(mode: .scores(scores), policy: policy)
    let session = LXAssembly.RerankSession(backend: backend, prefs: prefs)

    let outcome = session.rerank(assembler, context: "")

    #expect(outcome == .applied(selected: 0))
    #expect(assembler.assembledSentence.values.joined() == "丁甲乙丙")
  }

  @Test("Tau skips the model call when the statistical first choice is clear")
  func tauSkipsModelCall() throws {
    let prefs = makeEnabledPrefs()
    let assembler = try makeAssembler()
    let candidates = try #require(assembler.eligibleRerankCandidates(limit: 8))
    try #require(candidates.count >= 2)
    let gap = candidates[0].score - candidates[1].score
    try #require(gap > 0)
    let policy = LXAssembly.RerankPolicy(
      weight: 1.8,
      margin: 0,
      tau: gap,
      scoreBase: "log10"
    )
    let backend = FakeRerankBackend(
      mode: .scores(Array(repeating: 0, count: candidates.count)),
      policy: policy
    )
    let session = LXAssembly.RerankSession(backend: backend, prefs: prefs)
    let before = assembler.assemble()

    let outcome = session.rerank(assembler, context: "")

    #expect(outcome == .skippedByTau)
    #expect(backend.runCount == 0)
    #expect(backend.prepareCount == 0)
    #expect(assembler.assembledSentence == before)
  }

  @Test("Calibrated policy accepts the two target corrections and rejects weak false positives")
  func calibratedPolicy() {
    let policy = LXAssembly.RerankPolicy(weight: 2.5, margin: 3.0, tau: 1.5, scoreBase: "log10")
    // 這支箭也擊碎了：箭的 statistical score 較低，但 model 明顯勝出；weight 2.5 足以反轉。
    #expect(policy.selectedIndex(
      hostScores: [-28.896, -28.960, -29.028],
      modelScores: [-16.380, -13.792, -13.762]
    ) == 2)
    // 神之心與被改寫的歷史的編年史：之心是第二順位結構候選，model 明顯勝出。
    #expect(policy.shouldSkipByTau(hostScores: [-45.255, -45.355, -49.768]) == false)
    #expect(policy.selectedIndex(
      hostScores: [-45.255, -45.355, -49.768],
      modelScores: [-28.353, -27.474, -24.632]
    ) == 2)
    // 實機上目標句的宿主差距約 1.0–1.1，tau 1.5 仍須放行，不能因舊門檻而跳過。
    #expect(policy.shouldSkipByTau(hostScores: [-45.255, -46.305, -49.768]) == false)
    // 這是一個測試→側室：host 幾乎平手、model 偏好錯誤候選，margin 3.0 應保留 baseline。
    #expect(policy.shouldSkipByTau(hostScores: [-14.550, -14.552, -14.703]) == false)
    #expect(policy.selectedIndex(
      hostScores: [-14.550, -14.552, -14.703],
      modelScores: [-10.389, -10.572, -9.482]
    ) == 0)
    // 宿主差距超過 tau 時不叫用模型。
    #expect(policy.shouldSkipByTau(hostScores: [-16.795, -20.037, -20.060]))
  }

  @Test("Backend timeout fails open")
  func timeoutFailsOpen() throws {
    let backend = FakeRerankBackend(mode: .failure(.timeout))
    let prefs = makeEnabledPrefs()
    let session = LXAssembly.RerankSession(backend: backend, prefs: prefs)
    let assembler = try makeAssembler()
    let before = assembler.assembledSentence

    let outcome = session.rerank(assembler, context: "")

    #expect(outcome == .failed(.timeout))
    #expect(assembler.assembledSentence == before)
  }

  @Test("Literal cursor segment never overwrites the literal punctuation")
  func literalCursorSegmentKeepsBaseline() throws {
    let prefs = makeEnabledPrefs()
    let mockLX = TestLX(rawData: """
    ㄋㄧˇ 你 -1
    ㄏㄠˇ 好 -1
    _punct_[ [ -1
    _punct_[ 【 -1
    _punct_[ 「 -1
    """)
    let assembler = Homa.Assembler(gramQuerier: { mockLX.queryGrams($0) })
    try ["ㄋㄧˇ", "ㄏㄠˇ", "_punct_["].forEach { try assembler.insertKey($0) }
    assembler.assemble()
    let candidates = try #require(assembler.eligibleRerankCandidates(limit: 16))
    let backend = FakeRerankBackend(mode: .scores(Array(repeating: 10, count: candidates.count)))
    let session = LXAssembly.RerankSession(backend: backend, prefs: prefs)
    let before = assembler.assembledSentence

    let outcome = session.rerank(assembler, context: "")

    #expect(candidates.count == 1)
    #expect(outcome == .applied(selected: 0))
    #expect(assembler.assembledSentence == before)
  }

  @Test("No eligible candidates short-circuits before preparing")
  func noEligibleShortCircuits() throws {
    let backend = FakeRerankBackend(mode: .scores([0, 0, 0]))
    let prefs = makeEnabledPrefs()
    let session = LXAssembly.RerankSession(backend: backend, prefs: prefs)
    let assembler = Homa.Assembler(gramQuerier: { _ in [] })

    let outcome = session.rerank(assembler, context: "")

    #expect(outcome == .noEligibleCandidates)
    #expect(backend.prepareCount == 0)
  }

  @Test("SCPC and cassette modes skip rerank before preparing")
  func scpcAndCassetteSkipRerank() throws {
    for mode in ["scpc", "cassette"] {
      let prefs = makeEnabledPrefs()
      if mode == "scpc" {
        prefs.useSCPCTypingMode = true
      } else {
        prefs.cassetteEnabled = true
      }
      let assembler = try makeAssembler()
      let before = assembler.assemble()
      let backend = FakeRerankBackend(mode: .scores([0, 10, 0]))
      let session = LXAssembly.RerankSession(backend: backend, prefs: prefs)

      let outcome = session.rerank(assembler, context: "")

      #expect(outcome == .disabled, "mode = \(mode)")
      #expect(backend.prepareCount == 0, "mode = \(mode)")
      #expect(backend.runCount == 0, "mode = \(mode)")
      #expect(assembler.assembledSentence == before, "mode = \(mode)")
    }
  }

  @Test("Per-client disabled list gates enablement")
  func perClientGate() {
    let prefs = makeEnabledPrefs()
    prefs.externalRerankerDisabledClients = ["com.example.disabled"]
    let session = LXAssembly.RerankSession(
      backend: FakeRerankBackend(mode: .scores([0, 0, 0])),
      prefs: prefs
    )
    #expect(!session.isEnabled(forClientBundleIdentifier: "com.example.disabled"))
    #expect(session.isEnabled(forClientBundleIdentifier: "com.example.other"))
    #expect(session.isEnabled(forClientBundleIdentifier: nil))
    session.isEnabled = false
    #expect(!session.isEnabled(forClientBundleIdentifier: "com.example.other"))
  }

  // MARK: Private

  private func makeEnabledPrefs() -> PrefMgr {
    let prefs = PrefMgr(store: InMemoryDefaultsStore())
    prefs.useExternalReranker = true
    return prefs
  }

  private func makeAssembler() throws -> Homa.Assembler {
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
    return assembler
  }
}

// MARK: - FakeRerankBackend

final class FakeRerankBackend: LXAssembly.RerankBackend, @unchecked Sendable {
  // MARK: Lifecycle

  nonisolated init(
    mode: Mode,
    policy: LXAssembly.RerankPolicy = .init(weight: 1.8, margin: 0, tau: 0, scoreBase: "log10")
  ) {
    self.mode = mode
    self.policy = policy
  }

  // MARK: Internal

  enum Mode: Sendable {
    case scores([Double])
    case failure(LXAssembly.RerankBackendError)
  }

  nonisolated let policy: LXAssembly.RerankPolicy

  nonisolated var prepareCount: Int {
    lock.lock()
    defer { lock.unlock() }
    return prepareCountStorage
  }

  nonisolated var runCount: Int {
    lock.lock()
    defer { lock.unlock() }
    return runCountStorage
  }

  nonisolated func prepare() throws {
    lock.lock()
    defer { lock.unlock() }
    prepareCountStorage += 1
  }

  nonisolated func take(
    _ request: Homa.RerankRequest,
    generation: Int
  ) throws
    -> LXAssembly.RerankJob {
    LXAssembly.RerankJob(request: request, generation: generation)
  }

  nonisolated func run(_ job: LXAssembly.RerankJob) throws -> LXAssembly.RerankResult {
    lock.lock()
    defer { lock.unlock() }
    runCountStorage += 1
    switch mode {
    case let .failure(error): throw error
    case let .scores(scores):
      return LXAssembly.RerankResult(
        generation: job.generation,
        scores: scores
      )
    }
  }

  nonisolated func apply(
    _ result: LXAssembly.RerankResult,
    to job: LXAssembly.RerankJob
  ) throws
    -> [Double] {
    try job.request.validatedScores(result.scores)
  }

  nonisolated func cancel() {}
  nonisolated func free() {}

  // MARK: Private

  nonisolated private let mode: Mode
  private let lock = NSLock()
  nonisolated(unsafe) private var prepareCountStorage = 0
  nonisolated(unsafe) private var runCountStorage = 0
}

// MARK: - Counter

private final class Counter: @unchecked Sendable {
  // MARK: Internal

  nonisolated let lock = NSLock()

  nonisolated var value: Int {
    lock.lock()
    defer { lock.unlock() }
    return storage
  }

  nonisolated func increment() {
    lock.lock()
    defer { lock.unlock() }
    storage += 1
  }

  // MARK: Private

  nonisolated(unsafe) private var storage = 0
}
