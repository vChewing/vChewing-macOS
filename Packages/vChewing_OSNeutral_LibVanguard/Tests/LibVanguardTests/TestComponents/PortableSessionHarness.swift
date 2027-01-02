// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
@testable import LibVanguard
import Shared
import SwiftExtension

// MARK: - MockClientProxy

/// `SessionClientProxy` 的跨平台替身：用來記錄遞交至客體的文字與標記文字。
///
/// 與 `MockSession` 的 `recentCommissions` 不同，本替身模擬的是「客體實際收到的內容」，
/// 因此可用來斷言 Session 層經過 `commit(text:clearDisplayBeforeCommit:)` 之後的結果。
/// 必須繼承 `NSObject`，因為 `SessionProtocol.performServerActivation()` 的快速路徑
/// 會以 `NSObject` 身分比對 client proxy 的記憶體位址。
final class MockClientProxy: NSObject, SessionClientProxy {
  /// 客體側被呼叫過的紀錄（依時序），用於斷言「組字區內容先於座標量測落地」之類的次序。
  enum Call: Equatable {
    case markedTextSetup(String)
    case textInsertion(String, hasMarkedText: Bool)
    case lineHeightQuery(UInt)
  }

  struct MarkedTextSetupRecord: Equatable {
    let text: String
    let selectionRange: NSRange
    let replacementRange: NSRange
  }

  private(set) var committedText: String = ""
  private(set) var markedTexts: [String] = []
  private(set) var markedTextSetups: [MarkedTextSetupRecord] = []
  private(set) var overriddenKeyboardLayouts: [String] = []
  private(set) var calls: [Call] = []
  /// 客體被查詢過的行高量測座標（UTF-16，以內文組字區內容為準），依呼叫次序記錄。
  private(set) var queriedU16CursorPositions: [UInt] = []
  /// 行高量測回呼；未設定時一律回報零矩形（既有行為）。
  /// 供需要依座標辨識錨點的測試提供可辨識之矩形。
  var lineHeightRectProvider: ((_ u16CursorPos: UInt) -> CGRect)?
  /// 客體前文查詢回傳值。
  var clientContextText: String?
  /// 客體 marked range；預設 NSNotFound 代表未知。
  var markedRangeStorage = NSRange(location: NSNotFound, length: 0)
  /// 是否令 `clientMarkedTextSetup` 同步維護 `markedRangeStorage`，模擬正常回報的客體。
  var tracksMarkedRange = false
  /// 是否在 `insertText` 收到文字時清掉 marked range，模擬 Rune 之 `CommitMarked` 行為。
  var discardsMarkedRangeOnTextInsertion = false
  /// 客體 selected range；預設 NSNotFound 代表未知。
  var selectedRangeStorage = NSRange(location: NSNotFound, length: 0)
  /// 被查詢前文的次數，用來確認閘門關閉時不讀客體。
  private(set) var contextQueryCount = 0
  /// 被同步查詢 marked range 的次數，用來確認伺服器回呼內不反問客體。
  private(set) var markedRangeQueryCount = 0

  func toString() -> String { committedText }

  func clear() {
    committedText = ""
    markedTexts.removeAll()
    markedTextSetups.removeAll()
    overriddenKeyboardLayouts.removeAll()
    calls.removeAll()
    queriedU16CursorPositions.removeAll()
    clientContextText = nil
    markedRangeStorage = NSRange(location: NSNotFound, length: 0)
    selectedRangeStorage = NSRange(location: NSNotFound, length: 0)
    contextQueryCount = 0
    markedRangeQueryCount = 0
  }

  func hasClient() -> Bool { true }

  func clientTextInsertion(with text: String, replacementRange _: NSRange) {
    let hasMarkedText =
      markedRangeStorage.location != NSNotFound && markedRangeStorage.length > 0
    committedText += text
    calls.append(.textInsertion(text, hasMarkedText: hasMarkedText))
    if discardsMarkedRangeOnTextInsertion, hasMarkedText {
      markedRangeStorage = NSRange(location: NSNotFound, length: 0)
    }
  }

