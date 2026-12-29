// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

// 偏好容器之實例化縫（P315）。
//
// 本套房證明：`PrefMgr` 一旦以 `init(store:)` 建構，其全部 `@AppProperty` 成員即綁定該容器、
// 不再回看 `OSUtils.defaultsStore` 這顆行程級全域。故兩個實例可各自服務不同容器而互不相擾，
// 單元測試亦得在完全不置換全域的前提下隔離——這正是 `UserDefExchangeTests` 之外的新路徑。

import Foundation
@testable import Shared
import Testing

@Suite("偏好容器之實例化縫")
struct PrefMgrInstanceStoreTests {
  @Test("兩實例各持一容器：寫入互不相見，亦不觸及行程級全域")
  func instancesDoNotShareStore() {
    let storeA = InMemoryDefaultsStore()
    let storeB = InMemoryDefaultsStore()
    let globalStore = OSUtils.defaultsStore
    let probeKey = UserDef.kCandidateListTextSize.rawValue

    let prefsA = PrefMgr(store: storeA)
    let prefsB = PrefMgr(store: storeB)

    prefsA.candidateListTextSize = 42

    #expect(prefsA.candidateListTextSize == 42)
    #expect(prefsB.candidateListTextSize != 42)
    #expect(storeA.object(forKey: probeKey) as? Int == 42)
    #expect(storeB.object(forKey: probeKey) as? Int != 42)
    // 行程級全域自始至終未被本用例改動過。
    #expect(OSUtils.defaultsStore === globalStore)
  }

  @Test("UseExternalReranker 預設關，且綁定注入容器")
  func externalRerankerDefaultsOff() {
    let store = InMemoryDefaultsStore()
    let prefs = PrefMgr(store: store)
    #expect((UserDef.kUseExternalReranker.dataType.defaultValue as? Bool) == false)
    #expect(!prefs.useExternalReranker)
    prefs.useExternalReranker = true
    #expect(prefs.useExternalReranker)
    #expect(store.object(forKey: UserDef.kUseExternalReranker.rawValue) as? Bool == true)
  }

