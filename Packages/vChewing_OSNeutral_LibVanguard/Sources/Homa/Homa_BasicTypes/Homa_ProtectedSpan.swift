// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

// MARK: - Homa.ProtectedSpan

extension Homa {
  /// 使用者在選字窗手動選定的字詞保護範圍。
  ///
  /// 位置以索引鍵座標計；`grams` 保存選定當下的組句片段，供重排候選驗證
  /// 是否完整保留該片段（字值與讀音皆須一致）。
  @frozen
  public struct ProtectedSpan: Codable, Hashable, Sendable {
    // MARK: Lifecycle

    public init(position: Int, grams: [GramInPath]) {
      self.position = max(0, position)
      self.grams = grams
    }

    // MARK: Public

    /// 該保護範圍的起始索引鍵位置。
    public var position: Int
    /// 選定當下的組句片段。
    public let grams: [GramInPath]

    /// 保護範圍的索引鍵長度。
    public var length: Int { grams.reduce(0) { $0 + $1.keyArray.count } }

    /// 保護範圍的結束位置（不含）。
    public var endPosition: Int { position + length }

    /// 保護範圍的顯示文字。
    public var text: String { grams.map(\.value).joined() }

    /// 保護範圍的讀音分行。
    public var readingKeys: [[String]] { grams.map(\.keyArray) }
  }
}
