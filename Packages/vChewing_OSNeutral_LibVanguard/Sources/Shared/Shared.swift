// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

#if canImport(CoreFoundation)
  import CoreFoundation
#endif
import Foundation
@_exported import SwiftExtension

#if canImport(OSLog)
  import OSLog
#endif

/// 寫一則偵錯日誌。
///
/// 寫出發生在系統記錄之寫入巷上（``OSUtils/consoleLog(_:)``），故本呼叫不等待記錄守護行程——
/// 以免在 IMK 事件鏈路上製造打字遲鈍。
///
/// - Parameters:
///   - forced: 是否無視 `_DebugMode` 而強制寫出。此類訊息係「相隔數日才發作」之故障的唯一
///     取證途徑，故**當場排空寫入巷**：非同步之遺失風險不落在這一批訊息上。
///   - strPrint: 訊息本文。
public func vCLogIsEnabled(forced: Bool = false) -> Bool {
  // 測試模式下僅於指定過濾參數（如 swift test --filter ...）時輸出，
  // 以免 mixedAlnum 等大量觸發偵錯路徑的案例在完整測試時刷屏。
  if OSUtils.isRunningUnitTests, !hasTestFilterArguments() {
    return false
  }
  return forced || OSUtils.defaultsStore.bool(forKey: "_DebugMode")
}

public func vCLog(forced: Bool = false, _ strPrint: StringLiteralType) {
  guard vCLogIsEnabled(forced: forced) else { return }
  OSUtils.consoleLog("vChewingDebug: \(strPrint)")
  if forced {
    OSUtils.flushConsoleLog()
  }
}

/// 偵測目前程序是否帶有測試過濾參數（例如 `swift test --filter ...`、`--skip ...` 或 XCTest 的 `-XCTest ...`）。
private func hasTestFilterArguments() -> Bool {
  ProcessInfo.processInfo.arguments.contains {
    $0.hasPrefix("--filter") || $0.hasPrefix("--skip") || $0.hasPrefix("-XCTest")
  }
}

// MARK: - TooltipColorState

public enum TooltipColorState {
  case normal
  case information
  case redAlert
  case warning
  case denialOverflow
  case denialInsufficiency
  case prompt
  case succeeded
}

// MARK: - StateType

/// 用以讓每個狀態自描述的 enum。
public enum StateType: String {
  /// 未啟用：目前沒有客體在收字，或使用者已切換到別的輸入法。
  case ofDeactivated = "Deactivated"
  /// 無未遞交內容：剛切換到唯音，或上一輪已遞交完畢。
  /// 亦用以清空組字區——`switchState` 會在此結算殘留內容。
  case ofEmpty = "Empty"
  /// 中絕：回到無內容狀態，但**不遞交**上一輪的組字內容；常用於取消輸入。
  /// 此狀態僅為過渡：`switchState` 會立刻將其正規化為 `.ofEmpty`。
  case ofAbortion = "Abortion"
  /// 遞交：承載要送給客體的文字。通常緊接 `.ofEmpty`；
  /// 若先前的組字內容尚未結算，須先經 `.ofEmpty`，否則會被丟棄。
  case ofCommitting = "Committing"
  /// 關聯詞：在逐字選字或關聯詞模式下，挑選接在前一個字後面的詞。
  case ofAssociates = "Associates"
  /// 組字中：組字區有未遞交的內容，游標與標記皆在此語境內。
  case ofInputting = "Inputting"
  /// 標記中：在組字區內選定一段範圍，準備加詞、降頻或濾除。
  case ofMarking = "Marking"
  /// 選字中：候選窗已展開，等待使用者選擇。
  case ofCandidates = "Candidates"
  /// 符號表：分類分層符號選單展開；沿用候選窗的導覽機制，但資料源不同。
  case ofSymbolTable = "SymbolTable"
}

// MARK: - KeyboardParser

public enum KeyboardParser: Int, CaseIterable {
  case ofStandard = 0
  case ofETen = 1
  case ofIBM = 4
  case ofMiTAC = 5
  case ofSeigyou = 8
  case ofFakeSeigyou = 6
  case ofDachen26 = 7
  case ofETen26 = 3
  case ofHsu = 2
  case ofStarlight = 9
  case ofAlvinLiu = 10
  case ofHanyuPinyin = 100
  case ofSecondaryPinyin = 101
  case ofYalePinyin = 102
  case ofHualuoPinyin = 103
  case ofUniversalPinyin = 104
  case ofWadeGilesPinyin = 105
  /// 使用者自訂之雙拼方案（其內容存於 `UserDef.kDualpinSchemaJSON`）。取值域之下界 200。
  ///
  /// 雙拼族**不**與拼音方案共用同一連續段（拼音：100…105、雙拼：200…203）：雙拼係拼音打字
  /// 之加掛模式，其方案選擇另由 `UserDef.kKeyboardParser4Dualpin` 承載，故兩者之值域必須分離，
  /// 否則「拼音槽裡放了雙拼值」這種混合態無從以值辨識（見 `KeyboardParser.isPinyin`）。
  /// 宣告序即值序：使用者自備者取下界 200，其後依序為原廠方案 201…203。
  case ofDualpinCustom = 200
  /// 微軟雙拼（MSPY）。雙拼方案之鍵序翻譯由 `Arimitsu` 模組承擔、組音區之注音排列仍為
  /// 漢語拼音（見 `ensureKeyboardParser()`）。
  case ofDualpinMSPY = 201
  /// GB/T 34947-2017 之雙拼方案。
  case ofDualpinGBT17 = 202
  /// 首道雙拼方案。
  case ofDualpinShoudao = 203

