// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

extension Homa {
  /// 組句邊界。只描述切點，不改動 `assemble()` 的整句 DP。
  ///
  /// 切點以索引鍵位置表示，恆含 `0`、`keyCount` 與 `cursor`；其餘由 explicit
  /// override 與字面符號節點的起訖位置補上。
  @frozen
  public struct SegmentBoundary: Codable, Hashable, Sendable {
    // MARK: Lifecycle

    public init(keyCount: Int, cursor: Int, boundaries: [Int]) {
      let clampedCount = max(0, keyCount)
      let clampedCursor = max(0, min(cursor, clampedCount))
      var marks = Set(boundaries.filter { $0 >= 0 && $0 <= clampedCount })
      marks.insert(0)
      marks.insert(clampedCount)
      marks.insert(clampedCursor)
      self.keyCount = clampedCount
      self.cursor = clampedCursor
      self.boundaries = marks.sorted()
    }

    // MARK: Public

    public let keyCount: Int
    public let cursor: Int
    /// 已排序、去重、含端點的切點。
    public let boundaries: [Int]

    /// 以切點切出的半開區間；空字串時為空陣列。
    public var ranges: [Range<Int>] {
      zip(boundaries, boundaries.dropFirst()).map { $0 ..< $1 }
    }

    /// 從組字器組態推導邊界：游標、explicit override、字面符號。
    ///
    /// 只讀 `config`，不寫回、不呼叫 `assemble()`；n-gram 與非 explicit 節點不參與。
    public static func resolve(config: Homa.Config) -> Self {
      var marks = Set<Int>()
      for (start, segment) in config.segments.enumerated() {
        for (length, node) in segment {
          let isExplicit = node.isExplicitlyOverridden
          let isLiteral = node.grams.contains { $0.keyArray.first?.first == "_" }
          guard isExplicit || isLiteral else { continue }
          marks.insert(start)
          marks.insert(start + length)
        }
      }
      return .init(keyCount: config.keys.count, cursor: config.cursor, boundaries: marks.sorted())
    }
  }
}
