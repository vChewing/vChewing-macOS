// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import Homa
import Shared
import SwiftExtension

extension LXAssembly {
  /// commit barrier 的結果；逾時即 fail-open，不阻止 Enter 插入。
  public enum RerankCommitBarrierResult: Equatable, Sendable {
    case idle
    case completed(RerankOutcome)
    case timedOut
  }

  /// 接線骨架：把「按鍵後排程」與「真正 rerank」之間的非同步邊界固定下來。
  ///
  /// 這一層刻意不接生產路徑：沒有 `InputSession`、沒有偏好觀察、沒有 UI。
  /// 它只保證三件事——debounce、generation 守門、fail-open；真正的 backend 仍由
  /// `RerankSession` 注入。若日後接線，commit 端只讀 `assembler.assembledSentence`。
  ///
  /// 改為 single-flight：同一時間只有一個 compute 在途，期間的新排程只留最新一筆；
  /// 在途結果回到主執行緒時再驗 token 與 generation，過期者丟棄而不 apply。
  public final class RerankCoordinator {
    // MARK: Lifecycle

    public init(
      session: RerankSession,
      debounceNanoseconds: UInt64 = 40_000_000,
      clientBundleIdentifier: String? = nil,
      circuitBreakerPolicy: RerankCircuitBreakerPolicy = .default
    ) {
      self.session = session
      self.debounceNanoseconds = debounceNanoseconds
      self.clientBundleIdentifier = clientBundleIdentifier
      self.circuitBreaker = RerankCircuitBreaker(policy: circuitBreakerPolicy)
    }

    // MARK: Public

    /// commit barrier 的硬上限；僅在乾淨 `.ofInputting` 的 Enter 呼叫。
    public static let commitBarrierTimeout: TimeInterval = 0.15

    /// 最近事件清單的最大長度。
    public static let recentEventLimit = 24

    /// 最後一次「排程後仍有效」的結果；被取消或 generation 已過期的不寫入。
    public private(set) var lastOutcome: RerankOutcome?
    /// 最後一次完成的計算之診斷（DP 分數、模型分數、融合差距、是否因 tau 跳過）。
    public private(set) var lastDiagnostics: [LXAssembly.RerankSegmentDiagnostics] = []
    /// 最近一次完成計算的耗時（毫秒）。
    public private(set) var lastLatencyMilliseconds: Double?
    /// 本會話累計的 outcome 計數。
    public private(set) var outcomeCounters = LXAssembly.RerankOutcomeCounters()
    /// 有界的計算延遲分佈。
    public private(set) var latencyDistribution = LXAssembly.RerankLatencyDistribution()
    /// 最近 DOTF 事件摘要（有界，最舊在前）。
    public private(set) var recentEvents = [LXAssembly.RerankEvent]()
    /// 本會話的通用斷路器狀態。
    public private(set) var circuitBreaker: LXAssembly.RerankCircuitBreaker
    /// 最後一次對哪個 generation 完成評估（含跳過）；狂打保留式追加後可據此重排。
    public private(set) var lastEvaluatedGeneration: Int?
    /// 排程次數，含被下一次排程取消者。
    public private(set) var scheduledCount = 0
    /// 真正跑完 session 並寫回 `lastOutcome` 的次數。
    public private(set) var completedCount = 0
    /// 因為 generation 已過期而丟棄的次數（排程前、session 回來後，或 barrier 逾時）。
    public private(set) var staleDropCount = 0

    /// 客體 bundle identifier；`nil` 表示未知用戶端，仍受全域開關限制。
    public var clientBundleIdentifier: String?
    /// 硬閘門：Secure Input、狂打模式、全域關或 per-app 關閉時回 false。
    public var gate: () -> Bool = { true }
    /// 為真時只辨識模型選擇、不寫入組字器；預設套用，診斷模式可由呼叫端顯式開啟。
    public var isDiagnosticMode = false
    /// 可見套用閉包；由 InputSession 做同一回合的 IMEState 重建與候選窗同步。
    /// 未設定時退回 `RerankSession.apply`（只改組字器，不改 IMEState）。
    public var visibleApplyHandler: (
      (
        RerankComputation, Homa.Assembler, Int, String?
      ) -> RerankOutcome
    )?

