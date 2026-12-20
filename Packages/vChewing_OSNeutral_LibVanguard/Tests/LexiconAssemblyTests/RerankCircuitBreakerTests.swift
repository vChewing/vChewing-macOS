// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import Homa
import HomaSharedTestComponents
import Shared
import Testing

@testable import LexiconAssembly

// MARK: - RerankCircuitBreakerTests

struct RerankCircuitBreakerTests {
  // MARK: Internal

  @Test("Abnormal override rate opens the breaker and reset closes it")
  func overrideRateTrips() {
    var breaker = LXAssembly.RerankCircuitBreaker(
      policy: .init(windowSize: 6, minimumSamples: 4, maxOverrideRate: 0.75, maxTimeoutRate: 1.0)
    )
    for _ in 0 ..< 3 {
      breaker.record(outcome: .applied(selected: 1))
    }
    #expect(breaker.state == .closed)
    breaker.record(outcome: .applied(selected: 1))
    #expect(breaker.state == .open(.overrideRate(observed: 1.0, threshold: 0.75)))
    #expect(breaker.overrideRate == 1.0)
    #expect(breaker.isOpen)

    // Open breaker ignores further samples.
    breaker.record(outcome: .applied(selected: 0))
    #expect(breaker.sampleCount == 4)

    breaker.reset()
    #expect(breaker.state == .closed)
    #expect(breaker.sampleCount == 0)
  }

  @Test("Abnormal timeout rate opens the breaker")
  func timeoutRateTrips() {
    var breaker = LXAssembly.RerankCircuitBreaker(
      policy: .init(windowSize: 10, minimumSamples: 3, maxOverrideRate: 1.0, maxTimeoutRate: 0.25)
    )
    breaker.record(outcome: .failed(.timeout))
    breaker.record(outcome: .applied(selected: 0))
    #expect(breaker.state == .closed)
    breaker.record(outcome: .failed(.timeout))
    #expect(breaker.state == .open(.timeoutRate(observed: 2.0 / 3.0, threshold: 0.25)))
    #expect(breaker.timeoutRate == 2.0 / 3.0)
  }

  @Test("Non-model outcomes do not count toward breaker samples")
  func nonModelOutcomesIgnored() {
    var breaker = LXAssembly.RerankCircuitBreaker(
      policy: .init(windowSize: 4, minimumSamples: 1, maxOverrideRate: 0.0, maxTimeoutRate: 0.0)
    )
    for outcome in [
      LXAssembly.RerankOutcome.disabled,
      .noEligibleCandidates,
      .skippedByTau,
      .failed(.invalidOutput),
    ] {
      breaker.record(outcome: outcome)
    }
    #expect(breaker.state == .closed)
    #expect(breaker.sampleCount == 0)
  }

  @Test("Coordinator stops scheduling for this session once breaker opens")
  func coordinatorTripsAndStops() async throws {
    let backend = FakeRerankBackend(mode: .failure(.timeout))
    let session = LXAssembly.RerankSession(backend: backend, prefs: makeEnabledPrefs())
    let coordinator = LXAssembly.RerankCoordinator(
      session: session,
      debounceNanoseconds: 5_000_000,
      circuitBreakerPolicy: .init(
        windowSize: 10,
        minimumSamples: 2,
        maxOverrideRate: 1.0,
        maxTimeoutRate: 0.25
      )
    )

    coordinator.schedule(try makeAssembler(), context: "")
    try await waitUntil { coordinator.completedCount >= 1 }
    #expect(!coordinator.isCircuitOpen)
    coordinator.schedule(try makeAssembler(), context: "")
    try await waitUntil { coordinator.completedCount >= 2 }
    #expect(coordinator.isCircuitOpen)
    #expect(coordinator.circuitBreaker.state == .open(.timeoutRate(observed: 1.0, threshold: 0.25)))

    let runsBefore = backend.runCount
    coordinator.schedule(try makeAssembler(), context: "")
    try await Task.sleep(nanoseconds: 40_000_000)
    #expect(backend.runCount == runsBefore)
    #expect(!coordinator.hasInFlightJob)

    coordinator.resetCircuitBreaker()
    #expect(!coordinator.isCircuitOpen)
    coordinator.schedule(try makeAssembler(), context: "")
    try await waitUntil { backend.runCount == runsBefore + 1 }
  }

