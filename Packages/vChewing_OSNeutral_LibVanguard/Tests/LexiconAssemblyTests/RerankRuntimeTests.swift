// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import Homa
import HomaSharedTestComponents
import Shared
import Testing

@testable import LexiconAssembly

// MARK: - RerankRuntimeTests

struct RerankRuntimeTests {
  private struct WaitTimeoutError: Error, CustomStringConvertible {
    let description: String
  }

  private func waitUntil(
    timeout: TimeInterval = 30,
    _ description: @autoclosure () -> String = "condition",
    _ condition: () -> Bool
  ) async throws {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition(), Date() < deadline {
      try await Task.sleep(nanoseconds: 5_000_000)
    }
    if !condition() {
      throw WaitTimeoutError(
        description: "Timed out after \(timeout)s waiting for \(description())"
      )
    }
  }

  private func waitForActiveRunToFinish(_ backend: ControlledRerankBackend) {
    let deadline = Date().addingTimeInterval(1)
    let poll = DispatchSemaphore(value: 0)
    while backend.activeRunCount > 0, Date() < deadline {
      _ = poll.wait(timeout: .now() + 0.0001)
    }
  }

  private func makeEnabledPrefs() -> PrefMgr {
    let prefs = PrefMgr(store: InMemoryDefaultsStore())
    prefs.useExternalReranker = true
    return prefs
  }