    /// 斷路器是否已跳脫（跳脫後本會話不再排程或套用）。
    public var isCircuitOpen: Bool { circuitBreaker.isOpen }
    /// 目前是否有唯一一筆 compute 在途；供測試與診斷使用。
    public var hasInFlightJob: Bool { inFlightJob != nil }

    /// 重置本會話斷路器；下一個合格排程會重新嘗試。
    public func resetCircuitBreaker() { circuitBreaker.reset() }

    /// 匯出目前會話的 DOTF 診斷快照；供 Debuggable、設定頁診斷窗與外部工具消費。
    public func diagnosticsSnapshot(
      timestamp: Date = Date()
    )
      -> LXAssembly.RerankDiagnosticsSnapshot {
      LXAssembly.RerankDiagnosticsSnapshot(
        timestamp: timestamp,
        isEnabled: session.isEnabled,
        isPrepared: session.isPrepared,
        candidateLimit: session.candidateLimit,
        clientBundleIdentifier: clientBundleIdentifier,
        lastOutcome: lastOutcome,
        lastEvaluatedGeneration: lastEvaluatedGeneration,
        lastDiagnostics: lastDiagnostics,
        lastLatencyMilliseconds: lastLatencyMilliseconds,
        counters: outcomeCounters,
        latency: latencyDistribution,
        scheduledCount: scheduledCount,
        completedCount: completedCount,
        staleDropCount: staleDropCount,
        circuitBreakerState: circuitBreaker.state,
        circuitBreakerSampleCount: circuitBreaker.sampleCount,
        circuitBreakerTimeoutRate: circuitBreaker.timeoutRate,
        circuitBreakerOverrideRate: circuitBreaker.overrideRate,
        recentEvents: recentEvents,
        isDiagnosticMode: isDiagnosticMode
      )
    }

    /// 排程一次；debounce 到期且 gate 仍開時，才把最新排程交給 session。
    /// `debounceNanoseconds` 非 nil 時覆寫本次排程的等待時間（狂打停手重排用）。
    public func schedule(
      _ assembler: Homa.Assembler,
      context: String,
      debounceNanoseconds: UInt64? = nil,
      inputMode: Shared.InputMode = .imeModeNULL
    ) {
      scheduledCount += 1
      scheduleToken &+= 1
      let token = scheduleToken
      pendingSchedule = nil
      guard !isCircuitOpen, gate() else { return }
      pendingSchedule = PendingSchedule(
        token: token,
        assembler: assembler,
        context: context,
        generation: assembler.rerankGeneration,
        inputMode: inputMode,
        ready: false
      )
      let delay = Double(debounceNanoseconds ?? self.debounceNanoseconds) / 1_000_000_000
      DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
        mainSync {
          self?.timerFired(token: token)
        }
      }
    }

    /// 取消尚未送出的排程；在途 compute 的結果因 token 改變而不會 apply。
    public func cancel() {
      scheduleToken &+= 1
      pendingSchedule = nil
    }

