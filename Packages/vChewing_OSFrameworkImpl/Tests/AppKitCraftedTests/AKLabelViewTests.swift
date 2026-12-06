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
}
