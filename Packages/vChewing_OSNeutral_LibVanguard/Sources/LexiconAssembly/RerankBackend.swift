// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import Homa

extension LXAssembly {
  /// 宿主端融合策略：weight 以宿主 log10 分數為單位乘上模型分數；margin 為覆蓋統計首選
  /// 所需之嚴格增益；tau 為統計首選分差達標時略過模型呼叫之門檻（`0` 表示不啟用）。
  public struct RerankPolicy: Equatable, Sendable {
    // MARK: Lifecycle

    nonisolated public init(
      weight: Double,
      margin: Double,
      tau: Double,
      scoreBase: String = "log10",
      minCandidates: Int = 2,
      modelMargin: Double = 0,
      minModelSpread: Double = 0
    ) {
      self.weight = weight
      self.margin = margin
      self.tau = tau
      self.scoreBase = scoreBase
      self.minCandidates = minCandidates
      self.modelMargin = modelMargin
      self.minModelSpread = minModelSpread
    }

    // MARK: Public

    nonisolated public let weight: Double
    nonisolated public let margin: Double
    nonisolated public let tau: Double
    nonisolated public let scoreBase: String
    /// 呼叫模型所需的最少候選數（預設 2）。
    nonisolated public let minCandidates: Int
    /// 模型首選相對統計首選所需之最小模型分差（`0` 表示只需嚴格大於）。
    nonisolated public let modelMargin: Double
    /// 模型分數分布最小跨度；過度平坦（含全零）視為無效模型訊號。
    nonisolated public let minModelSpread: Double

    nonisolated public var lnBase: Double? {
      Self.lnBase(for: scoreBase)
    }

    /// 套用在原始模型分數上的換算後權重：先換成宿主 log10 尺度（`× lnBase / ln10`），
    /// 再乘上 manifest 宣告之 `weight`。
    nonisolated public var effectiveWeight: Double? {
      guard let lnBase else { return nil }
      return weight * (lnBase / log(10.0))
    }

    /// 策略本身的尺度與符號是否合法（防止自訂 backend 傳入 NaN／負權重）。
    nonisolated public var isValid: Bool {
      guard weight.isFinite, weight > 0,
            margin.isFinite, margin >= 0,
            tau.isFinite, tau >= 0,
            minCandidates >= 1,
            modelMargin.isFinite, modelMargin >= 0,
            minModelSpread.isFinite, minModelSpread >= 0,
            let effectiveWeight, effectiveWeight.isFinite, effectiveWeight > 0
      else { return false }
      return true
    }

    nonisolated public static func lnBase(for scoreBase: String) -> Double? {
      switch scoreBase.lowercased() {
      case "log10": log(10.0)
      case "e", "ln": 1.0
      case "log2": log(2.0)
      default: nil
      }
    }

    /// 依使用者選擇之建議有效度百分比（10…100）縮放模型分數權重。
    ///
    /// 100% 原樣回傳；調降只縮放 `weight`，`margin`、`tau` 與 manifest 原值不動，
    /// 因此模型需要更大的優勢才能推翻統計首選，但候選間的模型相對排序仍依同一套融合規則。
    nonisolated public func applyingEffectivenessRate(_ percent: Int) -> Self {
      let clamped = min(max(percent, 10), 100)
      guard clamped < 100 else { return self }
      let rate = Double(clamped) / 100.0
      return Self(
        weight: weight * rate,
        margin: margin,
        tau: tau,
        scoreBase: scoreBase,
        minCandidates: minCandidates,
        modelMargin: modelMargin,
        minModelSpread: minModelSpread
      )
    }

    /// 是否因統計首選分差已達 `tau` 而略過模型呼叫。
    nonisolated public func shouldSkipByTau(hostScores: [Double]) -> Bool {
      guard tau.isFinite, tau > 0, hostScores.count >= 2 else { return false }
      guard hostScores[0].isFinite, hostScores[1].isFinite else { return false }
      return hostScores[0] - hostScores[1] >= tau
    }

    /// 模型分數是否過度平坦（含全零）而不足以作為改選訊號。
    nonisolated public func isModelScoreDistributionDegenerate(_ scores: [Double]) -> Bool {
      guard !scores.isEmpty, scores.allSatisfy(\.isFinite) else { return false }
      guard let minimum = scores.min(), let maximum = scores.max() else { return false }
      let spread = maximum - minimum
      guard spread > 1e-12 else { return true }
      if minModelSpread > 0, spread < minModelSpread { return true }
      return false
    }

