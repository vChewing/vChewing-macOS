// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

// MARK: - Homa.ProtectedSpan APIs

extension Homa.Assembler {
  /// 目前已保護的手選字詞範圍（依索引鍵位置排序）。
  public var protectedSpans: [Homa.ProtectedSpan] { config.protectedSpans }

  /// 記錄指定索引鍵範圍為手選保護詞；範圍必須與目前 `assembledSentence` 的元圖邊界精準對齊。
  /// - Parameters:
  ///   - position: 起始索引鍵位置。
  ///   - length: 涵蓋的索引鍵長度。
  ///   - value: 若非 nil，要求範圍內組句文字與其完全一致。
  /// - Returns: 是否成功記錄。
  @discardableResult
  public func protectSpan(at position: Int, length: Int, matching value: String? = nil) -> Bool {
    guard let span = makeProtectedSpan(at: position, length: length, matching: value) else {
      return false
    }
    insertProtectedSpan(span)
    return true
  }

  /// 以字詞文字搜尋目前 `assembledSentence` 中最近的一個完整元圖範圍並記錄為保護詞。
  /// - Parameters:
  ///   - value: 使用者選定的字詞文字。
  ///   - location: 參考位置（通常為選字前的游標位置）；含此位置的範圍優先。
  ///   - lengthHint: 若非 nil，要求範圍的索引鍵長度與其一致。
  /// - Returns: 是否成功記錄。
  @discardableResult
  public func protectSpan(
    matching value: String,
    near location: Int? = nil,
    lengthHint: Int? = nil
  )
    -> Bool {
    guard !value.isEmpty else { return false }
    let sentence = assembledSentence
    var starts = [Int]()
    starts.reserveCapacity(sentence.count)
    var runningPosition = 0
    for gram in sentence {
      starts.append(runningPosition)
      runningPosition += gram.keyArray.count
    }
    var candidates: [(span: Homa.ProtectedSpan, distance: Int)] = []
    for startIndex in sentence.indices {
      var joinedValue = ""
      var grams = [Homa.GramInPath]()
      var keyLength = 0
      for endIndex in startIndex ..< sentence.count {
        let gram = sentence[endIndex]
        grams.append(gram)
        joinedValue += gram.value
        keyLength += gram.keyArray.count
        guard joinedValue.count <= value.count else { break }
        guard joinedValue == value else { continue }
        if let lengthHint, keyLength != lengthHint { continue }
        let span = Homa.ProtectedSpan(position: starts[startIndex], grams: grams)
        let distance: Int
        if let location {
          if span.position <= location, location < span.endPosition {
            distance = 0
          } else {
            distance = min(abs(span.position - location), abs(span.endPosition - location))
          }
        } else {
          distance = span.position
        }
        candidates.append((span, distance))
      }
    }
    guard let best = candidates.min(by: {
      if $0.distance != $1.distance { return $0.distance < $1.distance }
      return $0.span.position < $1.span.position
    }) else { return false }
    insertProtectedSpan(best.span)
    return true
  }

  // MARK: Private

  private func insertProtectedSpan(_ span: Homa.ProtectedSpan) {
    config.protectedSpans.removeAll {
      $0.position < span.endPosition && span.position < $0.endPosition
    }
    config.protectedSpans.append(span)
    config.protectedSpans.sort { $0.position < $1.position }
    // 保護範圍會改變可重排語言段與候選資格：任何既有 overlay／在途快照皆屬舊世代。
    invalidateRerankOverlay()
  }

  private func makeProtectedSpan(
    at position: Int,
    length: Int,
    matching value: String?
  )
    -> Homa.ProtectedSpan? {
    guard position >= 0, length > 0 else { return nil }
    let targetEnd = position + length
    var cursor = 0
    var grams = [Homa.GramInPath]()
    for gram in assembledSentence {
      let gramStart = cursor
      let gramEnd = cursor + gram.keyArray.count
      cursor = gramEnd
      if gramEnd <= position { continue }
      guard gramStart >= position else { return nil }
      if grams.isEmpty, gramStart != position { return nil }
      grams.append(gram)
      if gramEnd == targetEnd {
        guard !grams.isEmpty else { return nil }
        if let value, grams.map(\.value).joined() != value { return nil }
        return Homa.ProtectedSpan(position: position, grams: grams)
      }
      if gramEnd > targetEnd { return nil }
    }
    return nil
  }
}
