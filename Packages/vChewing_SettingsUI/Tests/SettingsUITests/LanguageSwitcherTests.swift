// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit
import Testing

@testable import SettingsUI

// MARK: - LanguageSwitcherTests

/// SettingsCocoa 介面語言下拉選單之選取與索引語義。
@Suite(.serialized)
struct LanguageSwitcherTests {
  @Test
  func testCocoaLanguageSwitcherMapsMenuSelectionToLanguage() throws {
    let pane = SettingsPanesCocoa.General()
    _ = pane.view
    let popup = pane.btnLangSelector
    pane.prepareLangSelectorButton(chosenLanguage: "en")
    #expect(pane.currentLanguageSelectItem?.representedObject as? String == "en")
    #expect(popup.selectedObject as? String == "en")
    #expect(popup.indexOfSelectedItem == pane.languages.firstIndex(of: "en"))
    #expect(popup.numberOfItems == pane.languages.count)
    for (index, language) in pane.languages.enumerated() {
      let item = try #require(popup.popupMenu?.items[index])
      #expect(item.representedObject as? String == language)
      #expect(item.tag == index)
    }
    let traditionalIndex = try #require(pane.languages.firstIndex(of: "zh-Hant"))
    let traditionalItem = try #require(popup.popupMenu?.items[traditionalIndex])
    popup.select(traditionalItem)
    #expect(popup.indexOfSelectedItem == traditionalIndex)
    #expect(pane.languageForUiLanguageSwitcher(popup) == "zh-Hant")

    let simplifiedIndex = try #require(pane.languages.firstIndex(of: "zh-Hans"))
    let simplifiedItem = try #require(popup.popupMenu?.items[simplifiedIndex])
    popup.select(simplifiedItem)
    #expect(pane.languageForUiLanguageSwitcher(popup) == "zh-Hans")

    popup.select(nil)
    #expect(popup.indexOfSelectedItem == -1)
    #expect(pane.languageForUiLanguageSwitcher(popup) == nil)
  }
}
