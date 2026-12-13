// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Homa

extension LXAssembly {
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

  /// 模型回傳的原始排序；`apply` 才負責驗證與採納。
  public struct RerankResult: Sendable {
    // MARK: Lifecycle

    nonisolated public init(generation: Int, order: [Int]) {
      self.generation = generation
      self.order = order
    }

    // MARK: Public

    nonisolated public let generation: Int
    nonisolated public let order: [Int]
  }

  /// `prepare → take → run → apply → free`。
  ///
  /// `run` 只讀 job、只回 result；`apply` 自行驗 generation 與排列，失敗即整次丟棄。
  public protocol RerankBackend: AnyObject, Sendable {
    nonisolated func prepare() throws
    nonisolated func take(_ request: Homa.RerankRequest, generation: Int) throws -> RerankJob
    nonisolated func run(_ job: RerankJob) throws -> RerankResult
    nonisolated func apply(_ result: RerankResult, to job: RerankJob) throws -> [Int]
    nonisolated func cancel()
    nonisolated func free()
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

  /// P402 的無模型轉接殼：只證明「接了 rerank 但沒有模型」時，順序與 P401 完全相同。
  ///
  /// P405 起同時滿足完整生命週期；真正的評分仍留給 Process／InProcess backend。
  public final class NullRerankBackend: Homa.Reranker, RerankBackend, @unchecked Sendable {
    // MARK: Lifecycle

    nonisolated public init() {}

    // MARK: Public

    /// 回 identity permutation；不做任何評分。
    nonisolated public func rank(_ request: Homa.RerankRequest) throws -> [Int] {
      Array(request.candidates.indices)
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
      RerankResult(generation: job.generation, order: Array(job.request.candidates.indices))
    }

    nonisolated public func apply(_ result: RerankResult, to job: RerankJob) throws -> [Int] {
      guard result.generation == job.generation else {
        throw RerankBackendError.generationMismatch(
          expected: job.generation,
          actual: result.generation
        )
      }
      return try job.request.validatedOrder(result.order)
    }

    nonisolated public func cancel() {}

    nonisolated public func free() {}
  }
}
