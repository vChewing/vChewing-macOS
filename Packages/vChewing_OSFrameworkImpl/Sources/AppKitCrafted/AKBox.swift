// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit

// MARK: - AKBox

/// 自繪之區塊外框，取代 `NSBox`（後者每顆約 14.6KB AG）。
///
/// 10.10+ 之樣式：無邊框之半透明卡片（以 0.031 之黑／白疊在底色上，隨明暗外觀換色）。
/// 10.9 之 Aqua 樣式：淺灰面、半點寬之髮絲邊（上緣最深），四緣各有短內陰影；
/// 視窗為 key 時上緣陰影加深（實測 193 → 170），非 key 時回淺。
open class AKBox: NSView {
  // MARK: Open

  override open var isFlipped: Bool { true }

  override open var intrinsicContentSize: NSSize {
    let inner = contentView?.fittingSize ?? .zero
    return NSSize(
      width: inner.width + contentViewMargins.width * 2,
      height: inner.height + contentViewMargins.height * 2 + titleRect.height
    )
  }

  /// 測試與離屏預覽之覆寫；正式路徑不得設定。
  open var keyStateOverride: Bool?

  open var title: String = "" {
    didSet { needsDisplay = true }
  }

  open var contentView: NSView? {
    didSet {
      oldValue?.removeFromSuperview()
      guard let contentView else { return }
      addSubview(contentView)
      needsLayout = true
    }
  }

  open var contentViewMargins = NSSize(width: 5, height: 5) {
    didSet { needsLayout = true }
  }

  /// 標題區；本專案之區塊皆無標題，故回傳空矩形。
  open var titleRect: NSRect {
    guard !title.isEmpty else { return .zero }
    return NSRect(x: 0, y: 0, width: bounds.width, height: 17)
  }

  override open func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    let center = NotificationCenter.default
    center.removeObserver(self)
    guard window != nil else { return }
    for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
      center.addObserver(self, selector: #selector(keyStateChanged), name: name, object: window)
    }
  }

  override open func layout() {
    super.layout()
    guard let contentView else { return }
    let rect = NSRect(
      x: contentViewMargins.width,
      y: contentViewMargins.height + titleRect.height,
      width: max(0, bounds.width - contentViewMargins.width * 2),
      height: max(0, bounds.height - contentViewMargins.height * 2 - titleRect.height)
    )
    contentView.frame = rect
  }

  override open func draw(_ dirtyRect: NSRect) {
    let style = AKButton.defaultStyle
    let path = NSBezierPath(
      roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
      xRadius: style == .aqua ? 4 : 6,
      yRadius: style == .aqua ? 4 : 6
    )
    switch style {
    case .flat:
      flatFaceColor.setFill()
      path.fill()
    case .aqua:
      // 10.9 之 Aqua 區塊：淺灰面（#E4E4E4）＋ 半點寬之髮絲邊（上緣最深 #C1C1C1、左右 #CA、下緣 #CF），
      // 上緣再疊 2pt 之短內陰影。四緣不對稱是 Aqua 原樣，勿一體套用。
      let face = NSBezierPath(roundedRect: bounds, xRadius: 4, yRadius: 4)
      NSColor(deviceWhite: 228.0 / 255, alpha: 1).setFill()
      face.fill()
      NSGraphicsContext.saveGraphicsState()
      // 髮絲邊：0.5pt（2x 下恰為 1 裝置像素），整圈 0.12，上緣再補 0.037。
      let border = NSBezierPath(
        roundedRect: bounds.insetBy(dx: 0.25, dy: 0.25),
        xRadius: 4,
        yRadius: 4
      )
      border.lineWidth = 0.5
      NSColor.black.withAlphaComponent(0.105 * Self.aquaShadowScale).setStroke()
      border.stroke()
      // 視窗是否 key 會改變 Aqua 內陰影的深淺：非 key 時上緣約 193、key 時約 170（10.9 實測）。
      let isKeyWindow = keyStateOverride ?? (window?.isKeyWindow ?? true)
      let topLine = NSBezierPath()
      topLine.move(to: NSPoint(x: 4, y: 0.25))
      topLine.line(to: NSPoint(x: max(4, bounds.width - 4), y: 0.25))
      topLine.lineWidth = 0.5
      NSColor.black.withAlphaComponent((isKeyWindow ? 0.10 : 0.032) * Self.aquaShadowScale).setStroke()
      topLine.stroke()
      // 左右與下緣各補一道 1px 之淡內陰影（上緣另有較長之漸層，故排除之上段）。
      NSGraphicsContext.saveGraphicsState()
      NSBezierPath(rect: NSRect(x: 0, y: 3, width: bounds.width, height: max(0, bounds.height - 3))).addClip()
      let sideBand = NSBezierPath(
        roundedRect: bounds.insetBy(dx: 1.0, dy: 1.0),
        xRadius: 3,
        yRadius: 3
      )
      sideBand.lineWidth = 0.5
      NSColor.black.withAlphaComponent(0.04 * Self.aquaShadowScale).setStroke()
      sideBand.stroke()
      NSGraphicsContext.restoreGraphicsState()
      // 上緣短內陰影：自髮絲邊以下 2pt 內衰減至 0；只作用於上緣（左右下三緣僅留髮絲邊）。
      let depth: CGFloat = 2.0
      face.addClip()
      NSBezierPath(rect: NSRect(x: 0, y: 0, width: bounds.width, height: depth + 1)).addClip()
      let bands = 5
      for index in 0 ..< bands {
        let t = CGFloat(index) / CGFloat(bands - 1)
        let inset = 0.5 + t * depth
        let band = NSBezierPath(
          roundedRect: bounds.insetBy(dx: inset, dy: inset),
          xRadius: max(0, 4 - inset),
          yRadius: max(0, 4 - inset)
        )
        band.lineWidth = 0.5
        NSColor.black.withAlphaComponent((isKeyWindow ? 0.13 : 0.075) * Self.aquaShadowScale * pow(1 - t, 1.5))
          .setStroke()
        band.stroke()
      }
      NSGraphicsContext.restoreGraphicsState()
    }
  }

  // MARK: Private

  /// 10.9 Aqua 陰影之整體倍率（1.0＝依實機量測值；事主觀感偏淺，故加成）。
  private static let aquaShadowScale: CGFloat = 2.0

  private var flatFaceColor: NSColor {
    var isDark = false
    if #unavailable(macOS 10.14) {
      isDark = false
    } else {
      isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }
    return (isDark ? NSColor.white : NSColor.black).withAlphaComponent(0.031)
  }

  @objc
  private func keyStateChanged() {
    needsDisplay = true
  }
}
