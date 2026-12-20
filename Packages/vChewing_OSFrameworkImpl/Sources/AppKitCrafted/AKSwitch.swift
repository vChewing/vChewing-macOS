// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit

// MARK: - AKSwitch

/// 自繪之撥動開關：以 `NSView` 繪圖取代 `NSSwitch`／`NSButton` 之控制項堆疊。
///
/// 何以需要：macOS 26／27 之原生控制項於進入視窗後會為每個控制項建立 AttributeGraph 屬性
/// （實測每顆 `NSButton` 約 34.5K），而自繪 `NSControl` 之 AG 恆為 0。本控制項保留
/// `NSControl` 之繫結語義（`.value` 對應 `objectValue`、`.enabled` 對應 `isEnabled`），
/// 故既有之 `NSUserDefaultsController` 繫結不必改寫。
///
/// 形制：圓角軌道＋膠囊旋鈕。關閉時旋鈕在左、軌道為灰；開啟時旋鈕在右、軌道取強調色；
/// 所屬視窗非 key 時，開啟態之飽和度減半（與原生開關一致）。
///
/// 可編性：僅用 macOS 10.9 即有之 API；版本較新之顏色與無障礙 API 皆以 `#unavailable`／`#available` 守衛。
public final class AKSwitch: NSControl, AKAccessibleControl {
  // MARK: Lifecycle

