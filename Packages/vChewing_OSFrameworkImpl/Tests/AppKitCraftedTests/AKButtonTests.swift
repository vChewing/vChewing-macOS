// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit
import Testing

@testable import AppKitCrafted

// MARK: - AKButtonTests

@Suite(.serialized)
final class AKButtonTests {
  @Test
  func testButtonIsBorderlessAndKeepsItsTitle() {
    let button = AKButton(frame: NSRect(x: 0, y: 0, width: 120, height: 24))
    button.title = "整理"
    #expect(!button.isBordered)
    #expect(button.title == "整理")
    #expect(button.bezelStyle == .regularSquare)
  }

  @Test
  func testStyleFollowsTheOverride() {
    defer { AKButton.styleOverride = nil }
    AKButton.styleOverride = .aqua
    let aqua = AKButton(frame: .zero)
    #expect(aqua.style == .aqua)
    AKButton.styleOverride = .flat
    let flat = AKButton(frame: .zero)
    #expect(flat.style == .flat)
  }

  @Test
  func testPressedOverrideRedrawsWithoutCrashing() {
    let button = AKButton(frame: NSRect(x: 0, y: 0, width: 120, height: 24))
    button.previewPressed = true
    button.display()
    button.previewPressed = false
    button.display()
    #expect(true)
  }
}
