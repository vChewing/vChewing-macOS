// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation

// MARK: - 針對不同的狀態，規定不同的構造器

extension IMEStateProtocol {
  /// 內部專用初期化函式，僅用於生成「有輸入內容」的狀態。
  /// - Parameters:
  ///   - displayTextSegments: 用以顯示的文本的字詞字串陣列，其中包含正在輸入的讀音或字根。
  ///   - cursor: 要顯示的游標（UTF8）。
  fileprivate init(displayTextSegments: [String], cursor: Int) {
    self.init(.init(), type: .ofEmpty)
    // 注意資料的設定順序，一定得先設定 displayTextSegments。
    data.displayTextSegments = displayTextSegments
    data.cursor = cursor
    data.marker = cursor
  }
}

// Factory methods on concrete IMEState to shadow Shared baseline
// and provide the shared logic (hardenVerticalPunctuationsIfNeeded,
// ChineseConverter.ensureCurrencyNumerals).
extension IMEState {
  public static func ofDeactivated() -> IMEState { .init(type: .ofDeactivated) }

  /// 生成「空」狀態。
  /// - Parameter isProvisional: 該狀態是否為**暫定**者（見 `IMEStateData.isProvisional`）。
  public static func ofEmpty(isProvisional: Bool = false) -> IMEState {
    var result = IMEState(type: .ofEmpty)
    result.data.isProvisional = isProvisional
    return result
  }

  /// 生成「作廢」狀態。
  /// - Parameter isProvisional: 該狀態是否為**暫定**者（見 `IMEStateData.isProvisional`）。
  public static func ofAbortion(isProvisional: Bool = false) -> IMEState {
    var result = IMEState(type: .ofAbortion)
    result.data.isProvisional = isProvisional
    return result
  }

  /// 用以手動遞交指定內容的狀態。
  /// - Remark: 直接切換至該狀態的話，會丟失上一個狀態的內容。
  /// 如不想丟失的話，請先切換至 `.ofEmpty()` 再切換至 `.ofCommitting()`。
  /// - Parameter textToCommit: 要遞交的文本。
  /// - Returns: 要切換到的狀態。
  public static func ofCommitting(textToCommit: String) -> IMEState {
    var result = IMEState(type: .ofCommitting)
    result.textToCommit = textToCommit
    ChineseConverter.ensureCurrencyNumerals(target: &result.data.textToCommit)
    return result
  }

  public static func ofAssociates(candidates: [CandidateInState]) -> IMEState {
    var result = IMEState(type: .ofAssociates)
    result.candidates = candidates
    result.data.candidatePanelRole = .ofAssociates
    return result
  }

  public static func ofInputting(
    displayTextSegments: [String],
    cursor: Int,
    highlightAt highlightAtSegment: Int? = nil
  )
    -> IMEState {
    var newDisplayTextSegments = displayTextSegments
    IMEStateParsed.hardenVerticalPunctuationsIfNeeded(&newDisplayTextSegments)
    var result = IMEState(displayTextSegments: newDisplayTextSegments, cursor: cursor)
    result.type = .ofInputting
    if let readingAtSegment = highlightAtSegment {
      result.data.highlightAtSegment = readingAtSegment
    }
    return result
  }

  public static func ofMarking(
    displayTextSegments: [String],
    markedReadings: [String],
    cursor: Int,
    marker: Int,
    rawDisplayTextSegments: [String]? = nil
  )
    -> IMEState {
    var newDisplayTextSegments = displayTextSegments
    IMEStateParsed.hardenVerticalPunctuationsIfNeeded(&newDisplayTextSegments)
    var result = IMEState(displayTextSegments: newDisplayTextSegments, cursor: cursor)
    result.type = .ofMarking
    result.data.marker = marker
    result.data.markedReadings = markedReadings
    result.data.rawDisplayTextSegments = rawDisplayTextSegments
    // tooltip 由 switchState() 的 .ofMarking 分支產生（確保 IMEStateParsed 可見）。
    return result
  }

  public static func ofCandidates(
    candidates: [CandidateInState],
    displayTextSegments: [String],
    cursor: Int
  )
    -> IMEState {
    var newDisplayTextSegments = displayTextSegments
    IMEStateParsed.hardenVerticalPunctuationsIfNeeded(&newDisplayTextSegments)
    var result = IMEState(displayTextSegments: newDisplayTextSegments, cursor: cursor)
    result.type = .ofCandidates
    result.data.candidates = candidates
    result.data.candidatePanelRole = .ofCandidates
    return result
  }

  public static func ofSymbolTable(node: CandidateNode) -> IMEState {
    .init(IMEStateData(), type: .ofSymbolTable, node: node)
  }
}
