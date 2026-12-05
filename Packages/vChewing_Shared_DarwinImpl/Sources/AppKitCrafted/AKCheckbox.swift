// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit

// MARK: - AKCheckbox

/// 自繪之核取方塊：以 `NSView` 繪圖取代 `NSButton`／`NSSwitch` 之控制項堆疊。
///
/// 何以需要：macOS 26／27 之原生控制項於進入視窗後會為每個控制項建立 AttributeGraph 屬性
/// （實測每顆 `NSButton` 約 34.5K、每顆 `NSPopUpButton` 更高），而自繪 `NSControl` 之 AG 恆為 0。
/// 本控制項保留 `NSControl` 之繫結語義（`.value` 對應 `objectValue`、`.enabled` 對應 `isEnabled`），
/// 故既有之 `NSUserDefaultsController` 繫結不必改寫。
///
/// 可編性：僅用 macOS 10.9 即有之 API；版本較新之顏色與無障礙 API 皆以 `#available` 守衛。
public final class AKCheckbox: NSControl, AKAccessibleControl {
  // MARK: Lifecycle

  override public init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
  }

  public required init?(coder: NSCoder) {
    super.init(coder: coder)
  }

  // MARK: Public

  override public var isEnabled: Bool {
    didSet { needsDisplay = true }
  }

  override public var acceptsFirstResponder: Bool { isEnabled }

  override public var intrinsicContentSize: NSSize {
    NSSize(width: boxSide, height: boxSide + 2)
  }

  /// 繫結來源：`NSControl` 之 `.value` 繫結即以此為讀寫端。
  override public var objectValue: Any? {
    get { NSNumber(value: isOn) }
    set {
      let incoming = Self.boolValue(from: newValue)
      guard incoming != isOn else { return }
      willChangeValue(forKey: "objectValue")
      isOn = incoming
      didChangeValue(forKey: "objectValue")
    }
  }

  override public var focusRingMaskBounds: NSRect { bounds.insetBy(dx: -2, dy: -2) }

  /// 方框邊長。
  public var boxSide: CGFloat = 16 {
    didSet {
      invalidateIntrinsicContentSize()
      needsDisplay = true
    }
  }

  /// 是否勾選。
  public var isOn: Bool = false {
    didSet {
      guard isOn != oldValue else { return }
      needsDisplay = true
      refreshAccessibilityValue(isOn ? 1 : 0)
    }
  }

  /// 無障礙標籤（由繪製端自偏好之標題填入）。
  public var accessibilityLabelText: String? {
    didSet { refreshAccessibilityRole() }
  }

  override public func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    refreshAccessibilityRole()
  }

  override public func draw(_ dirtyRect: NSRect) {
    let side = min(boxSide, bounds.height - 2)
    guard side > 0 else { return }
    let boxRect = NSRect(
      x: 0.5,
      y: floor((bounds.height - side) / 2) + 0.5,
      width: side,
      height: side
    )
    let path = NSBezierPath(roundedRect: boxRect, xRadius: 3, yRadius: 3)
    path.lineWidth = 1
    if isOn {
      AKDrawingSupport.accentColor.setFill()
      path.fill()
      drawCheckMark(in: boxRect)
    } else {
      AKDrawingSupport.bezelBackgroundColor.setFill()
      path.fill()
      AKDrawingSupport.borderColor.setStroke()
      path.stroke()
    }
    if !isEnabled {
      AKDrawingSupport.bezelBackgroundColor.withAlphaComponent(0.45).setFill()
      path.fill()
    }
  }

  override public func drawFocusRingMask() {
    AKDrawingSupport.drawFocusRingMask(in: bounds, cornerRadius: 3)
  }

  override public func mouseDown(with event: NSEvent) {
    guard isEnabled else { return }
    toggle()
  }

  override public func keyDown(with event: NSEvent) {
    guard isEnabled else {
      super.keyDown(with: event)
      return
    }
    if event.charactersIgnoringModifiers == " " {
      toggle()
    } else {
      super.keyDown(with: event)
    }
  }

  // MARK: Internal

  /// 供滑鼠與鍵盤共用之切換；測試亦得直接呼叫。
  func toggle() {
    objectValue = NSNumber(value: !isOn)
    sendAction(action, to: target)
  }

  // MARK: Private

  private static func boolValue(from rawValue: Any?) -> Bool {
    switch rawValue {
    case let value as Bool: return value
    case let value as NSNumber: return value.boolValue
    case let value as Int: return value != 0
    default: return false
    }
  }

  private func drawCheckMark(in boxRect: NSRect) {
    let side = boxRect.width
    let mark = NSBezierPath()
    mark.lineWidth = Swift.max(1.5, side * 0.12)
    mark.lineCapStyle = .round
    mark.lineJoinStyle = .round
    mark.move(to: NSPoint(x: boxRect.minX + side * 0.24, y: boxRect.minY + side * 0.54))
    mark.line(to: NSPoint(x: boxRect.minX + side * 0.43, y: boxRect.minY + side * 0.31))
    mark.line(to: NSPoint(x: boxRect.minX + side * 0.77, y: boxRect.minY + side * 0.72))
    NSColor.white.setStroke()
    mark.stroke()
  }

  private func refreshAccessibilityRole() {
    guard #available(macOS 10.10, *) else { return }
    applyAccessibilityRole(.checkBox, value: isOn ? 1 : 0, enabled: isEnabled)
  }
}
