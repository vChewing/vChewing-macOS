// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation

// MARK: - UserDef

/// 偏好鍵之命名紀律：
/// - `rawValue` 即 `UserDefaults` 之鍵。**一經發佈即不得更名**；唯一例外是同時提供冪等遷移
///   （`PrefMgr.migrateDeprecatedSettings()`：以舊鍵存在與否為閘、搬值後移除舊鍵）。
///   既有之例：`UseExternalFactoryDict` → `UseAftermarketCoreLexicon`（P379）。
/// - **不得以 ASCII 雙底線 `__` 開頭**：該前綴保留給偏好交換格式之中介鍵
///   （`__UserDefMeta`），而匯入端對根層所有 `__` 起頭之鍵一律**無條件摘除**
///   ——故以 `__` 開頭之偏好鍵會永遠無法匯入。
/// - 單底線 `_` 不在此限：`_DebugMode` 等即為既有的合法鍵。
public enum UserDef: String, CaseIterable, Identifiable, Sendable {
  // MARK: - Cases.

  case kIsDebugModeEnabled = "_DebugMode"
  case kFailureFlagForPOMObservation = "_FailureFlag_POMObservation"
  case kUserPhrasesDatabaseBypassed = "UserPhrasesDatabaseBypassed"
  case kReplaceSymbolMenuNodeWithUserSuppliedData = "ReplaceSymbolMenuNodeWithUserSuppliedData"
  case kCandidateServiceMenuContents = "CandidateServiceMenuContents"
  case kRespectClientAccentColor = "RespectClientAccentColor"
  case kAlwaysUsePCBWithElectronBasedClients = "AlwaysUsePCBWithElectronBasedClients"
  case kSecurityHardenedCompositionBuffer = "SecurityHardenedCompositionBuffer"
  case kCheckAbusersOfSecureEventInputAPI = "CheckAbusersOfSecureEventInputAPI"
  /// 安全代理掃描器上一輪之起動時刻（`timeIntervalSince1970`；0 即無紀錄）。
  case kSecurityAgentSessionBootedAt = "_SecurityAgent_SessionBootedAt"
  /// 安全代理掃描器上一輪之最後心跳時刻（`timeIntervalSince1970`；0 即無紀錄）。
  case kSecurityAgentSessionHeartbeatAt = "_SecurityAgent_SessionHeartbeatAt"
  /// 安全代理掃描器上一輪之乾淨結束時刻（`timeIntervalSince1970`；不早於起動時刻即算乾淨結束）。
  case kSecurityAgentSessionCleanExitAt = "_SecurityAgent_SessionCleanExitAt"
  /// 安全代理掃描器之連續非正常結束次數。
  case kSecurityAgentAbnormalDeathStreak = "_SecurityAgent_AbnormalDeathStreak"
  case kDeltaOfCalendarYears = "DeltaOfCalendarYears"
  case kMostRecentInputMode = "MostRecentInputMode"
  case kCassettePath = "CassettePath"
  case kUserDataFolderSpecified = "UserDataFolderSpecified"
  case kCheckUpdateAutomatically = "CheckUpdateAutomatically"
  /// 是否盡量使用副廠核心辭典（舊稱「外置原廠辭典」）。
  /// - Note: 舊儲存鍵 `UseExternalFactoryDict` 由 `PrefMgr.migrateDeprecatedSettings()` 冪等遷移：
  ///   舊鍵存在即承接其值並移除（兩鍵並存時以舊鍵為準）。
  case kUseAftermarketCoreLexicon = "UseAftermarketCoreLexicon"
  /// 是否以 MMAP（檔案映射）讀取原廠核心辭典。預設 `true`。
  ///
  /// 只影響「怎麼載入」、不影響查詢結果；變更後須重新載入核心辭典方生效。
  case kCoreLexiconMMAPEnabled = "CoreLexiconMMAPEnabled"
  /// 是否啟用外部 DOTF 組句重排模型。預設 `false`；由組句引擎先給出高分組句候選，再由模型重新評分擇優。
  case kUseExternalReranker = "UseExternalReranker"
  /// 組句重排模型建議有效度百分比（10…100，預設 100）。
  case kExternalRerankerEffectivenessRate = "ExternalRerankerEffectivenessRate"
  /// 組句重排模型的繁簡模式與跨腳本轉換：0 不刻意限定、1 僅限繁體、2 僅限簡體、3 原模型為繁體、4 原模型為簡體（預設 0）。
  /// - Note: 舊儲存鍵 `ExternalRerankerChineseModeLimit` 由 `PrefMgr.migrateDeprecatedSettings()` 冪等遷移。
  case kExternalRerankerChineseModeBehavior = "ExternalRerankerChineseModeBehavior"
  /// 外部 reranker 的 manifest 路徑（空字串表尚未設定）。
  case kExternalRerankerManifestPath = "ExternalRerankerManifestPath"
  /// 停用外部 reranker 的用戶端 bundle identifier 清單。
  case kExternalRerankerDisabledClients = "ExternalRerankerDisabledClients"
  case kKanjiConversionPreferences = "KanjiConversionPreferences"
  case kKeyboardParser4Pinyin = "KeyboardParser4Pinyin"
  case kKeyboardParser4Zhuyin = "KeyboardParser4Zhuyin"
  /// 拼音打字時所採用之雙拼方案（值域 200…203，見 `KeyboardParser`）。
  case kKeyboardParser4Dualpin = "KeyboardParser4Dualpin"
  case kPinyinTypingEnabled = "PinyinTypingEnabled"
  /// 拼音打字時是否啟用雙拼（將字母鍵序按雙拼方案翻譯成讀音）。
  case kDualpinEnabledForPinyinTyping = "DualpinEnabledForPinyinTyping"
  /// 使用者自訂雙拼方案之 JSON 原文（空字串表「尚未匯入」）。內建方案不經此槽。
  case kDualpinSchemaJSON = "DualpinSchemaJSON"
  case kBasicKeyboardLayout = "BasicKeyboardLayout"
  case kAlphanumericalKeyboardLayout = "AlphanumericalKeyboardLayout"
  case kShowModeDescriptionOnActivatingServer = "ShowModeDescriptionOnActivatingServer"
  case kShowNotificationsWhenTogglingCapsLock = "ShowNotificationsWhenTogglingCapsLock"
  case kShowNotificationsWhenTogglingEisu = "ShowNotificationsWhenTogglingEisu"
  case kShowNotificationsWhenTogglingShift = "ShowNotificationsWhenTogglingShift"
  case kSpecifiedNotifyUIColorScheme = "OverrideNotifyUIColorScheme"
  case kCandidateListTextSize = "CandidateListTextSize"
  case kPopupCompositionBufferTextSize = "PopupCompositionBufferTextSize"
  case kAlwaysExpandCandidateWindow = "AlwaysExpandCandidateWindow"
  case kCandidateWindowShowOnlyOneLine = "CandidateWindowShowOnlyOneLine"
  case kEnforceSingleLineCandidateWindowLayout4SCPC = "EnforceSingleLineCandidateWindowLayout4SCPC"
  case kAppleLanguages = "AppleLanguages"
  case kShouldAutoReloadUserDataFiles = "ShouldAutoReloadUserDataFiles"
  case kUseRearCursorMode = "UseRearCursorMode"
  case kCandidateStateJKHLBehavior = "CandidateStateJKHLBehavior"
  case kUseShiftQuestionToCallServiceMenu = "UseShiftQuestionToCallServiceMenu"
  case kUseDynamicCandidateWindowOrigin = "UseDynamicCandidateWindowOrigin"
  case kUseHorizontalCandidateList = "UseHorizontalCandidateList"
  case kMinCellWidthForHorizontalMatrix = "MinCellWidthForHorizontalMatrix"
  case kSpaceKeyBehaviorAgainstICB = "SpaceKeyBehaviorAgainstICB"
  case kCassetteEnabled = "CassetteEnabled"
  case kMixedAlphanumericalEnabled = "MixedAlphanumericalEnabled"
  case kMixedAlnumJudgeReadingsBySequentialRawKeyOrder = "MixedAlnumJudgeReadingsBySequentialRawKeyOrder"
  case kEnableLatchedAlnumStateInMixedAlnumMode = "EnableLatchedAlnumStateInMixedAlnumMode"
  case kFuriousTypingEnabled4Pinyin = "FuriousTypingEnabled4Pinyin"
  case kFuriousTypingEnabled4Zhuyin = "FuriousTypingEnabled4Zhuyin"
  case kCNS11643Enabled = "CNS11643Enabled"
  case kSymbolInputEnabled = "SymbolInputEnabled"
  case kSuppressFactoryUnigramsOfKanaSyllables = "SuppressFactoryUnigramsOfKanaSyllables"
  case kCurrencyNumeralsEnabled = "CurrencyNumeralsEnabled"
  case kHalfWidthPunctuationEnabled = "HalfWidthPunctuationEnable"
  case kCursorPlacementAfterSelectingCandidate = "CursorBehaviorAfterConfirmingCandidate"
  case kDodgeInvalidEdgeCandidateCursorPosition = "DodgeInvalidEdgeCandidateCursorPosition"
  case kEscToCleanInputBuffer = "EscToCleanInputBuffer"
  case kAcceptLeadingIntonations = "AcceptLeadingIntonations"
  case kSpecifyIntonationKeyBehavior = "SpecifyIntonationKeyBehavior"
  case kSuppressTooltipForIntonationKeyOverrideEvents = "SuppressTooltipForIntonationKeyOverrideEvents"
  case kSpecifyShiftBackSpaceKeyBehavior = "SpecifyShiftBackSpaceKeyBehavior"
  case kSpecifyShiftTabKeyBehavior = "SpecifyShiftTabKeyBehavior"
  case kSpecifyShiftSpaceKeyBehavior4CandidateWindow = "SpecifyShiftSpaceKeyBehavior4CandidateWindow"
  case kSpecifyShiftSpaceKeyBehavior4EmptyState = "SpecifyShiftSpaceKeyBehavior4EmptyState"
  case kSpecifyCmdOptCtrlEnterBehavior = "SpecifyCmdOptCtrlEnterBehavior"
  case kReflectBPMFVSInCompositionBuffer = "ReflectBPMFVSInCompositionBuffer"
  case kAllowRescoringSingleKanjiCandidates = "AllowRescoringSingleKanjiCandidates"
  case kUseSCPCTypingMode = "UseSCPCTypingMode"
  case kMaxCandidateLength = "MaxCandidateLength"
  case kBeepSoundPreference = "BeepSoundPreference"
  case kShouldNotFartInLieuOfBeep = "ShouldNotFartInLieuOfBeep"
  case kShowHanyuPinyinInCompositionBuffer = "ShowHanyuPinyinInCompositionBuffer"
  case kInlineDumpPinyinInLieuOfZhuyin = "InlineDumpPinyinInLieuOfZhuyin"
  case kFetchSuggestionsFromPerceptionOverrideModel = "FetchSuggestionsFromPerceptionOverrideModel"
  case kUseFixedCandidateOrderOnSelection = "UseFixedCandidateOrderOnSelection"
  case kAutoCorrectReadingCombination = "AutoCorrectReadingCombination"
  case kReadingNarrationCoverage = "ReadingNarrationCoverage"
  case kAlsoConfirmAssociatedCandidatesByEnter = "AlsoConfirmAssociatedCandidatesByEnter"
  case kKeepReadingUponCompositionError = "KeepReadingUponCompositionError"
  case kBypassNonAppleCapsLockHandling = "BypassNonAppleCapsLockHandling"
  /// Caps Lock 亮燈時的字母大小寫：0 僅按住 Shift 時大寫、1 僅未按 Shift 時大寫、2 一律大寫。預設 `0`。
  case kPreferredLetterCaseWhenCpLkIsOn = "PreferredLetterCaseWhenCpLkIsOn"
  case kShiftEisuToggleOffTogetherWithCapsLock = "ShiftEisuToggleOffTogetherWithCapsLock"
  case kTogglingAlphanumericalModeWithLShift = "TogglingAlphanumericalModeWithLShift"
  case kTogglingAlphanumericalModeWithRShift = "TogglingAlphanumericalModeWithRShift"
  case kUpperCaseLetterKeyBehavior = "UpperCaseLetterKeyBehavior"
  case kNumPadCharInputBehavior = "NumPadCharInputBehavior"
  case kConsolidateContextOnCandidateSelection = "ConsolidateContextOnCandidateSelection"
  case kPreferredRevolverForceLevel = "PreferredRevolverForceLevel"
  case kHardenVerticalPunctuations = "HardenVerticalPunctuations"
  case kTrimUnfinishedReadingsOnCommit = "TrimUnfinishedReadingsOnCommit"
  case kAlwaysShowTooltipTextsHorizontally = "AlwaysShowTooltipTextsHorizontally"
  case kClientsIMKTextInputIncapable = "ClientsIMKTextInputIncapable"
  /// 客體性狀規則之 JSON 原文。舊 `ClientsIMKTextInputIncapable` 於 `migrateDeprecatedSettings()` 冪等遷移至此。
  case kClientTraitRulesJSON = "ClientTraitRulesJSON"
  /// 已停用之內建客體相容規則 ID 清單。獨立於使用者規則 JSON 之外，供 opt-out 之用。
  case kClientManagerDisabledBuiltInRuleIDs = "ClientManagerDisabledBuiltInRuleIDs"
  case kShowTranslatedStrokesInCompositionBuffer = "ShowTranslatedStrokesInCompositionBuffer"
  case kForceCassetteChineseConversion = "ForceCassetteChineseConversion"
  case kShowReverseLookupInCandidateUI = "ShowReverseLookupInCandidateUI"
  case kShowCodePointInCandidateUI = "ShowCodePointInCandidateUI"
  case kAutoCompositeWithLongestPossibleCassetteKey = "AutoCompositeWithLongestPossibleCassetteKey"
  case kShareAlphanumericalModeStatusAcrossClients = "ShareAlphanumericalModeStatusAcrossClients"
  case kPhraseEditorAutoReloadExternalModifications = "PhraseEditorAutoReloadExternalModifications"
  case kClassicHaninKeyboardSymbolModeShortcutEnabled =
    "ClassicHaninKeyboardSymbolModeShortcutEnabled"
  case kFilterNonCNSReadingsForCHTInput = "FilterNonCNSReadingsForCHTInput"
  case kEnforceETenDOSCandidateSequence = "enforceETenDOSCandidateSequence"
  case kRomanNumeralOutputFormat = "RomanNumeralOutputFormat"
  case kReducePOMLifetimeToNoMoreThan12Hours = "ReducePOMLifetimeToNoMoreThan12Hours"

