// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

// 客體管理名單 → 客體性狀規則 JSON 偏好遷移測試。

import Foundation
@testable import Shared
import Testing

@Suite("客體性狀規則偏好遷移")
struct PrefMgrClientTraitsMigrationTests {
  // MARK: Internal

  @Test("① 舊字典 true／false → 強制 PCB／分段底線 trait，舊鍵與舊全域開關消失")
  func legacyDictionaryMigrates() throws {
    let defaults = InMemoryDefaultsStore()
    defaults.set(
      ["com.example.PCB": true, "com.example.Inline": false],
      forKey: Self.legacyKey
    )
    defaults.set(true, forKey: Self.legacyPrefKey)
    let prefs = PrefMgr(store: defaults)
    prefs.fixOddPreferencesCore()

    #expect(defaults.object(forKey: Self.legacyKey) == nil)
    #expect(defaults.object(forKey: Self.legacyPrefKey) == nil)
    let decoded = try #require(
      ClientRuleSet.decode(jsonString: defaults.string(forKey: Self.newKey) ?? "")
    )
    #expect(decoded.rules.count == 2)
    let pcbRule = try #require(decoded.rules.first { $0.bundleIdentifier == "com.example.PCB" })
    let inlineRule = try #require(decoded.rules.first { $0.bundleIdentifier == "com.example.Inline" })
    #expect(pcbRule.traits.forcePopupCompositionBuffer)
    #expect(!pcbRule.traits.disableSegmentedThickUnderline)
    #expect(inlineRule.traits.disableSegmentedThickUnderline)
    #expect(!inlineRule.traits.forcePopupCompositionBuffer)
  }

  @Test("①-b 舊全域開關為 false 時，未勾選者不自動套用分段底線 trait")
  func legacyUncheckedWithoutOldPrefStaysInert() throws {
    let defaults = InMemoryDefaultsStore()
    defaults.set(
      ["com.example.PCB": true, "com.example.Inline": false],
      forKey: Self.legacyKey
    )
    let prefs = PrefMgr(store: defaults)
    prefs.fixOddPreferencesCore()

    let decoded = try #require(
      ClientRuleSet.decode(jsonString: defaults.string(forKey: Self.newKey) ?? "")
    )
    let inlineRule = try #require(decoded.rules.first { $0.bundleIdentifier == "com.example.Inline" })
    #expect(inlineRule.traits.isEmpty)
  }

  @Test("② 舊 [String] 形式 → 全部強制 PCB、舊鍵消失")
  func legacyIdentifierArrayMigrates() throws {
    let defaults = InMemoryDefaultsStore()
    defaults.set(["com.example.One", "com.example.Two"], forKey: Self.legacyKey)
    let prefs = PrefMgr(store: defaults)
    prefs.fixOddPreferencesCore()

    #expect(defaults.object(forKey: Self.legacyKey) == nil)
    let decoded = try #require(
      ClientRuleSet.decode(jsonString: defaults.string(forKey: Self.newKey) ?? "")
    )
    #expect(decoded.rules.map(\.bundleIdentifier) == ["com.example.One", "com.example.Two"])
    #expect(decoded.rules.allSatisfy { $0.traits.forcePopupCompositionBuffer })
  }

  @Test("③ 舊鍵不存在且新鍵為空 → 寫入空規則集（舊預設皆已移入內建目錄）")
  func freshInstallSeedsEmptyRules() throws {
    let defaults = InMemoryDefaultsStore()
    defaults.set("", forKey: Self.newKey)
    let prefs = PrefMgr(store: defaults)
    prefs.fixOddPreferencesCore()

    let decoded = try #require(
      ClientRuleSet.decode(jsonString: defaults.string(forKey: Self.newKey) ?? "")
    )
    #expect(decoded.rules.isEmpty)
  }

  @Test("④ 舊鍵不存在且新鍵已有內容 → 不覆寫（含顯式空規則集）")
  func existingNewKeyIsPreserved() throws {
    let defaults = InMemoryDefaultsStore()
    let customRule = ClientTraitRule(
      bundleIdentifier: "com.example.Custom",
      minimumVersion: "1.0",
      traits: ClientTraits(retainMarkedTextOnIntermediateCommit: true)
    )
    let customJSON = ClientRuleSet(rules: [customRule]).jsonString()
    defaults.set(customJSON, forKey: Self.newKey)
    let prefs = PrefMgr(store: defaults)
    prefs.fixOddPreferencesCore()
    #expect(defaults.string(forKey: Self.newKey) == customJSON)

    let emptyJSON = ClientRuleSet(rules: []).jsonString()
    defaults.set(emptyJSON, forKey: Self.newKey)
    prefs.fixOddPreferencesCore()
    #expect(defaults.string(forKey: Self.newKey) == emptyJSON)
  }

  @Test("⑤ 新舊鍵並存 → 舊鍵為準")
  func legacyKeyWinsWhenBothExist() throws {
    let defaults = InMemoryDefaultsStore()
    defaults.set(["com.example.Old": true], forKey: Self.legacyKey)
    defaults.set(
      ClientRuleSet(rules: [ClientTraitRule(bundleIdentifier: "com.example.New")]).jsonString(),
      forKey: Self.newKey
    )
    let prefs = PrefMgr(store: defaults)
    prefs.fixOddPreferencesCore()

    #expect(defaults.object(forKey: Self.legacyKey) == nil)
    let decoded = try #require(
      ClientRuleSet.decode(jsonString: defaults.string(forKey: Self.newKey) ?? "")
    )
    #expect(decoded.rules.map(\.bundleIdentifier) == ["com.example.Old"])
  }

  @Test("⑥ 冪等：連跑兩次結果相同")
  func migrationIsIdempotent() {
    for legacyValue in [
      ["com.example.A": true, "com.example.B": false],
    ] as [[String: Bool]] {
      let defaults = InMemoryDefaultsStore()
      defaults.set(legacyValue, forKey: Self.legacyKey)
      let prefs = PrefMgr(store: defaults)
      prefs.fixOddPreferencesCore()
      let first = defaults.string(forKey: Self.newKey)
      prefs.fixOddPreferencesCore()
      let second = defaults.string(forKey: Self.newKey)
      #expect(first == second)
      #expect(defaults.object(forKey: Self.legacyKey) == nil)
    }
  }

  @Test("⑦ 損壞 JSON 不崩潰、不覆寫，解析器視為空規則")
  func corruptJSONIsNotOverwritten() {
    let defaults = InMemoryDefaultsStore()
    defaults.set("{broken", forKey: Self.newKey)
    let prefs = PrefMgr(store: defaults)
    prefs.fixOddPreferencesCore()

    #expect(defaults.string(forKey: Self.newKey) == "{broken")
    #expect(ClientRuleSet.rules(fromJSONString: prefs.clientTraitRulesJSON).isEmpty)
  }

  @Test("③-b 舊預設 LINE／Steam／ChatGPT 強制 PCB 規則遷移時移除，自訂規則保留")
  func legacyDefaultRulesAreStripped() throws {
    let defaults = InMemoryDefaultsStore()
    let customLine = ClientTraitRule(
      bundleIdentifier: "jp.naver.line.mac",
      minimumVersion: "26.0.0",
      traits: ClientTraits(forcePopupCompositionBuffer: true)
    )
    let customSteam = ClientTraitRule(
      bundleIdentifier: "com.valvesoftware.steam",
      minimumVersion: "5.0",
      traits: ClientTraits(forcePopupCompositionBuffer: true)
    )
    let customChatGPT = ClientTraitRule(
      bundleIdentifier: "com.openai.chat",
      traits: ClientTraits(disableSegmentedThickUnderline: true)
    )
    let other = ClientTraitRule(bundleIdentifier: "com.example.Other")
    defaults.set(
      ClientRuleSet(rules: ClientRuleSet.legacyDefaultRules + [
        customLine, customSteam, customChatGPT, other,
      ]).jsonString(),
      forKey: Self.newKey
    )
    let prefs = PrefMgr(store: defaults)
    prefs.fixOddPreferencesCore()

    let decoded = try #require(
      ClientRuleSet.decode(jsonString: defaults.string(forKey: Self.newKey) ?? "")
    )
    #expect(decoded.rules == [customLine, customSteam, customChatGPT, other])

    let legacyStore = InMemoryDefaultsStore()
    legacyStore.set(
      [
        "jp.naver.line.mac": true,
        "com.valvesoftware.steam": true,
        "com.openai.chat": true,
        "com.example.Other": true,
      ],
      forKey: Self.legacyKey
    )
    let legacyPrefs = PrefMgr(store: legacyStore)
    legacyPrefs.fixOddPreferencesCore()
    let migrated = try #require(
      ClientRuleSet.decode(jsonString: legacyStore.string(forKey: Self.newKey) ?? "")
    )
    #expect(migrated.rules.map(\.bundleIdentifier) == ["com.example.Other"])
  }

  @Test("⑧ 停用內建規則 ID 清單：預設空、可持久化且冪等遷移不覆寫")
  func disabledBuiltInRuleIDsPersist() {
    let defaults = InMemoryDefaultsStore()
    let prefs = PrefMgr(store: defaults)
    #expect(prefs.clientManagerDisabledBuiltInRuleIDs.isEmpty)
    let ruleID = "#BuiltinRule:ai.opencode.desktop"
    prefs.clientManagerDisabledBuiltInRuleIDs = [ruleID]
    #expect(
      defaults.object(forKey: UserDef.kClientManagerDisabledBuiltInRuleIDs.rawValue) as? [String]
        == [ruleID]
    )
    prefs.fixOddPreferencesCore()
    #expect(prefs.clientManagerDisabledBuiltInRuleIDs == [ruleID])
    #expect(
      defaults.object(forKey: UserDef.kClientManagerDisabledBuiltInRuleIDs.rawValue) as? [String]
        == [ruleID]
    )
  }

  // MARK: Private

  private static let legacyKey = UserDef.kClientsIMKTextInputIncapable.rawValue
  private static let newKey = UserDef.kClientTraitRulesJSON.rawValue
  private static let legacyPrefKey = "DisableSegmentedThickUnderlineInMarkingModeForManagedClients"
}
