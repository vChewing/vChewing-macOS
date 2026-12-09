// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit

// MARK: - AKBox

/// 自繪之區塊外框，取代 `NSBox`（後者每顆約 14.6KB AG）。
///
/// 10.10+ 之樣式：無邊框之半透明卡片（以 0.031 之黑／白疊在底色上，隨明暗外觀換色）。
///
/// 10.9 之 Aqua 樣式：`NSBox` 自己不畫框——`-[NSBox drawRect:]` 只把 `bounds` 轉給
/// `_DrawThemeBox`，後者組 `kCUIWidgetKey = kCUIWidgetFrameGroupBox`（另有 `kCUIIsFlippedKey`）
/// 再交 `-[NSAppearance _drawInRect:context:options:inView:]` 由 CoreUI 畫。
/// 對應之美術為 `ArtFile.bin` 之 `groupbox.primary`（34×34、列切片 7/18/9、行切片 8/18/8）：
/// 面為黑 9/255（3.5%）、四緣有約 2pt 之柔內陰影（邊緣 49/255 → 5 裝置像素後 10/255）。
/// `groupbox.primary`、`groupbox.secondary`、`groupbox.inactive` 三者在 10.9 逐位元組相同，
/// 故本類別不再區分視窗 key 狀態；`groupbox.opaque.*` 只差在面為透明（由 `NSBox` 自填底色），
/// 本專案之區塊皆非不透明，故不處理。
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
    switch AKButton.defaultStyle {
    case .flat:
      flatFaceColor.setFill()
      NSBezierPath(
        roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
        xRadius: 6,
        yRadius: 6
      ).fill()
    case .aqua:
      drawAquaBox()
    }
  }

  // MARK: Private

  /// 10.9 之 `groupbox` 於四緣之柔內陰影，以三圈 1pt 描邊疊出（不倚賴 `NSShadow`：
  /// 內陰影法在 flipped 視圖內實測落不進裁切區）。三圈之累積 alpha 依次為
  /// 0.17／0.087／0.049，對應美術邊緣 46–49/255 起、至第 3 圈回到面之 9/255。
  private static let aquaRingAlphas: [CGFloat] = [0.14, 0.055, 0.016]
  private static let aquaTopEdgeAlpha: CGFloat = 0.05
  private static let aquaFaceAlpha: CGFloat = 9.0 / 255
  private static let aquaCornerRadius: CGFloat = 4

  private var flatFaceColor: NSColor {
    var isDark = false
    if #unavailable(macOS 10.14) {
      isDark = false
    } else {
      isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }
    return (isDark ? NSColor.white : NSColor.black).withAlphaComponent(0.031)
  }

  private func drawAquaBox() {
    let radius = Self.aquaCornerRadius
    let path = NSBezierPath(
      roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
      xRadius: radius,
      yRadius: radius
    )
    // 面：黑 9/255。半透明是刻意的——CoreUI 之美術即為半透明疊層，會隨底色自動深淺。
    NSColor.black.withAlphaComponent(Self.aquaFaceAlpha).setFill()
    path.fill()
    // 三圈內陰影。
    for (index, alpha) in Self.aquaRingAlphas.enumerated() {
      let inset = 0.5 + CGFloat(index)
      let ring = NSBezierPath(
        roundedRect: bounds.insetBy(dx: inset, dy: inset),
        xRadius: max(0, radius - CGFloat(index + 1)),
        yRadius: max(0, radius - CGFloat(index + 1))
      )
      ring.lineWidth = 1
      NSColor.black.withAlphaComponent(alpha).setStroke()
      ring.stroke()
    }
    // 上緣再補一道：美術之上緣較左右兩緣深約 0.04。
    let topEdge = NSBezierPath()
    topEdge.move(to: NSPoint(x: radius + 0.5, y: 0.5))
    topEdge.line(to: NSPoint(x: max(radius + 0.5, bounds.width - radius - 0.5), y: 0.5))
    topEdge.lineWidth = 1
    NSColor.black.withAlphaComponent(Self.aquaTopEdgeAlpha).setStroke()
    topEdge.stroke()
  }
}