  override public init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    ensureActionCell()
  }

  public required init?(coder: NSCoder) {
    super.init(coder: coder)
    ensureActionCell()
  }

  /// 以指定之軌道尺寸建立（尺寸亦即 `intrinsicContentSize`）。
  public convenience init(trackSize: NSSize) {
    self.init(frame: NSRect(origin: .zero, size: trackSize))
    self.trackSize = trackSize
  }

  // MARK: Public

  /// 兩種畫風：10.10+ 之現行開關，與 10.9 之 Aqua 滑槽開關。
  public enum Style {
    case modern
    case aqua
  }

  /// 測試與離屏預覽之覆寫；正式路徑不得設定。
  nonisolated(unsafe) public static var styleOverride: Style?

  /// 依系統版本決定畫風。
  public static var defaultStyle: Style {
    if #unavailable(macOS 10.10) {
      return .aqua
    } else {
      return .modern
    }
  }

  override public var isEnabled: Bool {
    didSet { needsDisplay = true }
  }

  override public var acceptsFirstResponder: Bool { isEnabled }

  override public var intrinsicContentSize: NSSize { trackSize }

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

  /// 測試與離屏預覽之覆寫；正式路徑不得設定。
  public var keyStateOverride: Bool?

  /// 畫風；預設依系統版本決定，測試與離屏預覽可覆寫。
  public var style: Style = AKSwitch.defaultStyle {
    didSet { needsDisplay = true }
  }

  /// 軌道尺寸；`intrinsicContentSize` 即由此推出。預設取 SettingsCocoa 慣用之小號（約 1.9 : 1）；
  /// 需要其他尺寸時，用 ``init(trackSize:)`` 或直接改此屬性。
  public var trackSize: NSSize = .init(width: 34, height: 18) {
    didSet {
      invalidateIntrinsicContentSize()
      needsDisplay = true
    }
  }

  /// 是否開啟。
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
    // 視窗 key 狀態影響開啟態之飽和度，故切換時重繪。
    let keyCenter = NotificationCenter.default
    keyCenter.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: nil)
    keyCenter.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
    if let window {
      for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
        keyCenter.addObserver(self, selector: #selector(keyStateChanged), name: name, object: window)
      }
    }
    // 「不以顏色區分」之設定變更時重繪（10.10 起有此通知）。
    if #unavailable(macOS 10.10) {
      return
    } else {
      let center = NSWorkspace.shared.notificationCenter
      center.removeObserver(
        self,
        name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
        object: nil
      )
      guard window != nil else { return }
      center.addObserver(
        self,
        selector: #selector(displayOptionsDidChange(_:)),
        name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
        object: nil
      )
    }
  }

  override public func draw(_ dirtyRect: NSRect) {
    let trackRect = NSRect(
      x: 0,
      y: floor((bounds.height - trackSize.height) / 2),
      width: Swift.max(trackSize.width, 24),
      height: Swift.max(trackSize.height, 14)
    )
    switch style {
    case .modern:
      drawModern(in: trackRect)
    case .aqua:
      drawAqua(in: trackRect)
    }
  }

  override public func drawFocusRingMask() {
    let path = NSBezierPath(
      roundedRect: bounds.insetBy(dx: -2, dy: -2),
      xRadius: (bounds.height + 4) / 2,
      yRadius: (bounds.height + 4) / 2
    )
    path.fill()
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

  /// 10.9 之選取藍：`#007AFF`（hue ≈ 211°）——取 Aqua 選取藍之基色，
  /// 開啟態再疊成上 12% 黑、下 16% 白之縱向漸層。10.9 之美術本身不帶顏色語義，
  /// 開啟態之顏色由本專案補上；非 key 視窗時飽和度減半（與原生同）。
  private static let aquaOnTintBase = NSColor(deviceRed: 0, green: 122.0 / 255, blue: 1, alpha: 1)

  private static let aquaTrackTop = NSColor(deviceWhite: 176.0 / 255, alpha: 1)
  private static let aquaTrackBottom = NSColor(deviceWhite: 201.0 / 255, alpha: 1)
  private static let aquaTrackBorder = NSColor(deviceWhite: 124.0 / 255, alpha: 1)
  private static let aquaOnBorder = NSColor(deviceRed: 40.0 / 255, green: 110.0 / 255, blue: 176.0 / 255, alpha: 1)
  private static let aquaKnobBottom = NSColor(deviceWhite: 244.0 / 255, alpha: 1)
  private static let aquaKnobBorder = NSColor(deviceWhite: 156.0 / 255, alpha: 1)

  private var aquaOnTrackColors: (top: NSColor, bottom: NSColor) {
    let isKey = keyStateOverride ?? (window?.isKeyWindow ?? true)
    var base = Self.aquaOnTintBase
    if !isKey { base = AKDrawingSupport.color(base, saturationScale: 0.5) }
    let top = base.blended(withFraction: 0.12, of: .black) ?? base
    let bottom = base.blended(withFraction: 0.16, of: .white) ?? base
    return (top, bottom)
  }

  /// 開啟態之軌道色：所屬視窗非 key 時，飽和度減半（原生開關之慣例）。
  private var onTrackColor: NSColor {
    let base = AKDrawingSupport.accentColor
    let isKey = keyStateOverride ?? (window?.isKeyWindow ?? true)
    guard !isKey else { return base }
    return AKDrawingSupport.color(base, saturationScale: 0.5)
  }

  private static func boolValue(from rawValue: Any?) -> Bool {
    switch rawValue {
    case let value as Bool: return value
    case let value as NSNumber: return value.boolValue
    case let value as Int: return value != 0
    default: return false
    }
  }

  private func ensureActionCell() {
    if cell == nil { cell = AKActionCell() }
  }

  /// 10.10+ 之現行形制：圓角軌道＋膠囊旋鈕、開啟態取強調色。
  private func drawModern(in trackRect: NSRect) {
    let trackPath = NSBezierPath(
      roundedRect: trackRect,
      xRadius: trackRect.height / 2,
      yRadius: trackRect.height / 2
    )
    (isOn ? onTrackColor : AKDrawingSupport.switchTrackOffColor).setFill()
    trackPath.fill()

    // 旋鈕：兩端全圓之膠囊（macOS 26 之形制），非正圓。
    let knobInset: CGFloat = 2
    let knobHeight = trackRect.height - knobInset * 2
    let knobWidth = (knobHeight * 1.45).rounded()
    let knobTravel = trackRect.width - knobInset * 2 - knobWidth
    let knobRect = NSRect(
      x: trackRect.minX + knobInset + (isOn ? knobTravel : 0),
      y: trackRect.minY + knobInset,
      width: knobWidth,
      height: knobHeight
    )
    if AKDrawingSupport.shouldShowShapeHints {
      drawStateMarker(in: trackRect, knobRect: knobRect, gapBase: trackRect.height * 0.18)
    }
    let knobPath = NSBezierPath(
      roundedRect: knobRect,
      xRadius: knobHeight / 2,
      yRadius: knobHeight / 2
    )
    NSColor.white.setFill()
    knobPath.fill()
    if !isOn {
      AKDrawingSupport.borderColor.setStroke()
      knobPath.lineWidth = 0.5
      knobPath.stroke()
    }

    if !isEnabled {
      AKDrawingSupport.bezelBackgroundColor.withAlphaComponent(0.45).setFill()
      trackPath.fill()
    }
  }

  /// 10.9 之 Aqua 形制：滑槽＋方形圓角旋鈕（參考 Time Machine 面板之 `NSSwitch`）。
  ///
  /// 10.9 之美術本身不帶顏色語義（開／關只差旋鈕位置），故開啟態由本類別自行給軌道上一層
  /// 強調色（10.9 之藍去飽和），並保留「不以顏色區分」之形狀提示。
  private func drawAqua(in trackRect: NSRect) {
    let radius = Swift.min(6, (trackRect.height * 0.28).rounded())
    let trackPath = NSBezierPath(roundedRect: trackRect, xRadius: radius, yRadius: radius)
    let hairline = 1 / AKDrawingSupport.backingScale(for: self)

    // 軌道：關閉態為上深下淺之灰；開啟態為 10.9 選取藍之縱向漸層（上疊 12% 黑、下疊 16% 白）。
    let onColors = aquaOnTrackColors
    fillVerticalGradient(
      in: trackPath,
      from: isOn ? onColors.top : Self.aquaTrackTop,
      to: isOn ? onColors.bottom : Self.aquaTrackBottom,
      angle: -90
    )
    // 上緣內陰影：1pt 之黑 12%。
    NSGraphicsContext.saveGraphicsState()
    trackPath.addClip()
    NSColor.black.withAlphaComponent(0.12).setFill()
    NSRect(x: trackRect.minX, y: trackRect.maxY - 1, width: trackRect.width, height: 1).fill()
    NSGraphicsContext.restoreGraphicsState()
    // 外框。
    trackPath.lineWidth = hairline
    (isOn ? Self.aquaOnBorder : Self.aquaTrackBorder).setStroke()
    trackPath.stroke()

    let knobInset: CGFloat = 1
    let knobHeight = trackRect.height - knobInset * 2
    let knobWidth = Swift.max(10, (trackRect.width * 0.42).rounded())
    let knobTravel = trackRect.width - knobInset * 2 - knobWidth
    let knobRect = NSRect(
      x: trackRect.minX + knobInset + (isOn ? knobTravel : 0),
      y: trackRect.minY + knobInset,
      width: knobWidth,
      height: knobHeight
    )
    if AKDrawingSupport.shouldShowShapeHints {
      drawStateMarker(in: trackRect, knobRect: knobRect, gapBase: trackRect.height * 0.20)
    }
    let knobRadius = Swift.min(4.5, (knobHeight * 0.28).rounded())
    let knobPath = NSBezierPath(roundedRect: knobRect, xRadius: knobRadius, yRadius: knobRadius)
    fillVerticalGradient(in: knobPath, from: .white, to: Self.aquaKnobBottom, angle: -90)
    knobPath.lineWidth = hairline
    Self.aquaKnobBorder.setStroke()
    knobPath.stroke()

    if !isEnabled {
      AKDrawingSupport.bezelBackgroundColor.withAlphaComponent(0.45).setFill()
      trackPath.fill()
    }
  }

  private func fillVerticalGradient(in path: NSBezierPath, from top: NSColor, to bottom: NSColor, angle: CGFloat) {
    guard let gradient = NSGradient(colors: [top, bottom], atLocations: [0, 1], colorSpace: .deviceRGB) else {
      top.setFill()
      path.fill()
      return
    }
    NSGraphicsContext.saveGraphicsState()
    path.addClip()
    gradient.draw(in: path.bounds, angle: angle)
    NSGraphicsContext.restoreGraphicsState()
  }

  @objc
  private func keyStateChanged() {
    needsDisplay = true
  }

  @objc
  private func displayOptionsDidChange(_: Notification) {
    needsDisplay = true
  }

  /// 狀態標記：關閉態在旋鈕右側畫「○」、開啟態在旋鈕左側畫「｜」。
  ///
  /// 兩種畫風共用此幾何：只吃軌道矩形、旋鈕矩形與間距基數。標記顏色由呼叫端決定：
  /// 現代風在藍軌上用白色、在灰軌上用外觀推導之次要色；Aqua 風則一律取對比色。
  ///
  /// 兩個標記皆以 `NSBezierPath` 向量繪製、**不走文字**，故不涉 `.kern` 之調整；
  /// 日後若改用 `NSAttributedString` 畫全形符號，務必手動加 `.kern = 0`（與 NSLabel 同例）。
  private func drawStateMarker(in trackRect: NSRect, knobRect: NSRect, gapBase: CGFloat) {
    let markerColor: NSColor = isOn ? .white : AKDrawingSupport.stateMarkerColor(for: self)
    let centerY = trackRect.midY
    let gap = Swift.max(3, gapBase.rounded())
    if isOn {
      let barWidth: CGFloat = 2.5
      let barHeight = (trackRect.height * 0.42).rounded()
      let barX = Swift.max(trackRect.minX + 3, knobRect.minX - gap - barWidth)
      let barRect = NSRect(x: barX, y: centerY - barHeight / 2, width: barWidth, height: barHeight)
      markerColor.setFill()
      NSBezierPath(roundedRect: barRect, xRadius: barWidth / 2, yRadius: barWidth / 2).fill()
    } else {
      let diameter = (trackRect.height * 0.34).rounded()
      let circleX = Swift.min(trackRect.maxX - 3 - diameter, knobRect.maxX + gap)
      let circleRect = NSRect(x: circleX, y: centerY - diameter / 2, width: diameter, height: diameter)
      let circle = NSBezierPath(ovalIn: circleRect)
      circle.lineWidth = 1.4
      markerColor.setStroke()
      circle.stroke()
    }
  }

  private func refreshAccessibilityRole() {
    if #unavailable(macOS 10.10) {
      return
    } else {
      applyAccessibilityRole(.checkBox, value: isOn ? 1 : 0, enabled: isEnabled)
    }
  }
}
