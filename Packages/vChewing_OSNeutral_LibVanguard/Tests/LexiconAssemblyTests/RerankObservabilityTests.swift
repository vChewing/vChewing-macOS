// (c) 2026 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import Homa
import HomaSharedTestComponents
import Shared
import Testing

@testable import LexiconAssembly

// MARK: - RerankObservabilityTests

struct RerankObservabilityTests {
  // MARK: Internal

  @Test("Outcome counters accumulate every rerank outcome")
  func outcomeCountersAccumulate() {
    var counters = LXAssembly.RerankOutcomeCounters()
    counters.record(outcome: .applied(selected: 1))
    counters.record(outcome: .diagnosed(selected: 0))
    counters.record(outcome: .disabled)
    counters.record(outcome: .noEligibleCandidates)
    counters.record(outcome: .skippedByTau)
    counters.record(outcome: .failed(.timeout))
    counters.record(outcome: .failed(.rejected))
    counters.recordTimeout()
    counters.recordStaleDrop()

    #expect(counters.applied == 1)
    #expect(counters.diagnosed == 1)
    #expect(counters.disabled == 1)
    #expect(counters.noEligibleCandidates == 1)
    #expect(counters.skippedByTau == 1)
    #expect(counters.failed == 2)
    #expect(counters.timeout == 2)
    #expect(counters.staleDropped == 1)
    #expect(counters.completed == 7)
  }

  @Test("Latency distribution reports percentiles and stays bounded")
  func latencyDistributionPercentiles() {
    var distribution = LXAssembly.RerankLatencyDistribution(maxSamples: 5)
    for sample in [10.0, 20.0, 30.0, 40.0, 50.0] {
      distribution.record(milliseconds: sample)
    }
    #expect(distribution.sampleCount == 5)
    #expect(distribution.minMilliseconds == 10)
    #expect(distribution.maxMilliseconds == 50)
    #expect(distribution.meanMilliseconds == 30)
    #expect(distribution.p50Milliseconds == 30)
    #expect(distribution.p95Milliseconds == 50)

    distribution.record(milliseconds: 60)
    #expect(distribution.sampleCount == 5)
    #expect(distribution.samplesMilliseconds == [20, 30, 40, 50, 60])

    distribution.record(milliseconds: .nan)
    distribution.record(milliseconds: -1)
    #expect(distribution.sampleCount == 5)
  }

  @Test("Diagnostics snapshot exports JSON without context text")
  func diagnosticsSnapshotExportsJSON() async throws {
    let assembler = try makeAssembler()
    let candidates = try #require(assembler.eligibleRerankCandidates(limit: 8))
    var scores = Array(repeating: 0.0, count: candidates.count)
    scores[1] = 10
    let backend = FakeRerankBackend(mode: .scores(scores))
    let prefs = PrefMgr(store: InMemoryDefaultsStore())
    prefs.useExternalReranker = true
    let session = LXAssembly.RerankSession(backend: backend, prefs: prefs)
    let coordinator = LXAssembly.RerankCoordinator(
      session: session,
      debounceNanoseconds: 5_000_000,
      clientBundleIdentifier: "com.example.client"
    )

    coordinator.schedule(assembler, context: "秘密前文")
    try await waitUntil { coordinator.completedCount >= 1 }

    let timestamp = Date(timeIntervalSince1970: 1_700_000_000)
    let snapshot = coordinator.diagnosticsSnapshot(timestamp: timestamp)
    #expect(snapshot.timestamp == timestamp)
    #expect(snapshot.isEnabled)
    #expect(snapshot.isPrepared)
    #expect(snapshot.clientBundleIdentifier == "com.example.client")
    #expect(snapshot.lastOutcome == .applied(selected: 1))
    #expect(snapshot.counters.applied == 1)
    #expect(snapshot.latency.sampleCount == 1)
    #expect(snapshot.lastLatencyMilliseconds != nil)
    #expect(snapshot.lastDiagnostics.first?.selectedIndex == 1)
    #expect(snapshot.recentEvents.last?.kind == .completed(.applied(selected: 1)))

    let json = try #require(snapshot.jsonString())
    #expect(!json.contains("秘密前文"))
    #expect(json.contains("lastOutcome"))
    #expect(json.contains("selectedText"))
    let decoder = JSONDecoder()
    let decoded = try decoder.decode(
      LXAssembly.RerankDiagnosticsSnapshot.self,
      from: Data(json.utf8)
    )
    #expect(decoded.timestamp == snapshot.timestamp)
    #expect(decoded.lastOutcome == snapshot.lastOutcome)
    #expect(decoded.lastDiagnostics == snapshot.lastDiagnostics)
    #expect(decoded.counters == snapshot.counters)
    #expect(decoded.latency == snapshot.latency)
    #expect(decoded.recentEvents.map(\.kind) == snapshot.recentEvents.map(\.kind))
    #expect(decoded.recentEvents.map(\.generation) == snapshot.recentEvents.map(\.generation))

    let inactive = LXAssembly.RerankDiagnosticsSnapshot.inactive(
      isEnabled: false,
      isPrepared: false,
      candidateLimit: 8
    )
    #expect(inactive.lastOutcome == nil)
    #expect(inactive.recentEvents.isEmpty)
  }

  // MARK: Private

  private struct WaitTimeoutError: Error {}

  private func waitUntil(
    timeout: TimeInterval = 30,
    _ condition: () -> Bool
  ) async throws {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition(), Date() < deadline {
      try await Task.sleep(nanoseconds: 5_000_000)
    }
    if !condition() {
      throw WaitTimeoutError()
    }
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
