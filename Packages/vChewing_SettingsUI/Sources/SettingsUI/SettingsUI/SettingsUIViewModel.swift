// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

// 本檔為 SwiftUI 專屬（`@Observable` 與 `EnvironmentValues` 皆為 SwiftUI／`Observation` 之物），
// legacy 倉庫無對位模組可繼承；依「SwiftUI 之任何內容不得裸露於 5.10 可編的路徑上」整段圈進 compiler
// condition，<6.2 分支不提供替代實作。
#if compiler(>=6.2)

  import SwiftUI

  // MARK: - SettingsUIViewModel

  /// 所有 SettingsUI page 共用的 ViewModel。
  /// 管理搜尋狀態、導航狀態、以及 UserDef→Tab 映射的自動收集。
  @available(macOS 14, *)
  @Observable
  public final class SettingsUIViewModel {
    // MARK: Lifecycle

    public init() {}

    // MARK: Public

    // -- 搜尋結果 --

    public struct SearchResult: Identifiable, Hashable {
      public let userDef: UserDef
      public let tabs: [PrefUITabs]
      public let title: String
      public let description: String

      public var id: String { userDef.rawValue }
    }

    /// 由分頁原始碼靜態推得之 UserDef→Tab 映射；分頁自 P386 起惰性建立，
    /// 故不能只靠 `onAppear` 登記（未拜訪之分頁不會登記）。`register` 仍會補上動態者。
    public static let staticUserDefTabs: [UserDef: Set<PrefUITabs>] = [
      .kAcceptLeadingIntonations: [.tabBehavior],
      .kAllowRescoringSingleKanjiCandidates: [.tabDevZone],
      .kAlphanumericalKeyboardLayout: [.tabKeyboard],
      .kAlsoConfirmAssociatedCandidatesByEnter: [.tabBehavior],
      .kAlwaysExpandCandidateWindow: [.tabCandidates],
      .kAlwaysShowTooltipTextsHorizontally: [.tabBehavior],
      .kAlwaysUsePCBWithElectronBasedClients: [.tabDevZone],
      .kAppleLanguages: [.tabGeneral],
      .kAutoCompositeWithLongestPossibleCassetteKey: [.tabCassette],
      .kAutoCorrectReadingCombination: [.tabBehavior],
      .kBasicKeyboardLayout: [.tabKeyboard],
      .kBeepSoundPreference: [.tabBehavior],
      .kBypassNonAppleCapsLockHandling: [.tabBehavior],
      .kCNS11643Enabled: [.tabDictionary],
      .kCandidateKeys: [.tabCandidates],
      .kCandidateListTextSize: [.tabCandidates],
      .kCandidateNarrationToggleType: [.tabCandidates],
      .kCandidateStateJKHLBehavior: [.tabCandidates],
      .kCandidateWindowShowOnlyOneLine: [.tabCandidates],
      .kCassetteEnabled: [.tabCassette],
      .kCassettePath: [.tabCassette],
      .kCheckAbusersOfSecureEventInputAPI: [.tabDevZone],
      .kCheckUpdateAutomatically: [.tabGeneral],
      .kClassicHaninKeyboardSymbolModeShortcutEnabled: [.tabBehavior],
      .kConsolidateContextOnCandidateSelection: [.tabCandidates],
      .kCursorPlacementAfterSelectingCandidate: [.tabCandidates],
      .kDisableIMKSwiftClientWrapperTermination: [.tabDevZone],
      .kDisableIMKSwiftControllerDelayedDeallocation: [.tabDevZone],
      .kDisableIMKSwiftEvictedClientInvalidation: [.tabDevZone],
      .kDisableIMKSwiftServerControllerPruning: [.tabDevZone],
      .kDisableSegmentedThickUnderlineInMarkingModeForManagedClients: [.tabDevZone],
      .kDodgeInvalidEdgeCandidateCursorPosition: [.tabCandidates],
      .kDualpinEnabledForPinyinTyping: [.tabKeyboard],
      .kDualpinSchemaJSON: [.tabKeyboard],
      .kEnableCandidateWindowAnimation: [.tabCandidates],
      .kEnableLatchedAlnumStateInMixedAlnumMode: [.tabBehavior],
      .kEnforceETenDOSCandidateSequence: [.tabDictionary],
      .kEnforceSingleLineCandidateWindowLayout4SCPC: [.tabCandidates],
      .kEscToCleanInputBuffer: [.tabBehavior],
      .kFetchSuggestionsFromPerceptionOverrideModel: [.tabDictionary],
      .kFilterFactoryKanjisOfNonCurrentInputMode: [.tabDictionary],
      .kFilterNonCNSReadingsForCHTInput: [.tabDictionary],
      .kForceCassetteChineseConversion: [.tabCassette],
      .kFuriousTypingEnabled4Pinyin: [.tabBehavior],
      .kFuriousTypingEnabled4Zhuyin: [.tabBehavior],
      .kHardenVerticalPunctuations: [.tabOutput],
      .kInlineDumpPinyinInLieuOfZhuyin: [.tabOutput],
      .kIsDebugModeEnabled: [.tabGeneral],
      .kKanjiConversionPreferences: [.tabOutput],
      .kKeepReadingUponCompositionError: [.tabBehavior],
      .kKeyboardParser4Dualpin: [.tabKeyboard],
      .kKeyboardParser4Pinyin: [.tabKeyboard],
      .kKeyboardParser4Zhuyin: [.tabKeyboard],
      .kMinCellWidthForHorizontalMatrix: [.tabCandidates],
      .kMixedAlnumJudgeReadingsBySequentialRawKeyOrder: [.tabBehavior],
      .kMixedAlphanumericalEnabled: [.tabBehavior],
      .kNumPadCharInputBehavior: [.tabBehavior],
      .kPhraseReplacementEnabled: [.tabDictionary],
      .kPopupCompositionBufferTextSize: [.tabCandidates],
      .kPreferredRevolverForceLevel: [.tabBehavior],
      .kReadingNarrationCoverage: [.tabGeneral],
      .kReducePOMLifetimeToNoMoreThan12Hours: [.tabDictionary],
      .kReflectBPMFVSInCompositionBuffer: [.tabBehavior],
      .kReplaceSymbolMenuNodeWithUserSuppliedData: [.tabDictionary],
      .kRespectClientAccentColor: [.tabCandidates],
      .kRomanNumeralOutputFormat: [.tabOutput],
      .kSecurityHardenedCompositionBuffer: [.tabDevZone],
      .kShareAlphanumericalModeStatusAcrossClients: [.tabBehavior],
      .kShiftEisuToggleOffTogetherWithCapsLock: [.tabBehavior],
      .kShouldAutoReloadUserDataFiles: [.tabDictionary],
      .kShouldNotFartInLieuOfBeep: [.tabGeneral],
      .kShowCodePointInCandidateUI: [.tabCandidates],
      .kShowHanyuPinyinInCompositionBuffer: [.tabBehavior],
      .kShowModeDescriptionOnActivatingServer: [.tabBehavior],
      .kShowNotificationsWhenTogglingCapsLock: [.tabBehavior],
      .kShowNotificationsWhenTogglingEisu: [.tabBehavior],
      .kShowNotificationsWhenTogglingShift: [.tabBehavior],
      .kShowReverseLookupInCandidateUI: [.tabCandidates],
      .kShowTranslatedStrokesInCompositionBuffer: [.tabCassette],
      .kSpaceKeyBehaviorAgainstICB: [.tabBehavior],
      .kSpecifiedNotifyUIColorScheme: [.tabBehavior],
      .kSpecifyCmdOptCtrlEnterBehavior: [.tabBehavior],
      .kSpecifyIntonationKeyBehavior: [.tabBehavior],
      .kSpecifyShiftBackSpaceKeyBehavior: [.tabBehavior],
      .kSpecifyShiftSpaceKeyBehavior4CandidateWindow: [.tabBehavior],
      .kSpecifyShiftSpaceKeyBehavior4EmptyState: [.tabBehavior],
      .kSpecifyShiftTabKeyBehavior: [.tabBehavior],
      .kSuppressFactoryUnigramsOfKanaSyllables: [.tabDictionary],
      .kSuppressTooltipForIntonationKeyOverrideEvents: [.tabBehavior],
      .kSymbolInputEnabled: [.tabDictionary],
      .kTogglingAlphanumericalModeWithLShift: [.tabBehavior],
      .kTogglingAlphanumericalModeWithRShift: [.tabBehavior],
      .kTrimUnfinishedReadingsOnCommit: [.tabOutput],
      .kUpperCaseLetterKeyBehavior: [.tabBehavior],
      .kUseAftermarketCoreLexicon: [.tabDictionary],
      .kUseDynamicCandidateWindowOrigin: [.tabCandidates],
      .kUseFixedCandidateOrderOnSelection: [.tabCandidates],
      .kUseHorizontalCandidateList: [.tabCandidates],
      .kUseRearCursorMode: [.tabCandidates],
      .kUseSCPCTypingMode: [.tabBehavior],
      .kUseShiftQuestionToCallServiceMenu: [.tabCandidates],
      .kUseSpaceToCommitHighlightedCandidate4SCPC: [.tabBehavior],
      .kUserDataFolderSpecified: [.tabDictionary],
      .kUserPhrasesDatabaseBypassed: [.tabDevZone],
      .kUsingHotKeyAssociates: [.tabGeneral, .tabKeyboard],
      .kUsingHotKeyCNS: [.tabKeyboard],
      .kUsingHotKeyCassette: [.tabKeyboard],
      .kUsingHotKeyCurrencyNumerals: [.tabKeyboard],
      .kUsingHotKeyHalfWidthPunctuation: [.tabKeyboard],
      .kUsingHotKeyInputMode: [.tabKeyboard],
      .kUsingHotKeyKanjiConversionMode: [.tabKeyboard],
      .kUsingHotKeyPinyinZhuyinTypingSwitch: [.tabKeyboard],
      .kUsingHotKeyRevLookup: [.tabKeyboard],
      .kUsingHotKeySCPC: [.tabGeneral, .tabKeyboard],
    ]

    // -- 導航狀態 --

    public var selectedTabID: PrefUITabs?

    // -- Sheet 搜尋狀態 --

    public var searchText: String = ""
    public var isShowingSearch: Bool = false

    // -- 內建 Searchable 搜尋狀態（方案一：頁面內過濾） --

    public var searchableText: String = ""

    /// 由 VwrSettingsUI 在 user-initiated tab switch 時讀取／重設，
    /// 用於區分「使用者點 sidebar 切頁」與「搜尋 Sheet 跳轉導航」。
    public var suppressSearchableClear = false

    // -- UserDef→Tab 映射（由 page 渲染時的 onAppear 自動填充） --

    public private(set) var userDefToTabs: [UserDef: Set<PrefUITabs>] = SettingsUIViewModel.staticUserDefTabs

    public var tabPagesNotSearchable: Set<PrefUITabs> {
      [.tabAbout, .tabPhrases, .tabClients, .tabServices]
    }

    /// 目前的 Sheet 搜尋結果（根據 searchText 即時更新）。
    public var searchResults: [SearchResult] {
      guard !searchText.isEmpty else { return [] }
      let query = searchText
      var results: [SearchResult] = []
      for userDef in UserDef.allCases {
        guard let meta = userDef.metaData else { continue }
        let title = meta.shortTitle?.i18n ?? ""
        let desc = meta.description?.i18n ?? ""
        guard title.localizedStandardContains(query) || desc.localizedStandardContains(query)
        else { continue }
        let tabs = userDefToTabs[userDef].map(Array.init) ?? []
        results.append(
          SearchResult(
            userDef: userDef,
            tabs: tabs,
            title: title,
            description: desc
          )
        )
      }
      results.sort { lhs, rhs in
        let lhsTitle = lhs.title.localizedStandardContains(query)
        let rhsTitle = rhs.title.localizedStandardContains(query)
        if lhsTitle != rhsTitle { return lhsTitle && !rhsTitle }
        return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
      }
      return results
    }

    /// 判斷某個 UserDef 是否符合當前 searchableText（方案一頁面內過濾）。
    public func matchesSearchable(_ userDef: UserDef) -> Bool {
      let query = searchableText
      guard !query.isEmpty else { return true }
      guard let meta = userDef.metaData else { return false }
      let title = meta.shortTitle?.i18n ?? ""
      let desc = meta.description?.i18n ?? ""
      return title.localizedStandardContains(query) || desc.localizedStandardContains(query)
    }

    /// 由 UserDefRendered.onAppear 呼叫，登記某個 UserDef 出現在某個 Tab。
    public func register(_ userDef: UserDef, in tab: PrefUITabs) {
      userDefToTabs[userDef, default: []].insert(tab)
    }

    /// 從搜尋 Sheet 跳轉到指定分頁，同時將搜尋關鍵字帶入 searchableText，
    /// 讓使用者無需再次輸入。
    public func navigateToTab(_ tab: PrefUITabs) {
      searchableText = searchText
      suppressSearchableClear = true
      selectedTabID = tab
      isShowingSearch = false
      searchText = ""
    }
  }

  // MARK: - CurrentSettingsTabKey

  @available(macOS 14, *)
  struct CurrentSettingsTabKey: EnvironmentKey {
    static let defaultValue: PrefUITabs? = nil
  }

  @available(macOS 14, *)
  extension EnvironmentValues {
    public var currentSettingsTab: PrefUITabs? {
      get { self[CurrentSettingsTabKey.self] }
      set { self[CurrentSettingsTabKey.self] = newValue }
    }
  }

#endif
