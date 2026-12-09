// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit
import OSFrameworkImpl
import Testing

// MARK: - AKManualStackViewTests

/// `AKManualStackView` 以 frame 排版，取代小列上之 `NSStackView`（P390）。
/// 此處釘住三件事：軸向堆疊與邊距、彈性空白吸收剩餘寬度、交叉軸對齊。
@Suite(.serialized)
struct AKManualStackViewTests {
  @Test
  func testVerticalStackLaysOutWithSpacingAndInsets() {
    let first = NSView()
    let second = NSView()
    let stack = AKManualStackView(
      .vertical,
      spacing: 4,
      insets: NSEdgeInsets(top: 2, left: 3, bottom: 2, right: 3)
    )
    stack.addArrangedSubview(first, size: NSSize(width: 100, height: 20))
    stack.addArrangedSubview(second, size: NSSize(width: 80, height: 10))
    #expect(stack.intrinsicContentSize == NSSize(width: 106, height: 38))

    stack.frame = NSRect(x: 0, y: 0, width: 106, height: 38)
    stack.layout()
    #expect(first.frame == NSRect(x: 3, y: 2, width: 100, height: 20))
    #expect(second.frame == NSRect(x: 3, y: 26, width: 80, height: 10))
  }

  @Test
  func testHorizontalFlexibleSpacerAbsorbsSlack() {
    let label = NSView()
    let spacer = NSView()
    let control = NSView()
    let stack = AKManualStackView(.horizontal, spacing: 8)
    stack.addArrangedSubview(label, size: NSSize(width: 100, height: 18))
    stack.addArrangedSubview(spacer, size: NSSize(width: 0, height: 0), flexible: true)
    stack.addArrangedSubview(control, size: NSSize(width: 34, height: 18))
    stack.frame = NSRect(x: 0, y: 0, width: 300, height: 18)
    stack.layout()
    #expect(label.frame.origin.x == 0)
    #expect(control.frame.origin.x == 266)
    #expect(spacer.frame.width == CGFloat(300 - 100 - 34 - 16))
  }

  @Test
  func testCrossAxisAlignmentCentersSmallerView() {
    let tall = NSView()
    let short = NSView()
    let stack = AKManualStackView(.horizontal, spacing: 0)
    stack.crossAlignment = .center
    stack.addArrangedSubview(tall, size: NSSize(width: 10, height: 40))
    stack.addArrangedSubview(short, size: NSSize(width: 10, height: 10))
    stack.frame = NSRect(x: 0, y: 0, width: 20, height: 40)
    stack.layout()
    #expect(short.frame.origin.y == 15)
  }
}
