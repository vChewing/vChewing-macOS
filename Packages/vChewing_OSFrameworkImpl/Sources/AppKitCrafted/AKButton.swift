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
/// - macOS 10.9：照 CoreUI 之 `pushbutton` rendition 重畫（見 `drawAquaBezel()`）。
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

  deinit {
    pulseTimer?.invalidate()
  }

  // MARK: Public

  public enum Style {
    case flat
    case aqua
  }

  /// 測試與離屏預覽之覆寫；正式路徑不得設定。
  nonisolated(unsafe) public static var styleOverride: Style?

  /// 測試與離屏預覽之脈動相位覆寫（0…1）；設定後不啟用計時器。正式路徑不得設定。
  nonisolated(unsafe) public static var previewPulsePhase: CGFloat?

  /// 測試與離屏預覽之「視窗是否為 key」覆寫；正式路徑不得設定。
  ///
  /// 10.9 之預設鈕只在所屬視窗為 key 時才是藍面；非 key 時褪成一般鈕之灰面。
  nonisolated(unsafe) public static var previewWindowIsKey: Bool?

  /// 測試與離屏預覽之背板倍率覆寫；正式路徑不得設定。實際存放處為 `AKDrawingSupport`。
  public static var previewBackingScale: CGFloat? {
    get { AKDrawingSupport.previewBackingScale }
    set { AKDrawingSupport.previewBackingScale = newValue }
  }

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
    didSet {
      needsDisplay = true
      updatePulseTimer()
    }
  }

  override public var keyEquivalent: String {
    didSet { updatePulseTimer() }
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
    // 10.9 之推鈕高度固定：regular 22、small 19、mini 16。
    // 其中鈕面（含上下各 1pt 邊框）佔 21／18／15，最底 1pt 為陰影列——此即 CoreUI 之
    // `pushbutton.*` rendition 於 1x 之實際點陣高度（`ArtFile.bin`）。
    let height: CGFloat = switch cell?.controlSize ?? .regular {
    case .small: 19
    case .mini: 16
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

  override public func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    let center = NotificationCenter.default
    center.removeObserver(self)
    if let window {
      for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
        center.addObserver(self, selector: #selector(windowKeyStateChanged), name: name, object: window)
      }
    }
    updatePulseTimer()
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

  // MARK: Fileprivate

  fileprivate func advancePulse() {
    guard shouldPulse else {
      updatePulseTimer()
      return
    }
    pulsePhase += CGFloat(Self.aquaPulseInterval / Self.aquaPulsePeriod)
    if pulsePhase >= 1 { pulsePhase -= 1 }
    needsDisplay = true
  }

  // MARK: Private

  /// 10.9 Aqua 按鈕之圓角。美術（2x）之角落過渡約 8 個裝置像素，且首列內縮僅約 2 個裝置像素
  /// ——比正圓 r=5 更「方」，故取 4。
  private static let aquaCornerRadius: CGFloat = 4

  /// 鈕面之逐列顏色（上→下）。CoreUI 之 `pushbutton` rendition 於 1x 共 21 列：
  /// 第 0 列與第 20 列為 1pt 邊框，第 1…19 列為鈕面（下列即此 19 列）。
  private static let aquaGrayRows: [UInt32] = [
    0xFF_FFFF, 0xFF_FFFF, 0xFF_FFFF, 0xFF_FFFF, 0xFF_FFFF, 0xFC_FC_FC, 0xFA_FA_FA,
    0xF7_F7F7, 0xF5_F5F5, 0xF3_F3F3, 0xEC_EC_EC, 0xEC_EC_EC, 0xEC_EC_EC, 0xEC_EC_EC,
    0xED_ED_ED, 0xED_ED_ED, 0xED_ED_ED, 0xEF_EFEF, 0xF2_F2F2,
  ]

  private static let aquaGrayPressedRows: [UInt32] = [
    0xE0_E0E0, 0xE0_E0E0, 0xE0_E0E0, 0xE0_E0E0, 0xE0_E0E0, 0xDD_DDDD, 0xDC_DC_DC,
    0xD9_D9D9, 0xD7_D7D7, 0xD5_D5D5, 0xCF_CFCF, 0xCF_CFCF, 0xCF_CFCF, 0xCF_CFCF,
    0xD0_D0D0, 0xD0_D0D0, 0xD0_D0D0, 0xD2_D2D2, 0xD5_D5D5,
  ]

  /// 預設鈕脈動之另一端（`pushbutton.blue.pulsed`，1x 之 19 列）。
  private static let aquaBluePulsedRows: [UInt32] = [
    0xC9_DEF1, 0xB8_D0F1, 0xB0_C9ED, 0xAA_C5ED, 0xA4_C3ED, 0x9F_C0ED, 0x99_BFED,
    0x92_BBED, 0x8D_B8ED, 0x88_B7ED, 0x6D_AAED, 0x71_AFEE, 0x7C_B5F0, 0x86_BBF1,
    0x8F_C1F1, 0x99_C8F1, 0xA3_CEF1, 0xAD_D6F1, 0xB9_DDF1,
  ]

  private static let aquaBlueRows: [UInt32] = [
    0xE4_FAFF, 0xD5_ECFF, 0xCD_E5FA, 0xC7_E2FA, 0xC1_DFFA, 0xBB_DCFA, 0xB5_DAFA,
    0xAE_D7FA, 0xA9_D4FA, 0xA4_D2FA, 0x88_C6FA, 0x8D_CAFB, 0x97_D0FD, 0xA1_D7FE,
    0xAB_DDFE, 0xB5_E4FF, 0xC0_EBFF, 0xCA_F3FF, 0xD4_F9FF,
  ]

  private static let aquaBluePressedRows: [UInt32] = [
    0xBC_D6EF, 0xA3_C1EF, 0x98_B8E9, 0x91_B3E9, 0x8A_B1E9, 0x83_ACE9, 0x7C_ABE9,
    0x73_A7E9, 0x6C_A4E9, 0x67_A1E9, 0x46_93E9, 0x4C_97EA, 0x57_9EEC, 0x64_A7EE,
    0x6F_AEEE, 0x7C_B6EF, 0x89_BFEF, 0x96_C9EF, 0xAB_D4EF,
  ]

  /// 10.9 預設鈕之脈動：實測週期 0.98–1.03 s、曲線符合 `(1 − cos)/2`（見 P388 研究卷）。
  private static let aquaPulsePeriod: TimeInterval = 1.0
  private static let aquaPulseInterval: TimeInterval = 1.0 / 30

  /// 投影參數：模糊 2pt；底部那層下移 0.5pt（2x 下為 1 裝置像素）。
  private static let aquaShadowBlur: CGFloat = 2.0
  private static let aquaShadowOffset: CGFloat = 0.5
  /// 四側環境影之強度（僅 2x；底部那層另計）。
  private static let aquaAmbientShadowAlpha: CGFloat = 0.32
  /// 底部投影之強度。
  private static let aquaBottomShadowAlpha: CGFloat = 0.62

  /// 10.9 推鈕外框之粗細（裝置像素）。
  private static let aquaBorderPixels: CGFloat = 1

  /// 測試與離屏預覽之「按下」覆寫；正式路徑不得設定。
  private var isMouseDown = false

  /// 脈動相位（0…1）：僅 aqua 之預設鈕會推進。
  private var pulsePhase: CGFloat = 0
  nonisolated(unsafe) private var pulseTimer: Timer?
  private let pulseDriver = AquaPulseDriver()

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

  /// 所屬視窗是否為 key（10.9 之預設鈕以此決定藍／灰）。
  private var isWindowKey: Bool {
    Self.previewWindowIsKey ?? (window?.isKeyWindow ?? true)
  }

  /// 是否以強調色為面：僅 10.10+ 之強調鈕、且視窗為 key 時（與原生 `NSButton` 同）。
  private var usesAccentFill: Bool {
    style == .flat && isDefaultButton && isEnabled && (window?.isKeyWindow ?? true)
  }

  /// 是否應推進脈動：aqua 之預設鈕、啟用中、且所屬視窗為 key；離屏預覽改以相位覆寫。
  private var shouldPulse: Bool {
    guard style == .aqua, isDefaultButton, isEnabled, Self.previewPulsePhase == nil else { return false }
    return isWindowKey
  }

  /// 鈕面四周之投影留白（points）：1x 僅底部 1px；2x 上／左／右各 1px、底部 3px。
  private var aquaShadowMargins: (top: CGFloat, left: CGFloat, right: CGFloat, bottom: CGFloat) {
    let pixel = 1 / backingScale
    if backingScale <= 1 { return (0, 0, 0, pixel) }
    return (pixel, pixel, pixel, pixel * 3)
  }

  private var backingScale: CGFloat {
    AKDrawingSupport.backingScale(for: self)
  }

  private static func pulseFraction(phase: CGFloat) -> CGFloat {
    let clamped = Self.previewPulsePhase ?? phase
    return (1 - cos(2 * .pi * clamped)) / 2
  }

  private static func aquaSampledColor(rows: [UInt32], at position: CGFloat, alpha: CGFloat) -> NSColor {
    let clamped = min(max(position, 0), CGFloat(rows.count - 1))
    let lower = Int(clamped.rounded(.down))
    let upper = min(rows.count - 1, lower + 1)
    let fraction = clamped - CGFloat(lower)
    let start = aquaColor(hex: rows[lower], alpha: 1)
    let end = aquaColor(hex: rows[upper], alpha: 1)
    let blended = start.blended(withFraction: fraction, of: end) ?? start
    return blended.withAlphaComponent(alpha)
  }

  /// 美術之數值為裝置 RGB 之直接取樣，故一律以 `deviceRed:` 組色——
  /// 走 `calibratedRed:` 會被 generic→device 之色彩轉換偏移（實測 #ECECEC 會變成 #F0F0F0）。
  private static func aquaColor(hex: UInt32, alpha: CGFloat) -> NSColor {
    NSColor(
      deviceRed: CGFloat((hex >> 16) & 0xFF) / 255,
      green: CGFloat((hex >> 8) & 0xFF) / 255,
      blue: CGFloat(hex & 0xFF) / 255,
      alpha: alpha
    )
  }

  private func commonInit() {
    isBordered = false
    bezelStyle = .regularSquare
    focusRingType = .none
    // 10.9 之 systemFont 會自行解析到 `.LucidaGrandeUI`（10.7–10.8 不同），故不寫死字族；
    // probe 若要重現 10.9 之外觀，再另外指定 "Lucida Grande"。
    //
    // 字級兩種畫風皆取 12pt：10.9 之原生推鈕本是 13pt，但本設定介面其餘控制項（文字欄、
    // 下拉、combo box）皆 12pt，Aqua 鈕若用 13pt 會在全表單裡明顯偏大（P388 實機回報）。
    font = .systemFont(ofSize: 12)
  }

  /// 自繪標題：預設按鈕（accent 底）用白字，其餘用 labelColor；按下時下移 1pt。
  ///
  /// 10.9 之推鈕標題無陰影：10.4 以前那圈白色外發光並不在 `pushbutton` 之美術裡，
  /// 而 `-[NSButtonCell _configureAndDrawTitleWithRect:cellFrame:controlView:]` 對標準推鈕
  /// 也只走一般字串描繪（蝕刻／浮雕字另有 `_drawEtchingOrEmbossingTitle:rect:inView:`，
  /// 僅供 textured 系列）。故此處不設 `NSShadow`。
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
      // 10.10+ 之強調鈕用白字；10.9 之預設鈕**不用**——該系統之預設鈕標題與一般鈕同為深色。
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
    let height = attributed.boundingRect(
      with: NSSize(width: bounds.width, height: .greatestFiniteMagnitude),
      options: [.usesLineFragmentOrigin, .usesFontLeading]
    ).height
    // 10.9 之鈕面下方留白供投影，故標題在鈕面內置中；按下態**不**位移（10.9 之按鈕不下沉）。
    // 字級統一為 12pt 之後，先前的「依上下留白差上移 1pt」已不需要（P388 實機複驗）。
    let boxHeight = style == .aqua ? max(0, bounds.height - 1) : bounds.height
    let offset: CGFloat = 0
    let horizontalInset: CGFloat = link ? 0 : 4
    let rect = NSRect(
      x: horizontalInset,
      y: floor((boxHeight - height) / 2) + offset,
      width: bounds.width - horizontalInset * 2,
      height: ceil(height) + 1
    )
    attributed.draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading])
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

  /// 10.9 Aqua 之推鈕：照 CoreUI `pushbutton` rendition 之量測值重畫。
  ///
  /// - 幾何：cell 高 22／19／16，其中鈕面佔 21／18／15，餘下的 margin 供投影。
  ///   1x 只在底部留 1px；2x 四周各留 1px（美術之投影即繞著鈕面一圈，底部較重）。
  /// - 面：19 列之逐列色（見 `aquaGrayRows` 等），上緣近白、中段落到 #ECECEC、下緣回亮。
  /// - 框：一律 1 裝置像素、灰（黑 0.388 疊在鈕面上即成灰）；預設鈕亦同，不隨藍面換色。
  /// - 停用：**同一張**美術以 0.5 alpha 描繪（`pushbutton.clear.disabled` 之內容即為
  ///   `pushbutton.clear` 之前乘 0.5——面與框皆同比例淡化）；預設鈕停用時亦改用此灰面。
  private func drawAquaBezel() {
    let margins = aquaShadowMargins
    // NSButton 於 10.9 與現行系統皆為 flipped，故 y = 0 即上緣。
    let bezel = NSRect(
      x: margins.left,
      y: margins.top,
      width: max(1, bounds.width - margins.left - margins.right),
      height: max(1, bounds.height - margins.top - margins.bottom)
    )
    let radius = Self.aquaCornerRadius
    // 10.9 之預設鈕僅在視窗為 key 時才是藍面；非 key 時褪成一般鈕（灰面、灰框）。
    let isBlue = isDefaultButton && isEnabled && isWindowKey
    let dim: CGFloat = isEnabled ? 1 : 0.5
    let rows = switch (isBlue, isPressed) {
    case (true, false): Self.aquaBlueRows
    case (true, true): Self.aquaBluePressedRows
    case (false, false): Self.aquaGrayRows
    case (false, true): Self.aquaGrayPressedRows
    }
    // 預設鈕之脈動：僅在「藍面、未按下」時於 regular↔pulsed 之間內插（相位 0…1）。
    let pulseFraction: CGFloat = (isBlue && !isPressed) ? Self.pulseFraction(phase: pulsePhase) : 0
    let path = NSBezierPath(roundedRect: bezel, xRadius: radius, yRadius: radius)
    // 投影分兩層，皆為鈕面路徑自身之 drop shadow（不畫貼著畫布底邊的黑線）：
    // ① 四側極淡之環境影（上／左／右各 1px 留白）；② 底部較重之投影（僅落在下方留白）。
    // 本視圖為 flipped，故「下方」是 y ≥ bezel.maxY。
    let fill = Self.aquaColor(hex: rows[0], alpha: dim)
    // 1x 之上／左／右沒有留白，環境影只會把底線加深，故僅 2x 才畫。
    if backingScale > 1 {
      drawAquaShadow(
        of: path, fill: fill, alpha: Self.aquaAmbientShadowAlpha * dim,
        blur: Self.aquaShadowBlur, offset: 0, clip: nil
      )
    }
    drawAquaShadow(
      of: path, fill: fill, alpha: Self.aquaBottomShadowAlpha * dim,
      blur: Self.aquaShadowBlur, offset: Self.aquaShadowOffset,
      clip: NSRect(x: 0, y: bezel.maxY, width: bounds.width, height: margins.bottom)
    )
    NSGraphicsContext.saveGraphicsState()
    path.addClip()
    drawAquaFace(
      in: bezel,
      rows: rows,
      pulsedRows: (isBlue && !isPressed) ? Self.aquaBluePulsedRows : nil,
      pulseFraction: pulseFraction,
      dim: dim
    )
    NSGraphicsContext.restoreGraphicsState()

    // 外框以**裝置像素**計：一律 1px（1x 為 1pt、2x 為 0.5pt）。
    let hairline = Self.aquaBorderPixels / backingScale
    if isBlue {
      drawAquaBlueBorder(around: bezel, radius: radius, hairline: hairline)
    } else {
      let border = NSBezierPath(
        roundedRect: bezel.insetBy(dx: hairline / 2, dy: hairline / 2),
        xRadius: radius,
        yRadius: radius
      )
      border.lineWidth = hairline
      NSColor.black.withAlphaComponent(0.388 * dim).setStroke()
      border.stroke()
    }
  }

  /// 預設鈕之外框：上緣偏藍、下緣轉深（美術反解 `#4249A6` → `#393B5A`、α0.855）。
  ///
  /// 以「外框環」裁切後疊縱向漸層實作（`NSBezierPath` 不能直接以漸層描邊）；
  /// 環寬即一裝置像素，與一般鈕之外框同寬。
  private func drawAquaBlueBorder(around bezel: NSRect, radius: CGFloat, hairline: CGFloat) {
    let outer = NSBezierPath(roundedRect: bezel, xRadius: radius, yRadius: radius)
    let inner = NSBezierPath(
      roundedRect: bezel.insetBy(dx: hairline, dy: hairline),
      xRadius: max(0, radius - hairline),
      yRadius: max(0, radius - hairline)
    )
    let ring = NSBezierPath()
    ring.append(outer)
    ring.append(inner)
    ring.windingRule = .evenOdd
    // 兩個倍率之美術框色不同（1x：上 #4249A6、下 #393B5A，α0.851；2x：整圈 #383B59、α0.76）。
    let colors: [(UInt32, CGFloat)] = backingScale <= 1
      ? [(0x42_49A6, 0.851), (0x39_3B5A, 0.851)]
      : [(0x38_3B59, 0.76), (0x38_3B59, 0.76)]
    guard let gradient = NSGradient(
      colors: colors.map { Self.aquaColor(hex: $0.0, alpha: $0.1) },
      atLocations: [0, 1],
      colorSpace: .deviceRGB
    ) else { return }
    NSGraphicsContext.saveGraphicsState()
    ring.addClip()
    gradient.draw(in: bezel, angle: 90)
    NSGraphicsContext.restoreGraphicsState()
  }

  /// 建立或拆除脈動計時器；離開應脈動之狀態即停並將相位歸零（回到 regular 之面）。
  private func updatePulseTimer() {
    if shouldPulse {
      guard pulseTimer == nil else { return }
      pulseDriver.owner = self
      let timer = Timer(
        timeInterval: Self.aquaPulseInterval,
        target: pulseDriver,
        selector: #selector(AquaPulseDriver.tick),
        userInfo: nil,
        repeats: true
      )
      RunLoop.main.add(timer, forMode: .common)
      pulseTimer = timer
    } else {
      pulseTimer?.invalidate()
      pulseTimer = nil
      guard pulsePhase != 0 else { return }
      pulsePhase = 0
      needsDisplay = true
    }
  }

  @objc
  private func windowKeyStateChanged() {
    // key 狀態同時決定「藍面 / 灰面」與脈動，故兩者都要更新。
    needsDisplay = true
    updatePulseTimer()
  }

  private func drawAquaShadow(
    of path: NSBezierPath,
    fill: NSColor,
    alpha: CGFloat,
    blur: CGFloat,
    offset: CGFloat,
    clip: NSRect?
  ) {
    NSGraphicsContext.saveGraphicsState()
    if let clip { NSBezierPath(rect: clip).addClip() }
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(alpha)
    shadow.shadowBlurRadius = blur
    shadow.shadowOffset = NSSize(width: 0, height: offset)
    shadow.set()
    fill.setFill()
    path.fill()
    NSGraphicsContext.restoreGraphicsState()
  }

  /// 逐列鋪鈕面（不用 `NSGradient`）。
  ///
  /// 何以逐列：10.9 之美術本身就是逐列點陣，且 `NSGradient` 於 flipped 視圖內之多色停位置實測會
  /// 偏移約 1pt（以 21 個色停比對 2x 美術時，`#ECECEC` 平台整整晚兩列出現），逐列鋪則與美術
  /// 逐位元組對齊。regular 尺寸下 bandCount 恰為 19，直接取表值、不經插值。
  private func drawAquaFace(
    in bezel: NSRect,
    rows: [UInt32],
    pulsedRows: [UInt32]?,
    pulseFraction: CGFloat,
    dim: CGFloat
  ) {
    let hairline = Self.aquaBorderPixels / backingScale
    let faceTop = bezel.minY + hairline
    let faceHeight = bezel.height - hairline * 2
    guard faceHeight > 0 else { return }
    let bandCount = max(1, Int(faceHeight.rounded()))
    for index in 0 ..< bandCount {
      let position = bandCount == rows.count
        ? CGFloat(index)
        : CGFloat(index) * CGFloat(rows.count - 1) / CGFloat(max(1, bandCount - 1))
      var color = Self.aquaSampledColor(rows: rows, at: position, alpha: dim)
      if let pulsedRows, pulseFraction > 0 {
        let target = Self.aquaSampledColor(rows: pulsedRows, at: position, alpha: dim)
        color = color.blended(withFraction: pulseFraction, of: target) ?? color
      }
      color.setFill()
      NSRect(x: bezel.minX, y: faceTop + CGFloat(index), width: bezel.width, height: 1).fill()
    }
  }
}

// MARK: - AquaPulseDriver

/// 脈動計時器之標靶：以弱參考回呼按鈕，避免 `Timer` 與按鈕互相持有。
private final class AquaPulseDriver: NSObject {
  weak var owner: AKButton?

  @objc
  func tick() {
    owner?.advancePulse()
  }
}
