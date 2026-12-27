// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import Foundation
import Shared
import Testing

@testable import MainAssembly4Darwin

// MARK: - CCBridgeTests

/// 步天歌繁簡／康熙轉換橋接（`ChineseConverter` 於 Darwin 宿主的擴充）單元測試。
///
/// 該橋接的資料源是隨 App bundle 出貨的 `convdict.stringmap`；使用者若啟用「副廠核心辭典」，
/// 路徑會改走容器、內容未必與出貨版本一致——故本測試於執行期間顯式關閉該偏好，
/// 使斷言對象恆為出貨資料。轉換器本身是行程級的惰性單例，故本 Suite 不再另行重設全域狀態。
@Suite(.serialized)
final class CCBridgeTests {
  // MARK: Lifecycle

  init() {
    OSUtils.defaultsStore = InMemoryDefaultsStore()
  }

  // MARK: Internal

  /// 康熙轉換的「一對多」攔截與字詞消歧：
  /// - 單字「才／參／核」直接原樣返回（各具多義，字典不再無條件取單一義項）。
  /// - 字詞層：常見義項詞（天才／參加／核心）維持原字；罕見義項詞（剛才／人參／核實）
  ///   仍轉古典字形（剛纔／人蔘／覈實）。
  /// - 對照組：異體字正寫（為→爲、吃→喫）仍正常轉換、資料庫仍生效。
  @Test
  func test506_KangXiConversionKeepsSingleCaiAsIs() throws {
    let prefs = PrefMgr.sharedSansDidSetOps
    let originalUseAftermarketCoreLexicon = prefs.useAftermarketCoreLexicon
    prefs.useAftermarketCoreLexicon = false
    defer { prefs.useAftermarketCoreLexicon = originalUseAftermarketCoreLexicon }

    // 單字攔截
    #expect(ChineseConverter.cnvTradToKangXi("才") == "才")
    #expect(ChineseConverter.cnvTradToKangXi("參") == "參")
    #expect(ChineseConverter.cnvTradToKangXi("核") == "核")
    // 字詞層：常見義項維持原字（語料已移除破壞性單字對映）
    #expect(ChineseConverter.cnvTradToKangXi("天才") == "天才")
    #expect(ChineseConverter.cnvTradToKangXi("參加") == "參加")
    #expect(ChineseConverter.cnvTradToKangXi("核心") == "核心")
    // 字詞層：罕見義項仍轉古典字形（語料補消歧條目）
    #expect(ChineseConverter.cnvTradToKangXi("剛才") == "剛纔")
    #expect(ChineseConverter.cnvTradToKangXi("人參") == "人蔘")
    #expect(ChineseConverter.cnvTradToKangXi("核實") == "覈實")
    // 對照組：異體字正寫與資料庫仍生效
    #expect(ChineseConverter.cnvTradToKangXi("為") == "爲")
    #expect(ChineseConverter.cnvTradToKangXi("吃") == "喫")
  }

  /// P423：DOTF 轉換器依快照明確方向轉換（不讀全域輸入模式），且資料缺失時回 nil 令引擎中止。
  @Test
  func testP423RerankTextConverterUsesExplicitDirectionAndFailsClosedWhenMissing() throws {
    let missing = ChineseConverter.makeRerankTextConverter(using: nil)
    #expect(missing.convert("为家国命运而读书", using: .none) == "为家国命运而读书")
    #expect(missing.convert("为家国命运而读书", using: .simplifiedToTraditional) == nil)
    #expect(missing.convert("為家國命運而讀書", using: .traditionalToSimplified) == nil)

    let prefs = PrefMgr.sharedSansDidSetOps
    let originalUseAftermarketCoreLexicon = prefs.useAftermarketCoreLexicon
    prefs.useAftermarketCoreLexicon = false
    defer { prefs.useAftermarketCoreLexicon = originalUseAftermarketCoreLexicon }

    let converter = ChineseConverter.makeRerankTextConverter()
    #expect(
      converter.convert("为家国命运而读书", using: .simplifiedToTraditional)
        == "為家國命運而讀書"
    )
    #expect(
      converter.convert("為家國命運而讀書", using: .traditionalToSimplified)
        == "为家国命运而读书"
    )
    // `.none` 不轉換，即使文字本身可被轉向。
    #expect(converter.convert("为家国命运而读书", using: .none) == "为家国命运而读书")
  }
}
