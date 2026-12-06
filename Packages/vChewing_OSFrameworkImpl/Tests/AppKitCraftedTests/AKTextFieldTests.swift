// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit
import Testing

@testable import AppKitCrafted

// MARK: - AKTextFieldTests

@Suite(.serialized)
final class AKTextFieldTests {
  @Test
  func testTextFieldIsBorderlessButEditable() {
    let field = AKTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 22))
    #expect(!field.isBordered)
    #expect(!field.isBezeled)
    #expect(!field.drawsBackground)
    #expect(field.isEditable)
    #expect(field.cell is AKTextFieldCell)
    field.stringValue = "唯音輸入法"
    #expect(field.stringValue == "唯音輸入法")
  }

  @Test
  func testFixedHeightLocksTheIntrinsicHeight() {
    let field = AKTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 22))
    field.cell?.controlSize = .small
    let intrinsicHeight = field.intrinsicContentSize.height
    field.fixedHeight = 22
    #expect(field.intrinsicContentSize.height == 22)
    field.fixedHeight = nil
    #expect(field.intrinsicContentSize.height == intrinsicHeight)
  }

  @Test
  func testCellInsetsTheDrawingRect() {
    let cell = AKTextFieldCell(textCell: "x")
    let rect = cell.drawingRect(forBounds: NSRect(x: 0, y: 0, width: 100, height: 22))
    #expect(rect.minX == 4)
    #expect(rect.width == 92)
  }
}
