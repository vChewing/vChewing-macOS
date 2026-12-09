// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit

// MARK: - AKLabelView

/// 自繪之唯讀文字標籤：以 `NSAttributedString.draw(with:options:)` 直接繪字，
/// 不經 `NSTextField` 之 `NSCell` 與 field editor 基礎設施。
///
/// 何以需要：`NSTextField` 每顆進視窗都要付 AttributeGraph 與 cell 成本；本類只畫字，
/// 自繪 `NSView` 之 AG 恆為 0（P387 實測）。與 `NSTextField` 相比，記憶體省下的是
/// 「控制項堆疊」，不是字型或排版。
///
/// 無障礙：本類自 macOS 10.10 起自行掛上 `staticText` 角色與 label／value，
/// 其值即為 `attributedStringValue.string`；文字變更與入窗時都會重刷。
///
/// 可編性：僅用 macOS 10.9 即有之 API；較新者一律 `#unavailable`／`#available` 守衛。
public final class AKLabelView: NSView {
  // MARK: Lifecycle

  override public init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
  }

  public required init?(coder: NSCoder) {
    super.init(coder: coder)
  }

  // MARK: Public

  override public var isFlipped: Bool { true }

  override public var intrinsicContentSize: NSSize {
    let resolved = resolvedAttributedString()
    let maxWidth = preferredMaxLayoutWidth > 0
      ? preferredMaxLayoutWidth : CGFloat.greatestFiniteMagnitude
    // 用與 draw(with:options:) 同一條排版路徑量高度，避免分數捨入造成裁切。
    let rect = resolved.boundingRect(
      with: NSSize(width: maxWidth, height: CGFloat.greatestFiniteMagnitude),
      options: [.usesLineFragmentOrigin, .usesFontLeading]
    )
    // 加 1pt 垂直餘裕，避免分數捨入把最後一行裁掉。
    return NSSize(width: ceil(rect.width), height: ceil(rect.height) + 1)
  }

  /// 標籤內容。繪製時會為缺少 `.font`／`.foregroundColor` 之段落補上本類之預設值。
  public var attributedStringValue: NSAttributedString = .init() {
    didSet {
      invalidateIntrinsicContentSize()
      needsDisplay = true
      refreshAccessibility()
    }
  }

  /// 語意文字色：只注入未自帶 `.foregroundColor` 之段落；動態色會隨外觀重解析。
  public var textColor: NSColor = {
    if #unavailable(macOS 10.14) {
      return .textColor
    } else {
      return .labelColor
    }
  }() {
    didSet {
      invalidateIntrinsicContentSize()
      needsDisplay = true
    }
  }

  /// 預設字型：只注入未自帶 `.font` 之段落。
  public var font: NSFont = .systemFont(ofSize: NSFont.systemFontSize) {
    didSet {
      invalidateIntrinsicContentSize()
      needsDisplay = true
    }
  }

  /// 字影顏色：非 `nil` 時，於字之下方 1pt 另畫一道同字之暗影（`nil` 即不加）。
  ///
  /// **何以不用 `NSAttributedString` 之 `.shadow` 屬性**：其 `shadowOffset` 之方向隨繪製階層與
  /// 系統版本而異——同一顆 `NSShadow`，於 10.9 之側欄列朝上、於現代 macOS 之表格列朝下（兩者皆
  /// 以真機／真階層實測），單一常數不可能同時正確。此處改為「先畫暗影、再畫正文」，位移寫在本
  /// 視圖之座標裡；本類 `isFlipped` 為真，故 y 加 1 即向下，與階層、系統皆無關。
  public var dropShadowColor: NSColor? {
    didSet { needsDisplay = true }
  }

  /// 換行寬度上限；0 表示不設限。
  public var preferredMaxLayoutWidth: CGFloat = 0 {
    didSet { invalidateIntrinsicContentSize() }
  }

  /// 無障礙讀出用之純文字（即 attributed string 之 string；空字串視為無值）。
  public var accessibilityText: String? {
    let string = attributedStringValue.string
    return string.isEmpty ? nil : string
  }

  override public func draw(_ dirtyRect: NSRect) {
    let resolved = resolvedAttributedString()
    let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
    if let dropShadowColor, resolved.length > 0 {
      let shadow = NSMutableAttributedString(attributedString: resolved)
      shadow.addAttribute(
        .foregroundColor,
        value: dropShadowColor,
        range: NSRange(location: 0, length: shadow.length)
      )
      // y 加 1 即向下（本類 flipped），不經 `.shadow` 屬性。
      shadow.draw(with: bounds.offsetBy(dx: 0, dy: 1), options: options)
    }
    resolved.draw(with: bounds, options: options)
  }

  override public func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    refreshAccessibility()
  }

  /// 系統外觀（明暗）變更時重繪，讓動態色重新解析。
  @available(macOS 10.14, *)
  override public func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }

  /// 把本標籤登記為 `staticText` 輔助使用元素，並同步 label／value。
  public func refreshAccessibility() {
    if #unavailable(macOS 10.10) {
      return
    } else {
      setAccessibilityElement(true)
      setAccessibilityRole(.staticText)
      setAccessibilityLabel(accessibilityText)
      setAccessibilityValue(accessibilityText)
    }
  }

  // MARK: Private

  /// 為缺少 `.font`／`.foregroundColor` 之段落補上本類之預設值，再交給 draw 繪製。
  private func resolvedAttributedString() -> NSAttributedString {
    let source = attributedStringValue
    guard source.length > 0 else { return source }
    let mutable = NSMutableAttributedString(attributedString: source)
    let fullRange = NSRange(location: 0, length: mutable.length)
    let injectDefaults = {
      mutable.enumerateAttributes(in: fullRange, options: []) { attrs, range, _ in
        if attrs[.font] == nil {
          mutable.addAttribute(.font, value: self.font, range: range)
        }
        if attrs[.foregroundColor] == nil {
          mutable.addAttribute(.foregroundColor, value: self.textColor, range: range)
        }
      }
    }
    if #unavailable(macOS 10.14) {
      injectDefaults()
    } else if #unavailable(macOS 11.0) {
      // 10.14–10.15：performAsCurrentDrawingAppearance 尚不可用。
      NSAppearance.current = effectiveAppearance
      injectDefaults()
    } else {
      effectiveAppearance.performAsCurrentDrawingAppearance(injectDefaults)
    }
    return mutable
  }
}

// MARK: - 既有 API 之對位

/// 既有的 `NSLabelView` 之名保留為型別別名：外部呼叫端（`SettingsUI`、安裝程式）不必改名，
/// 新程式碼則一律以 `AKLabelView` 稱之。
public typealias NSLabelView = AKLabelView