  case kUseSpaceToCommitHighlightedCandidate4SCPC = "UseSpaceToCommitHighlightedCandidate4SCPC"
  case kEnableCandidateWindowAnimation = "EnableCandidateWindowAnimation"

  case kCandidateTextFontName = "CandidateTextFontName"
  case kCandidateKeys = "CandidateKeys"
  case kCandidateNarrationToggleType = "CandidateNarrationToggleType"

  case kAssociatedPhrasesEnabled = "AssociatedPhrasesEnabled"
  case kPhraseReplacementEnabled = "PhraseReplacementEnabled"

  case kUsingHotKeySCPC = "UsingHotKeySCPC"
  case kUsingHotKeyAssociates = "UsingHotKeyAssociates"
  case kUsingHotKeyCNS = "UsingHotKeyCNS"
  case kUsingHotKeyKanjiConversionMode = "UsingHotKeyKanjiConversionMode"
  case kUsingHotKeyPinyinZhuyinTypingSwitch = "UsingHotKeyPinyinZhuyinTypingSwitch"
  case kUsingHotKeyHalfWidthPunctuation = "UsingHotKeyHalfWidthPunctuation"
  case kUsingHotKeyCurrencyNumerals = "UsingHotKeyCurrencyNumerals"
  case kUsingHotKeyCassette = "UsingHotKeyCassette"
  case kUsingHotKeyRevLookup = "UsingHotKeyRevLookup"
  case kUsingHotKeyInputMode = "UsingHotKeyInputMode"
  case kFilterFactoryKanjisOfNonCurrentInputMode = "FilterFactoryKanjisOfNonCurrentInputMode"

  // MARK: - 診斷開關（DevZone 專用；P299）。一律預設 `false`＝維持現行行為。

  /// 停用 `IMKSwift` 對 `IMKServer._private._controllers` 之無條件剔除。
  case kDisableIMKSwiftServerControllerPruning = "_IMKSwift_disableServerControllerPruning"
  /// 停用 `IMKSwift` 剔除 controller 時對該筆登記所對應之客體 XPC 連線所施之作廢。
  case kDisableIMKSwiftEvictedClientInvalidation = "_IMKSwift_disableEvictedClientInvalidation"
  /// 停用 `IMKSwift` 於 controller 停用 3 秒後對 client wrapper 所施之 XPC 終止。
  case kDisableIMKSwiftClientWrapperTermination = "_IMKSwift_disableClientWrapperTermination"
  /// 停用 `IMKSwift` 對 controller 之延遲 dealloc（停用 3 秒後之計時器）。
  case kDisableIMKSwiftControllerDelayedDeallocation = "_IMKSwift_disableControllerDelayedDeallocation"

  // MARK: Public

  // MARK: - DataType：以關聯值嵌入預設值的資料型別列舉。

  /// 嵌入式資料型別列舉：每個 case 的關聯值即為該偏好設定的預設值。
  /// 這使得 `UserDef.dataType` 成為預設值的唯一事實來源（Single Source of Truth）。
  public enum DataType {
    case string(String)
    case bool(Bool)
    case integer(Int)
    case double(Double)
    case arrayOfStrings([String])
    case dictionary([String: Bool])

    // MARK: Public

    /// 從 DataType 關聯值取出預設值（以 `Any` 型別回傳）。
    public var defaultValue: Any {
      switch self {
      case let .bool(v): return v
      case let .integer(v): return v
      case let .double(v): return v
      case let .string(v): return v
      case let .arrayOfStrings(v): return v
      case let .dictionary(v): return v
      }
    }

    /// 供 `defaults write` 指令匯出時使用的型別參數名稱。
    public var defaultsCommandTypeName: String {
      switch self {
      case .string: return "string"
      case .bool: return "bool"
      case .integer: return "integer"
      case .double: return "float"
      case .arrayOfStrings: return "array"
      case .dictionary: return "dict"
      }
    }
  }

  public struct MetaData {
    public var userDef: UserDef
    public var shortTitle: String?
    public var prompt: String?
    public var inlinePrompt: String?
    public var popupPrompt: String?
    public var description: String?
    public var minimumOS: Double = 10.9
    public var options: [Int: String]?
    public var toolTip: String?
  }

  public struct Snapshot {
    // MARK: Lifecycle

    public init(store: any DefaultsStore = OSUtils.defaultsStore) {
      UserDef.allCases.forEach {
        data[$0.rawValue] = store.object(forKey: $0.rawValue)
      }
    }

    // MARK: Public

    public var data: [String: Any] = [:]
  }

  /// 匯入結果：紀錄成功與失敗的項目。
  public struct ImportResult {
    public var successes: [String] = []
    public var failures: [(key: String, reason: String)] = []
  }

  // MARK: - Preference Exchange Format

  /// 交換格式之中介辭典（`__UserDefMeta`）之內容。未知成員收於 `extras`。
  public struct ExchangeMeta: Sendable {
    public var title: String?
    public var description: String?
    public var extras: [String: String] = [:]
    /// 清洗中介辭典時所產生之警告（不使整包失敗）。
    public var warnings: [String] = []
  }

  /// 偏好交換格式所保留之根層鍵前綴。
  public static let jsonExchangeReservedKeyPrefix = "__"
  /// 偏好交換格式之中介辭典之根層鍵。
  public static let jsonExchangeMetaKey = "__UserDefMeta"

  // MARK: - JSON Export / Import

  /// 不應匯出 / 匯入的 UserDef 黑名單。
  /// 包括：Sandbox 相關路徑、介面語言設定、暫態旗標等。
  public static let jsonExchangeBlacklist: Set<UserDef> = [
    .kUserDataFolderSpecified,
    .kCassettePath,
    .kAppleLanguages,
    .kFailureFlagForPOMObservation,
    .kMostRecentInputMode,
    .kCandidateServiceMenuContents,
    .kSecurityAgentSessionBootedAt,
    .kSecurityAgentSessionHeartbeatAt,
    .kSecurityAgentSessionCleanExitAt,
    .kSecurityAgentAbnormalDeathStreak,
  ]

  public var id: String { rawValue }

  // MARK: - SnapShot-Related Methods.

  public static func resetAll(store: any DefaultsStore = OSUtils.defaultsStore) {
    Self.allCases.forEach {
      store.removeObject(forKey: $0.rawValue)
    }
  }

  public static func load(
    from snapshot: Snapshot,
    store: any DefaultsStore = OSUtils.defaultsStore
  ) {
    let data = snapshot.data
    guard !data.isEmpty else { return }
    Self.allCases.forEach {
      store.set(data[$0.rawValue], forKey: $0.rawValue)
    }
  }

