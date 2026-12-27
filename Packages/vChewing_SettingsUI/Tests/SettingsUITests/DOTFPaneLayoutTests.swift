// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import Foundation
import Testing

@testable import SettingsUI

// MARK: - DOTFPaneLayoutTests

/// DOTF 內容自 Dictionary 分頁搬至獨立 DOTF 分頁（Dictionary 與 Phrases 之間）。
@Suite(.serialized)
struct DOTFPaneLayoutTests {
  // MARK: Internal

  @Test
  func testDOTFTabSitsBetweenDictionaryAndPhrases() throws {
    let tabs = PrefUITabs.allCases
    let dictionaryIndex = try #require(tabs.firstIndex(of: .tabDictionary))
    let dotfIndex = try #require(tabs.firstIndex(of: .tabDOTF))
    let phrasesIndex = try #require(tabs.firstIndex(of: .tabPhrases))
    #expect(dotfIndex == dictionaryIndex + 1)
    #expect(phrasesIndex == dotfIndex + 1)
    #expect(PrefUITabs.tabDOTF.rawValue == "DOTF")
  }

  @Test
  func testDOTFPreferencesLiveOnlyInDOTFPanes() throws {
    let keys = [
      "kUseExternalReranker",
      "kExternalRerankerEffectivenessRate",
      "kExternalRerankerChineseModeBehavior",
    ]
    for key in keys {
      #expect(try occurrences(of: key, in: .dictionaryUI) == 0, "\(key) 仍留於 Dictionary（SwiftUI）")
      #expect(try occurrences(of: key, in: .dictionaryCocoa) == 0, "\(key) 仍留於 Dictionary（AppKit）")
      #expect(try occurrences(of: key, in: .dotfUI) == 1, "\(key) 於 DOTF（SwiftUI）之次數不為 1")
      #expect(try occurrences(of: key, in: .dotfCocoa) == 1, "\(key) 於 DOTF（AppKit）之次數不為 1")
    }
    let allMappedKeys = keys + [
      "kExternalRerankerDisabledClients",
      "kExternalRerankerManifestPath",
    ]
    for key in allMappedKeys {
      let userDef = try #require(
        UserDef.allCases.first { String(describing: $0) == key }
      )
      #expect(SettingsUserDefTabs.swiftUI[userDef] == [.tabDOTF])
      #expect(SettingsUserDefTabs.appKit[userDef] == [.tabDOTF])
    }
  }

  @Test
  func testDOTFPanesOrganizeContentInMultipleSections() throws {
    let ui = try String(contentsOf: Pane.dotfUI.url, encoding: .utf8)
    let cocoa = try String(contentsOf: Pane.dotfCocoa.url, encoding: .utf8)
    #expect(ui.components(separatedBy: "Section {").count - 1 >= 3, "SwiftUI DOTF 頁應分多個 Section")
    #expect(
      cocoa.components(separatedBy: "NSStackView.buildSection(").count - 1 >= 3,
      "AppKit DOTF 頁應分多個 Section"
    )
  }

  @Test
  func testCocoaDOTFPaneIsRegisteredForTab() {
    let panes = SettingsPanesCocoa()
    #expect(panes.pane(for: .tabDOTF) is SettingsPanesCocoa.DOTF)
  }

  @Test
  func testDOTFPanesExposeDiagnosticsPaletteAction() throws {
    for pane in [Pane.dotfUI, Pane.dotfCocoa] {
      let text = try String(contentsOf: pane.url, encoding: .utf8)
      #expect(text.contains("settings.externalReranker.diagnostics.open"))
      #expect(text.contains("showDOTFDiagnosticsPalette"))
    }
  }

  // MARK: Private

  private enum Pane: String {
    case dictionaryUI = "SettingsUI/VwrSettingsPaneDictionary.swift"
    case dotfUI = "SettingsUI/VwrSettingsPaneDOTF.swift"
    case dictionaryCocoa = "SettingsCocoa/VwrSettingsPaneCocoaDictionary.swift"
    case dotfCocoa = "SettingsCocoa/VwrSettingsPaneCocoaDOTF.swift"

    // MARK: Internal

    var url: URL {
      URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Sources/SettingsUI/\(rawValue)")
    }
  }

  private func occurrences(of key: String, in pane: Pane) throws -> Int {
    let text = try String(contentsOf: pane.url, encoding: .utf8)
    return text.components(separatedBy: "UserDef.\(key)").count - 1
  }
}
