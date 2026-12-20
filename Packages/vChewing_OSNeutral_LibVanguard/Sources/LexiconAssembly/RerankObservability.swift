// (c) 2026 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation

extension LXAssembly {
  /// 本會話累計的 rerank 結果計數；與只保留滑動視窗樣本的斷路器互補。
  public struct RerankOutcomeCounters: Equatable, Sendable, Codable {
    // MARK: Lifecycle

    public init(
      applied: Int = 0,
      diagnosed: Int = 0,
      disabled: Int = 0,
      noEligibleCandidates: Int = 0,
      skippedByTau: Int = 0,
      failed: Int = 0,
      timeout: Int = 0,
      staleDropped: Int = 0
    ) {
      self.applied = applied
      self.diagnosed = diagnosed
      self.disabled = disabled
      self.noEligibleCandidates = noEligibleCandidates
      self.skippedByTau = skippedByTau
      self.failed = failed
      self.timeout = timeout
      self.staleDropped = staleDropped
    }

    // MARK: Public

    public var applied: Int
    public var diagnosed: Int
    public var disabled: Int
    public var noEligibleCandidates: Int
    public var skippedByTau: Int
    public var failed: Int
    /// 累計逾時次數（含模型逾時與 commit barrier 逾時）；不受斷路器滑動視窗裁切。
    public var timeout: Int
    public var staleDropped: Int

    /// 已定案的 rerank 事件總數（不含逾期丟棄與 barrier 逾時）。
    public var completed: Int {
      applied + diagnosed + disabled + noEligibleCandidates + skippedByTau + failed
    }

    public mutating func record(outcome: RerankOutcome) {
      switch outcome {
      case .applied: applied += 1
      case .diagnosed: diagnosed += 1
      case .disabled: disabled += 1
      case .noEligibleCandidates: noEligibleCandidates += 1
      case .skippedByTau: skippedByTau += 1
      case let .failed(failure):
        failed += 1
        if case .timeout = failure { timeout += 1 }
      }
    }

    public mutating func recordTimeout() {
      timeout += 1
    }

    public mutating func recordStaleDrop() {
      staleDropped += 1
    }
  }

  /// 有界的延遲樣本分佈；以毫秒為單位，樣本超過上限時丟棄最舊者。
  public struct RerankLatencyDistribution: Equatable, Sendable, Codable {
    // MARK: Lifecycle

    public init(
      maxSamples: Int = 512,
      samplesMilliseconds: [Double] = []
    ) {
      self.maxSamples = max(1, maxSamples)
      self.samplesMilliseconds = Array(samplesMilliseconds.suffix(self.maxSamples))
    }

    // MARK: Public

    public let maxSamples: Int
    public private(set) var samplesMilliseconds: [Double]

    public var sampleCount: Int { samplesMilliseconds.count }

    public var minMilliseconds: Double? { samplesMilliseconds.min() }
    public var maxMilliseconds: Double? { samplesMilliseconds.max() }

    public var meanMilliseconds: Double? {
      guard !samplesMilliseconds.isEmpty else { return nil }
      return samplesMilliseconds.reduce(0, +) / Double(samplesMilliseconds.count)
    }

    public var p50Milliseconds: Double? { percentile(0.5) }
    public var p95Milliseconds: Double? { percentile(0.95) }

    /// 最近秩法百分位；`percentile` 會先夾在 0…1。
    public func percentile(_ percentile: Double) -> Double? {
      guard !samplesMilliseconds.isEmpty else { return nil }
      let sorted = samplesMilliseconds.sorted()
      let clamped = min(max(percentile, 0), 1)
      let rank = Int(ceil(clamped * Double(sorted.count))) - 1
      return sorted[min(max(rank, 0), sorted.count - 1)]
    }

    public mutating func record(milliseconds: Double) {
      guard milliseconds.isFinite, milliseconds >= 0 else { return }
      samplesMilliseconds.append(milliseconds)
      if samplesMilliseconds.count > maxSamples {
        samplesMilliseconds.removeFirst(samplesMilliseconds.count - maxSamples)
      }
    }
  }

  /// 最近 DOTF 事件的種類；不包含任何 context 原文。
  public enum RerankEventKind: Equatable, Sendable, Codable {
    case completed(RerankOutcome)
    case staleDropped
    case commitBarrierTimeout
  }

  /// 一筆有界的 DOTF 事件摘要。
  public struct RerankEvent: Equatable, Sendable, Codable {
    // MARK: Lifecycle

