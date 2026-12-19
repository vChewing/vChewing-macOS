// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

extension Homa {
  /// P435：DOTF 的重排單位——一段連續的語言鍵。
  /// 由 baseline 路徑的 literal／explicit／protected span 切出；段與段之間互不重疊。
  @frozen
  public struct RerankSegment: Equatable, Hashable, Sendable {
    // MARK: Lifecycle

    public init(keyRange: Range<Int>) {
      self.keyRange = keyRange
    }

    // MARK: Public

    /// 在完整 assembly 索引鍵上的半開範圍。
    public let keyRange: Range<Int>

    /// 段內語言鍵數（段內不含 literal）。
    public var languageKeyCount: Int { keyRange.count }
  }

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
    /// `Assembler.eligibleRerankCandidates` 篩過；可含多字詞、替代切段與 n-gram 路徑。
    public let candidates: [CandidatePath]
  }

  /// 評分器。只能回與 `candidates` 原序對位、等長的模型分數陣列；不得回文字或索引，
  /// 也不得替換候選路徑。拋出即等同「無結果」。最終選字由宿主融合後決定。
  public protocol Reranker: AnyObject {
    func score(_ request: RerankRequest) throws -> [Double]
  }

  /// 宿主對模型分數之驗證。
  public enum RerankValidationError: Error, Equatable, Sendable {
    /// 分數數量與候選數不同。
    case scoreCountMismatch(expected: Int, actual: Int)
    /// 第 `index` 個分數不是有限值。
    case nonFiniteScore(Int)
  }
}

extension Homa.RerankRequest {
  /// 驗證模型回傳之分數是否與 `candidates` 原序等長、且全部有限；通過則原樣回傳。
  ///
  /// 任一不過即整次丟棄，宿主保留統計首選。
  public func validatedScores(_ scores: [Double]) throws -> [Double] {
    guard scores.count == candidates.count else {
      throw Homa.RerankValidationError.scoreCountMismatch(
        expected: candidates.count,
        actual: scores.count
      )
    }
    for (index, score) in scores.enumerated() where !score.isFinite {
      throw Homa.RerankValidationError.nonFiniteScore(index)
    }
    return scores
  }
}

// MARK: - Homa.RerankApplyError

extension Homa {
  /// P404：apply 交易失敗的原因。任何一項失敗都不得留下半套組字。
  public enum RerankApplyError: Error, Equatable, Sendable {
    /// 傳入的 generation 已過期（使用者已編輯、換游標或清空）。
    case staleGeneration(expected: Int, actual: Int)
    /// 路徑不是 eligible 的完整候選路徑（座標、來源、explicit 或分數不符）。
    case ineligiblePath
    /// 保留相容性：舊版窗口過濾的錯誤種類；目前 eligible 檢查一律回 `ineligiblePath`。
    case candidateNotInWindow(position: Int)
  }
}