  func clientMarkedTextSetup(
    with text: NSAttributedString,
    selectionRange: NSRange,
    replacementRange: NSRange
  ) {
    markedTexts.append(text.string)
    markedTextSetups.append(
      .init(text: text.string, selectionRange: selectionRange, replacementRange: replacementRange)
    )
    calls.append(.markedTextSetup(text.string))
    if tracksMarkedRange {
      if text.string.isEmpty {
        markedRangeStorage = NSRange(location: NSNotFound, length: 0)
      } else {
        let location = markedRangeStorage.location == NSNotFound ? 0 : markedRangeStorage.location
        markedRangeStorage = NSRange(location: location, length: text.string.utf16.count)
      }
    }
  }

  func clientBundleIdentifier() -> String? {
    "org.atelierInmu.vChewing.LibVanguard.UnitTests.MockedClient"
  }

  func clientSelectMode(withModeIdentifier _: String) {}

  func clientOverrideKeyboard(withName: String) {
    overriddenKeyboardLayouts.append(withName)
  }

  func clientAttributesForCharacterIndex(
    atU16Pos _: UInt, lineHeightRectangle _: UnsafeMutablePointer<CGRect>
  )
    -> [AnyHashable: Any]? { nil }

  func clientLineHeightRect(forU16CursorPos u16CursorPos: UInt) -> CGRect {
    queriedU16CursorPositions.append(u16CursorPos)
    calls.append(.lineHeightQuery(u16CursorPos))
    return lineHeightRectProvider?(u16CursorPos) ?? .zeroValue
  }

  func clientMarkedRange() -> NSRange {
    markedRangeQueryCount += 1
    return markedRangeStorage
  }

  func clientSelectedRange() -> NSRange {
    selectedRangeStorage
  }

  func clientAttributedSubstring(fromRange range: NSRange) -> NSAttributedString? {
    contextQueryCount += 1
    guard let text = clientContextText,
          range.location != NSNotFound,
          range.location >= 0,
          range.length >= 0,
          range.location + range.length <= text.utf16.count
    else { return nil }
    let ns = text as NSString
    return NSAttributedString(string: ns.substring(with: range))
  }
}

// MARK: - MockSessionUI

/// `SessionUIProtocol` 的跨平台替身：所有面板皆可依測試需要指派。
final class MockSessionUI: SessionUIProtocol {
  var currentSessionID: UUID = .init()
  var shiftKeyUpChecker: (any ShiftKeyUpCheckerProtocol)?
  var capsLockHitChecker: (any HitCheckerProtocol)?
  var capsLockToggler: (any CapsLockTogglerProtocol)?
  var pcb: (any PCBProtocol)?
  var tooltipUI: (any TooltipUIProtocol)?
  var statusUI: (any TooltipUIProtocol)?
  var candidateUI: (any CtlCandidateProtocol)?
}

// MARK: - MockTooltipUI

/// `TooltipUIProtocol` 替身：記錄顯示內容、配色、次數與座標。
final class MockTooltipUI: TooltipUIProtocol {
  var shownTooltip: String?
  var shownDuration: Double?
  var shownPoint: CGPoint?
  var shownColorState: TooltipColorState?
  var showCount = 0
  var hideCount = 0
  var syncCount = 0
  var lastLocale: String?
  var isShown = false

  func sync(accent _: HSBA?, locale: String) {
    syncCount += 1
    lastLocale = locale
  }

  func show(
    tooltip: String,
    at point: CGPoint,
    bottomOutOfScreenAdjustmentHeight _: Double,
    direction _: UILayoutOrientation,
    duration: Double
  ) {
    shownTooltip = tooltip
    shownDuration = duration
    shownPoint = point
    showCount += 1
    isShown = true
  }

  func hide() {
    hideCount += 1
    isShown = false
  }

  func setColor(state: TooltipColorState) { shownColorState = state }
}

// MARK: - MockPCB

/// `PCBProtocol` 替身：可控顯示狀態與視窗 frame。
final class MockPCB: PCBProtocol {
  var isTypingDirectionVertical: Bool = false
  var isRetainedOnCloseRequest: Bool = false
  var isShown = false
  var frame: CGRect?
  var showCount = 0
  var hideCount = 0

  func show(state _: some IMEStateProtocol, at _: CGPoint) {
    showCount += 1
    isShown = true
  }