  // MARK: Public

  /// 該排列是否為雙拼方案族（其鍵序須經 `Arimitsu` 翻譯方可成為讀音）。
  public var isDualpin: Bool {
    switch self {
    case .ofDualpinCustom, .ofDualpinGBT17, .ofDualpinMSPY, .ofDualpinShoudao: return true
    default: return false
    }
  }

  /// 該排列是否為注音方案族（臺灣注音：大千、倚天、許氏、倉頡……等十案）。
  ///
  /// 注音側之值域恆為 `0…10`，故以此為唯一判準即可。
  public var isZhuyin: Bool { rawValue < 100 }

  /// 該排列是否為拼音方案族（不含雙拼）。
  ///
  /// 不得再以 `rawValue >= 100` 判定拼音：雙拼族自 200 起亦滿足該條件，卻屬另一模式
  /// （其組音區雖為漢語拼音，方案選擇與拼音方案互不相干）。
  public var isPinyin: Bool { rawValue >= 100 && !isDualpin }

  public var localizedMenuName: String {
    let rawString: String = {
      switch self {
      case .ofStandard: return "i18n:KeyboardLayout.DachenMicrosoftStandard"
      case .ofETen: return "i18n:KeyboardLayout.EtenTraditional"
      case .ofIBM: return "i18n:KeyboardLayout.IBM"
      case .ofMiTAC: return "i18n:KeyboardLayout.MiTAC"
      case .ofSeigyou: return "i18n:KeyboardLayout.Seigyou"
      case .ofFakeSeigyou: return "i18n:KeyboardLayout.FakeSeigyou"
      case .ofDachen26: return "i18n:KeyboardLayout.Dachen26"
      case .ofETen26: return "i18n:KeyboardLayout.Eten26"
      case .ofHsu: return "i18n:KeyboardLayout.Hsu"
      case .ofStarlight: return "i18n:KeyboardLayout.Starlight"
      case .ofAlvinLiu: return "i18n:KeyboardLayout.AlvinLiuImitative"
      case .ofHanyuPinyin: return "i18n:TypingMethod.HanyuPinyinNumeral"
      case .ofSecondaryPinyin: return "i18n:TypingMethod.SecondaryPinyinNumeral"
      case .ofYalePinyin: return "i18n:TypingMethod.YalePinyinNumeral"
      case .ofHualuoPinyin: return "i18n:TypingMethod.HualuoPinyinNumeral"
      case .ofUniversalPinyin: return "i18n:TypingMethod.UniversalPinyinNumeral"
      case .ofWadeGilesPinyin: return "i18n:TypingMethod.WadeGilesPinyinNumeral"
      case .ofDualpinCustom: return "i18n:KeyboardLayout.DualpinCustom"
      case .ofDualpinMSPY: return "i18n:KeyboardLayout.DualpinMSPY"
      case .ofDualpinGBT17: return "i18n:KeyboardLayout.DualpinGBT17"
      case .ofDualpinShoudao: return "i18n:KeyboardLayout.DualpinShoudao"
      }
    }()
    return rawString.i18n
  }

  public var name: String {
    switch self {
    case .ofStandard:
      return "Standard"
    case .ofETen:
      return "ETen"
    case .ofHsu:
      return "Hsu"
    case .ofETen26:
      return "ETen26"
    case .ofIBM:
      return "IBM"
    case .ofMiTAC:
      return "MiTAC"
    case .ofFakeSeigyou:
      return "FakeSeigyou"
    case .ofDachen26:
      return "Dachen26"
    case .ofSeigyou:
      return "Seigyou"
    case .ofStarlight:
      return "Starlight"
    case .ofAlvinLiu:
      return "AlvinLiu"
    case .ofHanyuPinyin:
      return "HanyuPinyin"
    case .ofSecondaryPinyin:
      return "SecondaryPinyin"
    case .ofYalePinyin:
      return "YalePinyin"
    case .ofHualuoPinyin:
      return "HualuoPinyin"
    case .ofUniversalPinyin:
      return "UniversalPinyin"
    case .ofWadeGilesPinyin:
      return "WadeGilesPinyin"
    case .ofDualpinCustom:
      return "DualpinCustom"
    case .ofDualpinMSPY:
      return "DualpinMSPY"
    case .ofDualpinGBT17:
      return "DualpinGBT17"
    case .ofDualpinShoudao:
      return "DualpinShoudao"
    }
  }
}

