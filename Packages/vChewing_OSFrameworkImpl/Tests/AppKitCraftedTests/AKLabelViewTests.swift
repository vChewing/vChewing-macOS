// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit
import Testing

@testable import AppKitCrafted

// MARK: - AKLabelViewTests

@Suite(.serialized)
final class AKLabelViewTests {
  @Test
  func testLabelExposesStaticTextAccessibility() {
    let label = AKLabelView(frame: NSRect(x: 0, y: 0, width: 120, height: 20))
    label.attributedStringValue = NSAttributedString(string: "測試字串")
    #expect(label.accessibilityText == "測試字串")
    if #unavailable(macOS 10.10) {
      // 10.9 無 AX API。
    } else {
      #expect(label.accessibilityRole() == .staticText)
      #expect(label.accessibilityLabel() == "測試字串")
      #expect((label.accessibilityValue() as? String) == "測試字串")
    }
  }

  @Test
  func testLabelAccessibilityFollowsTextChanges() {
    let label = AKLabelView(frame: NSRect(x: 0, y: 0, width: 120, height: 20))
    label.attributedStringValue = NSAttributedString(string: "甲")
    label.attributedStringValue = NSAttributedString(string: "乙")
    #expect(label.accessibilityText == "乙")
    if #unavailable(macOS 10.10) {
      // 10.9 無 AX API。
    } else {
      #expect(label.accessibilityLabel() == "乙")
    }
    label.attributedStringValue = .init()
    #expect(label.accessibilityText == nil)
  }

  @Test
  func testLegacyTypeAliasStillResolves() {
    #expect(NSLabelView.self == AKLabelView.self)
  }

  @Test
  func testStringFactoryProducesKernedLabel() {
    let label = "全形（符號）".makeNSLabel()
    #expect(label.attributedStringValue.string == "全形（符號）")
    let kern = label.attributedStringValue.attribute(.kern, at: 0, effectiveRange: nil) as? Int
    #expect(kern == 0)
    if #unavailable(macOS 10.10) {
      // 10.9 無 AX API。
    } else {
      #expect(label.accessibilityLabel() == "全形（符號）")
    }
  }

  @Test
  func testDropShadowIsDrawnBelowTheGlyph() throws {
    let label = AKLabelView(frame: NSRect(x: 0, y: 0, width: 120, height: 120))
    label.attributedStringValue = NSAttributedString(string: "F")
    label.font = NSFont.boldSystemFont(ofSize: 40)
    label.textColor = .white
    label.dropShadowColor = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)

    // 字影係本類自行以 flipped 座標位移 1pt 而畫，與繪製階層無關；仍走真視窗以免漏掉翻轉。
    let window = NSWindow(
      contentRect: label.frame,
      styleMask: [.borderless],
      backing: .buffered,
      defer: false
    )
    window.contentView = label
    window.displayIfNeeded()
    let rep = try #require(label.bitmapImageRepForCachingDisplay(in: label.bounds))
    label.cacheDisplay(in: label.bounds, to: rep)

    var whiteRows: [Int] = []
    var shadowRows: [Int] = []
    for y in 0 ..< rep.pixelsHigh {
      for x in 0 ..< rep.pixelsWide {
        guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
        if color.alphaComponent < 0.5 { continue }
        if color.redComponent > 0.9, color.greenComponent > 0.9, color.blueComponent > 0.9 {
          whiteRows.append(y)
        } else if color.redComponent > 0.8, color.greenComponent < 0.3 {
          shadowRows.append(y)
        }
      }
    }
    let whiteBottom = try #require(whiteRows.max(), "應量得白色字形")
    let shadowBottom = try #require(shadowRows.max(), "`dropShadowColor` 應已畫出字影")
    #expect(shadowBottom > whiteBottom, "字影應落在字形之下方（列序自頂往下）")
  }
}
