// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation

// MARK: - PrefMgrProtocol

public protocol PrefMgrProtocol {
  var isDebugModeEnabled: Bool { get set }
  var failureFlagForPOMObservation: Bool { get set }
  var userPhrasesDatabaseBypassed: Bool { get set }
  var candidateServiceMenuContents: [String] { get set }
  var respectClientAccentColor: Bool { get set }
  var alwaysUsePCBWithElectronBasedClients: Bool { get set }
  var securityHardenedCompositionBuffer: Bool { get set }
  var checkAbusersOfSecureEventInputAPI: Bool { get set }
  var securityAgentSessionBootedAt: Double { get set }
  var securityAgentSessionHeartbeatAt: Double { get set }
  var securityAgentSessionCleanExitAt: Double { get set }
  var securityAgentAbnormalDeathStreak: Int { get set }
  var disableIMKSwiftServerControllerPruning: Bool { get set }
  var disableIMKSwiftEvictedClientInvalidation: Bool { get set }
  var disableIMKSwiftClientWrapperTermination: Bool { get set }
  var disableIMKSwiftControllerDelayedDeallocation: Bool { get set }
  var deltaOfCalendarYears: Int { get set }
  var mostRecentInputMode: String { get set }
  var useAftermarketCoreLexicon: Bool { get set }
  var coreLexiconMMAPEnabled: Bool { get set }
  var useExternalReranker: Bool { get set }
  var externalRerankerEffectivenessRate: Int { get set }
  var externalRerankerChineseModeBehavior: Int { get set }
  var externalRerankerManifestPath: String { get set }
  var externalRerankerDisabledClients: [String] { get set }
  var checkUpdateAutomatically: Bool { get set }
  var cassettePath: String { get set }
  var userDataFolderSpecified: String { get set }
  var appleLanguages: [String] { get set }
  var keyboardParser: Int { get set }
  var keyboardParser4Pinyin: Int { get set }
  var keyboardParser4Zhuyin: Int { get set }
  var keyboardParser4Dualpin: Int { get set }
  var pinyinTypingEnabled: Bool { get set }
  var dualpinEnabledForPinyinTyping: Bool { get set }
  var dualpinSchemaJSON: String { get set }
  var kanjiConversionPreferences: Int { get set }
  var basicKeyboardLayout: String { get set }
  var alphanumericalKeyboardLayout: String { get set }
  var showModeDescriptionOnActivatingServer: Bool { get set }
  var showNotificationsWhenTogglingCapsLock: Bool { get set }
  var showNotificationsWhenTogglingEisu: Bool { get set }
  var showNotificationsWhenTogglingShift: Bool { get set }
  var specifiedNotifyUIColorScheme: Int { get set }
  var candidateListTextSize: Int { get set }
  var popupCompositionBufferTextSize: Int { get set }
  var alwaysExpandCandidateWindow: Bool { get set }
  var candidateWindowShowOnlyOneLine: Bool { get set }
  var enforceSingleLineCandidateWindowLayout4SCPC: Bool { get set }
  var shouldAutoReloadUserDataFiles: Bool { get set }
  var useRearCursorMode: Bool { get set }
  var candidateStateJKHLBehavior: Int { get set }
  var useShiftQuestionToCallServiceMenu: Bool { get set }
  var cursorPlacementAfterSelectingCandidate: Int { get set }
  var dodgeInvalidEdgeCandidateCursorPosition: Bool { get set }
  var useDynamicCandidateWindowOrigin: Bool { get set }
  var useHorizontalCandidateList: Bool { get set }
  var minCellWidthForHorizontalMatrix: Int { get set }
  var spaceKeyBehaviorAgainstICB: Int { get set }
  var allowRescoringSingleKanjiCandidates: Bool { get set }
  var enforceETenDOSCandidateSequence: Bool { get set }
  var fetchSuggestionsFromPerceptionOverrideModel: Bool { get set }
  var reducePOMLifetimeToNoMoreThan12Hours: Bool { get set }
  var useFixedCandidateOrderOnSelection: Bool { get set }
  var autoCorrectReadingCombination: Bool { get set }
  var readingNarrationCoverage: Int { get set }
  var alsoConfirmAssociatedCandidatesByEnter: Bool { get set }
  var keepReadingUponCompositionError: Bool { get set }
  var upperCaseLetterKeyBehavior: Int { get set }
  var numPadCharInputBehavior: Int { get set }
  var shiftEisuToggleOffTogetherWithCapsLock: Bool { get set }
  var bypassNonAppleCapsLockHandling: Bool { get set }
  var preferredLetterCaseWhenCpLkIsOn: Int { get set }
  var togglingAlphanumericalModeWithLShift: Bool { get set }
  var togglingAlphanumericalModeWithRShift: Bool { get set }
  var consolidateContextOnCandidateSelection: Bool { get set }
  var preferredRevolverForceLevel: Int { get set }
  var hardenVerticalPunctuations: Bool { get set }
  var trimUnfinishedReadingsOnCommit: Bool { get set }
  var alwaysShowTooltipTextsHorizontally: Bool { get set }
  var clientTraitRulesJSON: String { get set }
  var clientManagerDisabledBuiltInRuleIDs: [String] { get set }
  var useSpaceToCommitHighlightedCandidate4SCPC: Bool { get set }
  var enableCandidateWindowAnimation: Bool { get set }
  var maxCandidateLength: Int { get set }
  var beepSoundPreference: Int { get set }
  var shouldNotFartInLieuOfBeep: Bool { get set }
  var showHanyuPinyinInCompositionBuffer: Bool { get set }
  var inlineDumpPinyinInLieuOfZhuyin: Bool { get set }
  var showTranslatedStrokesInCompositionBuffer: Bool { get set }
  var forceCassetteChineseConversion: Int { get set }
  var showReverseLookupInCandidateUI: Bool { get set }
  var showCodePointInCandidateUI: Bool { get set }
  var autoCompositeWithLongestPossibleCassetteKey: Bool { get set }
  var shareAlphanumericalModeStatusAcrossClients: Bool { get set }
  var phraseEditorAutoReloadExternalModifications: Bool { get set }
  var classicHaninKeyboardSymbolModeShortcutEnabled: Bool { get set }
  var filterNonCNSReadingsForCHTInput: Bool { get set }
  var filterFactoryKanjisOfNonCurrentInputMode: Bool { get set }
  var romanNumeralOutputFormat: Int { get set }
  var cns11643Enabled: Bool { get set }
  var cassetteEnabled: Bool { get set }
  var mixedAlphanumericalEnabled: Bool { get set }
  var mixedAlnumJudgeReadingsBySequentialRawKeyOrder: Bool { get set }
  var enableLatchedAlnumStateInMixedAlnumMode: Bool { get set }
  var furiousTypingEnabled4Pinyin: Bool { get set }
  var furiousTypingEnabled4Zhuyin: Bool { get set }
  var symbolInputEnabled: Bool { get set }
  var suppressFactoryUnigramsOfKanaSyllables: Bool { get set }
  var currencyNumeralsEnabled: Bool { get set }
  var halfWidthPunctuationEnabled: Bool { get set }
  var escToCleanInputBuffer: Bool { get set }
  var acceptLeadingIntonations: Bool { get set }
  var specifyIntonationKeyBehavior: Int { get set }
  var suppressTooltipForIntonationKeyOverrideEvents: Bool { get set }
  var specifyShiftBackSpaceKeyBehavior: Int { get set }
  var specifyShiftTabKeyBehavior: Bool { get set }
  var specifyShiftSpaceKeyBehavior4CandidateWindow: Bool { get set }
  var specifyShiftSpaceKeyBehavior4EmptyState: Bool { get set }
  var specifyCmdOptCtrlEnterBehavior: Int { get set }
  var reflectBPMFVSInCompositionBuffer: Bool { get set }
  var candidateTextFontName: String { get set }
  var candidateKeys: String { get set }
  var candidateNarrationToggleType: Int { get set }
  var useSCPCTypingMode: Bool { get set }
  var phraseReplacementEnabled: Bool { get set }
  var associatedPhrasesEnabled: Bool { get set }
  var usingHotKeySCPC: Bool { get set }
  var usingHotKeyAssociates: Bool { get set }
  var usingHotKeyCNS: Bool { get set }
  var usingHotKeyKanjiConversionMode: Bool { get set }
  var usingHotKeyPinyinZhuyinTypingSwitch: Bool { get set }
  var usingHotKeyHalfWidthPunctuation: Bool { get set }
  var usingHotKeyCurrencyNumerals: Bool { get set }
  var usingHotKeyCassette: Bool { get set }
  var usingHotKeyRevLookup: Bool { get set }
  var usingHotKeyInputMode: Bool { get set }
}

extension PrefMgrProtocol {
  /// 當前生效之語系標籤。
  ///
  /// `UserDef.kAppleLanguages` 之預設值為空陣列，而生產環境之所以仍讀得到語系，是因為
  /// `UserDefaults` 會續查全域網域（`AppleLanguages` 通常住在 `NSGlobalDomain`）；
  /// 記憶體容器沒有這層後援，故於偏好未設定時改取 `Locale.preferredLanguages`。
  /// 未設定時之語意與系統語系一致，故行為不變；但空陣列不再造成越界。
  public var effectiveAppleLanguage: String {
    appleLanguages.first ?? Locale.preferredLanguages.first ?? "en"
  }
}