// MARK: - CandidateKey

#if compiler(>=6.2)
  nonisolated public enum CandidateKey {
    /// 僅列舉那些需要專門檢查才能發現的那種無法自動排除的錯誤。
    nonisolated public enum ValidationError {
      case noError
      case invalidCharacters
      case countMismatch
    }
  }
#else
  public enum CandidateKey {
    /// 僅列舉那些需要專門檢查才能發現的那種無法自動排除的錯誤。
    public enum ValidationError {
      case noError
      case invalidCharacters
      case countMismatch
    }
  }
#endif

extension CandidateKey.ValidationError {
  nonisolated public var description: String {
    switch self {
    case .invalidCharacters:
      return "- "
        + "i18n:ErrorMessage.CandidateKeysASCIIOnly".i18n
        + "\n" + "- " + "i18n:CandidateKey.ValidationError.AssignedForOtherPurposes".i18n
        + "\n" + "- " + "i18n:ErrorMessage.CandidateKeysNoSpace".i18n
    case .countMismatch:
      return "- " + "i18n:ErrorMessage.MinCandidateKeys".i18n
        + "\n" + "- " + "i18n:ErrorMessage.MaxCandidateKeys".i18n
    case .noError:
      return ""
    }
  }
}

extension CandidateKey {
  nonisolated public static let suggestions: [String] = [
    "123456", "123456789", "234567890", "QWERTYUIO", "QWERTASDF", "ASDFGH", "ASDFZXCVB",
  ]

  nonisolated public static var defaultKeys: String { suggestions[0] }

  /// 校驗選字鍵參數資料值的合法性。
  /// - Remark: 傳入的參數值得事先做過下述處理：
  /// ```
  /// .trimmingCharacters(in: .whitespacesAndNewlines).deduplicated
  /// ```
  /// - Parameters:
  ///   - candidateKeys: 傳入的參數值
  ///   - excluding: 指定哪些按鍵無法用作選字鍵
  /// - Returns: 返回 nil 的話，證明沒有錯誤；否則會返回錯誤描述訊息。
  nonisolated public static func validate(
    keys candidateKeys: String, excluding forbiddenChars: String = ""
  )
    -> String? {
    let candidateKeys = candidateKeys.lowercased()
    let forbiddenChars = forbiddenChars.lowercased()
    var result = ValidationError.noError
    charValidityCheck: for neta in candidateKeys {
      if String(neta) == " " || forbiddenChars.contains(neta) {
        result = Self.ValidationError.invalidCharacters
        break charValidityCheck
      }
      for subNeta in neta.unicodeScalars {
        if !subNeta.isPrintableASCII {
          result = Self.ValidationError.invalidCharacters
          break charValidityCheck
        }
      }
    }
    if !(6 ... 10).contains(candidateKeys.count) {
      result = Self.ValidationError.countMismatch
    }
    return result == ValidationError.noError ? nil : result.description
  }
}

// MARK: - Shared

public enum Shared {
  // The type of input modes.
  public enum InputMode: String, CaseIterable, Identifiable, Sendable {
    case imeModeCHS = "org.atelierInmu.inputmethod.vChewing.IMECHS"
    case imeModeCHT = "org.atelierInmu.inputmethod.vChewing.IMECHT"
    case imeModeNULL = ""

    // MARK: Public

    public static var validCases: [Self] {
      [.imeModeCHS, .imeModeCHT]
    }

    public var id: String { rawValue }

    public var reversed: Shared.InputMode {
      switch self {
      case .imeModeCHS:
        return .imeModeCHT
      case .imeModeCHT:
        return .imeModeCHS
      case .imeModeNULL:
        return .imeModeNULL
      }
    }

    public var localizedDescription: String { description.i18n }

    public var description: String {
      switch self {
      case .imeModeCHS:
        return "i18n:LanguageName.LocaleCodeZHHans"
      case .imeModeCHT:
        return "i18n:LanguageName.LocaleCodeZHHant"
      case .imeModeNULL:
        return "i18n:Common.PleaseSelect"
      }
    }

    public var nonUTFEncoding: UInt32? {
      switch self {
      case .imeModeCHS: return 1_586 // .GB_18030_2000
      case .imeModeCHT: return 2_566 // .big5_HKSCS_1999
      default: return nil
      }
    }

    public var nonUTFEncodingInitials: String? {
      switch self {
      case .imeModeCHS: return "GB"
      case .imeModeCHT: return "Big5"
      default: return nil
      }
    }
  }

  // Supported locales.
  public static let arrSupportedLocales: [String] = ["en", "zh-Hant", "zh-Hans", "ja"]
}
