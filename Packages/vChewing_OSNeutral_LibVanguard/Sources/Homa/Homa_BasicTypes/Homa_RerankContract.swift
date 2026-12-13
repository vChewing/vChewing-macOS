// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

extension Homa {
  /// 一次擇優請求。只含宿主已備妥的資料，不含任何可寫回組字器的欄位。
  @frozen
  public struct RerankRequest: Codable, Hashable, Sendable {
    // MARK: Lifecycle

    public init(context: String, readingChain: [String], candidates: [CandidatePath]) {
      self.context = context
      self.readingChain = readingChain
      self.candidates = candidates
    }

    // MARK: Public

    /// 已確認之前文＋本段之前各段選定之字。宿主只作上限檢查，不預先截斷。
    public let context: String
    /// 本段之讀音鏈（逐音節，含聲調）。
    public let readingChain: [String]
    /// 本段候選；`candidates[0]` 恆為統計引擎之首選。宿主須先以
    /// `Assembler.eligibleRerankCandidates` 篩過，不得混入 n-gram 路徑。
    public let candidates: [CandidatePath]
  }

  /// 擇優器。只能回索引，不得回文字；拋出即等同「無結果」。
  public protocol Reranker: AnyObject {
    func rank(_ request: RerankRequest) throws -> [Int]
  }

  /// 宿主對 `[Int]` 回傳值之四道驗證。
  public enum RerankValidationError: Error, Equatable, Sendable {
    /// 長度與候選數不符。
    case countMismatch(expected: Int, actual: Int)
    /// 索引越界。
    case indexOutOfRange(Int)
    /// 索引重複。
    case duplicateIndex(Int)
    /// 雖透過前三驗，仍不是完整排列。
    case notAPermutation
  }
}

extension Homa.RerankRequest {
  /// 驗證模型回傳之索引是否為 `candidates` 的完整排列；通過則原樣回傳。
  ///
  /// 四驗缺一不可：長度、值域、互異、排列。任一不過即整次丟棄，宿主保留統計首選。
  public func validatedOrder(_ order: [Int]) throws -> [Int] {
    guard order.count == candidates.count else {
      throw Homa.RerankValidationError.countMismatch(
        expected: candidates.count,
        actual: order.count
      )
    }
    var seen = Set<Int>()
    for index in order {
      guard candidates.indices.contains(index) else {
        throw Homa.RerankValidationError.indexOutOfRange(index)
      }
      guard seen.insert(index).inserted else {
        throw Homa.RerankValidationError.duplicateIndex(index)
      }
    }
    guard seen.count == candidates.count else {
      throw Homa.RerankValidationError.notAPermutation
    }
    return order
  }
}

// MARK: - Homa.RerankApplyError

extension Homa {
  /// P404：apply 交易失敗的原因。任何一項失敗都不得留下半套組字。
  public enum RerankApplyError: Error, Equatable, Sendable {
    /// 傳入的 generation 已過期（使用者已編輯、換游標或清空）。
    case staleGeneration(expected: Int, actual: Int)
    /// 路徑不是 eligible 的窗內 unigram 路徑。
    case ineligiblePath
    /// 某一步的候選不在該節點的候選窗內。
    case candidateNotInWindow(position: Int)
  }
}
