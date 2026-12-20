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

  @Test("External reranker Chinese mode limit defaults to 0, binds to the injected store, and clamps")
  func externalRerankerChineseModeLimitBinds() {
    let store = InMemoryDefaultsStore()
    let prefs = PrefMgr(store: store)
    #expect(UserDef.kExternalRerankerChineseModeLimit.intDefaultValue == 0)
    #expect(UserDef.kExternalRerankerChineseModeLimit.validNumeralValueRange == 0 ... 2)
    #expect(UserDef.kExternalRerankerChineseModeLimit.metaData?.options?.keys.sorted() == [0, 1, 2])
    #expect(prefs.externalRerankerChineseModeLimit == 0)
    prefs.externalRerankerChineseModeLimit = 2
    #expect(prefs.externalRerankerChineseModeLimit == 2)
    #expect(
      store.object(forKey: UserDef.kExternalRerankerChineseModeLimit.rawValue) as? Int == 2
    )
    store.set(3, forKey: UserDef.kExternalRerankerChineseModeLimit.rawValue)
    prefs.fixOddPreferencesCore()
    #expect(prefs.externalRerankerChineseModeLimit == 0)
    #expect(UserDef.RerankChineseModeLimit.allCases.map(\.rawValue) == [0, 1, 2])
    #expect(UserDef.RerankChineseModeLimit.simplifiedOnly.allows(.imeModeCHS))
    #expect(!UserDef.RerankChineseModeLimit.simplifiedOnly.allows(.imeModeCHT))
    #expect(UserDef.RerankChineseModeLimit.notLimited.allows(.imeModeCHS))
    #expect(UserDef.RerankChineseModeLimit.notLimited.allows(.imeModeCHT))
    #expect(UserDef.RerankChineseModeLimit.notLimited.allows(.imeModeNULL))
    #expect(UserDef.RerankChineseModeLimit.traditionalOnly.allows(.imeModeCHT))
    #expect(!UserDef.RerankChineseModeLimit.traditionalOnly.allows(.imeModeCHS))
    #expect(!UserDef.RerankChineseModeLimit.simplifiedOnly.allows(.imeModeNULL))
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