  /// 將所有可匯出的 UserDefaults 偏好設定匯出為 JSON Data。
  public static func exportAsJSON(store: any DefaultsStore = OSUtils.defaultsStore) -> Data? {
    var dict = [String: Any]()
    for userDef in Self.allCases {
      guard !jsonExchangeBlacklist.contains(userDef) else { continue }
      // 命名紀律：`__` 前綴保留給交換格式之中介鍵，故永不輸出。
      guard !userDef.rawValue.hasPrefix(jsonExchangeReservedKeyPrefix) else { continue }
      guard let value = store.object(forKey: userDef.rawValue) else { continue }
      dict[userDef.rawValue] = value
    }
    guard JSONSerialization.isValidJSONObject(dict) else { return nil }
    var options: JSONSerialization.WritingOptions = [.prettyPrinted]
    if #available(macOS 10.13, *) {
      options.insert(.sortedKeys)
    }
    return try? JSONSerialization.data(withJSONObject: dict, options: options)
  }

  /// 自既有之扁平字典逐鍵驗證並寫入——由現行 `importFromJSON` 之迴圈原封不動抽出。
  public static func importFromDictionary(
    _ dict: [String: Any],
    store: any DefaultsStore = OSUtils.defaultsStore
  )
    -> ImportResult {
    var result = ImportResult()
    for (key, value) in dict {
      guard let userDef = Self(rawValue: key) else {
        result.failures.append((key: key, reason: "Unknown key"))
        continue
      }
      guard !jsonExchangeBlacklist.contains(userDef) else {
        result.failures.append((key: key, reason: "Blacklisted key"))
        continue
      }
      if let failReason = validateAndApply(userDef: userDef, value: value, store: store) {
        result.failures.append((key: key, reason: failReason))
      } else {
        result.successes.append(key)
      }
    }
    return result
  }

  /// 從 JSON Data 匯入 UserDefaults 偏好設定，回傳匯入結果。
  public static func importFromJSON(
    _ data: Data,
    store: any DefaultsStore = OSUtils.defaultsStore
  )
    -> ImportResult {
    guard let jsonObj = try? JSONSerialization.jsonObject(with: data),
          let dict = jsonObj as? [String: Any]
    else {
      var result = ImportResult()
      result.failures.append((key: "(root)", reason: "Invalid JSON format"))
      return result
    }
    return importFromDictionary(dict, store: store)
  }

  /// 交換格式之完整入口：解碼 → 摘除 `__UserDefMeta` → 逐鍵驗證。
  public static func importFromExchangeJSON(
    _ data: Data,
    store: any DefaultsStore = OSUtils.defaultsStore
  )
    -> (meta: ExchangeMeta?, result: ImportResult) {
    guard let jsonObj = try? JSONSerialization.jsonObject(with: data),
          let dict = jsonObj as? [String: Any]
    else {
      var result = ImportResult()
      result.failures.append((key: "(root)", reason: "Invalid JSON format"))
      return (nil, result)
    }
    let destructured = destructureExchange(dict)
    return (destructured.meta, importFromDictionary(destructured.payload, store: store))
  }

  /// 差異計算：僅回傳「會被實際寫入、且寫入後之值與當前值不同」之鍵（依 rawValue 升冪）。
  /// 此為純查詢，不寫入 `UserDefaults`。
  public static func diffAgainstCurrent(
    _ dict: [String: Any],
    store: any DefaultsStore = OSUtils.defaultsStore
  )
    -> (changed: [Self], result: ImportResult) {
    var changed = Set<Self>()
    var result = ImportResult()
    for (key, value) in dict {
      guard let userDef = Self(rawValue: key) else {
        result.failures.append((key: key, reason: "Unknown key"))
        continue
      }
      guard !jsonExchangeBlacklist.contains(userDef) else {
        result.failures.append((key: key, reason: "Blacklisted key"))
        continue
      }
      switch validatedValue(userDef: userDef, value: value) {
      case let .success(normalized):
        result.successes.append(key)
        if normalized != currentNormalizedValue(userDef: userDef, store: store) {
          changed.insert(userDef)
        }
      case let .failure(failure):
        result.failures.append((key: key, reason: failure.reason))
      }
    }
    return (changed.sorted { $0.rawValue < $1.rawValue }, result)
  }

  /// 自交換格式之根物件摘出 `__UserDefMeta`，回傳「中介辭典」與「已摘除之其餘內容」。
  /// 摘除之判準為「鍵以 `__` 起頭」，故形狀異常者亦不會落進逐鍵驗證。
  public static func destructureExchange(
    _ root: [String: Any]
  )
    -> (meta: ExchangeMeta?, payload: [String: Any]) {
    var payload = [String: Any]()
    for (key, value) in root where !key.hasPrefix(jsonExchangeReservedKeyPrefix) {
      payload[key] = value
    }
    guard let rawMeta = root[jsonExchangeMetaKey] else { return (nil, payload) }
    guard let dict = rawMeta as? [String: Any] else {
      var meta = ExchangeMeta()
      meta.warnings.append("`\(jsonExchangeMetaKey)` 不是辭典，已逕行摘除。")
      return (meta, payload)
    }
    var meta = ExchangeMeta()
    for (key, value) in dict {
      guard let rawString = value as? String else { continue }
      let sanitized = sanitizedExchangeString(rawString)
      if sanitized.wasTruncated {
        meta.warnings.append("成員 `\(key)` 超出 \(exchangeStringLengthLimit) 字元上限，已截斷。")
      }
      switch key {
      case "title": meta.title = sanitized.value
      case "description": meta.description = sanitized.value
      default: meta.extras[key] = sanitized.value
      }
    }
    return (meta, payload)
  }

  // MARK: Private

  /// 已驗證值之歸一化表示法。差異判定與寫入皆以之為單一表示法，俾免跨表示法之偽陽性差異。
  private enum NormalizedValue: Equatable {
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case strings([String])
    case dictionary([String: Bool])
  }

  /// 驗證失敗之原因。`String` 並非 `Error`，故以輕量包裝承載。
  private struct ValidationFailure: Error {
    let reason: String
  }

  /// 交換格式字串成員之長度上限（超出即截斷並記一筆警告）。
  private static let exchangeStringLengthLimit = 512

  /// 清洗交換格式之字串成員：先濾除所有 Unicode 控制字元，再截斷至長度上限。
  /// - Returns: 清洗後之字串、以及「是否確實發生截斷」。
  private static func sanitizedExchangeString(
    _ raw: String
  )
    -> (value: String, wasTruncated: Bool) {
    var cleaned = String()
    for scalar in raw.unicodeScalars where !CharacterSet.controlCharacters.contains(scalar) {
      cleaned.unicodeScalars.append(scalar)
    }
    guard cleaned.count > exchangeStringLengthLimit else { return (cleaned, false) }
    return (String(cleaned.prefix(exchangeStringLengthLimit)), true)
  }

  /// 驗證單一偏好值是否合理，合理則寫入 UserDefaults。
  /// - Returns: 若驗證失敗則回傳失敗原因；成功則回傳 nil。
  private static func validateAndApply(
    userDef: Self,
    value: Any,
    store: any DefaultsStore
  )
    -> String? {
    switch validatedValue(userDef: userDef, value: value) {
    case let .success(normalized):
      apply(normalized, forKey: userDef.rawValue, store: store)
      return nil
    case let .failure(failure):
      return failure.reason
    }
  }

  /// 驗證單一偏好值，成功時回傳歸一化之值（不寫入 `UserDefaults`）。
  /// 接受條件與 `validateAndApply` 完全一致——兩者共用此單一驗證路徑。
  private static func validatedValue(
    userDef: Self,
    value: Any
  )
    -> Result<NormalizedValue, ValidationFailure> {
    switch userDef.dataType {
    case .bool:
      // JSON 數字 0/1 也可視為 Bool。
      if let v = value as? Bool {
        return .success(.bool(v))
      } else if let v = value as? Int, (0 ... 1).contains(v) {
        return .success(.bool(v == 1))
      }
      return .failure(.init(reason: "Expected Bool"))

    case .integer:
      guard let v = value as? Int else {
        // 嘗試從 Double 取整數（JSON 數字皆為 Double）。
        if let d = value as? Double, d == d.rounded() {
          let intVal = Int(d)
          if let reason = validateIntRange(userDef: userDef, value: intVal) {
            return .failure(.init(reason: reason))
          }
          return .success(.int(intVal))
        }
        return .failure(.init(reason: "Expected Int"))
      }
      if let reason = validateIntRange(userDef: userDef, value: v) {
        return .failure(.init(reason: reason))
      }
      return .success(.int(v))

    case .double:
      guard let v = value as? Double ?? (value as? Int).map(Double.init) else {
        return .failure(.init(reason: "Expected Double"))
      }
      if let reason = validateDoubleRange(userDef: userDef, value: v) {
        return .failure(.init(reason: reason))
      }
      return .success(.double(v))

    case .string:
      guard let v = value as? String else { return .failure(.init(reason: "Expected String")) }
      if let reason = validateString(userDef: userDef, value: v) {
        return .failure(.init(reason: reason))
      }
      return .success(.string(v))

    case .arrayOfStrings:
      guard let v = value as? [String] else {
        // 也接受 [Any]，但需要每個元素都是 String。
        if let arr = value as? [Any] {
          let strings = arr.compactMap { $0 as? String }
          guard strings.count == arr.count else {
            return .failure(.init(reason: "Expected Array of Strings"))
          }
          return .success(.strings(strings))
        }
        return .failure(.init(reason: "Expected Array of Strings"))
      }
      return .success(.strings(v))

    case .dictionary:
      guard let v = value as? [String: Bool] else {
        // JSON 解析後可能是 [String: Any]，需要檢查值是否為 Bool。
        if let rawDict = value as? [String: Any] {
          var converted = [String: Bool]()
          for (k, val) in rawDict {
            if let b = val as? Bool {
              converted[k] = b
            } else if let i = val as? Int, (0 ... 1).contains(i) {
              converted[k] = i == 1
            } else {
              return .failure(.init(reason: "Expected Dictionary<String, Bool>"))
            }
          }
          return .success(.dictionary(converted))
        }
        return .failure(.init(reason: "Expected Dictionary<String, Bool>"))
      }
      return .success(.dictionary(v))
    }
  }

  /// 把當前值歸一化以資比較：該鍵不存在時以 `dataType` 之預設值代之。
  private static func currentNormalizedValue(
    userDef: Self,
    store: any DefaultsStore
  )
    -> NormalizedValue? {
    let currentValue = store.object(forKey: userDef.rawValue)
      ?? userDef.dataType.defaultValue
    switch validatedValue(userDef: userDef, value: currentValue) {
    case let .success(normalized): return normalized
    case .failure: return nil
    }
  }

  /// 將歸一化之值寫入 `UserDefaults`。
  private static func apply(
    _ normalized: NormalizedValue,
    forKey key: String,
    store: any DefaultsStore
  ) {
    switch normalized {
    case let .bool(v): store.set(v, forKey: key)
    case let .int(v): store.set(v, forKey: key)
    case let .double(v): store.set(v, forKey: key)
    case let .string(v): store.set(v, forKey: key)
    case let .strings(v): store.set(v, forKey: key)
    case let .dictionary(v): store.set(v, forKey: key)
    }
  }
}

// MARK: - 各型別的範圍驗證，對應 PrefMgr.fixOddPreferencesCore() 的邏輯。

#if compiler(>=6.2)
  extension UserDef {
    /// 送入 DOTF 模型前可套用的跨腳本轉換方向。
    nonisolated public enum RerankTextConversion: Equatable, Sendable {
      case none
      case simplifiedToTraditional
      case traditionalToSimplified
    }

    /// DOTF 繁簡行為偏好之值域語義（0 不刻意限定、1 僅限繁體、2 僅限簡體、3 原模型為繁體、4 原模型為簡體）。
    nonisolated public enum RerankBehaviorWithChineseMode: Int, CaseIterable, Sendable {
      case notLimited = 0
      case traditionalOnly = 1
      case simplifiedOnly = 2
      /// 原模型為繁體：繁／簡模式皆啟用；簡體模式先簡轉繁再送模型。
      case traditionalModel = 3
      /// 原模型為簡體：繁／簡模式皆啟用；繁體模式先繁轉簡再送模型。
      case simplifiedModel = 4

      // MARK: Public

      nonisolated public func allows(_ inputMode: Shared.InputMode) -> Bool {
        switch self {
        case .notLimited:
          return true
        case .traditionalOnly:
          return inputMode == .imeModeCHT
        case .simplifiedOnly:
          return inputMode == .imeModeCHS
        case .simplifiedModel, .traditionalModel:
          return inputMode == .imeModeCHT || inputMode == .imeModeCHS
        }
      }

      nonisolated public func textConversion(for inputMode: Shared.InputMode) -> RerankTextConversion {
        switch self {
        case .traditionalModel:
          return inputMode == .imeModeCHS ? .simplifiedToTraditional : .none
        case .simplifiedModel:
          return inputMode == .imeModeCHT ? .traditionalToSimplified : .none
        case .notLimited, .simplifiedOnly, .traditionalOnly:
          return .none
        }
      }
    }
  }