  @Test("Coordinator counts diagnostics overrides across segments")
  func coordinatorCountsOverrideRate() async throws {
    let assembler = try makeAssembler()
    let candidates = try #require(assembler.eligibleRerankCandidates(limit: 8))
    try #require(candidates.count >= 2)
    var scores = Array(repeating: 0.0, count: candidates.count)
    scores[1] = 10
    let backend = FakeRerankBackend(mode: .scores(scores))
    let session = LXAssembly.RerankSession(backend: backend, prefs: makeEnabledPrefs())
    let coordinator = LXAssembly.RerankCoordinator(
      session: session,
      debounceNanoseconds: 5_000_000,
      circuitBreakerPolicy: .init(
        windowSize: 10,
        minimumSamples: 2,
        maxOverrideRate: 0.5,
        maxTimeoutRate: 1.0
      )
    )

    coordinator.schedule(try makeAssembler(), context: "")
    try await waitUntil { coordinator.completedCount >= 1 }
    #expect(!coordinator.isCircuitOpen)
    coordinator.schedule(try makeAssembler(), context: "")
    try await waitUntil { coordinator.completedCount >= 2 }
    #expect(coordinator.isCircuitOpen)
  }

  @Test("Commit barrier timeout counts as a breaker timeout sample")
  func commitBarrierTimeoutCounts() async throws {
    let assembler = try makeAssembler()
    let candidates = try #require(assembler.eligibleRerankCandidates(limit: 8))
    let gate = DispatchSemaphore(value: 0)
    defer { gate.signal() }
    let backend = GatedRerankBackend(
      scores: Array(repeating: 0.0, count: candidates.count),
      gate: gate
    )
    let session = LXAssembly.RerankSession(backend: backend, prefs: makeEnabledPrefs())
    let coordinator = LXAssembly.RerankCoordinator(
      session: session,
      debounceNanoseconds: 5_000_000,
      circuitBreakerPolicy: .init(
        windowSize: 4,
        minimumSamples: 1,
        maxOverrideRate: 1.0,
        maxTimeoutRate: 0.25
      )
    )

    coordinator.schedule(assembler, context: "")
    try await waitUntil { backend.started }
    let result = coordinator.commitBarrier(assembler, timeout: 0.01)
    #expect(result == .timedOut)
    #expect(coordinator.isCircuitOpen)
  }

  // MARK: Private

  private func waitUntil(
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

// MARK: - GatedRerankBackend

private final class GatedRerankBackend: LXAssembly.RerankBackend, @unchecked Sendable {
  // MARK: Lifecycle

  nonisolated init(scores: [Double], gate: DispatchSemaphore) {
    self.scores = scores
    self.gate = gate
  }

  // MARK: Internal

  nonisolated let policy = LXAssembly.RerankPolicy(
    weight: 1.8,
    margin: 0,
    tau: 0,
    scoreBase: "log10"
  )

  nonisolated var started: Bool {
    lock.lock()
    defer { lock.unlock() }
    return startedStorage
  }

  nonisolated func prepare() throws {}

  nonisolated func take(
    _ request: Homa.RerankRequest,
    generation: Int
  ) throws
    -> LXAssembly.RerankJob {
    LXAssembly.RerankJob(request: request, generation: generation)
  }

  nonisolated func run(_ job: LXAssembly.RerankJob) throws -> LXAssembly.RerankResult {
    lock.lock()
    startedStorage = true
    lock.unlock()
    gate.wait()
    return LXAssembly.RerankResult(generation: job.generation, scores: scores)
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

  private let scores: [Double]
  private let gate: DispatchSemaphore
  private let lock = NSLock()
  nonisolated(unsafe) private var startedStorage = false
}
