// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit

// MARK: - AKButton

/// 自繪邊框之 `NSButton` 子類：控制項本體仍是 `NSButton`（target/action、keyEquivalent、
/// 無障礙、tracking 全免費），但 `isBordered` 關掉、外框自己畫。
///
/// 何以如此：原生 `NSButton` 之 AttributeGraph 開銷集中在 cell／bezel 這一層
/// （P387 實測：有邊框每顆 ~29.5K AG，無邊框 ~1K）；自繪外框可把這一層換掉。
///
/// 兩種畫風：
/// - macOS 10.10 以後：無描邊、圓角 5pt，面為半透明灰（14.0 起取 `secondarySystemFill`，
///   按下再疊 `systemFill`；更早版本以同值之明確 alpha 畫），僅在視窗為 key 時才上強調色。
/// - macOS 10.9：Aqua 之 gloss 漸層（色停取樣自 Quaqua 之 `Button.borders.png`），
///   圓角 5pt、上緣白色高光、外緣深色描邊、按下時整體壓暗。
open class AKButton: NSButton {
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

  public enum Style {
    case flat
    case aqua
  }

  /// 測試與離屏預覽之覆寫；正式路徑不得設定。
  nonisolated(unsafe) public static var styleOverride: Style?

  /// 依系統版本決定畫風。
  public static var defaultStyle: Style {
    if let override = styleOverride { return override }
    if #unavailable(macOS 10.10) {
      return .aqua
    } else {
      return .flat
    }
  }

  override public var isEnabled: Bool {
    didSet { needsDisplay = true }
  }

  override public var title: String {
    didSet {
      invalidateIntrinsicContentSize()
      needsDisplay = true
    }
  }

  override public var font: NSFont? {
    didSet {
      invalidateIntrinsicContentSize()
      needsDisplay = true
    }
  }

  override public var intrinsicContentSize: NSSize {
    if isTransparent { return .zero }
    let resolvedFont = font ?? NSFont.systemFont(ofSize: 12)
    let titleWidth = (title as NSString).size(withAttributes: [.font: resolvedFont]).width
    let lineHeight = ceil(resolvedFont.boundingRectForFont.height)
    if bezelStyle == .inline {
      return NSSize(width: ceil(titleWidth) + 2, height: lineHeight + 2)
    }
    // 10.9 之推鈕高度固定：regular 22、small 19、mini 17；不可隨字高漲。
    let height: CGFloat = switch cell?.controlSize ?? .regular {
    case .small: 19
    case .mini: 17
    default: 22
    }
    return NSSize(width: ceil(titleWidth) + 24, height: height)
  }

  /// 畫風；預設依系統版本決定，測試與離屏預覽可覆寫。
  public var style: Style = AKButton.defaultStyle {
    didSet { needsDisplay = true }
  }

  public var previewPressed: Bool? {
    didSet { needsDisplay = true }
  }

  override public func highlight(_ flag: Bool) {
    super.highlight(flag)
    needsDisplay = true
  }

  override public func mouseDown(with event: NSEvent) {
    isMouseDown = true
    needsDisplay = true
    displayIfNeeded()
    super.mouseDown(with: event)
    isMouseDown = false
    needsDisplay = true
  }

  override public func draw(_ dirtyRect: NSRect) {
    // 透明按鈕（純鍵等綁定用）不畫任何東西。
    if isTransparent { return }
    // 內聯（link 樣式）按鈕不畫外框，只畫標題。
    if bezelStyle == .inline {
      drawTitle(link: true)
      return
    }
    switch style {
    case .flat:
      drawFlatBezel()
    case .aqua:
      drawAquaBezel()
    }
    drawTitle()
  }

  override public func drawFocusRingMask() {
    AKDrawingSupport.drawFocusRingMask(
      in: bounds,
      cornerRadius: style == .aqua ? Self.aquaCornerRadius : min(5, floor(bounds.height * 0.23))
    )
  }

  // MARK: Private

  private static let aquaGrayStops: [(NSColor, CGFloat)] = [
    (NSColor(calibratedWhite: 1.000, alpha: 1), 0.00),
    (NSColor(calibratedWhite: 0.965, alpha: 1), 0.25),
    (NSColor(calibratedWhite: 0.945, alpha: 1), 0.50),
    (NSColor(calibratedWhite: 0.940, alpha: 1), 0.75),
    (NSColor(calibratedWhite: 0.955, alpha: 1), 1.00),
  ]

  private static let aquaGrayPressedStops: [(NSColor, CGFloat)] = [
    (NSColor(calibratedWhite: 0.850, alpha: 1), 0.00),
    (NSColor(calibratedWhite: 0.800, alpha: 1), 0.13),
    (NSColor(calibratedWhite: 0.760, alpha: 1), 0.26),
    (NSColor(calibratedWhite: 0.700, alpha: 1), 0.39),
    (NSColor(calibratedWhite: 0.660, alpha: 1), 0.42),
    (NSColor(calibratedWhite: 0.650, alpha: 1), 0.45),
    (NSColor(calibratedWhite: 0.700, alpha: 1), 0.58),
    (NSColor(calibratedWhite: 0.750, alpha: 1), 0.71),
    (NSColor(calibratedWhite: 0.800, alpha: 1), 0.84),
    (NSColor(calibratedWhite: 0.830, alpha: 1), 1.00),
  ]

  private static let aquaBlueStops: [(NSColor, CGFloat)] = [
    (NSColor(calibratedRed: 0.784, green: 0.902, blue: 0.988, alpha: 1), 0.00),
    (NSColor(calibratedRed: 0.608, green: 0.851, blue: 0.996, alpha: 1), 0.13),
    (NSColor(calibratedRed: 0.502, green: 0.804, blue: 0.988, alpha: 1), 0.26),
    (NSColor(calibratedRed: 0.314, green: 0.745, blue: 0.984, alpha: 1), 0.39),
    (NSColor(calibratedRed: 0.141, green: 0.694, blue: 0.988, alpha: 1), 0.42),
    (NSColor(calibratedRed: 0.051, green: 0.671, blue: 0.973, alpha: 1), 0.45),
    (NSColor(calibratedRed: 0.161, green: 0.706, blue: 0.988, alpha: 1), 0.58),
    (NSColor(calibratedRed: 0.373, green: 0.761, blue: 0.996, alpha: 1), 0.71),
    (NSColor(calibratedRed: 0.502, green: 0.812, blue: 0.984, alpha: 1), 0.84),
    (NSColor(calibratedRed: 0.533, green: 0.859, blue: 0.996, alpha: 1), 1.00),
  ]

  private static let aquaBluePressedStops: [(NSColor, CGFloat)] = [
    (NSColor(calibratedRed: 0.620, green: 0.780, blue: 0.930, alpha: 1), 0.00),
    (NSColor(calibratedRed: 0.480, green: 0.700, blue: 0.900, alpha: 1), 0.13),
    (NSColor(calibratedRed: 0.400, green: 0.660, blue: 0.900, alpha: 1), 0.26),
    (NSColor(calibratedRed: 0.250, green: 0.610, blue: 0.900, alpha: 1), 0.39),
    (NSColor(calibratedRed: 0.100, green: 0.560, blue: 0.900, alpha: 1), 0.42),
    (NSColor(calibratedRed: 0.040, green: 0.540, blue: 0.900, alpha: 1), 0.45),
    (NSColor(calibratedRed: 0.120, green: 0.570, blue: 0.920, alpha: 1), 0.58),
    (NSColor(calibratedRed: 0.300, green: 0.630, blue: 0.950, alpha: 1), 0.71),
    (NSColor(calibratedRed: 0.440, green: 0.710, blue: 0.950, alpha: 1), 0.84),
    (NSColor(calibratedRed: 0.520, green: 0.800, blue: 0.960, alpha: 1), 1.00),
  ]

  /// 10.9 Aqua 按鈕之圓角。
  private static let aquaCornerRadius: CGFloat = 5

  /// 測試與離屏預覽之「按下」覆寫；正式路徑不得設定。
  private var isMouseDown = false

  private var isPressed: Bool {
    if let previewPressed { return previewPressed }
    if isMouseDown { return true }
    if #unavailable(macOS 10.10) {
      return false
    } else {
      return isHighlighted
    }
  }

  private var isDefaultButton: Bool { keyEquivalent == "\r" }

  /// 是否以強調色為面：僅 10.10+ 之強調鈕、且視窗為 key 時（與原生 `NSButton` 同）。
  private var usesAccentFill: Bool {
    style == .flat && isDefaultButton && isEnabled && (window?.isKeyWindow ?? true)
  }

  private func commonInit() {
    isBordered = false
    bezelStyle = .regularSquare
    focusRingType = .none
    // 10.9 之 systemFont 會自行解析到 `.LucidaGrandeUI`（10.7–10.8 不同），故不寫死字族；
    // probe 若要重現 10.9 之外觀，再另外指定 "Lucida Grande"。
    if style == .aqua {
      font = .systemFont(ofSize: 13)
    } else {
      font = .systemFont(ofSize: 12)
    }
  }

  /// 自繪標題：預設按鈕（accent 底）用白字，其餘用 labelColor；按下時下移 1pt。
  private func drawTitle(link: Bool = false) {
    let title = title
    guard !title.isEmpty else { return }
    let paragraph = NSMutableParagraphStyle()
    paragraph.alignment = .center
    paragraph.lineBreakMode = .byTruncatingTail
    let color: NSColor
    if link, isEnabled {
      if #unavailable(macOS 10.14) {
        color = AKDrawingSupport.accentColor
      } else {
        color = contentTintColor ?? AKDrawingSupport.accentColor
      }
    } else if !isEnabled {
      // 停用態用 `disabledControlTextColor`：10.0+ 即有，且其 alpha（實測 0.247）正是
      // macOS 27 原生停用鈕所用；`secondaryLabelColor`（0.498）會深一倍。
      color = AKDrawingSupport.disabledTextColor
    } else if usesAccentFill {
      // 10.10+ 之強調鈕（強調色面）用白字；其餘（含按下態之灰面）用標籤色。
      color = .white
    } else {
      color = AKDrawingSupport.primaryTextColor
    }
    // 10.9 Aqua 之按鈕標題一律 regular（強調鈕亦同；先前試過 bold，實測偏厚）。
    let resolvedFont = font ?? NSFont.systemFont(ofSize: 12)
    let attributes: [NSAttributedString.Key: Any] = [
      .font: resolvedFont,
      .foregroundColor: color,
      .paragraphStyle: paragraph,
      .kern: 0,
    ]
    let attributed = NSAttributedString(string: title, attributes: attributes)
    NSGraphicsContext.saveGraphicsState()
    if style == .aqua, isEnabled, !link {
      let glow = NSShadow()
      glow.shadowColor = NSColor.white.withAlphaComponent(0.9)
      glow.shadowBlurRadius = 2
      glow.shadowOffset = NSSize(width: 0, height: -1)
      glow.set()
    }
    let height = attributed.boundingRect(
      with: NSSize(width: bounds.width, height: .greatestFiniteMagnitude),
      options: [.usesLineFragmentOrigin, .usesFontLeading]
    ).height
    // 10.9 Aqua 之按下態標題會下沉 1pt；10.10+ 之新式按鈕不下沉。
    let offset: CGFloat = (style == .aqua && isPressed) ? -1 : 0
    let horizontalInset: CGFloat = link ? 0 : 4
    let rect = NSRect(
      x: horizontalInset,
      y: floor((bounds.height - height) / 2) + offset,
      width: bounds.width - horizontalInset * 2,
      height: ceil(height) + 1
    )
    attributed.draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading])
    NSGraphicsContext.restoreGraphicsState()
  }

  /// 10.10+ 之純色按鈕：照 macOS 26 之 `NSButton`——無描邊、圓角 5（22pt 高）、半透明灰面；
  /// 按下時面變深（暗色外觀則變亮），停用時更淡。強調鈕只在視窗為 key 時才上強調色，
  /// 否則與一般鈕同面（與原生 `NSButton` 一致）。
  private func drawFlatBezel() {
    let radius = min(5, floor(bounds.height * 0.23))
    let path = NSBezierPath(
      roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
      xRadius: radius,
      yRadius: radius
    )
    if usesAccentFill {
      let accent = AKDrawingSupport.accentColor
      if isPressed {
        // 原生之強調鈕按下態：亮色外觀變深、暗色外觀變亮（實測 #006EE6 / #1987FF）。
        var isDarkAppearance = false
        if #unavailable(macOS 10.14) {
          isDarkAppearance = false
        } else {
          isDarkAppearance = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        }
        let towards: NSColor = isDarkAppearance ? .white : .black
        (accent.blended(withFraction: 0.10, of: towards) ?? accent)
          .setFill()
      } else {
        accent.setFill()
      }
      path.fill()
      return
    }
    #if compiler(>=6.0)
      if #available(macOS 14.0, *) {
        drawSystemFillFace(in: path)
        return
      }
    #endif
    AKDrawingSupport.flatButtonFaceColor(for: self, pressed: isPressed, isEnabled: isEnabled).setFill()
    path.fill()
  }

  #if compiler(>=6.0)
    /// 以系統的 fill 階層畫面：14.0 起 `secondarySystemFill` 即為正常面（0.078）、
    /// 按下再疊一層 `systemFill`（合成 0.168）、停用則以 0.5 的 context alpha 減半（0.039）。
    /// 以 `#if compiler(>=6.0)` 隔開：5.10 工具鏈之 macOS 14 SDK 尚未提供這組 Swift 名稱。
    @available(macOS 14.0, *)
    private func drawSystemFillFace(in path: NSBezierPath) {
      NSGraphicsContext.saveGraphicsState()
      defer { NSGraphicsContext.restoreGraphicsState() }
      if !isEnabled {
        NSGraphicsContext.current?.cgContext.setAlpha(0.5)
        NSColor.secondarySystemFill.setFill()
        path.fill()
        return
      }
      NSColor.secondarySystemFill.setFill()
      path.fill()
      guard isPressed else { return }
      NSColor.systemFill.setFill()
      path.fill()
    }
  #endif

  private func drawAquaBezel() {
    let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
    let path = NSBezierPath(
      roundedRect: rect,
      xRadius: Self.aquaCornerRadius,
      yRadius: Self.aquaCornerRadius
    )
    let stops: [(NSColor, CGFloat)] = switch (isDefaultButton, isPressed) {
    case (true, false): Self.aquaBlueStops
    case (true, true): Self.aquaBluePressedStops
    case (false, false): Self.aquaGrayStops
    case (false, true): Self.aquaGrayPressedStops
    }
    let colors = stops.map { color, location in
      (desaturate(color, factor: 1, disabled: !isEnabled), location)
    }
    if let gradient = NSGradient(
      colors: colors.map(\.0),
      atLocations: colors.map(\.1),
      colorSpace: .deviceRGB
    ) {
      // 先夾在路徑內填滿，再描邊；不可先鋪一層淺色底，否則邊緣會透出一圈亮內框。
      NSGraphicsContext.saveGraphicsState()
      path.addClip()
      // 角度 90：色停 0.0 在最上緣、1.0 在最下緣（與 Aqua 之 gloss 同向）。
      gradient.draw(in: bounds, angle: 90)
      NSGraphicsContext.restoreGraphicsState()
    }
    // 外緣 1pt 外圍陰影（10.9 Aqua 之浮起感）＋深色描邊。
    if isEnabled {
      drawInnerGlow(in: path)
    }
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.38)
    shadow.shadowBlurRadius = 1
    shadow.shadowOffset = .zero
    shadow.set()
    NSColor.black.withAlphaComponent(isEnabled ? 0.30 : 0.16).setStroke()
    path.lineWidth = 1
    path.stroke()
    NSGraphicsContext.restoreGraphicsState()
  }

  /// 內發光：沿邊緣一圈、上下端較強、中段較弱的白色環。
  private func drawInnerGlow(in path: NSBezierPath) {
    let width: CGFloat = 2
    let inset: CGFloat = 0.5 + width
    let innerRect = bounds.insetBy(dx: inset, dy: inset)
    guard innerRect.width > 2, innerRect.height > 2 else { return }
    let innerRadius = max(0, Self.aquaCornerRadius - width)
    let inner = NSBezierPath(
      roundedRect: innerRect,
      xRadius: innerRadius,
      yRadius: innerRadius
    )
    let ring = NSBezierPath()
    ring.append(path)
    ring.append(inner)
    ring.windingRule = .evenOdd
    NSGraphicsContext.saveGraphicsState()
    ring.addClip()
    if let gradient = NSGradient(
      colors: [
        NSColor.white.withAlphaComponent(0.45),
        NSColor.white.withAlphaComponent(0.0),
        NSColor.white.withAlphaComponent(0.0),
        NSColor.white.withAlphaComponent(0.45),
      ],
      atLocations: [0, 0.34, 0.66, 1],
      colorSpace: .deviceRGB
    ) {
      gradient.draw(in: bounds, angle: 90)
    }
    NSGraphicsContext.restoreGraphicsState()
  }

  /// 依 `isPressed`／`isEnabled` 調整色相與明度。
  private func desaturate(_ color: NSColor, factor: CGFloat, disabled: Bool) -> NSColor {
    guard let rgb = color.usingColorSpace(.deviceRGB) else { return color }
    if disabled {
      // 停用態：以不透明的淡化色呈現（避免半透明疊出亮邊）。
      let blend: CGFloat = 0.55
      return NSColor(
        calibratedRed: rgb.redComponent + (1 - rgb.redComponent) * blend,
        green: rgb.greenComponent + (1 - rgb.greenComponent) * blend,
        blue: rgb.blueComponent + (1 - rgb.blueComponent) * blend,
        alpha: 1
      )
    }
    return NSColor(
      calibratedRed: rgb.redComponent * factor,
      green: rgb.greenComponent * factor,
      blue: rgb.blueComponent * factor,
      alpha: 1
    )
  }
}