#else
  extension UserDef {
    /// 送入 DOTF 模型前可套用的跨腳本轉換方向。
    public enum RerankTextConversion: Equatable, Sendable {
      case none
      case simplifiedToTraditional
      case traditionalToSimplified
    }

    /// DOTF 繁簡行為偏好之值域語義（0 不刻意限定、1 僅限繁體、2 僅限簡體、3 原模型為繁體、4 原模型為簡體）。
    public enum RerankBehaviorWithChineseMode: Int, CaseIterable, Sendable {
      case notLimited = 0
      case traditionalOnly = 1
      case simplifiedOnly = 2
      /// 原模型為繁體：繁／簡模式皆啟用；簡體模式先簡轉繁再送模型。
      case traditionalModel = 3
      /// 原模型為簡體：繁／簡模式皆啟用；繁體模式先繁轉簡再送模型。
      case simplifiedModel = 4

      // MARK: Public

      nonisolated public func allows(_ inputMode: Shared.InputMode) -> Bool {
        switch self {
        case .notLimited:
          return true
        case .traditionalOnly:
          return inputMode == .imeModeCHT
        case .simplifiedOnly:
          return inputMode == .imeModeCHS
        case .simplifiedModel, .traditionalModel:
          return inputMode == .imeModeCHT || inputMode == .imeModeCHS
        }
      }

      nonisolated public func textConversion(for inputMode: Shared.InputMode) -> RerankTextConversion {
        switch self {
        case .traditionalModel:
          return inputMode == .imeModeCHS ? .simplifiedToTraditional : .none
        case .simplifiedModel:
          return inputMode == .imeModeCHT ? .traditionalToSimplified : .none
        case .notLimited, .simplifiedOnly, .traditionalOnly:
          return .none
        }
      }
    }
  }
#endif

extension UserDef {
  /// 選項以下降順顯示（例如有效度百分比由 100% 到 10%）。
  public var displaysOptionsDescending: Bool {
    self == .kExternalRerankerEffectivenessRate
  }

  public var validNumeralValueRange: ClosedRange<Int>? {
    switch self {
    case .kKeyboardParser4Pinyin:
      // 拼音 parser 的值域：100…105 為原廠各拼音方案。雙拼方案族（200 起）另立一鍵，
      // 故此處不得收 200 以上之值——否則「拼音槽混入雙拼值」會通過逐鍵驗證。
      100 ... 105
    case .kKeyboardParser4Dualpin:
      // 雙拼 parser 的值域：200 為自訂案、201…203 為原廠三案（見 `KeyboardParser`）。
      200 ... 203
    case .kKeyboardParser4Zhuyin:
      // 注音 parser 的值域。
      0 ... 10
    case .kKanjiConversionPreferences:
      // 0 是不轉換，1 是康熙，2 是 JIS。
      0 ... 2
    case .kSpecifyIntonationKeyBehavior: 0 ... 2
    case .kSpecifyShiftBackSpaceKeyBehavior: 0 ... 2
    // Caps Lock 亮燈時之字母大小寫：0 僅按住 Shift 時大寫、1 僅未按 Shift 時大寫、2 一律大寫。
    case .kPreferredLetterCaseWhenCpLkIsOn: 0 ... 2
    case .kUpperCaseLetterKeyBehavior: 0 ... 4
    case .kReadingNarrationCoverage: 0 ... 2
    case .kRomanNumeralOutputFormat: 0 ... 3
    case .kSpecifyCmdOptCtrlEnterBehavior: 0 ... 6
    case .kBeepSoundPreference: 0 ... 2
    case .kCursorPlacementAfterSelectingCandidate: 0 ... 2
    case .kCandidateNarrationToggleType: 0 ... 2
    case .kCandidateStateJKHLBehavior: 0 ... 2
    case .kPreferredRevolverForceLevel: 0 ... 2
    // 組句重排模型建議有效度百分比（選項與 `metaData.options` 一致，10…100）。
    case .kExternalRerankerEffectivenessRate: 10 ... 100
    // 組句重排模型繁簡行為：0 不刻意限定、1 僅限繁體、2 僅限簡體、3 原模型為繁體、4 原模型為簡體（選項與 `metaData.options` 一致）。
    case .kExternalRerankerChineseModeBehavior: 0 ... 4
    // 通知飄窗配色：-1 為淺色、0 為不指定、1 為深色（選項與 `metaData.options` 一致）。
    // 不得寫成 `0 ... 2`：那會把 -1 夾成 0、令「淺色模式」失效。
    case .kSpecifiedNotifyUIColorScheme: -1 ... 1
    // 繁簡轉換：0 不轉換、1 全轉換、2 僅轉簡、3 僅轉繁。
    // 不得寫成 `0 ... 2`：那會令選項 3（僅轉繁）於匯入時被拒、於和解時被夾成 2。
    case .kForceCassetteChineseConversion: 0 ... 3
    // 數字小鍵盤：0…5 皆有實際行為（見 `InputHandler_HandleStates.swift` 之 `triagePrefs`）。
    // 不得寫成 `0 ... 2`：那會令選項 3／4／5 於匯入時被拒、於和解時被夾成 2。
    case .kNumPadCharInputBehavior: 0 ... 5
    // 空白鍵對內文組字區：-1 插入空白字元（內文組字區）、0 先遞交當前內容再插入空白字元、
    // 1 呼出選字窗、2 輪替候選字。
    // 不得寫成 `0 ... 2`：那會令選項 -1 於匯入時被拒、於和解時被夾成 0。
    // ★ 與中英混打（`mixedAlphanumericalEnabled`）有關的行為偏差：混打層生效時值 -1
    // **一律以值 0 解讀**（單一正本：`InputHandlerProtocol.effectiveSpaceKeyBehaviorAgainstICB`）。
    // 值 -1 之語義是「把空白插進組字器」，與混打層自有之空白鍵語義（固化前方讀音／遞交整段
    // ASCII）互斥；二者併存會令同一顆空白鍵生出雙重解讀（見 Phase 294 記錄）。
    // 另一則偏差：注拼槽尚有未完成讀音時 -1 亦不生效，落回值 0 之語義。
    // 第三則偏差（**不分偏好值**之定則）：組字區徹底為空時，空白鍵一概逕出空白字元
    // （與值 0 看齊）、不插入組字區——插入語義只在組字區已有內容時成立。
    case .kSpaceKeyBehaviorAgainstICB: -1 ... 2
    case .kCandidateListTextSize: 12 ... 196
    case .kPopupCompositionBufferTextSize: 18 ... 40
    default: nil
    }
  }

  private static func validateIntRange(userDef: Self, value: Int) -> String? {
    let validNumeralValueRange = userDef.validNumeralValueRange
    if let validNumeralValueRange, !validNumeralValueRange.contains(value) {
      let rangeDescribed = String(describing: validNumeralValueRange)
      return "Must be any Integer within this closed range: [\(rangeDescribed)]."
    }
    return nil
  }

  private static func validateDoubleRange(userDef: Self, value: Double) -> String? {
    // This API is no-op for now but we keep it for possible future purposes.
    let vNVR = userDef.validNumeralValueRange
    if let vNVR, !(Double(vNVR.lowerBound) ... Double(vNVR.upperBound)).contains(value) {
      let rangeDescribed = String(describing: vNVR)
      switch userDef {
      default: return "Must be any Double within this closed range: [\(rangeDescribed)]."
      }
    }
    return nil
  }

  private static func validateString(userDef: Self, value: String) -> String? {
    switch userDef {
    case .kCandidateKeys:
      let optimized = value.lowercased()
      if optimized.isEmpty { return "Candidate keys cannot be empty" }
    default: break
    }
    return nil
  }
}

extension UserDef {
  // MARK: - dataType：以 DataType 關聯值嵌入預設值。