    /// 融合後選定候選索引；資料不合法、尺度不支援、分布退化或融合結果非有限時回 `nil`。
    nonisolated public func selectedIndex(
      hostScores: [Double],
      modelScores: [Double]
    )
      -> Int? {
      guard isValid,
            hostScores.count == modelScores.count,
            !hostScores.isEmpty,
            hostScores.allSatisfy(\.isFinite),
            modelScores.allSatisfy(\.isFinite),
            let fused = fusedScores(hostScores: hostScores, modelScores: modelScores),
            fused.allSatisfy(\.isFinite)
      else { return nil }
      if isModelScoreDistributionDegenerate(modelScores) { return 0 }
      var best = 0
      for index in 1 ..< fused.count where fused[index] > fused[best] {
        best = index
      }
      guard best != 0 else { return 0 }
      guard fused[best] - fused[0] > margin else { return 0 }
      return modelScores[best] - modelScores[0] > modelMargin ? best : 0
    }
  }

  /// 一次 rerank 的唯讀快照；`run` 不得改動 `request` 或任何組字器狀態。
  public struct RerankJob: Sendable {
    // MARK: Lifecycle

    nonisolated public init(request: Homa.RerankRequest, generation: Int) {
      self.request = request
      self.generation = generation
    }

    // MARK: Public

    nonisolated public let request: Homa.RerankRequest
    nonisolated public let generation: Int
  }

  /// 模型回傳的候選分數陣列（與 candidates 原序對位）；`apply` 才負責驗證與採納。
  public struct RerankResult: Sendable {
    // MARK: Lifecycle

    nonisolated public init(generation: Int, scores: [Double]) {
      self.generation = generation
      self.scores = scores
    }

    // MARK: Public

    nonisolated public let generation: Int
    /// 與候選原序一一對位的模型分數；宿主據 manifest 換算、融合後自行決定首選。
    nonisolated public let scores: [Double]
  }

  /// `prepare → take → run → apply → free`。
  ///
  /// `run` 只讀 job、只回 result；`apply` 自行驗 generation 與分數，失敗即整次丟棄。
  public protocol RerankBackend: AnyObject, Sendable {
    /// 融合與跳過策略；必須在 `prepare` 前即可讀取。
    nonisolated var policy: RerankPolicy { get }
    nonisolated func prepare() throws
    nonisolated func take(_ request: Homa.RerankRequest, generation: Int) throws -> RerankJob
    nonisolated func run(_ job: RerankJob) throws -> RerankResult
    nonisolated func apply(_ result: RerankResult, to job: RerankJob) throws -> [Double]
    nonisolated func cancel()
    nonisolated func free()
    /// 解除連續失敗造成的暫時停用，讓下一個合格的 rerank 再嘗試建立 backend。
    nonisolated func resetFailureState()
  }

  public enum RerankBackendError: Error, Equatable, Sendable {
    case notPrepared
    case disabled
    case tooManyCandidates(max: Int, actual: Int)
    case syllableCountOutOfRange(min: Int, max: Int, actual: Int)
    case processFailedToStart
    case processExited
    case timeout
    case invalidOutput
    case generationMismatch(expected: Int, actual: Int)
    case signatureInvalid
  }

  /// 無模型轉接殼：只證明「接了 rerank 但沒有模型」時，順序與先前完全相同。
  ///
  /// 回傳與候選等長的等值分數，最終選擇仍由宿主融合決定（維持統計首選）。
  public final class NullRerankBackend: Homa.Reranker, RerankBackend, @unchecked Sendable {
    // MARK: Lifecycle

    nonisolated public init() {}

    // MARK: Public

    nonisolated public let policy = RerankPolicy(
      weight: 1,
      margin: 0,
      tau: 0,
      scoreBase: "log10"
    )

    /// 回傳與候選等長的零分數；不代表任何偏好。
    nonisolated public func score(_ request: Homa.RerankRequest) throws -> [Double] {
      Array(repeating: 0, count: request.candidates.count)
    }

    nonisolated public func prepare() throws {}

    nonisolated public func take(
      _ request: Homa.RerankRequest,
      generation: Int
    ) throws
      -> RerankJob {
      RerankJob(request: request, generation: generation)
    }

    nonisolated public func run(_ job: RerankJob) throws -> RerankResult {
      RerankResult(
        generation: job.generation,
        scores: Array(repeating: 0, count: job.request.candidates.count)
      )
    }

    nonisolated public func apply(_ result: RerankResult, to job: RerankJob) throws -> [Double] {
      guard result.generation == job.generation else {
        throw RerankBackendError.generationMismatch(
          expected: job.generation,
          actual: result.generation
        )
      }
      return try job.request.validatedScores(result.scores)
    }

    nonisolated public func cancel() {}

    nonisolated public func free() {}
  }
}

extension LXAssembly.RerankBackend {
  /// 沒有失敗鎖定狀態的 backend 不需處理。
  nonisolated public func resetFailureState() {}
}

extension LXAssembly.RerankManifest {
  /// 宿主實際套用的評分融合策略。
  nonisolated public var policy: LXAssembly.RerankPolicy {
    LXAssembly.RerankPolicy(
      weight: weight,
      margin: margin,
      tau: tau,
      scoreBase: scoreBase,
      minCandidates: minCandidates,
      modelMargin: modelMargin,
      minModelSpread: minModelSpread
    )
  }
}
