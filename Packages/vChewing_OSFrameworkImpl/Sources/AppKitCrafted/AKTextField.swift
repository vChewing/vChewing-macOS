// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit

// MARK: - AKTextField

/// 自繪邊框之 `NSTextField`：控制項本體仍用 AppKit 的欄位編輯器（選取、游標、輸入法、
/// undo 皆免費），但把 `isBordered`／`isBezeled` 關掉、外框自己畫。
///
/// 何以如此：macOS 26／27 之 AttributeGraph 開銷來自 `NSTextField` 的 cell／bezel 堆疊，
/// 不是文字編輯本身（P387 實測：有邊框每顆 ~21K AG、無邊框者 0 AG，聚焦時亦 0）。
/// 因此本類只負責畫框，文字與編輯全交給原生機制，10.9 上也不會有原生邊框的美術瑕疵。
public final class AKTextField: NSTextField {
  // MARK: Lifecycle

  override public init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    commonInit()
  }

  public required init?(coder: NSCoder) {
    super.init(coder: coder)
    commonInit()
  }

  deinit {
    NotificationCenter.default.removeObserver(self)
  }

  // MARK: Public

  override public var isEnabled: Bool {
    didSet { needsDisplay = true }
  }

  override public var isEditable: Bool {
    didSet { needsDisplay = true }
  }

  override public var intrinsicContentSize: NSSize {
    // 寬度交給外部約束；若回報內容寬度，會把所屬 stack／scroll view 撐寬。
    // 高度：`super` 在自繪路徑上只回 15pt（原生欄位為 24pt），未鎖高時字會被上下裁掉，
    // 故未指定 `fixedHeight` 時改以字級推導（13pt → 24、11pt → 21）。
    let font = font ?? NSFont.systemFont(ofSize: NSFont.systemFontSize)
    let fallbackHeight = ceil(font.pointSize * 1.35 + 6)
    let height = fixedHeight ?? max(fallbackHeight, super.intrinsicContentSize.height)
    // `NSView.noIntrinsicMetric` 起於 10.11；10.9 以官定哨兵值 -1 表示同一語義。
    return NSSize(width: -1, height: height)
  }

  /// 指定高度；設定後 `intrinsicContentSize` 之高度固定為此值，不再隨 `controlSize` 坍縮。
  public var fixedHeight: CGFloat? {
    didSet {
      invalidateIntrinsicContentSize()
      needsDisplay = true
    }
  }

  override public func draw(_ dirtyRect: NSRect) {
    let bezel = NSBezierPath(
      roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
      xRadius: 4,
      yRadius: 4
    )
    AKDrawingSupport.bezelBackgroundColor.setFill()
    bezel.fill()
    let isEditing = currentEditor() != nil
    (isEditing ? AKDrawingSupport.accentColor : AKDrawingSupport.borderColor).setStroke()
    bezel.lineWidth = isEditing ? 2 : 1
    bezel.stroke()
    super.draw(dirtyRect)
  }

  override public func drawFocusRingMask() {
    AKDrawingSupport.drawFocusRingMask(in: bounds, cornerRadius: 4)
  }

  // MARK: Private

  private func commonInit() {
    isBordered = false
    isBezeled = false
    drawsBackground = false
    focusRingType = .none
    font = .systemFont(ofSize: 12)
    // 換上內縮儲存格：文字與欄位編輯器都自外框內縮 7pt。
    let newCell = AKTextFieldCell(textCell: "")
    newCell.isEditable = true
    newCell.isSelectable = true
    newCell.font = font
    cell = newCell
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(editingStateDidChange(_:)),
      name: NSControl.textDidBeginEditingNotification,
      object: self
    )
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(editingStateDidChange(_:)),
      name: NSControl.textDidEndEditingNotification,
      object: self
    )
  }

  @objc
  private func editingStateDidChange(_: Notification) {
    needsDisplay = true
    // 編輯時由欄位編輯器接手繪字；它不理會 cell 之 drawingRect，故另外補上內縮。
    if let editor = currentEditor() as? NSTextView {
      editor.textContainerInset = NSSize(
        width: AKTextFieldCell.horizontalInset,
        height: AKTextFieldCell.verticalInset + AKTextFieldCell.editorTopInset
      )
    }
  }
}

// MARK: - AKTextFieldCell

/// 只負責把文字繪製區自邊框內縮；其餘行為全交給 `NSTextFieldCell`。
final class AKTextFieldCell: NSTextFieldCell {
  /// 水平內縮量（測試與調校用）。
  nonisolated(unsafe) static var horizontalInset: CGFloat = 4

  /// 垂直內縮量（測試與調校用）。
  nonisolated(unsafe) static var verticalInset: CGFloat = 1

  /// 垂直位移之校正量（cell 之座標系為翻轉，正值向下）：令字面盒置中之後，再補上原生欄位
  /// 基線較「置中」略低之偏差。實測於 12pt／22pt 為 +0.17pt（與舊制之固定 2.5pt 相差無幾）。
  nonisolated(unsafe) static var verticalOffsetCalibration: CGFloat = 0

  /// 編輯器之額外上緣內縮（欄位編輯器不理會 cell 之 `drawingRect`）。
  nonisolated(unsafe) static var editorTopInset: CGFloat = 3.0

  override func drawingRect(forBounds rect: NSRect) -> NSRect {
    // 與 `AKComboBox` 同一套算式：以字型之大寫字高自適應置中，不立死常數——換字級、換字型，
    // 以及 10.9 上 `systemFont` 實際解析到的 LucidaGrande 都會跟著對位。
    let font = font ?? .systemFont(ofSize: 12)
    let offset = rect.height / 2
      - AKDrawingSupport.capHeightBaselineShift(font: font)
      - Self.verticalInset
      + Self.verticalOffsetCalibration
    return rect
      .insetBy(dx: Self.horizontalInset, dy: Self.verticalInset)
      .offsetBy(dx: 0, dy: offset)
  }
}