  /// 回傳此偏好鍵對應的 DataType，其關聯值即為該偏好的預設值。
  public var dataType: DataType {
    switch self {
    case .kIsDebugModeEnabled: return .bool(false)
    case .kFailureFlagForPOMObservation: return .bool(false)
    case .kUserPhrasesDatabaseBypassed: return .bool(false)
    case .kReplaceSymbolMenuNodeWithUserSuppliedData: return .bool(true)
    case .kCandidateServiceMenuContents: return .arrayOfStrings(Self.defaultValue4CandidateServiceMenuContents)
    case .kRespectClientAccentColor: return .bool(true)
    case .kAlwaysUsePCBWithElectronBasedClients: return .bool(true)
    case .kSecurityHardenedCompositionBuffer: return .bool(false)
    case .kCheckAbusersOfSecureEventInputAPI: return .bool(true)
    case .kSecurityAgentSessionBootedAt: return .double(0)
    case .kSecurityAgentSessionHeartbeatAt: return .double(0)
    case .kSecurityAgentSessionCleanExitAt: return .double(0)
    case .kSecurityAgentAbnormalDeathStreak: return .integer(0)
    case .kDisableIMKSwiftServerControllerPruning: return .bool(false)
    case .kDisableIMKSwiftEvictedClientInvalidation: return .bool(false)
    case .kDisableIMKSwiftClientWrapperTermination: return .bool(false)
    case .kDisableIMKSwiftControllerDelayedDeallocation: return .bool(false)
    case .kDeltaOfCalendarYears: return .integer(-2_000)
    case .kMostRecentInputMode: return .string("")
    case .kCassettePath: return .string("")
    case .kUserDataFolderSpecified: return .string("")
    case .kCheckUpdateAutomatically: return .bool(false)
    case .kUseAftermarketCoreLexicon: return .bool(false)
    case .kCoreLexiconMMAPEnabled: return .bool(true)
    case .kUseExternalReranker: return .bool(false)
    case .kExternalRerankerEffectivenessRate: return .integer(100)
    case .kExternalRerankerChineseModeBehavior: return .integer(0)
    case .kExternalRerankerManifestPath: return .string("")
    case .kExternalRerankerDisabledClients: return .arrayOfStrings([])
    case .kKanjiConversionPreferences: return .integer(0)
    case .kKeyboardParser4Pinyin: return .integer(100)
    case .kKeyboardParser4Dualpin: return .integer(201) // 微軟雙拼（`ofDualpinMSPY`）。
    case .kKeyboardParser4Zhuyin: return .integer(0)
    case .kPinyinTypingEnabled: return .bool(false)
    case .kDualpinEnabledForPinyinTyping: return .bool(false)
    case .kDualpinSchemaJSON: return .string("")
    case .kBasicKeyboardLayout: return .string(Self.kDefaultBasicKeyboardLayout)
    case .kAlphanumericalKeyboardLayout: return .string(Self.kDefaultAlphanumericalKeyboardLayout)
    case .kShowModeDescriptionOnActivatingServer: return .bool(false)
    case .kShowNotificationsWhenTogglingCapsLock: return .bool(true)
    case .kShowNotificationsWhenTogglingEisu: return .bool(true)
    case .kShowNotificationsWhenTogglingShift: return .bool(true)
    case .kSpecifiedNotifyUIColorScheme: return .integer(0)
    case .kCandidateListTextSize: return .integer(16)
    case .kPopupCompositionBufferTextSize: return .integer(18)
    case .kAlwaysExpandCandidateWindow: return .bool(false)
    case .kCandidateWindowShowOnlyOneLine: return .bool(false)
    case .kEnforceSingleLineCandidateWindowLayout4SCPC: return .bool(true)
    case .kAppleLanguages: return .arrayOfStrings([])
    case .kShouldAutoReloadUserDataFiles: return .bool(true)
    case .kUseRearCursorMode: return .bool(false)
    case .kCandidateStateJKHLBehavior: return .integer(0)
    case .kUseShiftQuestionToCallServiceMenu: return .bool(true)
    case .kUseDynamicCandidateWindowOrigin: return .bool(true)
    case .kUseHorizontalCandidateList: return .bool(true)
    case .kMinCellWidthForHorizontalMatrix: return .integer(0)
    case .kSpaceKeyBehaviorAgainstICB: return .integer(1)
    case .kCassetteEnabled: return .bool(false)
    case .kMixedAlphanumericalEnabled: return .bool(false)
    case .kMixedAlnumJudgeReadingsBySequentialRawKeyOrder: return .bool(true)
    case .kEnableLatchedAlnumStateInMixedAlnumMode: return .bool(false)
    case .kFuriousTypingEnabled4Pinyin: return .bool(true)
    case .kFuriousTypingEnabled4Zhuyin: return .bool(false)
    case .kCNS11643Enabled: return .bool(false)
    case .kSymbolInputEnabled: return .bool(true)
    case .kSuppressFactoryUnigramsOfKanaSyllables: return .bool(false)
    case .kCurrencyNumeralsEnabled: return .bool(false)
    case .kHalfWidthPunctuationEnabled: return .bool(false)
    case .kCursorPlacementAfterSelectingCandidate: return .integer(1)
    case .kDodgeInvalidEdgeCandidateCursorPosition: return .bool(true)
    case .kEscToCleanInputBuffer: return .bool(true)
    case .kAcceptLeadingIntonations: return .bool(true)
    case .kSpecifyIntonationKeyBehavior: return .integer(0)
    case .kSuppressTooltipForIntonationKeyOverrideEvents: return .bool(false)
    case .kSpecifyShiftBackSpaceKeyBehavior: return .integer(0)
    case .kSpecifyShiftTabKeyBehavior: return .bool(false)
    case .kSpecifyShiftSpaceKeyBehavior4CandidateWindow: return .bool(false)
    case .kSpecifyShiftSpaceKeyBehavior4EmptyState: return .bool(false)
    case .kSpecifyCmdOptCtrlEnterBehavior: return .integer(0)
    case .kReflectBPMFVSInCompositionBuffer: return .bool(false)
    case .kAllowRescoringSingleKanjiCandidates: return .bool(false)
    case .kUseSCPCTypingMode: return .bool(false)
    case .kMaxCandidateLength: return .integer(10)
    case .kBeepSoundPreference: return .integer(2)
    case .kShouldNotFartInLieuOfBeep: return .bool(true)
    case .kShowHanyuPinyinInCompositionBuffer: return .bool(false)
    case .kInlineDumpPinyinInLieuOfZhuyin: return .bool(false)
    case .kFetchSuggestionsFromPerceptionOverrideModel: return .bool(true)
    case .kUseFixedCandidateOrderOnSelection: return .bool(false)
    case .kAutoCorrectReadingCombination: return .bool(true)
    case .kReadingNarrationCoverage: return .integer(0)
    case .kAlsoConfirmAssociatedCandidatesByEnter: return .bool(false)
    case .kKeepReadingUponCompositionError: return .bool(false)
    case .kBypassNonAppleCapsLockHandling: return .bool(false)
    case .kPreferredLetterCaseWhenCpLkIsOn: return .integer(0)
    case .kShiftEisuToggleOffTogetherWithCapsLock: return .bool(true)
    case .kTogglingAlphanumericalModeWithLShift: return .bool(true)
    case .kTogglingAlphanumericalModeWithRShift: return .bool(true)
    case .kUpperCaseLetterKeyBehavior: return .integer(0)
    case .kNumPadCharInputBehavior: return .integer(0)
    case .kConsolidateContextOnCandidateSelection: return .bool(true)
    case .kPreferredRevolverForceLevel: return .integer(2)
    case .kHardenVerticalPunctuations: return .bool(false)
    case .kTrimUnfinishedReadingsOnCommit: return .bool(true)
    case .kAlwaysShowTooltipTextsHorizontally: return .bool(false)
    case .kClientsIMKTextInputIncapable: return .dictionary(Self.defaultValue4ClientsIMKTextInputIncapable)
    case .kClientTraitRulesJSON: return .string("")
    case .kClientManagerDisabledBuiltInRuleIDs: return .arrayOfStrings([])
    case .kShowTranslatedStrokesInCompositionBuffer: return .bool(true)
    case .kForceCassetteChineseConversion: return .integer(0)
    case .kShowReverseLookupInCandidateUI: return .bool(true)
    case .kShowCodePointInCandidateUI: return .bool(true)
    case .kAutoCompositeWithLongestPossibleCassetteKey: return .bool(true)
    case .kShareAlphanumericalModeStatusAcrossClients: return .bool(false)
    case .kPhraseEditorAutoReloadExternalModifications: return .bool(true)
    case .kClassicHaninKeyboardSymbolModeShortcutEnabled: return .bool(false)
    case .kFilterNonCNSReadingsForCHTInput: return .bool(false)
    case .kEnforceETenDOSCandidateSequence: return .bool(true)
    case .kRomanNumeralOutputFormat: return .integer(0)
    case .kReducePOMLifetimeToNoMoreThan12Hours: return .bool(false)
    case .kUseSpaceToCommitHighlightedCandidate4SCPC: return .bool(false)
    case .kEnableCandidateWindowAnimation: return .bool(true)
    case .kCandidateTextFontName: return .string("")
    case .kCandidateKeys: return .string(Self.kDefaultCandidateKeys)
    case .kCandidateNarrationToggleType: return .integer(0)
    case .kAssociatedPhrasesEnabled: return .bool(false)
    case .kPhraseReplacementEnabled: return .bool(false)
    case .kUsingHotKeySCPC: return .bool(true)
    case .kUsingHotKeyAssociates: return .bool(true)
    case .kUsingHotKeyCNS: return .bool(true)
    case .kUsingHotKeyKanjiConversionMode: return .bool(true)
    case .kUsingHotKeyPinyinZhuyinTypingSwitch: return .bool(true)
    case .kUsingHotKeyHalfWidthPunctuation: return .bool(true)
    case .kUsingHotKeyCurrencyNumerals: return .bool(true)
    case .kUsingHotKeyCassette: return .bool(true)
    case .kUsingHotKeyRevLookup: return .bool(true)
    case .kUsingHotKeyInputMode: return .bool(true)
    case .kFilterFactoryKanjisOfNonCurrentInputMode: return .bool(false)
    }
  }
}

