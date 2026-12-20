// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit

// MARK: - AKComboBox

/// 自繪之可編輯下拉選單（combo box）：外框、箭頭與邊框由本類繪製，文字編輯則交給一個
/// 無邊框、透明背景之 `NSTextField`（不畫外框，故 10.9 上不會有 `NSComboBox` 的美術瑕疵）。
///
/// 與 `NSComboBox` 之差異：`suggestions` 以 `NSMenu` 呈現（同 `AKPopUpButton`），不另建
/// 列表視窗；選取後寫回文字並發送 action。打字時**不**公告 `objectValue`——逐鍵公告會令
/// `.value` 繫結半途寫回偏好，故只在結束編輯時遞交（供 `NSUserDefaultsController` 之 `.value` 繫結）。
///
/// 可編性：僅用 macOS 10.9 即有之 API；無障礙 API 以 `#unavailable` 守衛。
public final class AKComboBox: NSControl, NSTextFieldDelegate, AKAccessibleControl {
  // MARK: Lifecycle

  override public init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    commonInit()
  }

  public required init?(coder: NSCoder) {
    super.init(coder: coder)
    commonInit()
  }

  // MARK: Public

  override public var isEnabled: Bool {
    didSet {
      editor.isEnabled = isEnabled
      needsDisplay = true
    }
  }

  override public var acceptsFirstResponder: Bool { false }

  override public var intrinsicContentSize: NSSize { NSSize(width: 128, height: 22) }

  override public var font: NSFont? {
    get { editor.font }
    set {
      // 10.9 之 system font 解析到 `.LucidaGrandeUI`，字面與 SF 不同；此處明確改用
      // `LucidaGrande`（取不到才退回系統字），以免垂直位置與繪製基準對不上。
      if #unavailable(macOS 10.10) {
        let size = newValue?.pointSize ?? 12
        editor.font = NSFont(name: "LucidaGrande", size: size)
          ?? newValue
          ?? .systemFont(ofSize: size)
      } else {
        editor.font = newValue
      }
      layoutEditor()
    }
  }

  override public var alignment: NSTextAlignment {
    get { editor.alignment }
    set { editor.alignment = newValue }
  }

  override public var stringValue: String {
    get { editor.stringValue }
    set { objectValue = newValue }
  }

  /// 繫結來源：`NSControl` 之 `.value` 繫結即以此為讀寫端。
  override public var objectValue: Any? {
    get { editor.stringValue }
    set {
      let incoming = (newValue as? String) ?? ""
      guard incoming != editor.stringValue else { return }
      willChangeValue(forKey: "objectValue")
      editor.stringValue = incoming
      didChangeValue(forKey: "objectValue")
    }
  }

  override public var focusRingMaskBounds: NSRect { bounds.insetBy(dx: -2, dy: -2) }

  /// 候選字串（點擊箭頭時以選單呈現）。
  public var suggestions: [String] = []

  /// 無障礙標籤（由繪製端自偏好之標題填入）。
  public var accessibilityLabelText: String? {
    didSet { refreshAccessibilityRole() }
  }

  override public func draw(_ dirtyRect: NSRect) {
    let bezel = NSBezierPath(
      roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
      xRadius: 4,
      yRadius: 4
    )
    AKDrawingSupport.bezelBackgroundColor.setFill()
    bezel.fill()
    let isEditing = window?.firstResponder === editor.currentEditor()
    (isEditing ? AKDrawingSupport.accentColor : AKDrawingSupport.borderColor).setStroke()
    bezel.lineWidth = isEditing ? 2 : 1
    bezel.stroke()
    drawChevron()
    if !isEnabled {
      AKDrawingSupport.bezelBackgroundColor.withAlphaComponent(0.45).setFill()
      bezel.fill()
    }
  }

  override public func drawFocusRingMask() {
    AKDrawingSupport.drawFocusRingMask(in: bounds, cornerRadius: 4)
  }

  override public func setFrameSize(_ newSize: NSSize) {
    super.setFrameSize(newSize)
    layoutEditor()
  }

  override public func layout() {
    super.layout()
    layoutEditor()
  }

  override public func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    refreshAccessibilityRole()
  }

  override public func hitTest(_ point: NSPoint) -> NSView? {
    let local = convert(point, from: superview)
    guard window != nil, isEnabled, chevronRect.contains(local) else {
      return super.hitTest(point)
    }
    return self
  }

  override public func mouseDown(with event: NSEvent) {
    guard isEnabled else { return }
    showSuggestions()
  }

  override public func keyDown(with event: NSEvent) {
    guard isEnabled else {
      super.keyDown(with: event)
      return
    }
    if event.charactersIgnoringModifiers == " " || event.keyCode == 125 {
      showSuggestions()
    } else {
      super.keyDown(with: event)
    }
  }

  public func controlTextDidChange(_: Notification) {
    // 刻意**不**在此處公告 `objectValue`：公告會令 `.value` 繫結於每次按鍵就寫回偏好，
    // 而偏好層對選字鍵一類之值會在 `didSet` 就地糾正（長度不足即回歸預設值），
    // 於是「打到一半」之字串會被提前判死，使用者還沒按 Enter 就先被改掉。
    // combo box 之慣例是編輯結束才遞交，故只重繪；寫回與遞交交給 `controlTextDidEndEditing`。
    needsDisplay = true
  }

  public func controlTextDidBeginEditing(_: Notification) {
    needsDisplay = true
  }

  public func controlTextDidEndEditing(_ notification: Notification) {
    // 以欄位編輯器之現值為準先寫回：`NSUserDefaultsController` 之繫結會在通知之後才收斂，
    // 若等它，action 端（如選字鍵之合法性檢查）可能讀到尚未更新的舊值。
    if let fieldEditor = notification.userInfo?["NSFieldEditor"] as? NSTextView {
      let typed = fieldEditor.string
      if typed != editor.stringValue { editor.stringValue = typed }
    }
    needsDisplay = true
    sendAction(action, to: target)
  }

  public func control(
    _: NSControl,
    textView _: NSTextView,
    doCommandBy commandSelector: Selector
  )
    -> Bool {
    guard commandSelector == #selector(NSResponder.insertNewline(_:)) else { return false }
    // 交還第一響應者以結束編輯、令 `controlTextDidEndEditing` 遞交現值。若視窗不受理
    // （例如正在收 sheet），退回預設處理——`NSTextView` 自己收尾時同樣會發該通知，
    // 兩條路都不會出現「按了 Enter 卻沒遞交」之情形。
    return window?.makeFirstResponder(nil) ?? false
  }

  // MARK: Internal

  @objc
  func suggestionSelected(_ sender: NSMenuItem) {
    objectValue = sender.title
    sendAction(action, to: target)
    _ = window?.makeFirstResponder(nil)
  }

  // MARK: Private

  private let editor = NSTextField()

  private var chevronRect: NSRect {
    NSRect(x: bounds.maxX - 22, y: 0, width: 22, height: bounds.height)
  }

  private func commonInit() {
    if cell == nil { cell = AKActionCell() }
    editor.isBordered = false
    editor.isBezeled = false
    editor.drawsBackground = false
    editor.isEditable = true
    editor.isSelectable = true
    editor.focusRingType = .none
    // 單行、不換行：過長之文字往「對齊之反側」裁掉（combo box 之慣例）。`isScrollable` 令
    // 儲存格改以裁切而非省略號收尾，`usesSingleLineMode` 則令欄位編輯器橫向捲動、不自換行。
    if let cell = editor.cell as? NSTextFieldCell {
      cell.usesSingleLineMode = true // 10.6 即有；`NSTextField` 之同名便捷屬性要 10.10。
      cell.wraps = false
      cell.isScrollable = true
      cell.lineBreakMode = .byClipping
      cell.truncatesLastVisibleLine = false
    }
    font = .systemFont(ofSize: 12)
    editor.delegate = self
    addSubview(editor)
    layoutEditor()
  }

  private func layoutEditor() {
    // 以 cap height 自適應：把數字／大寫之字面盒置中（有 descender 的字母仍會略低）。
    // `NSTextFieldCell` 自框頂下排，故以「框頂 − cell 內距 − (ascender − cap)」反推位置。
    let font = editor.font ?? .systemFont(ofSize: 12)
    let cellInset: CGFloat = 0.4 // borderless cell 之頂端內距（實測標定）
    let frameHeight = Swift.max(10, bounds.height - 2)
    let capCenteringShift = bounds.height / 2 - 1 - cellInset - AKDrawingSupport.capHeightBaselineShift(font: font)
    editor.frame = NSRect(
      x: 8,
      y: (bounds.height - frameHeight) / 2 - capCenteringShift,
      width: Swift.max(10, bounds.width - 8 - 30),
      height: frameHeight
    )
  }

  private func showSuggestions() {
    guard !suggestions.isEmpty else { return }
    let menu = NSMenu()
    suggestions.forEach { title in
      let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
      item.target = self
      item.action = #selector(suggestionSelected(_:))
      menu.addItem(item)
    }
    menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: self)
  }

  private func drawChevron() {
    let chevron = NSBezierPath()
    chevron.lineWidth = 1.4
    chevron.lineCapStyle = .round
    let x = bounds.maxX - 16
    let y = bounds.midY
    chevron.move(to: NSPoint(x: x, y: y + 2.5))
    chevron.line(to: NSPoint(x: x + 3.5, y: y - 1.5))
    chevron.line(to: NSPoint(x: x + 7, y: y + 2.5))
    AKDrawingSupport.secondaryTextColor.setStroke()
    chevron.stroke()
  }

  private func refreshAccessibilityRole() {
    if #unavailable(macOS 10.10) {
      return
    } else {
      applyAccessibilityRole(.comboBox, value: stringValue, enabled: isEnabled)
    }
  }
}
