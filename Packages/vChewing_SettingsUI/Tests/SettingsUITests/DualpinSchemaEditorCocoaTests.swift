// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit
import Arimitsu
import Foundation
import OSFrameworkImpl
import Shared
import Testing

@testable import SettingsUI

// MARK: - DualpinSchemaEditorCocoaTests

/// `DualpinSchemaEditorCocoa` 之建構測試：涵蓋全欄位（含 explicit 零聲母表、
/// 保留鍵攔截、自動斷詞政策、詞幹覆寫、別名、已知無碼詞幹）之方案載入。
@Suite(.serialized)
final class DualpinSchemaEditorCocoaTests {
  // MARK: Lifecycle

  init() {
    OSUtils.defaultsStore = InMemoryDefaultsStore()
    OSUtils.isRunningUnitTests = true
    UserDef.resetAll()
  }

  deinit {
    OSUtils.isRunningUnitTests = false
  }

  // MARK: Internal

  @Test
  func testEditorBuildsWithAllSchemaFields() throws {
    let parser = DualpinParser(
      rawID: "dualPin.User.editor-test",
      rawTitle: "Editor Test",
      localizedTitle: ["en": "Editor Test", "zh-Hant": "編輯器測試"],
      initials: DualpinParser.mspy.initials,
      finals: DualpinParser.mspy.finals,
      nullOnset: .explicit(["a": "aa", "e": "ee"]),
      keyInterception: .explicit([";", "~"]),
      autochopPolicy: .prefixCandidates,
      overrides: ["dei": "dw"],
      aliases: ["ad": "ai"],
      acknowledgedUnreachable: ["lvan"]
    )
    PrefMgr.shared.dualpinSchemaJSON = try #require(
      String(data: JSONEncoder().encode(parser), encoding: .utf8)
    )
    let editor = DualpinSchemaEditorCocoa(width: 569)
    editor.layoutSubtreeIfNeeded()
    #expect(!editor.subviews.isEmpty)
    #expect(editor.fittingSize.width > 0)
  }

  @Test
  func testEditorSheetBuildsWithFooterButtons() throws {
    PrefMgr.shared.dualpinSchemaJSON = try #require(
      String(data: JSONEncoder().encode(DualpinParser.shoudao), encoding: .utf8)
    )
    let sheet = DualpinSchemaEditorSheetCocoa()
    let window = try #require(sheet.window)
    #expect(window.title == DualpinEditorText.sheetTitle)
    let content = try #require(window.contentView)
    content.layoutSubtreeIfNeeded()
    func collectButtonTitles(in view: NSView) -> [String] {
      var result: [String] = []
      if let button = view as? NSButton, !button.title.isEmpty {
        result.append(button.title)
      }
      for subview in view.subviews {
        result.append(contentsOf: collectButtonTitles(in: subview))
      }
      return result
    }
    let titles = collectButtonTitles(in: content)
    #expect(titles.contains(DualpinEditorText.save))
    #expect(titles.contains(DualpinEditorText.export))
    #expect(titles.contains(DualpinEditorText.revert))
    #expect(titles.contains(DualpinEditorText.close))
    #expect(content.subviews.count == 2)
  }

  @Test
  func testNullOnsetPopupFitsAndExistingKeysAreReadOnly() throws {
    PrefMgr.shared.dualpinSchemaJSON = try #require(
      String(data: JSONEncoder().encode(DualpinParser.shoudao), encoding: .utf8)
    )
    let editor = DualpinSchemaEditorCocoa(width: 640)
    editor.frame = NSRect(x: 0, y: 0, width: 640, height: max(editor.fittingSize.height, 1))
    editor.layout()
    var all: [NSView] = []
    func collect(_ view: NSView) {
      all.append(view)
      view.subviews.forEach(collect)
    }
    collect(editor)
    let explicitTitle = DualpinEditorText.nullOnsetModeName(.explicit)
    let popup = try #require(
      all.compactMap { $0 as? AKPopUpButton }.first { $0.selectedTitle == explicitTitle }
    )
    let popupFrame = popup.convert(popup.bounds, to: editor)
    #expect(popupFrame.maxX <= editor.bounds.maxX - 10 + 0.5)
    #expect(popupFrame.width <= 236.5)
    // 已加入之 nullOnset 音節鍵為唯讀標籤，不得是可就地改寫之文字欄。
    let labels = all.compactMap { $0 as? AKLabelView }.map(\.attributedStringValue.string)
    #expect(labels.contains("a"))
    let editableTexts = all.compactMap { $0 as? AKTextField }.map(\.stringValue)
    #expect(!editableTexts.contains("a"))
  }
}
