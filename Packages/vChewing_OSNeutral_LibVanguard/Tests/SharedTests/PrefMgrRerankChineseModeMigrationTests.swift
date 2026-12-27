// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

// 組句重排模型繁簡行為偏好之鍵遷移測試（P423）。
//
// `"ExternalRerankerChineseModeLimit"`（舊）→ `"ExternalRerankerChineseModeBehavior"`（新）。
// 舊值語義 0／1／2 原樣承接；遷移後移除舊鍵。以舊鍵存在與否為閘，故冪等。

import Foundation
@testable import Shared
import Testing

@Suite("組句重排模型繁簡行為偏好之鍵遷移")
struct PrefMgrRerankChineseModeMigrationTests {
  // MARK: Internal

  @Test("① 舊鍵 0／1／2 → 新鍵承接同值、舊鍵消失")
  func legacyValuesAreCarriedOver() {
    for legacyValue in [0, 1, 2] {
      withCleanDefaults { defaults in
        defaults.set(legacyValue, forKey: Self.legacyKey)
        let prefs = PrefMgr(store: defaults)
        // 建立之後才壓成其他合法值 ⇒ 若最終等於 legacyValue，來源必是遷移。
        defaults.set(4, forKey: Self.newKey)
        prefs.fixOddPreferencesCore()
        #expect(defaults.object(forKey: Self.newKey) as? Int == legacyValue)
        #expect(prefs.externalRerankerChineseModeBehavior == legacyValue)
        #expect(defaults.object(forKey: Self.legacyKey) == nil)
      }
    }
  }

  @Test("② 舊鍵不存在 → 新鍵不動（不重設為出廠值）")
  func absentLegacyKeyLeavesNewKeyAlone() {
    withCleanDefaults { defaults in
      let prefs = PrefMgr(store: defaults)
      defaults.set(3, forKey: Self.newKey)
      prefs.fixOddPreferencesCore()
      #expect(defaults.object(forKey: Self.newKey) as? Int == 3)
      #expect(prefs.externalRerankerChineseModeBehavior == 3)
      #expect(defaults.object(forKey: Self.legacyKey) == nil)
    }
  }

  @Test("③ 兩鍵並存 → 以舊鍵為準、舊鍵消失")
  func legacyKeyWinsWhenBothExist() {
    withCleanDefaults { defaults in
      defaults.set(2, forKey: Self.legacyKey)
      let prefs = PrefMgr(store: defaults)
      defaults.set(4, forKey: Self.newKey)
      prefs.fixOddPreferencesCore()
      #expect(prefs.externalRerankerChineseModeBehavior == 2)
      #expect(defaults.object(forKey: Self.newKey) as? Int == 2)
      #expect(defaults.object(forKey: Self.legacyKey) == nil)
    }
  }

  @Test("④ 舊鍵值越界 → 歸回預設 0、舊鍵消失")
  func outOfRangeLegacyValueFallsBackToDefault() {
    withCleanDefaults { defaults in
      defaults.set(9, forKey: Self.legacyKey)
      let prefs = PrefMgr(store: defaults)
      prefs.fixOddPreferencesCore()
      #expect(prefs.externalRerankerChineseModeBehavior == 0)
      #expect(defaults.object(forKey: Self.newKey) as? Int == 0)
      #expect(defaults.object(forKey: Self.legacyKey) == nil)
    }
  }

  @Test("⑤ 冪等：連跑兩次之結果相同")
  func migrationIsIdempotent() {
    for legacyValue in [0, 1, 2] {
      withCleanDefaults { defaults in
        defaults.set(legacyValue, forKey: Self.legacyKey)
        let prefs = PrefMgr(store: defaults)
        prefs.fixOddPreferencesCore()
        let afterFirst = Self.snapshot(defaults)
        prefs.fixOddPreferencesCore()
        let afterSecond = Self.snapshot(defaults)
        #expect(afterFirst == afterSecond, "legacyValue=\(legacyValue)")
        #expect(defaults.object(forKey: Self.newKey) as? Int == legacyValue)
        #expect(defaults.object(forKey: Self.legacyKey) == nil)
      }
    }
  }

  // MARK: Private

  private static let legacyKey = "ExternalRerankerChineseModeLimit"
  private static let newKey = UserDef.kExternalRerankerChineseModeBehavior.rawValue

  /// 某鍵之現值快照（含「不存在」與「存在但為 0」之區分）。
  private static func snapshot(_ store: InMemoryDefaultsStore) -> [String: Int?] {
    var result = [String: Int?]()
    [legacyKey, newKey].forEach { key in
      result[key] = store.object(forKey: key) as? Int
    }
    return result
  }

  private func withCleanDefaults(_ body: (InMemoryDefaultsStore) -> ()) {
    body(InMemoryDefaultsStore())
  }
}