    /// 在 Enter 插入前等待目前唯一的在途 compute，最多 0.15 秒。
    ///
    /// 這個方法必須在主執行緒呼叫。它不會新排程；成功時直接在主執行緒套用結果，
    /// 逾時則使目前排程失效並 fail-open。
    @discardableResult
    public func commitBarrier(
      _ assembler: Homa.Assembler,
      timeout: TimeInterval = RerankCoordinator.commitBarrierTimeout
    )
      -> RerankCommitBarrierResult {
      guard !isCircuitOpen, gate() else { return .idle }
      guard let job = inFlightJob,
            job.token == scheduleToken,
            job.assembler === assembler,
            job.generation == assembler.rerankGeneration
      else {
        return .idle
      }
      let limit = min(max(timeout, 0), Self.commitBarrierTimeout)
      let waited = job.semaphore.wait(timeout: .now() + limit)
      guard case .success = waited else {
        scheduleToken &+= 1
        pendingSchedule = nil
        circuitBreaker.recordTimeout()
        outcomeCounters.recordTimeout()
        appendEvent(generation: job.generation, kind: .commitBarrierTimeout)
        return .timedOut
      }
      guard let outcome = finishJob(token: job.token, allowNext: false) else {
        return .idle
      }
      return .completed(outcome)
    }

    // MARK: Private

    private struct PendingSchedule {
      let token: Int
      let assembler: Homa.Assembler
      let context: String
      let generation: Int
      let inputMode: Shared.InputMode
      var ready: Bool
    }

    private final class InFlightJob: @unchecked Sendable {
      // MARK: Lifecycle

      nonisolated init(
        token: Int,
        assembler: Homa.Assembler,
        generation: Int,
        clientBundleIdentifier: String?,
        startedAtUptimeNanoseconds: UInt64
      ) {
        self.token = token
        self.assembler = assembler
        self.generation = generation
        self.clientBundleIdentifier = clientBundleIdentifier
        self.startedAtUptimeNanoseconds = startedAtUptimeNanoseconds
      }

      // MARK: Internal

      nonisolated(unsafe) let assembler: Homa.Assembler
      let token: Int
      let generation: Int
      let clientBundleIdentifier: String?
      let startedAtUptimeNanoseconds: UInt64
      let semaphore = DispatchSemaphore(value: 0)

      nonisolated func store(_ computation: RerankComputation) {
        lock.lock()
        computationStorage = computation
        lock.unlock()
      }

      nonisolated func computation() -> RerankComputation? {
        lock.lock()
        defer { lock.unlock() }
        return computationStorage
      }

      // MARK: Private

      nonisolated(unsafe) private var computationStorage: RerankComputation?
      private let lock = NSLock()
    }

    private final class CoordinatorBox: @unchecked Sendable {
      // MARK: Lifecycle

      nonisolated init(_ value: RerankCoordinator) {
        self.value = value
      }

      // MARK: Internal

      nonisolated let value: RerankCoordinator
    }

    private let session: RerankSession
    private let debounceNanoseconds: UInt64
    private var scheduleToken = 0
    private var eventSequence = 0
    private var pendingSchedule: PendingSchedule?
    private var inFlightJob: InFlightJob?

    private func timerFired(token: Int) {
      guard scheduleToken == token,
            var pending = pendingSchedule,
            pending.token == token
      else { return }
      guard !isCircuitOpen, gate() else {
        scheduleToken &+= 1
        pendingSchedule = nil
        return
      }
      pending.ready = true
      pendingSchedule = pending
      startNextIfIdle()
    }

    private func startNextIfIdle() {
      guard inFlightJob == nil,
            let pending = pendingSchedule,
            pending.ready
      else { return }
      guard pending.token == scheduleToken else {
        pendingSchedule = nil
        return
      }
      guard !isCircuitOpen, gate() else {
        scheduleToken &+= 1
        pendingSchedule = nil
        return
      }
      guard pending.assembler.rerankGeneration == pending.generation else {
        pendingSchedule = nil
        staleDropCount += 1
        outcomeCounters.recordStaleDrop()
        appendEvent(generation: pending.generation, kind: .staleDropped)
        return
      }
      pendingSchedule = nil
      switch session.prepare(
        pending.assembler,
        context: pending.context,
        clientBundleIdentifier: clientBundleIdentifier,
        inputMode: pending.inputMode
      ) {
      case let .skip(outcome):
        lastOutcome = outcome
        lastEvaluatedGeneration = pending.generation
        completedCount += 1
        outcomeCounters.record(outcome: outcome)
        appendEvent(
          generation: pending.generation,
          kind: .completed(outcome),
          segmentCount: 0
        )
        startNextIfIdle()
      case let .ready(snapshot):
        let job = InFlightJob(
          token: pending.token,
          assembler: pending.assembler,
          generation: pending.generation,
          clientBundleIdentifier: clientBundleIdentifier,
          startedAtUptimeNanoseconds: DispatchTime.now().uptimeNanoseconds
        )
        inFlightJob = job
        let box = CoordinatorBox(self)
        session.compute(snapshot) { computation in
          job.store(computation)
          job.semaphore.signal()
          DispatchQueue.main.async {
            mainSync {
              _ = box.value.finishJob(token: job.token, allowNext: true)
            }
          }
        }
      }
    }

