// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

// 副廠核心辭典偏好之鍵遷移測試。
//
// `"UseExternalFactoryDict"`（舊）→ `"UseAftermarketCoreLexicon"`（新）。
//
// - Important: `migrateDeprecatedSettings()` 為 `private`，唯一入口是 `fixOddPreferencesCore()`；
//   該函式於每次 `InputSession.activateServer()` 執行，故**冪等**是硬性要求（測試 ④）。
// - Important: `@AppProperty` 之 `init` 會自我註冊出廠預設值，故新鍵在 `PrefMgr` 建立時即已存在
//   （值為 false）。本遷移碼與既有各段同制：以「舊鍵存在與否」為閘，不以新鍵之存否為閘。

import Foundation
@testable import Shared
import Testing

@Suite("副廠核心辭典偏好之鍵遷移")
struct PrefMgrAftermarketCoreLexiconMigrationTests {
  // MARK: Internal

  @Test("① 舊鍵為 true → 新鍵承接為 true、舊鍵消失")
  func legacyTrueIsCarriedOver() {
    withCleanDefaults { defaults in
      defaults.set(true, forKey: Self.legacyKey)
      let prefs = PrefMgr(store: defaults)
      // 建立之後才壓成 false ⇒ 若最終為 true，其來源必是遷移碼而非註冊。
      defaults.set(false, forKey: Self.newKey)
      prefs.fixOddPreferencesCore()
      #expect(defaults.bool(forKey: Self.newKey))
      #expect(prefs.useAftermarketCoreLexicon)
      #expect(defaults.object(forKey: Self.legacyKey) == nil)
    }
  }

  @Test("② 舊鍵為 false → 新鍵承接為 false")
  func legacyFalseIsCarriedOver() {
    withCleanDefaults { defaults in
      defaults.set(false, forKey: Self.legacyKey)
      let prefs = PrefMgr(store: defaults)
      defaults.set(true, forKey: Self.newKey) // 先壓成 true，確保 false 來自遷移。
      prefs.fixOddPreferencesCore()
      #expect(!defaults.bool(forKey: Self.newKey))
      #expect(!prefs.useAftermarketCoreLexicon)
      #expect(defaults.object(forKey: Self.legacyKey) == nil)
    }
  }

  @Test("③ 舊鍵不存在 → 新鍵不動（不重設為出廠值）")
  func absentLegacyKeyLeavesNewKeyAlone() {
    withCleanDefaults { defaults in
      let prefs = PrefMgr(store: defaults)
      defaults.set(true, forKey: Self.newKey)
      prefs.fixOddPreferencesCore()
      #expect(defaults.bool(forKey: Self.newKey))
      #expect(prefs.useAftermarketCoreLexicon)
      #expect(defaults.object(forKey: Self.legacyKey) == nil)
    }
  }

  @Test("④ 兩鍵並存 → 以舊鍵為準、舊鍵消失")
  func legacyKeyWinsWhenBothExist() {
    withCleanDefaults { defaults in
      defaults.set(true, forKey: Self.legacyKey)
      let prefs = PrefMgr(store: defaults)
      defaults.set(false, forKey: Self.newKey)
      prefs.fixOddPreferencesCore()
      #expect(defaults.bool(forKey: Self.newKey))
      #expect(prefs.useAftermarketCoreLexicon)
      #expect(defaults.object(forKey: Self.legacyKey) == nil)
    }
  }

  @Test("⑤ 冪等：連跑兩次之結果相同")
  func migrationIsIdempotent() {
    for legacyValue in [true, false] {
      withCleanDefaults { defaults in
        defaults.set(legacyValue, forKey: Self.legacyKey)
        let prefs = PrefMgr(store: defaults)
        prefs.fixOddPreferencesCore()
        let afterFirst = Self.snapshot(defaults)
        prefs.fixOddPreferencesCore()
        let afterSecond = Self.snapshot(defaults)
        #expect(afterFirst == afterSecond, "legacyValue=\(legacyValue)")
        #expect(defaults.bool(forKey: Self.newKey) == legacyValue)
        #expect(defaults.object(forKey: Self.legacyKey) == nil)
      }
    }
  }

  // MARK: Private

  private static let legacyKey = "UseExternalFactoryDict"
  private static let newKey = UserDef.kUseAftermarketCoreLexicon.rawValue

  /// 某鍵之現值快照（含「不存在」與「存在但為 false」之區分）。
  private static func snapshot(_ store: InMemoryDefaultsStore) -> [String: Bool?] {
    var result: [String: Bool?] = [:]
    [legacyKey, newKey].forEach { key in
      result[key] = store.object(forKey: key) == nil ? nil : store.bool(forKey: key)
    }
    return result
  }

  /// 於**全新的記憶體容器**內執行：容器不觸及磁碟、不跨行程，故無須清理或還原任何鍵。
  private func withCleanDefaults(_ body: (InMemoryDefaultsStore) -> ()) {
    body(InMemoryDefaultsStore())
  }
}
