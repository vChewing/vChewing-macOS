// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import Homa
import HomaSharedTestComponents
import Shared
import Testing

@testable import LexiconAssembly

// MARK: - RerankCoordinatorTests

struct RerankCoordinatorTests {
  // MARK: Internal

  @Test("Rapid schedules coalesce into one rerank")
  func debounceCoalesces() async throws {
    let assembler = try makeAssembler()
    let candidates = try #require(assembler.eligibleRerankCandidates(limit: 8))
    try #require(candidates.count >= 2)
    var scores = Array(repeating: 0.0, count: candidates.count)
    scores[1] = 10
    let backend = FakeRerankBackend(mode: .scores(scores))
    let session = LXAssembly.RerankSession(backend: backend, prefs: makeEnabledPrefs())
    let coordinator = LXAssembly.RerankCoordinator(
      session: session,
      debounceNanoseconds: 20_000_000
    )

    coordinator.schedule(assembler, context: "前文")
    coordinator.schedule(assembler, context: "前文")
    coordinator.schedule(assembler, context: "前文")
    try await waitUntil { coordinator.completedCount >= 1 }

    #expect(coordinator.scheduledCount == 3)
    #expect(coordinator.completedCount == 1)
    #expect(coordinator.staleDropCount == 0)
    #expect(backend.runCount == 1)
    #expect(coordinator.lastOutcome == .applied(selected: 1))
    #expect(assembler.assembledSentence.values.joined() == "丁甲乙丁")
  }

  @Test("Editing before the debounce expires drops the schedule")
  func staleScheduleDrops() async throws {
    let backend = FakeRerankBackend(mode: .scores([0, 0, 0]))
    let session = LXAssembly.RerankSession(backend: backend, prefs: makeEnabledPrefs())
    let coordinator = LXAssembly.RerankCoordinator(
      session: session,
      debounceNanoseconds: 50_000_000
    )
    let assembler = try makeAssembler()

    coordinator.schedule(assembler, context: "")
    assembler.cursor = 1
    try await waitUntil { coordinator.staleDropCount >= 1 }

    #expect(coordinator.staleDropCount == 1)
    #expect(coordinator.completedCount == 0)
    #expect(backend.runCount == 0)
    #expect(coordinator.lastOutcome == nil)
  }

  @Test("Disabled reranker completes without touching the backend")
  func disabledCompletesFailOpen() async throws {
    let backend = FakeRerankBackend(mode: .scores([0, 0, 0]))
    let session = LXAssembly.RerankSession(
      backend: backend,
      prefs: PrefMgr(store: InMemoryDefaultsStore())
    )
    let coordinator = LXAssembly.RerankCoordinator(
      session: session,
      debounceNanoseconds: 10_000_000
    )
    let assembler = try makeAssembler()

    coordinator.schedule(assembler, context: "")
    try await waitUntil { coordinator.completedCount >= 1 }

    #expect(coordinator.lastOutcome == .disabled)
    #expect(coordinator.completedCount == 1)
    #expect(backend.runCount == 0)
  }

  @Test("Backend failure is surfaced as a fail-open outcome")
  func failureSurfacesWithoutThrowing() async throws {
    let backend = FakeRerankBackend(mode: .failure(.timeout))
    let session = LXAssembly.RerankSession(backend: backend, prefs: makeEnabledPrefs())
    let coordinator = LXAssembly.RerankCoordinator(
      session: session,
      debounceNanoseconds: 10_000_000
    )
    let assembler = try makeAssembler()
    let before = assembler.assembledSentence

    coordinator.schedule(assembler, context: "")
    try await waitUntil { coordinator.completedCount >= 1 }

    #expect(coordinator.lastOutcome == .failed(.timeout))
    #expect(assembler.assembledSentence == before)
    #expect(coordinator.outcomeCounters.failed == 1)
    #expect(coordinator.outcomeCounters.timeout == 1)
    #expect(coordinator.latencyDistribution.sampleCount == 1)
    #expect(coordinator.recentEvents.last?.kind == .completed(.failed(.timeout)))
    let snapshot = coordinator.diagnosticsSnapshot()
    #expect(snapshot.lastDiagnostics.first?.failure == .timeout)
  }

  // MARK: Private

  private func waitUntil(
    // CI 的 debug Linux runner 與其他主執行緒測試共用主執行緒，3 秒曾在 CI 轉紅；放寬到 30 秒。
    timeout: TimeInterval = 30,
    _ condition: () -> Bool
  ) async throws {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition(), Date() < deadline {
      try await Task.sleep(nanoseconds: 5_000_000)
    }
  }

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