  private func scoring(
    candidates: [Homa.CandidatePath],
    topIndex: Int
  )
    -> [Double] {
    var scores = Array(repeating: 0.0, count: candidates.count)
    if scores.indices.contains(topIndex) { scores[topIndex] = 10 }
    return scores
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

extension RerankRuntimeTests {
  // MARK: Internal

  @Test("Session separates prepare, compute, and apply")
  func sessionSplit() throws {
    let assembler = try makeAssembler()
    let candidates = try #require(assembler.eligibleRerankCandidates(limit: 8))
    let scores = scoring(candidates: candidates, topIndex: 1)
    let backend = ControlledRerankBackend(scoreBatches: [scores])
    let session = LXAssembly.RerankSession(backend: backend, prefs: makeEnabledPrefs())
    let before = assembler.assembledSentence

    guard case let .ready(snapshot) = session.prepare(assembler, context: "") else {
      Issue.record("expected a ready snapshot")
      return
    }
    #expect(assembler.assembledSentence == before)
    let computation = session.compute(snapshot)
    #expect(backend.runCount == 1)
    #expect(assembler.assembledSentence == before)
    #expect(computation.result == .selected(1))

    let outcome = session.apply(
      computation,
      to: assembler,
      expectedGeneration: snapshot.generation
    )
    #expect(outcome == .applied(selected: 1))
    #expect(assembler.assembledSentence.values.joined() == "丁甲乙丁")
    #expect(assembler.displayedPathScore == candidates[1].score)
  }

  @Test("Prewarm skips the lazy backend factory while disabled")
  func prewarmDisabledIsLazy() throws {
    let counter = Counter()
    let prefs = PrefMgr(store: InMemoryDefaultsStore())
    let session = LXAssembly.RerankSession(
      backendFactory: {
        counter.increment()
        return ControlledRerankBackend(scoreBatches: [])
      },
      prefs: prefs
    )

    session.prewarm()

    #expect(counter.value == 0)
    #expect(session.backend == nil)
    #expect(!session.isPrepared)
  }

  @Test("Free cancels a queued prewarm")
  func prewarmAfterFreeStaysUnprepared() async throws {
    let backend = ControlledRerankBackend(scoreBatches: [])
    let session = LXAssembly.RerankSession(backend: backend, prefs: makeEnabledPrefs())

    session.prewarm()
    session.free()
    try await Task.sleep(nanoseconds: 50_000_000)

    #expect(!session.isPrepared)
    #expect(session.backend == nil)
  }

  @Test("Prewarm prepares the backend before the first rerank")
  func prewarmPreparesBeforeFirstRerank() async throws {
    let assembler = try makeAssembler()
    let candidates = try #require(assembler.eligibleRerankCandidates(limit: 8))
    let backend = ControlledRerankBackend(
      scoreBatches: [scoring(candidates: candidates, topIndex: 1)]
    )
    let session = LXAssembly.RerankSession(backend: backend, prefs: makeEnabledPrefs())
    let before = assembler.assembledSentence

    session.prewarm()
    try await waitUntil { backend.prepareCount == 1 }
    #expect(session.isPrepared)
    #expect(assembler.assembledSentence == before)
    #expect(backend.runCount == 0)

    let outcome = session.rerank(assembler, context: "")
    #expect(outcome == .applied(selected: 1))
    #expect(backend.prepareCount == 1)
    #expect(backend.runCount == 1)
  }

  @Test("Runtime prewarm respects disabled preference and empty manifest path")
  func runtimePrewarmRequiresEnabledManifestPath() async throws {
    let disabledPrefs = PrefMgr(store: InMemoryDefaultsStore())
    disabledPrefs.externalRerankerManifestPath = "/tmp/vchewing-manifest-\(UUID().uuidString).json"
    let disabledCounter = Counter()
    let disabledRuntime = LXAssembly.RerankRuntime(
      backendFactory: {
        disabledCounter.increment()
        return ControlledRerankBackend(scoreBatches: [])
      },
      prefs: disabledPrefs
    )
    disabledRuntime.prewarmIfNeeded()
    try await Task.sleep(nanoseconds: 20_000_000)
    #expect(disabledCounter.value == 0)
    #expect(!disabledRuntime.isPrepared)

    let prefs = makeEnabledPrefs()
    let factoryCount = Counter()
    let backend = ControlledRerankBackend(scoreBatches: [])
    let runtime = LXAssembly.RerankRuntime(
      backendFactory: {
        factoryCount.increment()
        return backend
      },
      prefs: prefs
    )
    runtime.prewarmIfNeeded()
    try await Task.sleep(nanoseconds: 20_000_000)
    #expect(factoryCount.value == 0)
    #expect(!runtime.isPrepared)

    runtime.updateManifestPath("/tmp/vchewing-manifest-\(UUID().uuidString).json")
    runtime.prewarmIfNeeded()
    try await waitUntil { runtime.isPrepared }
    #expect(factoryCount.value == 1)
    #expect(backend.prepareCount == 1)

    runtime.free()
    #expect(!runtime.isPrepared)
    runtime.prewarmIfNeeded()
    try await waitUntil { runtime.isPrepared }
    #expect(factoryCount.value == 2)
    #expect(backend.prepareCount == 2)
  }

  @Test("Prewarm failure leaves the first rerank able to retry")
  func prewarmFailureDoesNotBlockFirstRerank() async throws {
    let assembler = try makeAssembler()
    let candidates = try #require(assembler.eligibleRerankCandidates(limit: 8))
    let backend = ControlledRerankBackend(
      scoreBatches: [scoring(candidates: candidates, topIndex: 1)]
    )
    let factoryCount = Counter()
    let prefs = makeEnabledPrefs()
    prefs.externalRerankerManifestPath = "/tmp/vchewing-manifest-\(UUID().uuidString).json"
    let runtime = LXAssembly.RerankRuntime(
      backendFactory: {
        factoryCount.increment()
        if factoryCount.value == 1 { throw LXAssembly.RerankBackendError.processFailedToStart }
        return backend
      },
      prefs: prefs
    )

    runtime.prewarmIfNeeded()
    try await waitUntil { factoryCount.value == 1 }
    try await Task.sleep(nanoseconds: 20_000_000)
    #expect(!runtime.isPrepared)
    #expect(backend.prepareCount == 0)

    let coordinator = runtime.makeCoordinator(debounceNanoseconds: 5_000_000)
    coordinator.schedule(assembler, context: "")
    try await waitUntil { coordinator.completedCount >= 1 }
    #expect(coordinator.lastOutcome == .applied(selected: 1))
    #expect(factoryCount.value == 2)
    #expect(backend.prepareCount == 1)
  }

  @Test("Runtime adopts a manually deployed manifest when no path is set")
  func runtimeImportedManifestFallback() throws {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("vchewing-rerank-import-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let manifestURL = try #require(
      LXAssembly.RerankRuntime.importedRerankerManifestURL(baseURL: root)
    )
    try FileManager.default.createDirectory(
      at: manifestURL.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    try Data("{}".utf8).write(to: manifestURL)

    #expect(
      LXAssembly.RerankRuntime.resolvedManifestPath("", baseURL: root) == manifestURL.path
    )
    #expect(
      LXAssembly.RerankRuntime.resolvedManifestPath("/explicit/manifest.json", baseURL: root)
        == "/explicit/manifest.json"
    )
    try FileManager.default.removeItem(at: manifestURL)
    #expect(LXAssembly.RerankRuntime.resolvedManifestPath("", baseURL: root).isEmpty)
  }

  @Test("Runtime reads candidate limit from manifest")
  func runtimeCandidateLimit() throws {
    let prefs = makeEnabledPrefs()
    let manifestURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("vchewing-rerank-manifest-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: manifestURL) }
    func write(maxCandidates: Int) throws {
      let object: [String: Any] = [
        "schema": "vchewing-rerank-v1",
        "weight": 1.0,
        "margin": 0.0,
        "tau": 0.0,
        "context_runes": 64,
        "max_candidates": maxCandidates,
        "min_syllables": 1,
        "max_syllables": 64,
        "score_base": "log10",
        "identifier": "org.vchewing.test",
        "model": "model.bin",
        "model_crc32": "00000000",
        "model_version": "1",
      ]
      try JSONSerialization.data(withJSONObject: object).write(to: manifestURL)
    }

    try write(maxCandidates: 16)
    prefs.externalRerankerManifestPath = manifestURL.path
    let runtime = LXAssembly.RerankRuntime(prefs: prefs)
    #expect(runtime.candidateLimit == 16)

    try write(maxCandidates: 12)
    runtime.updateManifestPath(manifestURL.path)
    #expect(runtime.candidateLimit == 12)

    try write(maxCandidates: 8)
    runtime.manifestDidChange()
    #expect(runtime.candidateLimit == 8)

    try Data("not-json".utf8).write(to: manifestURL)
    runtime.manifestDidChange()
    #expect(runtime.candidateLimit == 8)

    runtime.updateManifestPath("")
    #expect(runtime.candidateLimit == 8)
  }

  @Test("Apply rejects a stale generation after prepare")
  func sessionStaleApply() throws {
    let assembler = try makeAssembler()
    let candidates = try #require(assembler.eligibleRerankCandidates(limit: 8))
    let backend = ControlledRerankBackend(
      scoreBatches: [scoring(candidates: candidates, topIndex: 1)]
    )
    let session = LXAssembly.RerankSession(backend: backend, prefs: makeEnabledPrefs())
    guard case let .ready(snapshot) = session.prepare(assembler, context: "") else {
      Issue.record("expected a ready snapshot")
      return
    }
    let computation = session.compute(snapshot)
    assembler.cursor = 1
    let afterEdit = assembler.assembledSentence
    let outcome = session.apply(
      computation,
      to: assembler,
      expectedGeneration: snapshot.generation
    )
    #expect(outcome == .failed(.staleGeneration))
    #expect(assembler.assembledSentence == afterEdit)
  }

  @Test("Free invalidates a prepared computation")
  func sessionFreeInvalidates() throws {
    let assembler = try makeAssembler()
    let candidates = try #require(assembler.eligibleRerankCandidates(limit: 8))
    let backend = ControlledRerankBackend(
      scoreBatches: [scoring(candidates: candidates, topIndex: 1)]
    )
    let session = LXAssembly.RerankSession(backend: backend, prefs: makeEnabledPrefs())
    guard case let .ready(snapshot) = session.prepare(assembler, context: "") else {
      Issue.record("expected a ready snapshot")
      return
    }
    let computation = session.compute(snapshot)
    let before = assembler.assembledSentence
    session.free()
    #expect(backend.freeCount == 1)
    let outcome = session.apply(
      computation,
      to: assembler,
      expectedGeneration: snapshot.generation
    )
    #expect(outcome == .failed(.staleGeneration))
    #expect(assembler.assembledSentence == before)
  }

  @Test("Coordinator keeps one compute in flight and applies only the latest")
  func singleFlightLatestWins() async throws {
    let assembler = try makeAssembler()
    let candidates = try #require(assembler.eligibleRerankCandidates(limit: 8))
    let firstScores = scoring(candidates: candidates, topIndex: 1)
    let secondScores = Array(repeating: 0.0, count: candidates.count)
    let firstGate = DispatchSemaphore(value: 0)
    defer { firstGate.signal() }
    let backend = ControlledRerankBackend(
      scoreBatches: [firstScores, secondScores],
      gates: [firstGate]
    )
    let session = LXAssembly.RerankSession(backend: backend, prefs: makeEnabledPrefs())
    let coordinator = LXAssembly.RerankCoordinator(
      session: session,
      debounceNanoseconds: 5_000_000
    )

    coordinator.schedule(assembler, context: "first")
    try await waitUntil { backend.runCount == 1 }
    coordinator.schedule(assembler, context: "second")
    try await Task.sleep(nanoseconds: 40_000_000)
    #expect(backend.runCount == 1)
    #expect(backend.maxConcurrentRun == 1)

    firstGate.signal()
    try await waitUntil { coordinator.completedCount >= 1 }
    #expect(coordinator.completedCount == 1)
    #expect(coordinator.staleDropCount == 1)
    #expect(backend.runCount == 2)
    #expect(backend.maxConcurrentRun == 1)
    #expect(coordinator.lastOutcome == .applied(selected: 0))
    #expect(assembler.assembledSentence.values.joined() == "丁甲乙丙")
  }

  @Test("Commit barrier waits for the in-flight compute and applies it once")
  @MainActor
  func commitBarrierApplies() async throws {
    let assembler = try makeAssembler()
    let candidates = try #require(assembler.eligibleRerankCandidates(limit: 8))
    let gate = DispatchSemaphore(value: 0)
    defer { gate.signal() }
    let backend = ControlledRerankBackend(
      scoreBatches: [scoring(candidates: candidates, topIndex: 1)],
      gates: [gate]
    )
    let session = LXAssembly.RerankSession(backend: backend, prefs: makeEnabledPrefs())
    let coordinator = LXAssembly.RerankCoordinator(
      session: session,
      debounceNanoseconds: 5_000_000
    )

    coordinator.schedule(assembler, context: "")
    try await waitUntil { backend.runCount == 1 }
    gate.signal()
    // Keep the main thread busy until the worker leaves the backend gate, so the
    // queued main-queue finishJob cannot clear the in-flight job before commitBarrier.
    waitForActiveRunToFinish(backend)
    #expect(backend.activeRunCount == 0)
    let result = coordinator.commitBarrier(assembler, timeout: 1.0)
    #expect(result == .completed(.applied(selected: 1)))
    #expect(assembler.assembledSentence.values.joined() == "丁甲乙丁")
    #expect(!coordinator.hasInFlightJob)
  }

  @Test("Commit barrier times out fail-open and never applies the late result")
  func commitBarrierTimesOut() async throws {
    let assembler = try makeAssembler()
    let candidates = try #require(assembler.eligibleRerankCandidates(limit: 8))
    let gate = DispatchSemaphore(value: 0)
    defer { gate.signal() }
    let backend = ControlledRerankBackend(
      scoreBatches: [scoring(candidates: candidates, topIndex: 1)],
      gates: [gate]
    )
    let session = LXAssembly.RerankSession(backend: backend, prefs: makeEnabledPrefs())
    let coordinator = LXAssembly.RerankCoordinator(
      session: session,
      debounceNanoseconds: 5_000_000
    )
    let before = assembler.assembledSentence

    coordinator.schedule(assembler, context: "")
    try await waitUntil { backend.runCount == 1 }
    let result = coordinator.commitBarrier(assembler, timeout: 0.01)
    #expect(result == .timedOut)
    #expect(assembler.assembledSentence == before)
    #expect(coordinator.outcomeCounters.timeout == 1)
    #expect(coordinator.recentEvents.last?.kind == .commitBarrierTimeout)

    gate.signal()
    try await waitUntil { !coordinator.hasInFlightJob }
    #expect(assembler.assembledSentence == before)
    #expect(coordinator.lastOutcome == nil)
  }

  @Test("Gate blocks both scheduling and applying")
  func gateBlocksEverything() async throws {
    let assembler = try makeAssembler()
    let candidates = try #require(assembler.eligibleRerankCandidates(limit: 8))
    let gate = DispatchSemaphore(value: 0)
    defer { gate.signal() }
    let backend = ControlledRerankBackend(
      scoreBatches: [scoring(candidates: candidates, topIndex: 1)],
      gates: [gate]
    )
    let session = LXAssembly.RerankSession(backend: backend, prefs: makeEnabledPrefs())
    let coordinator = LXAssembly.RerankCoordinator(
      session: session,
      debounceNanoseconds: 5_000_000
    )
    coordinator.gate = { false }
    coordinator.schedule(assembler, context: "")
    try await Task.sleep(nanoseconds: 40_000_000)
    #expect(backend.prepareCount == 0)
    #expect(backend.runCount == 0)
    #expect(coordinator.completedCount == 0)

    coordinator.gate = { true }
    coordinator.schedule(assembler, context: "")
    try await waitUntil { backend.runCount == 1 }
    coordinator.gate = { false }
    let before = assembler.assembledSentence
    gate.signal()
    try await waitUntil { !coordinator.hasInFlightJob }
    #expect(backend.runCount == 1)
    #expect(assembler.assembledSentence == before)
    #expect(coordinator.lastOutcome == nil)
  }

  @Test("Per-client disabled list skips before preparing")
  func perClientDisabledSkips() async throws {
    let assembler = try makeAssembler()
    let candidates = try #require(assembler.eligibleRerankCandidates(limit: 8))
    let backend = ControlledRerankBackend(
      scoreBatches: [scoring(candidates: candidates, topIndex: 0)]
    )
    let prefs = makeEnabledPrefs()
    prefs.externalRerankerDisabledClients = ["com.example.disabled"]
    let session = LXAssembly.RerankSession(backend: backend, prefs: prefs)
    let coordinator = LXAssembly.RerankCoordinator(
      session: session,
      debounceNanoseconds: 5_000_000,
      clientBundleIdentifier: "com.example.disabled"
    )

    coordinator.schedule(assembler, context: "")
    try await waitUntil { coordinator.completedCount >= 1 }
    #expect(coordinator.lastOutcome == .disabled)
    #expect(backend.prepareCount == 0)
    #expect(backend.runCount == 0)
  }

  @Test("Runtime shares one backend and frees it on demand")
  func runtimeSharesBackend() async throws {
    let assembler = try makeAssembler()
    let candidates = try #require(assembler.eligibleRerankCandidates(limit: 8))
    let backend = ControlledRerankBackend(
      scoreBatches: [
        scoring(candidates: candidates, topIndex: 1),
        Array(repeating: 0.0, count: candidates.count),
        scoring(candidates: candidates, topIndex: 1),
      ]
    )
    let factoryCount = Counter()
    let runtime = LXAssembly.RerankRuntime(
      backendFactory: {
        factoryCount.increment()
        return backend
      },
      prefs: makeEnabledPrefs()
    )
    let first = runtime.makeCoordinator(debounceNanoseconds: 5_000_000)
    let second = runtime.makeCoordinator(debounceNanoseconds: 5_000_000)

    first.schedule(assembler, context: "")
    try await waitUntil { first.completedCount >= 1 }
    second.schedule(assembler, context: "")
    try await waitUntil { second.completedCount >= 1 }
    #expect(factoryCount.value == 1)
    #expect(backend.prepareCount == 1)
    #expect(backend.runCount == 2)

    runtime.free()
    #expect(backend.freeCount == 1)
    let third = runtime.makeCoordinator(debounceNanoseconds: 5_000_000)
    third.schedule(assembler, context: "")
    try await waitUntil { third.completedCount >= 1 }
    #expect(factoryCount.value == 2)
    #expect(backend.runCount == 3)
  }

  @Test("Runtime manifest change frees the shared backend")
  func runtimeManifestChangeFrees() async throws {
    let assembler = try makeAssembler()
    let candidates = try #require(assembler.eligibleRerankCandidates(limit: 8))
    let backend = ControlledRerankBackend(
      scoreBatches: [
        scoring(candidates: candidates, topIndex: 1),
        Array(repeating: 0.0, count: candidates.count),
      ]
    )
    let factoryCount = Counter()
    let runtime = LXAssembly.RerankRuntime(
      backendFactory: {
        factoryCount.increment()
        return backend
      },
      prefs: makeEnabledPrefs()
    )
    let first = runtime.makeCoordinator(debounceNanoseconds: 5_000_000)
    first.schedule(assembler, context: "")
    try await waitUntil(
      "first rerank completion (completed=\(first.completedCount), factory=\(factoryCount.value), outcome=\(String(describing: first.lastOutcome)))"
    ) {
      first.completedCount >= 1 && factoryCount.value == 1
    }
    #expect(factoryCount.value == 1)
    #expect(backend.freeCount == 0)

    runtime.manifestDidChange()
    #expect(backend.freeCount == 1)
    let second = runtime.makeCoordinator(debounceNanoseconds: 5_000_000)
    second.schedule(assembler, context: "")
    try await waitUntil(
      "second rerank completion (completed=\(second.completedCount), factory=\(factoryCount.value), outcome=\(String(describing: second.lastOutcome)))"
    ) {
      second.completedCount >= 1 && factoryCount.value == 2
    }
    #expect(factoryCount.value == 2)
    #expect(backend.runCount == 2)
  }
}

// MARK: - ControlledRerankBackend

private final class ControlledRerankBackend: LXAssembly.RerankBackend, @unchecked Sendable {
  // MARK: Lifecycle

  nonisolated init(
    scoreBatches: [[Double]],
    gates: [DispatchSemaphore?] = []
  ) {
    self.scoreBatches = scoreBatches
    self.gates = gates
  }

  // MARK: Internal

  nonisolated let policy = LXAssembly.RerankPolicy(
    weight: 1.8,
    margin: 0,
    tau: 0,
    scoreBase: "log10"
  )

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

  nonisolated var freeCount: Int {
    lock.lock()
    defer { lock.unlock() }
    return freeCountStorage
  }

  nonisolated var maxConcurrentRun: Int {
    lock.lock()
    defer { lock.unlock() }
    return maxConcurrentRunStorage
  }

  nonisolated var activeRunCount: Int {
    lock.lock()
    defer { lock.unlock() }
    return currentRunCount
  }

  nonisolated func prepare() throws {
    lock.lock()
    prepareCountStorage += 1
    lock.unlock()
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
    let index = runCountStorage
    runCountStorage += 1
    currentRunCount += 1
    maxConcurrentRunStorage = max(maxConcurrentRunStorage, currentRunCount)
    let gate = index < gates.count ? gates[index] : nil
    let scores = index < scoreBatches.count
      ? scoreBatches[index]
      : Array(repeating: 0.0, count: job.request.candidates.count)
    lock.unlock()
    gate?.wait()
    lock.lock()
    currentRunCount -= 1
    lock.unlock()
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

  nonisolated func free() {
    lock.lock()
    freeCountStorage += 1
    lock.unlock()
  }

  // MARK: Private

  nonisolated private let scoreBatches: [[Double]]
  nonisolated private let gates: [DispatchSemaphore?]
  private let lock = NSLock()
  nonisolated(unsafe) private var prepareCountStorage = 0
  nonisolated(unsafe) private var runCountStorage = 0
  nonisolated(unsafe) private var freeCountStorage = 0
  nonisolated(unsafe) private var currentRunCount = 0
  nonisolated(unsafe) private var maxConcurrentRunStorage = 0
}

// MARK: - Counter

private final class Counter: @unchecked Sendable {
  // MARK: Internal

  nonisolated var value: Int {
    lock.lock()
    defer { lock.unlock() }
    return storage
  }

  nonisolated func increment() {
    lock.lock()
    storage += 1
    lock.unlock()
  }

  // MARK: Private

  private let lock = NSLock()
  nonisolated(unsafe) private var storage = 0
}
