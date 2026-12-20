// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit

// MARK: - AKPopUpButton

/// 自繪之下拉選單控制項：平常只畫「當前值 ＋ 箭頭」；按下時才把既有的 `NSMenu` 彈出。
///
/// 何以需要：macOS 26／27 之 `NSPopUpButton` 於進入視窗後，會為**每一個選單項目**建立
/// AttributeGraph 屬性與物件（實測每項約 9.4K AG、59K 足跡），而 `NSMenu` 與其項目本身之建立
/// 幾乎免費（不進視圖時 30 個 menu × 10 items 只 +0.7M）。本控制項把「選單」延後到按下時才
/// 交給系統，故開窗時不付逐項成本；`NSMenu` 仍由 AppKit 繪製，外觀與鍵盤導覽維持原生。
///
/// 寫回偏好：本控制項只回報選取（`selectedTag()`／`selectedObject`）並發送 action；實際寫入
/// 由繪製端（`UserDefRenderableCocoa`）之代理負責，以免繞過 `PrefMgr` 之分流（P364）。
///
/// 可編性：僅用 macOS 10.9 即有之 API；無障礙 API 以 `#unavailable`／`#available` 守衛。
public final class AKPopUpButton: NSControl, AKAccessibleControl, NSMenuDelegate {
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
    didSet { needsDisplay = true }
  }

  override public var acceptsFirstResponder: Bool { isEnabled }

  override public var intrinsicContentSize: NSSize {
    NSSize(width: ceil(titleWidth()) + 30, height: 22)
  }

  override public var focusRingMaskBounds: NSRect { bounds.insetBy(dx: -2, dy: -2) }

  /// 選單本體。設定時會把各項目之 target／action 接回本控制項。
  public var popupMenu: NSMenu? {
    didSet {
      popupMenu?.delegate = self
      reloadMenuTargets()
      syncMenuStates()
      // 繫結可能早於選單而設定 tag／representedObject，故選單一到就補一次對位。
      if selectedItem == nil {
        if let object = selectedObject, let matched = menuItem(forObject: object) {
          selectedItem = matched
        } else if let matched = menuItem(forTag: internalSelectedTag) {
          selectedItem = matched
        }
      }
      needsDisplay = true
      invalidateIntrinsicContentSize()
    }
  }

  /// 無障礙標籤（由繪製端自偏好之標題填入）。
  public var accessibilityLabelText: String? {
    didSet { refreshAccessibilityRole() }
  }

  /// 未選任何項目時顯示之文字。
  public var placeholder: String = "—" {
    didSet {
      needsDisplay = true
      invalidateIntrinsicContentSize()
    }
  }

  /// 目前選取之項目。
  public private(set) var selectedItem: NSMenuItem? {
    didSet {
      needsDisplay = true
      invalidateIntrinsicContentSize()
      refreshAccessibilityValue(selectedTitle ?? placeholder)
      syncMenuStates()
    }
  }

  /// 目前選取之標題。
  public var selectedTitle: String? { selectedItem?.title }

  /// 目前選取項目之 represented object（供鍵盤佈局一類可識別選項使用）。
  @objc
  public dynamic var selectedObject: Any? {
    didSet {
      guard !isUpdatingSelection else { return }
      if let matched = menuItem(forObject: selectedObject) {
        selectedItem = matched
      }
    }
  }

  /// 選單項目數（`NSPopUpButton` 相容）。
  public var numberOfItems: Int { popupMenu?.items.count ?? 0 }

  /// 選單項目（`NSPopUpButton` 相容）。
  public var itemArray: [NSMenuItem] { popupMenu?.items ?? [] }

  /// 目前選取項目在選單中之索引；未選取時為 -1（與 `NSPopUpButton` 同旨，不看 `tag`）。
  public var indexOfSelectedItem: Int {
    guard let selectedItem else { return -1 }
    return popupMenu?.items.firstIndex { $0 === selectedItem } ?? -1
  }

  /// 目前選取項目之標題（`NSPopUpButton` 相容）。
  public var titleOfSelectedItem: String? { selectedTitle }

  /// 目前選取項目之 tag。`NSControl` 已有名為 `selectedTag` 之方法（回傳 cell 之 tag），
  /// 故以覆寫該方法＋`setSelectedTag(_:)` 提供 KVC 讀寫；`selectedTag` 之繫結名不變。
  override public func selectedTag() -> Int { internalSelectedTag }

  override public func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    refreshAccessibilityRole()
  }

  override public func draw(_ dirtyRect: NSRect) {
    let bezel = NSBezierPath(
      roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
      xRadius: 4,
      yRadius: 4
    )
    AKDrawingSupport.bezelBackgroundColor.setFill()
    bezel.fill()
    AKDrawingSupport.borderColor.setStroke()
    bezel.lineWidth = 1
    bezel.stroke()

    let titleRect = NSRect(x: 8, y: 0, width: bounds.width - 28, height: bounds.height)
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineBreakMode = .byTruncatingTail
    let attributes: [NSAttributedString.Key: Any] = [
      .font: font ?? NSFont.systemFont(ofSize: 12),
      .foregroundColor: isEnabled
        ? NSColor.controlTextColor
        : AKDrawingSupport.secondaryTextColor,
      .paragraphStyle: paragraph,
      // 全形符號（如「（」「」」一類）會因字距調整而位移；一律歸零，與 NSLabel 之處理一致。
      .kern: 0,
    ]
    let text = (selectedTitle ?? placeholder) as NSString
    let textHeight = text.size(withAttributes: attributes).height
    text.draw(
      in: NSRect(
        x: titleRect.minX,
        y: floor((bounds.height - textHeight) / 2),
        width: titleRect.width,
        height: textHeight + 1
      ),
      withAttributes: attributes
    )
    drawChevron()
    if !isEnabled {
      AKDrawingSupport.bezelBackgroundColor.withAlphaComponent(0.45).setFill()
      bezel.fill()
    }
  }

  override public func drawFocusRingMask() {
    AKDrawingSupport.drawFocusRingMask(in: bounds, cornerRadius: 4)
  }

  override public func mouseDown(with event: NSEvent) {
    guard isEnabled, let menu = popupMenu else { return }
    // 選單之左上角對齊控制項左下緣之外側：本視圖未翻轉，故取負 y。
    menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: self)
  }

  override public func keyDown(with event: NSEvent) {
    guard isEnabled else {
      super.keyDown(with: event)
      return
    }
    if event.charactersIgnoringModifiers == " " {
      mouseDown(with: event)
    } else {
      super.keyDown(with: event)
    }
  }

  /// 供 `NSUserDefaultsController` 以 KVC 寫入（鍵名 `selectedTag`）。
  @objc
  public func setSelectedTag(_ newValue: Int) {
    guard internalSelectedTag != newValue else { return }
    willChangeValue(forKey: "selectedTag")
    internalSelectedTag = newValue
    didChangeValue(forKey: "selectedTag")
    guard !isUpdatingSelection else { return }
    guard selectedItem?.tag != newValue else { return }
    if let matched = menuItem(forTag: newValue) {
      selectedItem = matched
    }
  }

  /// 選取指定之選單項目（不會發送 action，與 `NSPopUpButton.select(_:)` 同旨）。
  public func select(_ item: NSMenuItem?) {
    isUpdatingSelection = true
    selectedItem = item
    if let item {
      setSelectedTag(item.tag)
      selectedObject = item.representedObject
    }
    isUpdatingSelection = false
  }

  /// 取指定索引之項目。
  public func item(at index: Int) -> NSMenuItem? {
    guard let items = popupMenu?.items, items.indices.contains(index) else { return nil }
    return items[index]
  }

  /// 追加一個項目；其 tag 取現有項目數（與 `NSPopUpButton` 之行為一致）。
  public func addItem(withTitle title: String) {
    let menu = popupMenu ?? NSMenu()
    let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
    item.tag = menu.items.count
    menu.addItem(item)
    popupMenu = menu
    reloadMenuTargets()
    syncMenuStates()
  }

  /// 追加多個項目（tag 依序遞增）。
  public func addItems(withTitles titles: [String]) {
    let menu = popupMenu ?? NSMenu()
    let base = menu.items.count
    for (offset, title) in titles.enumerated() {
      let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
      item.tag = base + offset
      menu.addItem(item)
    }
    popupMenu = menu
    reloadMenuTargets()
    syncMenuStates()
  }

  /// 清空所有項目（`NSPopUpButton` 相容）。
  public func removeAllItems() {
    popupMenu?.removeAllItems()
    select(nil)
    needsDisplay = true
    invalidateIntrinsicContentSize()
  }

  /// 選取指定索引之項目（不發送 action，與 `NSPopUpButton` 同旨）。
  public func selectItem(at index: Int) {
    if let item = item(at: index) { select(item) }
  }

  /// 依標題選取項目（不發送 action）。
  public func selectItem(withTitle title: String) {
    if let item = popupMenu?.items.first(where: { !$0.isSeparatorItem && $0.title == title }) {
      select(item)
    }
  }

  /// 重新把選單項目之 target／action 接回本控制項（項目增刪後呼叫）。
  public func reloadMenuTargets() {
    popupMenu?.items.forEach { item in
      guard !item.isSeparatorItem else { return }
      item.target = self
      item.action = #selector(menuItemSelected(_:))
    }
  }

  /// 把「當前選取」以勾選形狀標在選單項目上（`NSMenu` 之 `.on` 狀態即畫勾）。
  ///
  /// 勾選**不受**「不以顏色區分」開關左右：原生 `NSPopUpButton` 亦是無條件勾選（實測
  /// `selectItem(at:)` 後該項 `state == .on`），且設定關閉時若拿掉勾，選單內就再無任何
  /// 選取線索。`AKSwitch` 之「○／｜」才隨該設定。
  public func syncMenuStates() {
    popupMenu?.items.forEach { item in
      guard !item.isSeparatorItem else { return }
      item.state = (item === selectedItem) ? .on : .off
    }
  }

  /// 選單將開：補一次勾選對位（外部改寫偏好後、或項目狀態被他人動過）。
  public func menuWillOpen(_: NSMenu) {
    reloadMenuTargets()
    syncMenuStates()
  }

  // MARK: Internal

  @objc
  func menuItemSelected(_ sender: NSMenuItem) {
    select(sender)
    sendAction(action, to: target)
  }

  // MARK: Private

  private var isUpdatingSelection = false
  private var internalSelectedTag: Int = 0

  private func commonInit() {
    if cell == nil { cell = AKActionCell() }
    font = NSFont.systemFont(ofSize: 12)
    // 與 `NSPopUpButton` 一致：預設就有一個空選單，呼叫端不必先補建。
    if popupMenu == nil { popupMenu = NSMenu() }
  }

  private func titleWidth() -> CGFloat {
    let attributes: [NSAttributedString.Key: Any] = [
      .font: font ?? NSFont.systemFont(ofSize: 12),
      .kern: 0,
    ]
    return ((selectedTitle ?? placeholder) as NSString).size(withAttributes: attributes).width
  }

  private func menuItem(forTag tag: Int) -> NSMenuItem? {
    popupMenu?.items.first { !$0.isSeparatorItem && $0.tag == tag }
  }

  private func menuItem(forObject object: Any?) -> NSMenuItem? {
    guard let object else { return nil }
    return popupMenu?.items.first { item in
      guard !item.isSeparatorItem, let represented = item.representedObject else { return false }
      return String(describing: represented) == String(describing: object)
    }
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
      applyAccessibilityRole(.popUpButton, value: selectedTitle ?? placeholder, enabled: isEnabled)
    }
  }
}