extension UserDef {
  public var metaData: MetaData? {
    switch self {
    case .kIsDebugModeEnabled: return .init(userDef: self, shortTitle: "i18n:UserDef.kIsDebugModeEnabled.shortTitle")
    case .kFailureFlagForPOMObservation: return nil
    case .kEnableCandidateWindowAnimation: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kEnableCandidateWindowAnimation.shortTitle"
      )
    case .kUserPhrasesDatabaseBypassed: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kUserPhrasesDatabaseBypassed.shortTitle",
        description: "i18n:UserDef.kUserPhrasesDatabaseBypassed.description"
      )
    case .kReplaceSymbolMenuNodeWithUserSuppliedData: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kReplaceSymbolMenuNodeWithUserSuppliedData.shortTitle",
        description: "i18n:UserDef.kReplaceSymbolMenuNodeWithUserSuppliedData.description"
      )
    case .kCandidateServiceMenuContents: return nil
    case .kRespectClientAccentColor: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kRespectClientAccentColor.shortTitle",
        description: "i18n:UserDef.kRespectClientAccentColor.description"
      )
    case .kAlwaysUsePCBWithElectronBasedClients: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kAlwaysUsePCBWithElectronBasedClients.shortTitle",
        description: "i18n:UserDef.kAlwaysUsePCBWithElectronBasedClients.description"
      )
    case .kSecurityHardenedCompositionBuffer: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kSecurityHardenedCompositionBuffer.shortTitle",
        description: "i18n:UserDef.kSecurityHardenedCompositionBuffer.description"
      )
    case .kCheckAbusersOfSecureEventInputAPI: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kCheckAbusersOfSecureEventInputAPI.shortTitle",
        description: "i18n:UserDef.kCheckAbusersOfSecureEventInputAPI.description"
      )
    case .kSecurityAgentSessionBootedAt: return nil
    case .kSecurityAgentSessionHeartbeatAt: return nil
    case .kSecurityAgentSessionCleanExitAt: return nil
    case .kSecurityAgentAbnormalDeathStreak: return nil
    case .kDisableIMKSwiftServerControllerPruning: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kDisableIMKSwiftServerControllerPruning.shortTitle",
        description: "i18n:UserDef.kDisableIMKSwiftServerControllerPruning.description"
      )
    case .kDisableIMKSwiftEvictedClientInvalidation: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kDisableIMKSwiftEvictedClientInvalidation.shortTitle",
        description: "i18n:UserDef.kDisableIMKSwiftEvictedClientInvalidation.description"
      )
    case .kDisableIMKSwiftClientWrapperTermination: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kDisableIMKSwiftClientWrapperTermination.shortTitle",
        description: "i18n:UserDef.kDisableIMKSwiftClientWrapperTermination.description"
      )
    case .kDisableIMKSwiftControllerDelayedDeallocation: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kDisableIMKSwiftControllerDelayedDeallocation.shortTitle",
        description: "i18n:UserDef.kDisableIMKSwiftControllerDelayedDeallocation.description"
      )
    case .kDeltaOfCalendarYears: return nil
    case .kMostRecentInputMode: return nil
    case .kCassettePath: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kCassettePath.shortTitle",
        description: "i18n:UserDef.kCassettePath.description"
      )
    case .kUserDataFolderSpecified: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kUserDataFolderSpecified.shortTitle",
        description: "i18n:UserDef.kUserDataFolderSpecified.description"
      )
    case .kCheckUpdateAutomatically: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kCheckUpdateAutomatically.shortTitle"
      )
    case .kUseAftermarketCoreLexicon: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kUseAftermarketCoreLexicon.shortTitle",
        description: "i18n:UserDef.kUseAftermarketCoreLexicon.description"
      )
    case .kCoreLexiconMMAPEnabled: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kCoreLexiconMMAPEnabled.shortTitle",
        description: "i18n:UserDef.kCoreLexiconMMAPEnabled.description"
      )
    case .kUseExternalReranker: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kUseExternalReranker.shortTitle",
        description: "i18n:UserDef.kUseExternalReranker.description"
      )
    case .kExternalRerankerEffectivenessRate: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kExternalRerankerEffectivenessRate.shortTitle",
        description: "i18n:UserDef.kExternalRerankerEffectivenessRate.description",
        options: {
          var result = [Int: String]()
          for value in stride(from: 100, through: 10, by: -10) {
            result[value] = "i18n:UserDef.kExternalRerankerEffectivenessRate.option.\(value)"
          }
          return result
        }()
      )
    case .kExternalRerankerChineseModeBehavior: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kExternalRerankerChineseModeBehavior.shortTitle",
        description: "i18n:UserDef.kExternalRerankerChineseModeBehavior.description",
        options: [
          0: "i18n:UserDef.kExternalRerankerChineseModeBehavior.option.0",
          1: "i18n:UserDef.kExternalRerankerChineseModeBehavior.option.1",
          2: "i18n:UserDef.kExternalRerankerChineseModeBehavior.option.2",
          3: "i18n:UserDef.kExternalRerankerChineseModeBehavior.option.3",
          4: "i18n:UserDef.kExternalRerankerChineseModeBehavior.option.4",
        ]
      )
    case .kExternalRerankerManifestPath: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kExternalRerankerManifestPath.shortTitle",
        description: "i18n:UserDef.kExternalRerankerManifestPath.description"
      )
    case .kExternalRerankerDisabledClients: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kExternalRerankerDisabledClients.shortTitle",
        description: "i18n:UserDef.kExternalRerankerDisabledClients.description"
      )
    case .kKanjiConversionPreferences: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kKanjiConversionPreferences.shortTitle",
        description: "i18n:UserDef.kKanjiConversionPreferences.description",
        options: [
          0: "i18n:KanjiConversionMode.ModernTrad",
          1: "i18n:KanjiConversionMode.KangXi",
          2: "i18n:KanjiConversionMode.JIS",
        ]
      )
    case .kKeyboardParser4Pinyin: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kKeyboardParser4Pinyin.shortTitle",
        description: "i18n:UserDef.kKeyboardParser4Pinyin.description"
      )
    case .kKeyboardParser4Zhuyin: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kKeyboardParser4Zhuyin.shortTitle",
        description: "i18n:UserDef.kKeyboardParser4Zhuyin.description"
      )
    case .kKeyboardParser4Dualpin: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kKeyboardParser4Dualpin.shortTitle",
        description: "i18n:UserDef.kKeyboardParser4Dualpin.description"
      )
    case .kPinyinTypingEnabled: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kPinyinTypingEnabled.shortTitle",
        description: "i18n:UserDef.kPinyinTypingEnabled.description"
      )
    case .kDualpinEnabledForPinyinTyping: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kDualpinEnabledForPinyinTyping.shortTitle",
        description: "i18n:UserDef.kDualpinEnabledForPinyinTyping.description"
      )
    case .kDualpinSchemaJSON: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kDualpinSchemaJSON.shortTitle",
        description: "i18n:UserDef.kDualpinSchemaJSON.description",
        minimumOS: 14
      )
    case .kBasicKeyboardLayout: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kBasicKeyboardLayout.shortTitle",
        description: "i18n:UserDef.kBasicKeyboardLayout.description"
      )
    case .kAlphanumericalKeyboardLayout: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kAlphanumericalKeyboardLayout.shortTitle",
        description: "i18n:UserDef.kAlphanumericalKeyboardLayout.description"
      )
    case .kShowModeDescriptionOnActivatingServer: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kShowModeDescriptionOnActivatingServer.shortTitle",
        description: "i18n:UserDef.kShowModeDescriptionOnActivatingServer.description"
      )
    case .kShowNotificationsWhenTogglingCapsLock: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kShowNotificationsWhenTogglingCapsLock.shortTitle",
        minimumOS: 12
      )
    case .kShowNotificationsWhenTogglingEisu: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kShowNotificationsWhenTogglingEisu.shortTitle",
        description: "i18n:UserDef.kShowNotificationsWhenTogglingEisu.description"
      )
    case .kShowNotificationsWhenTogglingShift: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kShowNotificationsWhenTogglingShift.shortTitle",
        description: "i18n:UserDef.kShowNotificationsWhenTogglingShift.description",
        minimumOS: 10.15
      )
    case .kSpecifiedNotifyUIColorScheme: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kSpecifiedNotifyUIColorScheme.shortTitle",
        minimumOS: 10.14,
        options: [
          -1: "i18n:UserDef.kSpecifiedNotifyUIColorScheme.option.-1",
          0: "i18n:UserDef.kSpecifiedNotifyUIColorScheme.option.0",
          1: "i18n:UserDef.kSpecifiedNotifyUIColorScheme.option.1",
        ]
      )
    case .kCandidateListTextSize: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kCandidateListTextSize.shortTitle",
        description: "i18n:UserDef.kCandidateListTextSize.description",
        options: {
          var result = [Int: String]()
          guard let validNumeralValueRange else { return nil }
          validNumeralValueRange.forEach { result[$0] = $0.description }
          return result.isEmpty ? nil : result
        }()
      )
    case .kPopupCompositionBufferTextSize: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kPopupCompositionBufferTextSize.shortTitle",
        description: "i18n:UserDef.kPopupCompositionBufferTextSize.description",
        options: {
          var result = [Int: String]()
          guard let validNumeralValueRange else { return nil }
          validNumeralValueRange.forEach { result[$0] = $0.description }
          return result.isEmpty ? nil : result
        }()
      )
    case .kAlwaysExpandCandidateWindow: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kAlwaysExpandCandidateWindow.shortTitle"
      )
    case .kCandidateWindowShowOnlyOneLine: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kCandidateWindowShowOnlyOneLine.shortTitle",
        description: "i18n:UserDef.kCandidateWindowShowOnlyOneLine.description"
      )
    case .kEnforceSingleLineCandidateWindowLayout4SCPC: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kEnforceSingleLineCandidateWindowLayout4SCPC.shortTitle",
        description: "i18n:UserDef.kEnforceSingleLineCandidateWindowLayout4SCPC.description"
      )
    case .kAppleLanguages: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kAppleLanguages.shortTitle",
        description: "i18n:UserDef.kAppleLanguages.description"
      )
    case .kShouldAutoReloadUserDataFiles: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kShouldAutoReloadUserDataFiles.shortTitle"
      )
    case .kUseRearCursorMode: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kUseRearCursorMode.shortTitle",
        description: "i18n:UserDef.kUseRearCursorMode.description",
        options: [
          0: "i18n:UserDef.kUseRearCursorMode.option.0",
          1: "i18n:UserDef.kUseRearCursorMode.option.1",
        ]
      )
    case .kCandidateStateJKHLBehavior: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kCandidateStateJKHLBehavior.shortTitle",
        description: "i18n:UserDef.kCandidateStateJKHLBehavior.description",
        options: [
          0: "i18n:UserDef.kCandidateStateJKHLBehavior.option.0",
          1: "i18n:UserDef.kCandidateStateJKHLBehavior.option.1",
          2: "i18n:UserDef.kCandidateStateJKHLBehavior.option.2",
        ]
      )
    case .kUseShiftQuestionToCallServiceMenu: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kUseShiftQuestionToCallServiceMenu.shortTitle"
      )
    case .kUseDynamicCandidateWindowOrigin: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kUseDynamicCandidateWindowOrigin.shortTitle"
      )
    case .kUseHorizontalCandidateList: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kUseHorizontalCandidateList.shortTitle",
        description: "i18n:UserDef.kUseHorizontalCandidateList.description",
        options: [
          0: "i18n:UserDef.kUseHorizontalCandidateList.option.0",
          1: "i18n:UserDef.kUseHorizontalCandidateList.option.1",
        ]
      )
    case .kMinCellWidthForHorizontalMatrix: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kMinCellWidthForHorizontalMatrix.shortTitle",
        options: [
          0: "i18n:UserDef.kMinCellWidthForHorizontalMatrix.option.0",
          1: "i18n:UserDef.kMinCellWidthForHorizontalMatrix.option.1",
        ]
      )
    case .kSpaceKeyBehaviorAgainstICB: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kSpaceKeyBehaviorAgainstICB.shortTitle",
        description: "i18n:UserDef.kSpaceKeyBehaviorAgainstICB.description",
        options: [
          -1: "i18n:UserDef.kSpaceKeyBehaviorAgainstICB.option.-1",
          0: "i18n:UserDef.kSpaceKeyBehaviorAgainstICB.option.0",
          1: "i18n:UserDef.kSpaceKeyBehaviorAgainstICB.option.1",
          2: "i18n:UserDef.kSpaceKeyBehaviorAgainstICB.option.2",
        ]
      )
    case .kCassetteEnabled: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kCassetteEnabled.shortTitle",
        description: "i18n:UserDef.kCassetteEnabled.description"
      )
    case .kMixedAlphanumericalEnabled: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kMixedAlphanumericalEnabled.shortTitle",
        description: "i18n:UserDef.kMixedAlphanumericalEnabled.description"
      )
    case .kMixedAlnumJudgeReadingsBySequentialRawKeyOrder: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kMixedAlnumJudgeReadingsBySequentialRawKeyOrder.shortTitle",
        description: "i18n:UserDef.kMixedAlnumJudgeReadingsBySequentialRawKeyOrder.description"
      )
    case .kEnableLatchedAlnumStateInMixedAlnumMode: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kEnableLatchedAlnumStateInMixedAlnumMode.shortTitle",
        description: "i18n:UserDef.kEnableLatchedAlnumStateInMixedAlnumMode.description"
      )
    case .kFuriousTypingEnabled4Pinyin: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kFuriousTypingEnabled4Pinyin.shortTitle",
        description: "i18n:UserDef.kFuriousTypingEnabled4Pinyin.description"
      )
    case .kFuriousTypingEnabled4Zhuyin: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kFuriousTypingEnabled4Zhuyin.shortTitle",
        description: "i18n:UserDef.kFuriousTypingEnabled4Zhuyin.description"
      )
    case .kCNS11643Enabled: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kCNS11643Enabled.shortTitle"
      )
    case .kSymbolInputEnabled: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kSymbolInputEnabled.shortTitle"
      )
    case .kSuppressFactoryUnigramsOfKanaSyllables: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kSuppressFactoryUnigramsOfKanaSyllables.shortTitle",
        description: "i18n:UserDef.kSuppressFactoryUnigramsOfKanaSyllables.description"
      )
    case .kCurrencyNumeralsEnabled: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kCurrencyNumeralsEnabled.shortTitle"
      )
    case .kHalfWidthPunctuationEnabled: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kHalfWidthPunctuationEnabled.shortTitle"
      )
    case .kCursorPlacementAfterSelectingCandidate: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kCursorPlacementAfterSelectingCandidate.shortTitle",
        description: "i18n:UserDef.kCursorPlacementAfterSelectingCandidate.description",
        options: [
          0: "i18n:UserDef.kCursorPlacementAfterSelectingCandidate.option.0",
          1: "i18n:UserDef.kCursorPlacementAfterSelectingCandidate.option.1",
          2: "i18n:UserDef.kCursorPlacementAfterSelectingCandidate.option.2",
        ]
      )
    case .kDodgeInvalidEdgeCandidateCursorPosition: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kDodgeInvalidEdgeCandidateCursorPosition.shortTitle"
      )
    case .kEscToCleanInputBuffer: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kEscToCleanInputBuffer.shortTitle",
        description: "i18n:UserDef.kEscToCleanInputBuffer.description"
      )
    case .kAcceptLeadingIntonations: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kAcceptLeadingIntonations.shortTitle",
        description: "i18n:UserDef.kAcceptLeadingIntonations.description"
      )
    case .kSpecifyIntonationKeyBehavior: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kSpecifyIntonationKeyBehavior.shortTitle",
        description: "i18n:UserDef.kSpecifyIntonationKeyBehavior.description",
        options: [
          0: "i18n:UserDef.kSpecifyIntonationKeyBehavior.option.0",
          1: "i18n:UserDef.kSpecifyIntonationKeyBehavior.option.1",
          2: "i18n:UserDef.kSpecifyIntonationKeyBehavior.option.2",
        ]
      )
    case .kSuppressTooltipForIntonationKeyOverrideEvents: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kSuppressTooltipForIntonationKeyOverrideEvents.shortTitle",
        description: "i18n:UserDef.kSuppressTooltipForIntonationKeyOverrideEvents.description"
      )
    case .kSpecifyShiftBackSpaceKeyBehavior: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kSpecifyShiftBackSpaceKeyBehavior.shortTitle",
        description: "i18n:UserDef.kSpecifyShiftBackSpaceKeyBehavior.description",
        options: [
          0: "i18n:UserDef.kSpecifyShiftBackSpaceKeyBehavior.option.0",
          1: "i18n:UserDef.kSpecifyShiftBackSpaceKeyBehavior.option.1",
          2: "i18n:UserDef.kSpecifyShiftBackSpaceKeyBehavior.option.2",
        ]
      )
    case .kSpecifyShiftTabKeyBehavior: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kSpecifyShiftTabKeyBehavior.shortTitle",
        description: "i18n:UserDef.kSpecifyShiftTabKeyBehavior.description",
        options: [
          0: "i18n:UserDef.kSpecifyShiftTabKeyBehavior.option.0",
          1: "i18n:UserDef.kSpecifyShiftTabKeyBehavior.option.1",
        ]
      )
    case .kSpecifyShiftSpaceKeyBehavior4CandidateWindow: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kSpecifyShiftSpaceKeyBehavior4CandidateWindow.shortTitle",
        description: "i18n:UserDef.kSpecifyShiftSpaceKeyBehavior4CandidateWindow.description",
        options: [
          0: "i18n:UserDef.kSpecifyShiftSpaceKeyBehavior4CandidateWindow.option.0",
          1: "i18n:UserDef.kSpecifyShiftSpaceKeyBehavior4CandidateWindow.option.1",
        ]
      )
    case .kSpecifyShiftSpaceKeyBehavior4EmptyState: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kSpecifyShiftSpaceKeyBehavior4EmptyState.shortTitle",
        description: "i18n:UserDef.kSpecifyShiftSpaceKeyBehavior4EmptyState.description",
        options: [
          0: "i18n:UserDef.kSpecifyShiftSpaceKeyBehavior4EmptyState.option.0",
          1: "i18n:UserDef.kSpecifyShiftSpaceKeyBehavior4EmptyState.option.1",
        ]
      )
    case .kSpecifyCmdOptCtrlEnterBehavior: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kSpecifyCmdOptCtrlEnterBehavior.shortTitle",
        description: "i18n:UserDef.kSpecifyCmdOptCtrlEnterBehavior.description",
        options: [
          0: "i18n:UserDef.kSpecifyCmdOptCtrlEnterBehavior.option.0",
          1: "i18n:UserDef.kSpecifyCmdOptCtrlEnterBehavior.option.1",
          2: "i18n:UserDef.kSpecifyCmdOptCtrlEnterBehavior.option.2",
          3: "i18n:UserDef.kSpecifyCmdOptCtrlEnterBehavior.option.3",
          4: "i18n:UserDef.kSpecifyCmdOptCtrlEnterBehavior.option.4",
          5: "i18n:UserDef.kSpecifyCmdOptCtrlEnterBehavior.option.5",
          6: "i18n:UserDef.kSpecifyCmdOptCtrlEnterBehavior.option.6",
        ]
      )
    case .kReflectBPMFVSInCompositionBuffer: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kReflectBPMFVSInCompositionBuffer.shortTitle",
        description: "i18n:UserDef.kReflectBPMFVSInCompositionBuffer.description"
      )
    case .kAllowRescoringSingleKanjiCandidates: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kAllowRescoringSingleKanjiCandidates.shortTitle",
        description: "i18n:UserDef.kAllowRescoringSingleKanjiCandidates.description"
      )
    case .kUseSCPCTypingMode: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kUseSCPCTypingMode.shortTitle",
        description: "i18n:UserDef.kUseSCPCTypingMode.description"
      )
    case .kMaxCandidateLength: return nil
    case .kBeepSoundPreference: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kBeepSoundPreference.shortTitle",
        options: [
          0: "i18n:UserDef.kBeepSoundPreference.option.0", // Disable
          1: "i18n:UserDef.kBeepSoundPreference.option.1", // Follow System
          2: "i18n:UserDef.kBeepSoundPreference.option.2", // Use vChewing SFX (Default Value)
        ]
      )
    case .kShouldNotFartInLieuOfBeep: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kShouldNotFartInLieuOfBeep.shortTitle",
        description: "i18n:UserDef.kShouldNotFartInLieuOfBeep.description"
      )
    case .kShowHanyuPinyinInCompositionBuffer: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kShowHanyuPinyinInCompositionBuffer.shortTitle"
      )
    case .kInlineDumpPinyinInLieuOfZhuyin: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kInlineDumpPinyinInLieuOfZhuyin.shortTitle",
        description: "i18n:UserDef.kInlineDumpPinyinInLieuOfZhuyin.description"
      )
    case .kFetchSuggestionsFromPerceptionOverrideModel: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kFetchSuggestionsFromPerceptionOverrideModel.shortTitle",
        description: "i18n:UserDef.kFetchSuggestionsFromPerceptionOverrideModel.description"
      )
    case .kReducePOMLifetimeToNoMoreThan12Hours: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kReducePOMLifetimeToNoMoreThan12Hours.shortTitle",
        description: "i18n:UserDef.kReducePOMLifetimeToNoMoreThan12Hours.description"
      )
    case .kUseFixedCandidateOrderOnSelection: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kUseFixedCandidateOrderOnSelection.shortTitle",
        description: "i18n:UserDef.kUseFixedCandidateOrderOnSelection.description"
      )
    case .kAutoCorrectReadingCombination: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kAutoCorrectReadingCombination.shortTitle",
        description: "i18n:UserDef.kAutoCorrectReadingCombination.description"
      )
    case .kReadingNarrationCoverage: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kReadingNarrationCoverage.shortTitle",
        description: "i18n:UserDef.kReadingNarrationCoverage.description",
        options: [
          0: "i18n:UserDef.kReadingNarrationCoverage.option.0",
          1: "i18n:UserDef.kReadingNarrationCoverage.option.1",
          2: "i18n:UserDef.kReadingNarrationCoverage.option.2",
        ]
      )
    case .kAlsoConfirmAssociatedCandidatesByEnter: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kAlsoConfirmAssociatedCandidatesByEnter.shortTitle",
        description: "i18n:UserDef.kAlsoConfirmAssociatedCandidatesByEnter.description"
      )
    case .kKeepReadingUponCompositionError: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kKeepReadingUponCompositionError.shortTitle"
      )
    case .kBypassNonAppleCapsLockHandling: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kBypassNonAppleCapsLockHandling.shortTitle",
        description: "i18n:UserDef.kBypassNonAppleCapsLockHandling.description",
        minimumOS: 10.15
      )
    case .kPreferredLetterCaseWhenCpLkIsOn: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kPreferredLetterCaseWhenCpLkIsOn.shortTitle",
        description: "i18n:UserDef.kPreferredLetterCaseWhenCpLkIsOn.description",
        options: [
          0: "i18n:UserDef.kPreferredLetterCaseWhenCpLkIsOn.option.0",
          1: "i18n:UserDef.kPreferredLetterCaseWhenCpLkIsOn.option.1",
          2: "i18n:UserDef.kPreferredLetterCaseWhenCpLkIsOn.option.2",
        ]
      )
    case .kShiftEisuToggleOffTogetherWithCapsLock: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kShiftEisuToggleOffTogetherWithCapsLock.shortTitle",
        description: "i18n:UserDef.kShiftEisuToggleOffTogetherWithCapsLock.description",
        minimumOS: 10.15
      )
    case .kTogglingAlphanumericalModeWithLShift: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kTogglingAlphanumericalModeWithLShift.shortTitle", minimumOS: 10.15
      )
    case .kTogglingAlphanumericalModeWithRShift: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kTogglingAlphanumericalModeWithRShift.shortTitle", minimumOS: 10.15
      )
    case .kUpperCaseLetterKeyBehavior: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kUpperCaseLetterKeyBehavior.shortTitle",
        description: "i18n:UserDef.kUpperCaseLetterKeyBehavior.description",
        options: [
          0: "i18n:UserDef.kUpperCaseLetterKeyBehavior.option.0",
          1: "i18n:UserDef.kUpperCaseLetterKeyBehavior.option.1",
          2: "i18n:UserDef.kUpperCaseLetterKeyBehavior.option.2",
          3: "i18n:UserDef.kUpperCaseLetterKeyBehavior.option.3",
          4: "i18n:UserDef.kUpperCaseLetterKeyBehavior.option.4",
        ]
      )
    case .kNumPadCharInputBehavior: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kNumPadCharInputBehavior.shortTitle",
        description: "i18n:UserDef.kNumPadCharInputBehavior.description",
        options: [
          0: "i18n:UserDef.kNumPadCharInputBehavior.option.0",
          1: "i18n:UserDef.kNumPadCharInputBehavior.option.1",
          2: "i18n:UserDef.kNumPadCharInputBehavior.option.2",
          3: "i18n:UserDef.kNumPadCharInputBehavior.option.3",
          4: "i18n:UserDef.kNumPadCharInputBehavior.option.4",
          5: "i18n:UserDef.kNumPadCharInputBehavior.option.5",
        ]
      )
    case .kConsolidateContextOnCandidateSelection: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kConsolidateContextOnCandidateSelection.shortTitle",
        description: "i18n:UserDef.kConsolidateContextOnCandidateSelection.description"
      )
    case .kPreferredRevolverForceLevel: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kPreferredRevolverForceLevel.shortTitle",
        description: "i18n:UserDef.kPreferredRevolverForceLevel.description",
        options: [
          0: "i18n:UserDef.kPreferredRevolverForceLevel.option.0",
          1: "i18n:UserDef.kPreferredRevolverForceLevel.option.1",
          2: "i18n:UserDef.kPreferredRevolverForceLevel.option.2",
        ]
      )
    case .kHardenVerticalPunctuations: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kHardenVerticalPunctuations.shortTitle",
        description: "i18n:UserDef.kHardenVerticalPunctuations.description"
      )
    case .kTrimUnfinishedReadingsOnCommit: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kTrimUnfinishedReadingsOnCommit.shortTitle"
      )
    case .kAlwaysShowTooltipTextsHorizontally: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kAlwaysShowTooltipTextsHorizontally.shortTitle",
        description: "i18n:UserDef.kAlwaysShowTooltipTextsHorizontally.description"
      )
    case .kClientsIMKTextInputIncapable: return .init(userDef: self)
    case .kClientTraitRulesJSON: return .init(userDef: self)
    case .kClientManagerDisabledBuiltInRuleIDs: return .init(userDef: self)
    case .kShowTranslatedStrokesInCompositionBuffer: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kShowTranslatedStrokesInCompositionBuffer.shortTitle",
        description: "i18n:UserDef.kShowTranslatedStrokesInCompositionBuffer.description"
      )
    case .kForceCassetteChineseConversion: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kForceCassetteChineseConversion.shortTitle",
        description: "i18n:UserDef.kForceCassetteChineseConversion.description",
        options: [
          0: "i18n:UserDef.kForceCassetteChineseConversion.option.0",
          1: "i18n:UserDef.kForceCassetteChineseConversion.option.1",
          2: "i18n:UserDef.kForceCassetteChineseConversion.option.2",
          3: "i18n:UserDef.kForceCassetteChineseConversion.option.3",
        ]
      )
    case .kShowReverseLookupInCandidateUI: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kShowReverseLookupInCandidateUI.shortTitle",
        description: "i18n:UserDef.kShowReverseLookupInCandidateUI.description"
      )
    case .kShowCodePointInCandidateUI: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kShowCodePointInCandidateUI.shortTitle"
      )
    case .kAutoCompositeWithLongestPossibleCassetteKey: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kAutoCompositeWithLongestPossibleCassetteKey.shortTitle"
      )
    case .kShareAlphanumericalModeStatusAcrossClients: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kShareAlphanumericalModeStatusAcrossClients.shortTitle",
        description: "i18n:UserDef.kShareAlphanumericalModeStatusAcrossClients.description"
      )
    case .kPhraseEditorAutoReloadExternalModifications: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kPhraseEditorAutoReloadExternalModifications.shortTitle"
      )
    case .kClassicHaninKeyboardSymbolModeShortcutEnabled: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kClassicHaninKeyboardSymbolModeShortcutEnabled.shortTitle"
      )
    case .kFilterNonCNSReadingsForCHTInput: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kFilterNonCNSReadingsForCHTInput.shortTitle",
        description: "i18n:UserDef.kFilterNonCNSReadingsForCHTInput.description"
      )
    case .kEnforceETenDOSCandidateSequence: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kEnforceETenDOSCandidateSequence.shortTitle",
        description: "i18n:UserDef.kEnforceETenDOSCandidateSequence.description"
      )
    case .kRomanNumeralOutputFormat: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kRomanNumeralOutputFormat.shortTitle",
        description: "i18n:UserDef.kRomanNumeralOutputFormat.description",
        options: [
          0: "i18n:UserDef.kRomanNumeralOutputFormat.option.0", // uppercaseASCII
          1: "i18n:UserDef.kRomanNumeralOutputFormat.option.1", // lowercaseASCII
          2: "i18n:UserDef.kRomanNumeralOutputFormat.option.2", // uppercaseURN
          3: "i18n:UserDef.kRomanNumeralOutputFormat.option.3", // lowercaseURN
        ]
      )
    case .kUseSpaceToCommitHighlightedCandidate4SCPC: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kUseSpaceToCommitHighlightedCandidate4SCPC.shortTitle",
        description: "i18n:UserDef.kUseSpaceToCommitHighlightedCandidate4SCPC.description"
      )
    case .kCandidateTextFontName: return nil
    case .kCandidateKeys: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kCandidateKeys.shortTitle",
        inlinePrompt: "i18n:UserDef.kCandidateKeys.inlinePrompt",
        description: "i18n:UserDef.kCandidateKeys.description"
      )
    case .kCandidateNarrationToggleType: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kCandidateNarrationToggleType.shortTitle",
        description: "i18n:UserDef.kCandidateNarrationToggleType.description",
        options: [
          0: "i18n:UserDef.kCandidateNarrationToggleType.option.0",
          1: "i18n:UserDef.kCandidateNarrationToggleType.option.1",
          2: "i18n:UserDef.kCandidateNarrationToggleType.option.2",
        ]
      )
    case .kAssociatedPhrasesEnabled: return nil
    case .kPhraseReplacementEnabled: return .init(
        userDef: self, shortTitle: "i18n:UserDef.kPhraseReplacementEnabled.shortTitle",
        description: "i18n:UserDef.kPhraseReplacementEnabled.description"
      )
    case .kUsingHotKeySCPC: return .init(userDef: self, shortTitle: "i18n:UserDef.kUsingHotKeySCPC.shortTitle")
    case .kUsingHotKeyAssociates: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kUsingHotKeyAssociates.shortTitle"
      )
    case .kUsingHotKeyCNS: return .init(userDef: self, shortTitle: "i18n:UserDef.kUsingHotKeyCNS.shortTitle")
    case .kUsingHotKeyKanjiConversionMode: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kUsingHotKeyKanjiConversionMode.shortTitle"
      )
    case .kUsingHotKeyPinyinZhuyinTypingSwitch: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kUsingHotKeyPinyinZhuyinTypingSwitch.shortTitle"
      )
    case .kUsingHotKeyHalfWidthPunctuation: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kUsingHotKeyHalfWidthPunctuation.shortTitle"
      )
    case .kUsingHotKeyCurrencyNumerals: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kUsingHotKeyCurrencyNumerals.shortTitle"
      )
    case .kUsingHotKeyCassette: return .init(userDef: self, shortTitle: "i18n:UserDef.kUsingHotKeyCassette.shortTitle")
    case .kUsingHotKeyRevLookup: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kUsingHotKeyRevLookup.shortTitle"
      )
    case .kUsingHotKeyInputMode: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kUsingHotKeyInputMode.shortTitle"
      )
    case .kFilterFactoryKanjisOfNonCurrentInputMode: return .init(
        userDef: self,
        shortTitle: "i18n:UserDef.kFilterFactoryKanjisOfNonCurrentInputMode.shortTitle",
        description: "i18n:UserDef.kFilterFactoryKanjisOfNonCurrentInputMode.description"
      )
    }
  }
}

