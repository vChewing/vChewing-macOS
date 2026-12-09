// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit
import OSFrameworkImpl
import Testing

// MARK: - StackSectionTests

/// 釘住「分節堆疊在離窗量測時不得自帶 autoresizing mask」這一條——
/// 它是 P389 量到的「點分頁要等兩秒」之根因：`boxed()` 對尚未入窗之分節叫 `fittingSize` 時，
/// mask 會把分節之寬高釘在 0，與子視圖之 `== 寬` 約束及分隔線之 `height == 1` 互斥，
/// AppKit 遂逐條記下不可滿足約束（實測 Keyboard 面板一次建置 317 筆）並斷開其中一條。
/// 本測試以其前提為判準：分節不得帶 mask、且離窗量測後仍量得出內容寬。
@Suite(.serialized)
struct StackSectionTests {
  @Test
  func testDetachedSectionKeepsItsChildWidthConstraint() throws {
    let child = NSView()
    _ = child.makeSimpleConstraint(.width, relation: .equal, value: 500)
    let section = try #require(NSStackView.buildSection(width: 500) {
      child
    })
    // 量測（等同 `boxed()` 之內所做者）不得令約束被斷。
    _ = section.fittingSize
    section.layoutSubtreeIfNeeded()
    let survived = child.constraints.contains {
      $0.firstAttribute == .width && $0.relation == .equal && $0.constant == 500
    }
    #expect(survived, "分節離窗量測時斷掉了子視圖之 == 寬約束")
    #expect(!section.translatesAutoresizingMaskIntoConstraints)
    #expect(section.fittingSize.width >= 500)
  }

  @Test
  func testBoxedSectionKeepsItsChildWidthConstraint() throws {
    let child = NSView()
    _ = child.makeSimpleConstraint(.width, relation: .equal, value: 500)
    let section = try #require(NSStackView.buildSection(width: 500) {
      child
    })
    let box = section.boxed()
    _ = box.fittingSize
    let survived = child.constraints.contains {
      $0.firstAttribute == .width && $0.relation == .equal && $0.constant == 500
    }
    #expect(survived, "`boxed()` 量測時斷掉了子視圖之 == 寬約束")
    #expect(box.fittingSize.width >= 500)
  }
}