    /// 主執行緒定案點；回傳 nil 代表這個 token 已經不在途（重複呼叫或已被 barrier 處理）。
    @discardableResult
    private func finishJob(token: Int, allowNext: Bool) -> RerankOutcome? {
      guard let job = inFlightJob, job.token == token else { return nil }
      inFlightJob = nil
      var outcome: RerankOutcome?
      if scheduleToken == job.token,
         gate(),
         job.assembler.rerankGeneration == job.generation,
         let computation = job.computation() {
        lastDiagnostics = computation.diagnostics
        if isDiagnosticMode {
          outcome = session.diagnose(
            computation,
            to: job.assembler,
            expectedGeneration: job.generation,
            clientBundleIdentifier: job.clientBundleIdentifier
          )
        } else if let visibleApplyHandler {
          outcome = visibleApplyHandler(
            computation,
            job.assembler,
            job.generation,
            job.clientBundleIdentifier
          )
        } else {
          outcome = session.apply(
            computation,
            to: job.assembler,
            expectedGeneration: job.generation,
            clientBundleIdentifier: job.clientBundleIdentifier
          )
        }
        lastOutcome = outcome
        lastEvaluatedGeneration = job.generation
        completedCount += 1
        let latencyMilliseconds = Double(
          DispatchTime.now().uptimeNanoseconds &- job.startedAtUptimeNanoseconds
        ) / 1_000_000
        if let outcome {
          lastLatencyMilliseconds = latencyMilliseconds
          latencyDistribution.record(milliseconds: latencyMilliseconds)
          outcomeCounters.record(outcome: outcome)
          appendEvent(
            generation: job.generation,
            kind: .completed(outcome),
            latencyMilliseconds: latencyMilliseconds,
            segmentCount: computation.diagnostics.count
          )
          let overrode = computation.diagnostics.isEmpty
            ? nil
            : computation.diagnostics.contains { $0.selectedIndex != 0 }
          circuitBreaker.record(outcome: outcome, overrode: overrode)
        }
        if isCircuitOpen {
          scheduleToken &+= 1
          pendingSchedule = nil
        }
      } else {
        staleDropCount += 1
        outcomeCounters.recordStaleDrop()
        appendEvent(generation: job.generation, kind: .staleDropped)
      }
      if allowNext {
        startNextIfIdle()
      } else {
        scheduleToken &+= 1
        pendingSchedule = nil
      }
      return outcome ?? .failed(.staleGeneration)
    }

    private func appendEvent(
      generation: Int?,
      kind: LXAssembly.RerankEventKind,
      latencyMilliseconds: Double? = nil,
      segmentCount: Int = 0
    ) {
      eventSequence += 1
      recentEvents.append(LXAssembly.RerankEvent(
        sequence: eventSequence,
        timestamp: Date(),
        generation: generation,
        kind: kind,
        latencyMilliseconds: latencyMilliseconds,
        segmentCount: segmentCount
      ))
      if recentEvents.count > Self.recentEventLimit {
        recentEvents.removeFirst(recentEvents.count - Self.recentEventLimit)
      }
    }
  }
}