extension UserDef {
  // MARK: - 型別化預設值存取器（從 DataType 關聯值萃取）

  /// Bool 型別預設值。若該偏好鍵的 DataType 不是 `.bool`，則回傳 `false`。
  public var boolDefaultValue: Bool {
    guard case let .bool(v) = dataType else { return false }
    return v
  }

  /// Int 型別預設值。若該偏好鍵的 DataType 不是 `.integer`，則回傳 `0`。
  public var intDefaultValue: Int {
    guard case let .integer(v) = dataType else { return 0 }
    return v
  }

  /// Double 型別預設值。若該偏好鍵的 DataType 不是 `.double`，則回傳 `0`。
  public var doubleDefaultValue: Double {
    guard case let .double(v) = dataType else { return 0 }
    return v
  }

  /// String 型別預設值。若該偏好鍵的 DataType 不是 `.string`，則回傳空字串。
  public var stringDefaultValue: String {
    guard case let .string(v) = dataType else { return "" }
    return v
  }
}

extension UserDef {
  // MARK: - 預設值常數

  /// 候選字服務選單的預設內容。
  public static let defaultValue4CandidateServiceMenuContents: [String] = [
    #"Unicode Metadata: %s"# + "\t" + #"@SEL:copyUnicodeMetadata:"#,
    #"macOS Dict: %s"# + "\t" + #"@URL:dict://%s"#,
    #"Bing: %s"# + "\t" + #"@WEB:https://www.bing.com/search?q=%s"#,
    #"DuckDuckGo: %s"# + "\t" + #"@WEB:https://duckduckgo.com/?t=h_&q=%s"#,
    #"Ecosia: %s"# + "\t" + #"@WEB:https://www.ecosia.org/search?method=index&q=%s"#,
    #"Google: %s"# + "\t" + #"@WEB:https://www.google.com/search?q=%s"#,
    #"MoeDict: %s"# + "\t" + #"@WEB:https://www.moedict.tw/%s"#,
    #"Wikitonary: %s"# + "\t" + #"@WEB:https://zh.wiktionary.org/wiki/Special:Search?search=%s"#,
    #"Unihan: %s"# + "\t" + #"@WEB:https://www.unicode.org/cgi-bin/GetUnihanData.pl?codepoint=%s"#,
    #"Zi-Hi: %s"# + "\t" + #"@WEB:https://zi-hi.com/sp/uni/%s"#,
    #"HTML Ruby Zhuyin: %s"# + "\t" + #"@SEL:copyRubyHTMLZhuyinTextbookStyle:"#,
    #"HTML Ruby Pinyin: %s"# + "\t" + #"@SEL:copyRubyHTMLHanyuPinyinTextbookStyle:"#,
    #"Zhuyin Annotation: %s"# + "\t" + #"@SEL:copyInlineZhuyinAnnotationTextbookStyle:"#,
    #"Pinyin Annotation: %s"# + "\t" + #"@SEL:copyInlineHanyuPinyinAnnotationTextbookStyle:"#,
    #"Braille 1947: %s"# + "\t" + #"@SEL:copyBraille1947:"#,
    #"Braille 2018: %s"# + "\t" + #"@SEL:copyBraille2018:"#,
    #"Baidu: %s"# + "\t" + #"@WEB:https://www.baidu.com/s?wd=%s"#,
    #"BiliBili: %s"# + "\t" + #"@WEB:https://search.bilibili.com/all?keyword=%s"#,
    #"Genshin BiliWiki: %s"# + "\t" + #"@WEB:https://wiki.biligame.com/ys/%s"#,
    #"HSR BiliWiki: %s"# + "\t" + #"@WEB:https://wiki.biligame.com/sr/%s"#,
  ]

