// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit
import Foundation
import Shared
import Testing

@testable import SettingsUI

// MARK: - SettingsUserDefTabsTests

/// 釘住三件事：
/// 1. `SettingsUserDefTabs.appKit` 與 `SettingsCocoa/` 各面板之原始碼逐筆一致——該表是搜尋跳頁之靜態真源，
///    分頁自 P389 起惰性建立，未拜訪之分頁不再於渲染時登記，故表一旦漏項即為搜尋缺漏。
/// 2. `SettingsUserDefTabs.swiftUI` 與 `SettingsUI/` 各面板之 `renderUI()` 呼叫點一致。此項曾捉到
///    一般設定頁把兩顆熱鍵偏好的「通知文案」誤當成控制項（P386 之表因此多標了 `tabGeneral`）。
/// 3. 面板確實惰性建立：`SettingsPanesCocoa` 建構後無任何分頁之視圖被載入。
@Suite(.serialized)
struct SettingsUserDefTabsTests {
  // MARK: Internal

  @Test
  func testAppKitTableMatchesCocoaPaneSources() throws {
    let identityPattern = try NSRegularExpression(
      pattern: #"UserDef\.(k[A-Za-z0-9_]+)(.{0,400}?)prefUITab:\s*\.([A-Za-z0-9_]+)"#,
      options: [.dotMatchesLineSeparators]
    )
    let scanned = try scanPanes(
      in: "SettingsCocoa",
      filePrefix: "VwrSettingsPaneCocoa",
      pattern: identityPattern
    ) { source, match in
      (source, match.range(at: 1), match.range(at: 3))
    }
    #expect(scanned.count == 118, "掃得 \(scanned.count) 筆，應為 118 筆")
    let table = SettingsUserDefTabs.appKit
    // 兩條 DOTF 偏好由自訂控件承載（不經 `renderCocoa`），故不在掃描命中內，但須保留搜尋跳頁映射。
    let customMapped: [UserDef: Set<PrefUITabs>] = [
      .kExternalRerankerDisabledClients: [.tabDOTF],
      .kExternalRerankerManifestPath: [.tabDOTF],
    ]
    let missing = Set(scanned.keys).subtracting(table.keys)
    let extra = Set(table.keys).subtracting(scanned.keys).subtracting(customMapped.keys)
    #expect(missing.isEmpty, "面板有繪製、表中卻沒有：\(missing.map(\.rawValue).sorted())")
    #expect(extra.isEmpty, "表中有、面板卻沒有繪製：\(extra.map(\.rawValue).sorted())")
    for (userDef, tabs) in customMapped {
      #expect(table[userDef] == tabs, "\(userDef) 之自訂映射不符：表 \(table[userDef] ?? [])")
    }
    for (userDef, tabs) in scanned {
      #expect(table[userDef] == tabs, "\(userDef) 之分頁歸屬不符：表 \(table[userDef] ?? [])／源碼 \(tabs)")
    }
  }

  @Test
  func testSwiftUITableMatchesRenderUICallSites() throws {
    let renderPattern = try NSRegularExpression(
      pattern: #"UserDef\.(k[A-Za-z0-9_]+)\.renderUI\("#
    )
    // `renderUI()` 所在之面板檔即其分頁：該呼叫自 P386 起不再逐頁帶 `prefUITab`（分頁由環境提供）。
    let rendered = try scanPanes(
      in: "SettingsUI",
      filePrefix: "VwrSettingsPane",
      pattern: renderPattern
    ) { source, match in
      (source, match.range(at: 1), nil)
    }
    #expect(!rendered.isEmpty)
    let table = SettingsUserDefTabs.swiftUI
    for (userDef, tabs) in rendered {
      #expect(table[userDef] == tabs, "\(userDef) 之分頁歸屬不符：表 \(table[userDef] ?? [])／源碼 \(tabs)")
    }
  }

