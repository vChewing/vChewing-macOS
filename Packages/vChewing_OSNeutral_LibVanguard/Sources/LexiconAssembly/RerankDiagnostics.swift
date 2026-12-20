// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import Homa

extension LXAssembly {
  /// 單一語言段未送交模型或模型不可用的原因。
  public enum RerankSkipReason: Equatable, Sendable, Codable {
    /// 沒有跳過。
    case none
    /// 統計首選分差達 `tau`，未呼叫模型。
    case tau(gap: Double, threshold: Double)
    /// 該段讀音數超出 manifest 允許範圍。
    case syllableCountOutOfRange
    /// 該段候選數超出 manifest 允許上限。
    case tooManyCandidates
    /// 該段只有統計首選一條候選，無需呼叫模型。
    case insufficientCandidates(count: Int)
    /// 模型分數分布過平（含全零），不作為改選訊號。
    case degenerateModelScores(spread: Double)
    /// 模型首選相對統計首選的模型分差不足 `modelMargin`。
    case modelMarginNotMet(gap: Double, threshold: Double)
  }

  /// 單一語言段的完整診斷快照：統計（DP）分數、模型分數、融合差距與跳過原因。
  public struct RerankSegmentDiagnostics: Equatable, Sendable, Codable {
    // MARK: Lifecycle

    nonisolated public init(
      keyRange: Range<Int>,
      candidateCount: Int,
      baselineText: String,
      dpScores: [Double],
      modelScores: [Double]?,
      fusedScores: [Double]?,
      fusedGap: Double?,
      selectedIndex: Int,
      selectedText: String,
      skippedByTau: Bool,
      skipReason: RerankSkipReason,
      failure: RerankFailure? = nil
    ) {
      self.keyRange = keyRange
      self.candidateCount = candidateCount
      self.baselineText = baselineText
      self.dpScores = dpScores
      self.modelScores = modelScores
      self.fusedScores = fusedScores
      self.fusedGap = fusedGap
      self.selectedIndex = selectedIndex
      self.selectedText = selectedText
      self.skippedByTau = skippedByTau
      self.skipReason = skipReason
      self.failure = failure
    }

    // MARK: Public

    nonisolated public let keyRange: Range<Int>
    nonisolated public let candidateCount: Int
    nonisolated public let baselineText: String
    /// 各候選之統計（DP）分數，與候選原序對位。
    nonisolated public let dpScores: [Double]
    /// 模型分數；未呼叫模型、失敗或跳過時為 `nil`。
    nonisolated public let modelScores: [Double]?
    /// 融合後分數；未呼叫模型或失敗時為 `nil`。
    nonisolated public let fusedScores: [Double]?
    /// 選定候選與統計首選之融合分差；未呼叫模型或失敗時為 `nil`。
    nonisolated public let fusedGap: Double?
    nonisolated public let selectedIndex: Int
    nonisolated public let selectedText: String
    nonisolated public let skippedByTau: Bool
    nonisolated public let skipReason: RerankSkipReason
    nonisolated public let failure: RerankFailure?
  }

  /// 一次 rerank 計算的整體診斷快照。
  public struct RerankDiagnostics: Equatable, Sendable, Codable {
    // MARK: Lifecycle

    nonisolated public init(
      generation: Int,
      epoch: Int,
      baselineScore: Double,
      baselineText: String,
      segments: [RerankSegmentDiagnostics]
    ) {
      self.generation = generation
      self.epoch = epoch
      self.baselineScore = baselineScore
      self.baselineText = baselineText
      self.segments = segments
    }

    // MARK: Public

    nonisolated public let generation: Int
    nonisolated public let epoch: Int
    nonisolated public let baselineScore: Double
    nonisolated public let baselineText: String
    nonisolated public let segments: [RerankSegmentDiagnostics]
  }
}

extension LXAssembly.RerankPolicy {
  /// 依同一融合策略計算各候選融合分數；分資料不合法或尺度不支援時回 `nil`。
  nonisolated public func fusedScores(
    hostScores: [Double],
    modelScores: [Double]
  )
    -> [Double]? {
    guard isValid, let effectiveWeight else { return nil }
    guard hostScores.count == modelScores.count, !hostScores.isEmpty else { return nil }
    guard hostScores.allSatisfy(\.isFinite), modelScores.allSatisfy(\.isFinite) else {
      return nil
    }
    return zip(hostScores, modelScores).map { $0 + effectiveWeight * $1 }
  }
}