    public init(
      sequence: Int,
      timestamp: Date,
      generation: Int? = nil,
      kind: RerankEventKind,
      latencyMilliseconds: Double? = nil,
      segmentCount: Int = 0
    ) {
      self.sequence = sequence
      self.timestamp = timestamp
      self.generation = generation
      self.kind = kind
      self.latencyMilliseconds = latencyMilliseconds
      self.segmentCount = segmentCount
    }

    // MARK: Public

    public let sequence: Int
    public let timestamp: Date
    public let generation: Int?
    public let kind: RerankEventKind
    public let latencyMilliseconds: Double?
    public let segmentCount: Int
  }

  /// 一次 DOTF 診斷快照；可序列化為 JSON，供 Debuggable／設定頁診斷窗／外部工具消費。
  ///
  /// 快照只含 outcome、計數、延遲、候選分數與診斷文字，不含任何輸入前文（context）原文。
  public struct RerankDiagnosticsSnapshot: Equatable, Sendable, Codable {
    // MARK: Lifecycle

    public init(
      timestamp: Date = Date(),
      isEnabled: Bool,
      isPrepared: Bool,
      candidateLimit: Int,
      clientBundleIdentifier: String? = nil,
      lastOutcome: RerankOutcome? = nil,
      lastEvaluatedGeneration: Int? = nil,
      lastDiagnostics: [RerankSegmentDiagnostics] = [],
      lastLatencyMilliseconds: Double? = nil,
      counters: RerankOutcomeCounters = .init(),
      latency: RerankLatencyDistribution = .init(),
      scheduledCount: Int = 0,
      completedCount: Int = 0,
      staleDropCount: Int = 0,
      circuitBreakerState: RerankCircuitBreakerState = .closed,
      circuitBreakerSampleCount: Int = 0,
      circuitBreakerTimeoutRate: Double? = nil,
      circuitBreakerOverrideRate: Double? = nil,
      recentEvents: [RerankEvent] = [],
      isDiagnosticMode: Bool = false
    ) {
      self.timestamp = timestamp
      self.isEnabled = isEnabled
      self.isPrepared = isPrepared
      self.candidateLimit = candidateLimit
      self.clientBundleIdentifier = clientBundleIdentifier
      self.lastOutcome = lastOutcome
      self.lastEvaluatedGeneration = lastEvaluatedGeneration
      self.lastDiagnostics = lastDiagnostics
      self.lastLatencyMilliseconds = lastLatencyMilliseconds
      self.counters = counters
      self.latency = latency
      self.scheduledCount = scheduledCount
      self.completedCount = completedCount
      self.staleDropCount = staleDropCount
      self.circuitBreakerState = circuitBreakerState
      self.circuitBreakerSampleCount = circuitBreakerSampleCount
      self.circuitBreakerTimeoutRate = circuitBreakerTimeoutRate
      self.circuitBreakerOverrideRate = circuitBreakerOverrideRate
      self.recentEvents = recentEvents
      self.isDiagnosticMode = isDiagnosticMode
    }

    // MARK: Public

    public let timestamp: Date
    public let isEnabled: Bool
    public let isPrepared: Bool
    public let candidateLimit: Int
    public let clientBundleIdentifier: String?
    public let lastOutcome: RerankOutcome?
    public let lastEvaluatedGeneration: Int?
    public let lastDiagnostics: [RerankSegmentDiagnostics]
    public let lastLatencyMilliseconds: Double?
    public let counters: RerankOutcomeCounters
    public let latency: RerankLatencyDistribution
    public let scheduledCount: Int
    public let completedCount: Int
    public let staleDropCount: Int
    public let circuitBreakerState: RerankCircuitBreakerState
    public let circuitBreakerSampleCount: Int
    public let circuitBreakerTimeoutRate: Double?
    public let circuitBreakerOverrideRate: Double?
    public let recentEvents: [RerankEvent]
    public let isDiagnosticMode: Bool

    /// 尚未建立 coordinator 時的空快照；仍帶入共享 runtime 的開關與準備狀態。
    public static func inactive(
      isEnabled: Bool,
      isPrepared: Bool,
      candidateLimit: Int
    )
      -> Self {
      Self(
        isEnabled: isEnabled,
        isPrepared: isPrepared,
        candidateLimit: candidateLimit
      )
    }

    public func jsonData(prettyPrinted: Bool = true) throws -> Data {
      let encoder = JSONEncoder()
      if prettyPrinted {
        encoder.outputFormatting = [.prettyPrinted]
      }
      return try encoder.encode(self)
    }

    public func jsonString(prettyPrinted: Bool = true) -> String? {
      guard let data = try? jsonData(prettyPrinted: prettyPrinted) else { return nil }
      return String(data: data, encoding: .utf8)
    }
  }
}
