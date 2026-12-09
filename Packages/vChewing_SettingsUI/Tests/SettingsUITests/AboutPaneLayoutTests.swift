// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit
import Testing

@testable import SettingsUI

// MARK: - AboutPaneLayoutTests

/// 釘住「關於唯音」面板底列之幾何：聲明欄與按鈕欄之寬度須**恰好**填滿分節寬度。
/// 舊制以 `contentWidth - 140` 只設換行上限、未釘死欄寬，實得寬度縮到文字自然寬（實測 202pt），
/// 餘裕被 `NSStackView` 當成欄距：現代系統把鈕推到右緣、左欄極窄，10.9 則整列靠左、鈕不齊右。
@Suite(.serialized)
struct AboutPaneLayoutTests {
  // MARK: Internal

  @Test
  func testBottomRowFillsTheSectionWidth() throws {
    let controller = SettingsPanesCocoa.About()
    let pane = controller.view
    pane.layoutSubtreeIfNeeded()

    let buttons = Self.collectViews(in: pane) { String(describing: type(of: $0)) == "AKButton" }
    #expect(buttons.count == 2, "底列應有兩顆按鈕，實得 \(buttons.count)")
    let buttonStack = try #require(buttons.first?.superview)
    let row = try #require(buttonStack.superview)
    let sectionWidth = SettingsPanesCocoa.contentWidth

    #expect(abs(row.bounds.width - sectionWidth) < 0.5, "底列寬應為 contentWidth")
    #expect(
      abs(buttonStack.frame.maxX - row.bounds.width) < 0.5,
      "按鈕欄應貼齊列右緣：maxX=\(buttonStack.frame.maxX)、列寬=\(row.bounds.width)"
    )
    let disclaimerStack = try #require(row.subviews.first { $0 !== buttonStack })
    let expected = row.bounds.width - buttonStack.frame.width - 8
    #expect(
      abs(disclaimerStack.frame.width - expected) < 0.5,
      "聲明欄寬應為 \(expected)，實得 \(disclaimerStack.frame.width)"
    )
  }

  @Test
  func testUpperRowAndButtonColumnFillTheSectionWidth() throws {
    let controller = SettingsPanesCocoa.About()
    let pane = controller.view
    pane.layoutSubtreeIfNeeded()
    let sectionWidth = SettingsPanesCocoa.contentWidth
    let gap: CGFloat = 8

    // EULA 容器：寬度須為 contentWidth − banner(63) − 欄距(8)，且右緣貼齊分節右緣。
    let scroll = try #require(
      Self.collectViews(in: pane) { $0 is NSScrollView }.first as? NSScrollView
    )
    let textColumn = try #require(scroll.superview)
    let upperRow = try #require(textColumn.superview)
    #expect(abs(upperRow.bounds.width - sectionWidth) < 0.5, "上列寬應為 contentWidth")
    #expect(
      abs(scroll.frame.width - (sectionWidth - 63 - gap)) < 0.5,
      "EULA 容器寬應為 \(sectionWidth - 63 - gap)，實得 \(scroll.frame.width)"
    )
    #expect(
      abs(textColumn.frame.maxX - upperRow.bounds.width) < 0.5,
      "EULA 容器之右緣應貼齊上列右緣"
    )

    // 按鈕欄：寬度取整、且為原 114 之加寬 15%（131）。
    let buttons = Self.collectViews(in: pane) { String(describing: type(of: $0)) == "AKButton" }
    let buttonWidth = try #require(buttons.first).frame.width
    #expect(abs(buttonWidth - 131) < 0.5, "按鈕寬應為 131，實得 \(buttonWidth)")
    #expect(buttonWidth == buttonWidth.rounded(), "按鈕寬須取整")
  }

  // MARK: Private

  private static func collectViews(in view: NSView, matching predicate: (NSView) -> Bool) -> [NSView] {
    view.subviews.flatMap { subview -> [NSView] in
      (predicate(subview) ? [subview] : []) + collectViews(in: subview, matching: predicate)
    }
  }
}