  @Test("External reranker manifest path and disabled clients bind to the injected store")
  func externalRerankerSettingsBindToStore() {
    let store = InMemoryDefaultsStore()
    let prefs = PrefMgr(store: store)
    #expect((UserDef.kExternalRerankerManifestPath.dataType.defaultValue as? String) == "")
    #expect((UserDef.kExternalRerankerDisabledClients.dataType.defaultValue as? [String]) == [])
    #expect(prefs.externalRerankerManifestPath.isEmpty)
    #expect(prefs.externalRerankerDisabledClients.isEmpty)
    prefs.externalRerankerManifestPath = "/tmp/example/manifest.json"
    prefs.externalRerankerDisabledClients = ["com.example.app"]
    #expect(
      store.object(forKey: UserDef.kExternalRerankerManifestPath.rawValue) as? String
        == "/tmp/example/manifest.json"
    )
    #expect(
      store.object(forKey: UserDef.kExternalRerankerDisabledClients.rawValue) as? [String]
        == ["com.example.app"]
    )
  }

  @Test("External reranker effectiveness rate defaults to 100 and binds to the injected store")
  func externalRerankerEffectivenessRateBinds() {
    let store = InMemoryDefaultsStore()
    let prefs = PrefMgr(store: store)
    #expect(UserDef.kExternalRerankerEffectivenessRate.intDefaultValue == 100)
    #expect(UserDef.kExternalRerankerEffectivenessRate.validNumeralValueRange == 10 ... 100)
    #expect(prefs.externalRerankerEffectivenessRate == 100)
    prefs.externalRerankerEffectivenessRate = 50
    #expect(prefs.externalRerankerEffectivenessRate == 50)
    #expect(
      store.object(forKey: UserDef.kExternalRerankerEffectivenessRate.rawValue) as? Int == 50
    )
    store.set(5, forKey: UserDef.kExternalRerankerEffectivenessRate.rawValue)
    prefs.fixOddPreferencesCore()
    #expect(prefs.externalRerankerEffectivenessRate == 100)
  }

  @Test("External reranker Chinese mode behavior defaults to 0, binds to the injected store, and clamps")
  func externalRerankerChineseModeBehaviorBinds() {
    let store = InMemoryDefaultsStore()
    let prefs = PrefMgr(store: store)
    #expect(UserDef.kExternalRerankerChineseModeBehavior.intDefaultValue == 0)
    #expect(UserDef.kExternalRerankerChineseModeBehavior.validNumeralValueRange == 0 ... 4)
    #expect(UserDef.kExternalRerankerChineseModeBehavior.metaData?.options?.keys.sorted() == [0, 1, 2, 3, 4])
    #expect(prefs.externalRerankerChineseModeBehavior == 0)
    prefs.externalRerankerChineseModeBehavior = 4
    #expect(prefs.externalRerankerChineseModeBehavior == 4)
    #expect(
      store.object(forKey: UserDef.kExternalRerankerChineseModeBehavior.rawValue) as? Int == 4
    )
    store.set(5, forKey: UserDef.kExternalRerankerChineseModeBehavior.rawValue)
    prefs.fixOddPreferencesCore()
    #expect(prefs.externalRerankerChineseModeBehavior == 0)
    #expect(UserDef.RerankBehaviorWithChineseMode.allCases.map(\.rawValue) == [0, 1, 2, 3, 4])
    #expect(UserDef.RerankBehaviorWithChineseMode.simplifiedOnly.allows(.imeModeCHS))
    #expect(!UserDef.RerankBehaviorWithChineseMode.simplifiedOnly.allows(.imeModeCHT))
    #expect(UserDef.RerankBehaviorWithChineseMode.notLimited.allows(.imeModeCHS))
    #expect(UserDef.RerankBehaviorWithChineseMode.notLimited.allows(.imeModeCHT))
    #expect(UserDef.RerankBehaviorWithChineseMode.notLimited.allows(.imeModeNULL))
    #expect(UserDef.RerankBehaviorWithChineseMode.traditionalOnly.allows(.imeModeCHT))
    #expect(!UserDef.RerankBehaviorWithChineseMode.traditionalOnly.allows(.imeModeCHS))
    #expect(!UserDef.RerankBehaviorWithChineseMode.simplifiedOnly.allows(.imeModeNULL))
    // 原模型繁体／簡體：兩種中文模式皆啟用、NULL 不啟用。
    #expect(UserDef.RerankBehaviorWithChineseMode.traditionalModel.allows(.imeModeCHT))
    #expect(UserDef.RerankBehaviorWithChineseMode.traditionalModel.allows(.imeModeCHS))
    #expect(!UserDef.RerankBehaviorWithChineseMode.traditionalModel.allows(.imeModeNULL))
    #expect(UserDef.RerankBehaviorWithChineseMode.simplifiedModel.allows(.imeModeCHT))
    #expect(UserDef.RerankBehaviorWithChineseMode.simplifiedModel.allows(.imeModeCHS))
    #expect(!UserDef.RerankBehaviorWithChineseMode.simplifiedModel.allows(.imeModeNULL))
    // 轉換方向：僅在錯腳本側轉換，其餘一律不轉。
    #expect(
      UserDef.RerankBehaviorWithChineseMode.traditionalModel.textConversion(for: .imeModeCHS)
        == .simplifiedToTraditional
    )
    #expect(
      UserDef.RerankBehaviorWithChineseMode.traditionalModel.textConversion(for: .imeModeCHT)
        == .none
    )
    #expect(
      UserDef.RerankBehaviorWithChineseMode.simplifiedModel.textConversion(for: .imeModeCHT)
        == .traditionalToSimplified
    )
    #expect(
      UserDef.RerankBehaviorWithChineseMode.simplifiedModel.textConversion(for: .imeModeCHS)
        == .none
    )
    for behavior in [
      UserDef.RerankBehaviorWithChineseMode.notLimited,
      .traditionalOnly,
      .simplifiedOnly,
    ] {
      for mode in [Shared.InputMode.imeModeCHT, .imeModeCHS, .imeModeNULL] {
        #expect(behavior.textConversion(for: mode) == .none)
      }
    }
  }

  @Test("注入容器之實例：didSet 回呼照常觸發")
  func didSetStillFiresOnInjectedStore() {
    let store = InMemoryDefaultsStore()
    var fired = 0
    let prefs = PrefMgr(didAskForSyncingLMPrefs: { fired += 1 }, store: store)
    #expect(fired == 0)
    prefs.userPhrasesDatabaseBypassed.toggle()
    #expect(fired == 1)
  }

  @Test("重啟不重播 legacy 客體鍵：自訂客體規則不因新建 PrefMgr 被覆寫")
  func clientRulesSurvivePrefMgrRecreationWithProcessWideStore() throws {
    let saved = OSUtils.defaultsStore
    defer { OSUtils.defaultsStore = saved }
    let store = InMemoryDefaultsStore()
    OSUtils.defaultsStore = store
    let first = PrefMgr(store: store)
    first.fixOddPreferencesCore()
    let customRule = ClientTraitRule(
      bundleIdentifier: "com.example.Custom",
      traits: ClientTraits(forcePopupCompositionBuffer: true)
    )
    first.clientTraitRulesJSON = ClientRuleSet(rules: [customRule]).jsonString()
    #expect(store.object(forKey: UserDef.kClientsIMKTextInputIncapable.rawValue) == nil)

    let second = PrefMgr(store: store)
    second.fixOddPreferencesCore()
    #expect(store.object(forKey: UserDef.kClientsIMKTextInputIncapable.rawValue) == nil)
    let decoded = try #require(ClientRuleSet.decode(jsonString: second.clientTraitRulesJSON))
    #expect(decoded.rules == [customRule])
  }

  @Test("sharedSansDidSetOps 依當前全域容器解析：換容器即換實例")
  func sharedTracksProcessWideStore() {
    let saved = OSUtils.defaultsStore
    defer { OSUtils.defaultsStore = saved }

    OSUtils.defaultsStore = InMemoryDefaultsStore()
    let first = PrefMgr.sharedSansDidSetOps
    #expect(first === PrefMgr.sharedSansDidSetOps)
    #expect(first.store === OSUtils.defaultsStore)

    OSUtils.defaultsStore = InMemoryDefaultsStore()
    let second = PrefMgr.sharedSansDidSetOps
    #expect(second !== first)
    #expect(second.store === OSUtils.defaultsStore)

    OSUtils.defaultsStore = saved
    #expect(PrefMgr.sharedSansDidSetOps.store === saved)
  }
}
