// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import Foundation
import LexiconAssembly
import Shared

extension ChineseConverter {
  // MARK: Public

  private static let hotenkaSingleton: HotenkaChineseConverter? = {
    guard let path = LXMgr.getBundleDataPath("convdict", ext: "stringmap") else { return nil }
    return try? HotenkaChineseConverter(stringMapPath: path)
  }()

  /// 供 DOTF 重排（P423）於背景使用之唯讀轉換器：方向由快照明確傳入，不讀全域輸入模式。
  ///
  /// 於主執行緒建立並預先取得轉換器實例，回傳的閉包只持有 Sendable 的轉換器，
  /// 故背景呼叫不會碰觸任何主執行緒狀態；資料不可用時回傳 `nil`，由引擎中止該次重排。
  public static func makeRerankTextConverter() -> LXAssembly.RerankTextConverter {
    makeRerankTextConverter(using: hotenkaSingleton)
  }

  static func makeRerankTextConverter(
    using converter: HotenkaChineseConverter?
  )
    -> LXAssembly.RerankTextConverter {
    LXAssembly.RerankTextConverter { text, conversion in
      switch conversion {
      case .none:
        return text
      case .simplifiedToTraditional:
        guard let converter else { return nil }
        return converter.convert(text, to: .zhHantTW)
      case .traditionalToSimplified:
        guard let converter else { return nil }
        return converter.convert(text, to: .zhHansCN)
      }
    }
  }

  /// CrossConvert.
  ///
  /// - Parameter string: Text in Original Script.
  /// - Returns: Text converted to Different Script.
  public static func crossConvert(_ string: String) -> String {
    switch IMEApp.currentInputMode {
    case .imeModeCHS:
      return hotenkaSingleton?.convert(string, to: .zhHantTW) ?? string
    case .imeModeCHT:
      return hotenkaSingleton?.convert(string, to: .zhHansCN) ?? string
    default:
      return string
    }
  }

  /// 針對磁帶模式的敲字內容做繁簡轉換操作。具體轉換結果受輸入法偏好設定所影響。
  /// - Parameter string: 轉換對象，會被直接修改。
  public static func cassetteConvert(_ string: inout String) {
    // 0 為不轉換，1 為全轉換，2 為僅轉簡，3 為僅轉繁。
    switch PrefMgr.shared.forceCassetteChineseConversion {
    case 1:
      switch IMEApp.currentInputMode {
      case .imeModeCHS: string = hotenkaSingleton?.convert(string, to: .zhHansCN) ?? string
      case .imeModeCHT: string = hotenkaSingleton?.convert(string, to: .zhHantTW) ?? string
      case .imeModeNULL: break
      }
    case 2: if IMEApp.currentInputMode == .imeModeCHS {
        string = hotenkaSingleton?.convert(string, to: .zhHansCN) ?? string
      }
    case 3: if IMEApp.currentInputMode == .imeModeCHT {
        string = hotenkaSingleton?.convert(string, to: .zhHantTW) ?? string
      }
    default: return
    }
  }

  public static func cnvTradToKangXi(_ strObj: String) -> String {
    // 步天歌的康熙字典存有「一對多」的轉換情形：單字「才／參／核」各具多個義項，字典卻
    // 無條件取單一義項（才→纔、參→蔘、核→覈），會抹掉源字的其他常見義項（如天才／
    // 參加／核心）。此處先攔截「輸入內容僅為單字『才／參／核』」的情形：直接原樣返回、
    // 不經過 Hotenka 資料庫查詢，以免繁體中文用戶在康熙模式下無法正常輸入這些字。
    switch strObj {
    case "核", "才", "參": return strObj
    default: break
    }
    return hotenkaSingleton?.convert(strObj, to: .zhHantKX) ?? strObj
  }

  public static func cnvTradToJIS(_ strObj: String) -> String {
    // 該轉換是由康熙繁體轉換至日語當用漢字的，所以需要先跑一遍康熙轉換。
    let strObj = cnvTradToKangXi(strObj)
    var result = hotenkaSingleton?.convert(strObj, to: .zhHansJP) ?? strObj
    processKanjiRepeatSymbol(target: &result)
    return result
  }

  /// 影響繁簡轉換結果的 config 快照；任一項變動都會使對應快取條目失效。
  private struct KanjiConversionConfig: Equatable {
    static var current: Self {
      .init(
        cassetteEnabled: PrefMgr.shared.cassetteEnabled,
        forceCassetteChineseConversion: PrefMgr.shared.forceCassetteChineseConversion,
        inputMode: IMEApp.currentInputMode,
        kanjiConversionPreferences: PrefMgr.shared.kanjiConversionPreferences
      )
    }

    var cassetteEnabled: Bool
    var forceCassetteChineseConversion: Int
    var inputMode: Shared.InputMode
    var kanjiConversionPreferences: Int
  }

  /// 繁簡轉換結果的快取（keyed by 原始字串），僅供 kanjiConversionIfRequired 使用。
  /// 每個條目帶 config 快照；快照一變即視為 miss 並覆寫。容量封頂 4096 筆，滿時整池清空。
  private static var kanjiConversionCache: [String: (result: String, config: KanjiConversionConfig)] = [:]
  private static let kanjiConversionCacheLock = NSLock()

  public static func kanjiConversionIfRequired(_ text: String) -> String {
    kanjiConversionCacheLock.withLock {
      let config = KanjiConversionConfig.current
      if let cached = kanjiConversionCache[text], cached.config == config {
        return cached.result
      }
      let result = performKanjiConversionIfRequired(text)
      if kanjiConversionCache.count >= 4_096 { kanjiConversionCache.removeAll() }
      kanjiConversionCache[text] = (result: result, config: config)
      return result
    }
  }

  private static func performKanjiConversionIfRequired(_ text: String) -> String {
    var text = text
    if PrefMgr.shared.cassetteEnabled { cassetteConvert(&text) }
    guard IMEApp.currentInputMode == .imeModeCHT else { return text }
    switch PrefMgr.shared.kanjiConversionPreferences {
    case 1: return Self.cnvTradToKangXi(text)
    case 2: return Self.cnvTradToJIS(text)
    default: return text
    }
  }
}