  /// IMK 文字輸入不相容的客體清單舊預設值（LINE／Steam／ChatGPT 皆已移往內建目錄規則）。
  public static let defaultValue4ClientsIMKTextInputIncapable: [String: Bool] = [:]

  private static let kDefaultCandidateKeys = "123456"
  private static let kDefaultBasicKeyboardLayout = "com.apple.keylayout.ZhuyinBopomofo"
  private static let kDefaultAlphanumericalKeyboardLayout = {
    if #available(macOS 10.13, *) {
      return "com.apple.keylayout.ABC"
    }
    return "com.apple.keylayout.US"
  }()
}

// MARK: - AppProperty 便利初期化器

extension AppProperty {
  /// 以 `UserDef` 為來源的便利初期化器：自動從 `DataType` 關聯值取得預設值。
  ///
  /// 此初期化器使 `UserDef.dataType` 成為預設值的唯一事實來源（Single Source of Truth），
  /// 無需在 `PrefMgr` 中重複指定預設值。
  public init(userDef: UserDef) {
    guard let typedDefault = userDef.dataType.defaultValue as? Value else {
      fatalError(
        "[AppProperty] UserDef.\(userDef) 的 DataType 關聯值型別與 AppProperty<\(Value.self)> 不符。"
      )
    }
    self.init(key: userDef.rawValue, defaultValue: typedDefault)
  }
}
