// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

// MARK: - SettingsUserDefTabs

/// 偏好設定項與其所屬分頁之靜態映射（`UserDef` → `PrefUITabs`）。
///
/// 兩套設定介面自 P386（SwiftUI）與 P389（AppKit）起只建當前分頁，未拜訪之分頁不會執行其渲染碼，
/// 故單靠「渲染時登記」不足以支撐搜尋——搜尋須涵蓋未曾拜訪之分頁。此表即該映射之靜態真源。
/// 執行期仍會以「渲染時登記」補上表外者：漏列之代價只是該項之搜尋結果不帶分頁，不會崩。
public enum SettingsUserDefTabs {
  /// SwiftUI 側之分頁歸屬（P386 自十二個 `SettingsUI/VwrSettingsPane*.swift` 掃得）。
  public static let swiftUI: [UserDef: Set<PrefUITabs>] = [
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
    .kCoreLexiconMMAPEnabled: [.tabDictionary],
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
    .kUseExternalReranker: [.tabDictionary],
    .kUseFixedCandidateOrderOnSelection: [.tabCandidates],
    .kUseHorizontalCandidateList: [.tabCandidates],
    .kUseRearCursorMode: [.tabCandidates],
    .kUseSCPCTypingMode: [.tabBehavior],
    .kUseShiftQuestionToCallServiceMenu: [.tabCandidates],
    .kUseSpaceToCommitHighlightedCandidate4SCPC: [.tabBehavior],
    .kUserDataFolderSpecified: [.tabDictionary],
    .kUserPhrasesDatabaseBypassed: [.tabDevZone],
    .kUsingHotKeyAssociates: [.tabKeyboard],
    .kUsingHotKeyCNS: [.tabKeyboard],
    .kUsingHotKeyCassette: [.tabKeyboard],
    .kUsingHotKeyCurrencyNumerals: [.tabKeyboard],
    .kUsingHotKeyHalfWidthPunctuation: [.tabKeyboard],
    .kUsingHotKeyInputMode: [.tabKeyboard],
    .kUsingHotKeyKanjiConversionMode: [.tabKeyboard],
    .kUsingHotKeyPinyinZhuyinTypingSwitch: [.tabKeyboard],
    .kUsingHotKeyRevLookup: [.tabKeyboard],
    .kUsingHotKeySCPC: [.tabKeyboard],
  ]

  /// AppKit 側之分頁歸屬。不另抄一份表，只寫與 `swiftUI` 之差分；
  /// 差分係 2026-12-09 掃 `SettingsCocoa/VwrSettingsPaneCocoa*.swift` 而得，由
  /// `SettingsUserDefTabsTests` 逐筆比對該目錄之原始碼守住。
  /// - `kDualpinSchemaJSON`：只由 SwiftUI 之鍵盤頁繪製（AppKit 側住在雙拼方案編輯器內，不經 `renderCocoa`）。
  /// - `kPhraseEditorAutoReloadExternalModifications`：只由 AppKit 之語彙編輯頁繪製。
  public static let appKit: [UserDef: Set<PrefUITabs>] = {
    var result = swiftUI
    result[.kDualpinSchemaJSON] = nil
    result[.kPhraseEditorAutoReloadExternalModifications] = [.tabPhrases]
    return result
  }()
}