  func hide() {
    hideCount += 1
    isShown = false
  }

  func sync(accent _: HSBA?, locale _: String) {}
}

// MARK: - MockCapsLockToggler

/// `CapsLockTogglerProtocol` 替身。
final class MockCapsLockToggler: CapsLockTogglerProtocol {
  // MARK: Lifecycle

  init(isOn: Bool) {
    self.isOn = isOn
  }

  // MARK: Internal

  var isOn: Bool
}

// MARK: - MockNavigableCandidateController

/// `CtlCandidateProtocol` 替身：與 `MockCandidateController` 不同的是，
/// 本替身會實際移動高亮與翻頁／翻列，並在變動時通知 delegate，
/// 以便測試選字窗導航對組字區預覽的影響。
final class MockNavigableCandidateController: CtlCandidateProtocol {
  // MARK: Lifecycle

  init(visible: Bool = true, candidateCount: Int = 0) {
    self.visible = visible
    self.candidateCount = candidateCount
  }

  // MARK: Internal

  weak var delegate: (any CtlCandidateDelegate)?
  var visible: Bool
  var expanded: Bool = false
  var currentLayout: UILayoutOrientation = .horizontal

  /// 目前候選清單的項目總數；由測試在開啟選字窗前指定，供翻頁／翻列邊界判定使用。
  var candidateCount: Int = 0
  /// 每頁容納的候選數。
  var capacityPerPage: Int = 9
  /// 每列容納的候選數。
  var capacityPerLine: Int = 9

  private(set) var pageIndex: Int = 0
  private(set) var lineIndex: Int = 0
  private(set) var showNextPageCount: Int = 0
  private(set) var showPreviousPageCount: Int = 0
  private(set) var showNextLineCount: Int = 0
  private(set) var showPreviousLineCount: Int = 0

  var highlightedIndex: Int = 0 {
    didSet {
      guard highlightedIndex != oldValue else { return }
      delegate?.candidatePairHighlightChanged(at: highlightedIndex)
    }
  }

  func showNextPage() -> Bool {
    showNextPageCount += 1
    let lastPage = max(0, (candidateCount - 1) / max(1, capacityPerPage))
    guard pageIndex < lastPage else { return false }
    pageIndex += 1
    highlightedIndex = min(pageIndex * capacityPerPage, max(0, candidateCount - 1))
    return true
  }

  func showPreviousPage() -> Bool {
    showPreviousPageCount += 1
    guard pageIndex > 0 else { return false }
    pageIndex -= 1
    highlightedIndex = min(pageIndex * capacityPerPage, max(0, candidateCount - 1))
    return true
  }

  func showNextLine() -> Bool {
    showNextLineCount += 1
    let next = highlightedIndex + max(1, capacityPerLine)
    guard next < candidateCount else { return false }
    lineIndex += 1
    highlightedIndex = next
    return true
  }

  func showPreviousLine() -> Bool {
    showPreviousLineCount += 1
    let previous = highlightedIndex - max(1, capacityPerLine)
    guard previous >= 0 else { return false }
    lineIndex = max(0, lineIndex - 1)
    highlightedIndex = previous
    return true
  }

  func highlightNextCandidate() -> Bool {
    let next = highlightedIndex + 1
    guard next < candidateCount else { return false }
    pageIndex = next / max(1, capacityPerPage)
    highlightedIndex = next
    return true
  }

  func highlightPreviousCandidate() -> Bool {
    let previous = highlightedIndex - 1
    guard previous >= 0 else { return false }
    pageIndex = previous / max(1, capacityPerPage)
    highlightedIndex = previous
    return true
  }

  func candidateIndexAtKeyLabelIndex(_ index: Int) -> Int? { index }

  func set(
    windowTopLeftPoint _: CGPoint,
    bottomOutOfScreenAdjustmentHeight _: Double,
    useGCD _: Bool,
    animated _: Bool
  ) {}
}

// MARK: - File-Private Constants

/// 全零矩形，作為客體未提供行高量測資料時的替代值。
extension CGRect {
  fileprivate static let zeroValue = CGRect(origin: .init(x: 0, y: 0), size: .init(width: 0, height: 0))
}
