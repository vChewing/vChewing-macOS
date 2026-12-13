// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

// MARK: - Homa.PathStep

extension Homa {
  /// 候選路徑上的一格。`position`／`segLength`／`gramOrder` 三者合起來才是
  /// 重新尋址該節點的唯一依據；不可用 `gram.segLength` 反推。
  @frozen
  public struct PathStep: Codable, Hashable, Sendable {
    // MARK: Lifecycle

    public init(position: Int, segLength: Int, gramOrder: Int32) {
      self.position = position
      self.segLength = segLength
      self.gramOrder = gramOrder
    }

    // MARK: Public

    /// 該格在索引鍵陣列中的起始位置。
    public let position: Int
    /// 該格覆蓋的索引鍵數量。
    public let segLength: Int
    /// 該格在節點元圖陣列中的位置。
    public let gramOrder: Int32
  }

  /// 一條完整的組句候選。分數是整句的 Homa log10 總分，不是單一格的分數。
  @frozen
  public struct CandidatePath: Codable, Hashable, Sendable {
    // MARK: Lifecycle

    public init(steps: [PathStep], grams: [GramInPath], score: Double) {
      self.steps = steps
      self.grams = grams
      self.score = score
    }

    // MARK: Public

    public let steps: [PathStep]
    public let grams: [GramInPath]
    public let score: Double

    public var text: String { grams.map(\.value).joined() }
    public var readingKeys: [String] { grams.flatMap(\.keyArray) }
  }
}