  @Test
  func testAppKitTableOnlyDiffersAtTheDocumentedEntries() {
    var expected = SettingsUserDefTabs.swiftUI
    expected[.kDualpinSchemaJSON] = nil
    expected[.kPhraseEditorAutoReloadExternalModifications] = [.tabPhrases]
    #expect(SettingsUserDefTabs.appKit == expected)
  }

  @Test
  func testPanesAreBuiltLazily() throws {
    let panes = SettingsPanesCocoa()
    #expect(try #require(panes.loadedTabs).isEmpty, "開窗時不應預建任何分頁")
    // 逐一取得控制器不會觸發 `loadView()`。
    for tab in PrefUITabs.allCases {
      _ = panes.pane(for: tab)
    }
    #expect(try #require(panes.loadedTabs).isEmpty)
    // 取 `.view` 才建立，且只建立該頁。
    _ = panes.pane(for: .tabOutput).view
    #expect(try #require(panes.loadedTabs) == [.tabOutput])
  }

  // MARK: Private

  private static let packageRoot: URL = .init(fileURLWithPath: #filePath)
    .deletingLastPathComponent() // …/Tests/SettingsUITests
    .deletingLastPathComponent() // …/Tests
    .deletingLastPathComponent() // …（套件根）

  /// `VwrSettingsPaneBehavior.swift` → `.tabBehavior`；Cocoa 之檔名同理。
  private static func tabForPaneFile(_ fileName: String) -> PrefUITabs? {
    var stem = fileName
    for prefix in ["VwrSettingsPaneCocoa", "VwrSettingsPane"] where stem.hasPrefix(prefix) {
      stem.removeFirst(prefix.count)
      break
    }
    guard let dot = stem.firstIndex(of: ".") else { return nil }
    let name = "tab" + stem[..<dot]
    return PrefUITabs.allCases.first { String(describing: $0) == name }
  }

  /// 掃 `Sources/SettingsUI/<子目錄>` 下 `filePrefix*` 各檔，逐個 regex 命中取「偏好鍵」與「分頁」。
  /// `tabFromMatch` 回 `(來源、鍵之範圍、分頁名之範圍或 nil)`；後者為 nil 時分頁由檔名推得。
  private func scanPanes(
    in subdirectory: String,
    filePrefix: String,
    pattern: NSRegularExpression,
    tabFromMatch: (String, NSTextCheckingResult) -> (String, NSRange, NSRange?)
  )
    throws -> [UserDef: Set<PrefUITabs>] {
    let directory = Self.packageRoot
      .appendingPathComponent("Sources/SettingsUI/\(subdirectory)")
    let files = try FileManager.default
      .contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
      .filter { $0.lastPathComponent.hasPrefix(filePrefix) }
      .sorted { $0.lastPathComponent < $1.lastPathComponent }
    var result: [UserDef: Set<PrefUITabs>] = [:]
    for file in files {
      let source = try String(contentsOf: file, encoding: .utf8)
      let range = NSRange(source.startIndex ..< source.endIndex, in: source)
      for match in pattern.matches(in: source, range: range) {
        let (source, keyRange, tabRange) = tabFromMatch(source, match)
        guard let key = Range(keyRange, in: source).map({ String(source[$0]) }),
              let userDef = UserDef.allCases.first(where: { String(describing: $0) == key })
        else {
          Issue.record("無法解析 \(file.lastPathComponent) 內之偏好鍵")
          continue
        }
        let tab: PrefUITabs?
        if let tabRange {
          tab = Range(tabRange, in: source)
            .map { String(source[$0]) }
            .flatMap { name in
              PrefUITabs.allCases.first { String(describing: $0) == name }
            }
        } else {
          tab = Self.tabForPaneFile(file.lastPathComponent)
        }
        guard let tab else {
          Issue.record("無法解析 \(file.lastPathComponent) 之分頁")
          continue
        }
        result[userDef, default: []].insert(tab)
      }
    }
    return result
  }
}
