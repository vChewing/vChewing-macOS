// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation

extension LXAssembly {
  /// 通用斷路器門檻；與個別模型無關，由風險預算統一決定。
  public struct RerankCircuitBreakerPolicy: Equatable, Sendable {
    // MARK: Lifecycle

    nonisolated public init(
      windowSize: Int = 20,
      minimumSamples: Int = 8,
      maxOverrideRate: Double = 0.75,
      maxTimeoutRate: Double = 0.25
    ) {
      self.windowSize = max(1, windowSize)
      self.minimumSamples = max(1, minimumSamples)
      self.maxOverrideRate = maxOverrideRate
      self.maxTimeoutRate = maxTimeoutRate
    }

    // MARK: Public

    nonisolated public static let `default` = Self()

    nonisolated public let windowSize: Int
    nonisolated public let minimumSamples: Int
    nonisolated public let maxOverrideRate: Double
    nonisolated public let maxTimeoutRate: Double
  }

  /// 斷路器跳脫原因。
  public enum RerankCircuitBreakerTripReason: Equatable, Sendable, Codable {
    case overrideRate(observed: Double, threshold: Double)
    case timeoutRate(observed: Double, threshold: Double)
  }

  /// 斷路器狀態；`open` 期間本會話不再排程或套用 DOTF。
  public enum RerankCircuitBreakerState: Equatable, Sendable, Codable {
    case closed
    case open(RerankCircuitBreakerTripReason)
  }

  /// 本會話的通用 DOTF 斷路器：以滑動視窗統計異常改選率與逾時率。
  ///
  /// 只在「本會話」停用，不影響其他輸入工作階段；`reset()` 可重新開啟。
  public struct RerankCircuitBreaker: Equatable, Sendable {
    // MARK: Lifecycle

    nonisolated public init(policy: RerankCircuitBreakerPolicy = .default) {
      self.policy = policy
    }

    // MARK: Public

    nonisolated public let policy: RerankCircuitBreakerPolicy
    public private(set) var state: RerankCircuitBreakerState = .closed

    nonisolated public var isOpen: Bool {
      if case .open = state { return true }
      return false
    }

    nonisolated public var sampleCount: Int { samples.count }

    nonisolated public var overrideRate: Double? {
      guard !samples.isEmpty else { return nil }
      let count = samples.filter(\.overrode).count
      return Double(count) / Double(samples.count)
    }

    nonisolated public var timeoutRate: Double? {
      guard !samples.isEmpty else { return nil }
      let count = samples.filter(\.timedOut).count
      return Double(count) / Double(samples.count)
    }

    /// 記錄一次模型相關結果；已跳脫者維持原狀，回傳最新狀態。
    @discardableResult
    nonisolated public mutating func record(
      outcome: RerankOutcome,
      overrode: Bool? = nil
    )
      -> RerankCircuitBreakerState {
      guard !isOpen else { return state }
      let sample: Sample
      switch outcome {
      case let .applied(selected), let .diagnosed(selected):
        sample = Sample(overrode: overrode ?? (selected != 0), timedOut: false)
      case .failed(.timeout):
        sample = Sample(overrode: false, timedOut: true)
      case .disabled, .failed, .noEligibleCandidates, .skippedByTau:
        return state
      }
      samples.append(sample)
      if samples.count > policy.windowSize {
        samples.removeFirst(samples.count - policy.windowSize)
      }
      evaluate()
      return state
    }

    /// 記錄一次 commit barrier 逾時；視為一次逾時樣本。
    @discardableResult
    nonisolated public mutating func recordTimeout() -> RerankCircuitBreakerState {
      guard !isOpen else { return state }
      samples.append(Sample(overrode: false, timedOut: true))
      if samples.count > policy.windowSize {
        samples.removeFirst(samples.count - policy.windowSize)
      }
      evaluate()
      return state
    }

    nonisolated public mutating func reset() {
      samples.removeAll(keepingCapacity: true)
      state = .closed
    }

    // MARK: Private

    private struct Sample: Equatable, Sendable {
      let overrode: Bool
      let timedOut: Bool
    }

    private var samples = [Sample]()

    nonisolated private mutating func evaluate() {
      guard samples.count >= policy.minimumSamples else { return }
      if let rate = overrideRate, rate > policy.maxOverrideRate {
        state = .open(.overrideRate(observed: rate, threshold: policy.maxOverrideRate))
        return
      }
      if let rate = timeoutRate, rate > policy.maxTimeoutRate {
        state = .open(.timeoutRate(observed: rate, threshold: policy.maxTimeoutRate))
      }
    }
  }
}
