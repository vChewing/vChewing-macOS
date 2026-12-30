// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation

// MARK: - PrefMgr

public final class PrefMgr: PrefMgrProtocol, Sendable {
  // MARK: Lifecycle

  /// 建立一份綁定於指定儲存後端之偏好管理器。
  ///
  /// 每一項 `@AppProperty` 於此處逐一改綁到 `store`：屬性包裝器之容器於建構時捕獲，
  /// 之後不再改看行程級全域，故不同實例可各自服務不同的後端而不相擾。
  /// - Parameter store: 儲存後端；預設為行程級之 `OSUtils.defaultsStore`。
  public init(
    didAskForSyncingLMPrefs: (() -> ())? = nil,
    didAskForRefreshingSpeechSputnik: (() -> ())? = nil,
    didAskForSyncingShiftKeyDetectorPrefs: (() -> ())? = nil,
    candidateKeyValidator: ((String) -> (String?))? = nil,
    store: any DefaultsStore = OSUtils.defaultsStore
  ) {
    self.didAskForSyncingLMPrefs = didAskForSyncingLMPrefs
    self.didAskForRefreshingSpeechSputnik = didAskForRefreshingSpeechSputnik
    self.didAskForSyncingShiftKeyDetectorPrefs = didAskForSyncingShiftKeyDetectorPrefs
    self.candidateKeyValidator = candidateKeyValidator
    self.store = store
    _isDebugModeEnabled.store = store
    _failureFlagForPOMObservation.store = store
    _candidateServiceMenuContents.store = store
    _respectClientAccentColor.store = store
    _alwaysUsePCBWithElectronBasedClients.store = store
    _securityHardenedCompositionBuffer.store = store
    _checkAbusersOfSecureEventInputAPI.store = store
    _securityAgentSessionBootedAt.store = store
    _securityAgentSessionHeartbeatAt.store = store
    _securityAgentSessionCleanExitAt.store = store
    _securityAgentAbnormalDeathStreak.store = store
    _disableIMKSwiftServerControllerPruning.store = store
    _disableIMKSwiftEvictedClientInvalidation.store = store
    _disableIMKSwiftClientWrapperTermination.store = store
    _disableIMKSwiftControllerDelayedDeallocation.store = store
    _deltaOfCalendarYears.store = store
    _mostRecentInputMode.store = store
    _checkUpdateAutomatically.store = store
    _useAftermarketCoreLexicon.store = store
    _coreLexiconMMAPEnabled.store = store
    _useExternalReranker.store = store
    _externalRerankerEffectivenessRate.store = store
    _externalRerankerChineseModeBehavior.store = store
    _externalRerankerManifestPath.store = store
    _externalRerankerDisabledClients.store = store
    _replaceSymbolMenuNodeWithUserSuppliedData.store = store
    _cassettePath.store = store
    _userDataFolderSpecified.store = store
    _appleLanguages.store = store
    _keyboardParser4Pinyin.store = store
    _keyboardParser4Dualpin.store = store
    _keyboardParser4Zhuyin.store = store
    _pinyinTypingEnabled.store = store
    _dualpinEnabledForPinyinTyping.store = store
    _dualpinSchemaJSON.store = store
    _kanjiConversionPreferences.store = store
    _basicKeyboardLayout.store = store
    _alphanumericalKeyboardLayout.store = store
    _showModeDescriptionOnActivatingServer.store = store
    _showNotificationsWhenTogglingCapsLock.store = store
    _showNotificationsWhenTogglingEisu.store = store
    _showNotificationsWhenTogglingShift.store = store
    _specifiedNotifyUIColorScheme.store = store
    _alwaysExpandCandidateWindow.store = store
    _candidateWindowShowOnlyOneLine.store = store
    _enforceSingleLineCandidateWindowLayout4SCPC.store = store
    _shouldAutoReloadUserDataFiles.store = store
    _useRearCursorMode.store = store
    _candidateStateJKHLBehavior.store = store
    _useShiftQuestionToCallServiceMenu.store = store
    _cursorPlacementAfterSelectingCandidate.store = store
    _dodgeInvalidEdgeCandidateCursorPosition.store = store
    _useDynamicCandidateWindowOrigin.store = store
    _useHorizontalCandidateList.store = store
    _minCellWidthForHorizontalMatrix.store = store
    _spaceKeyBehaviorAgainstICB.store = store
    _allowRescoringSingleKanjiCandidates.store = store
    _fetchSuggestionsFromPerceptionOverrideModel.store = store
    _reducePOMLifetimeToNoMoreThan12Hours.store = store
    _useFixedCandidateOrderOnSelection.store = store
    _enforceETenDOSCandidateSequence.store = store
    _autoCorrectReadingCombination.store = store
    _alsoConfirmAssociatedCandidatesByEnter.store = store
    _keepReadingUponCompositionError.store = store
    _upperCaseLetterKeyBehavior.store = store
    _numPadCharInputBehavior.store = store
    _shiftEisuToggleOffTogetherWithCapsLock.store = store
    _bypassNonAppleCapsLockHandling.store = store
    _preferredLetterCaseWhenCpLkIsOn.store = store
    _consolidateContextOnCandidateSelection.store = store
    _preferredRevolverForceLevel.store = store
    _hardenVerticalPunctuations.store = store
    _trimUnfinishedReadingsOnCommit.store = store
    _alwaysShowTooltipTextsHorizontally.store = store
    _clientTraitRulesJSON.store = store
    _clientManagerDisabledBuiltInRuleIDs.store = store
    _showTranslatedStrokesInCompositionBuffer.store = store
    _forceCassetteChineseConversion.store = store
    _showReverseLookupInCandidateUI.store = store
    _showCodePointInCandidateUI.store = store
    _autoCompositeWithLongestPossibleCassetteKey.store = store
    _shareAlphanumericalModeStatusAcrossClients.store = store
    _phraseEditorAutoReloadExternalModifications.store = store
    _classicHaninKeyboardSymbolModeShortcutEnabled.store = store
    _useSpaceToCommitHighlightedCandidate4SCPC.store = store
    _enableCandidateWindowAnimation.store = store
    _maxCandidateLength.store = store
    _beepSoundPreference.store = store
    _shouldNotFartInLieuOfBeep.store = store
    _showHanyuPinyinInCompositionBuffer.store = store
    _inlineDumpPinyinInLieuOfZhuyin.store = store
    _filterNonCNSReadingsForCHTInput.store = store
    _filterFactoryKanjisOfNonCurrentInputMode.store = store
    _romanNumeralOutputFormat.store = store
    _currencyNumeralsEnabled.store = store
    _halfWidthPunctuationEnabled.store = store
    _escToCleanInputBuffer.store = store
    _acceptLeadingIntonations.store = store
    _specifyIntonationKeyBehavior.store = store
    _suppressTooltipForIntonationKeyOverrideEvents.store = store
    _specifyShiftBackSpaceKeyBehavior.store = store
    _specifyShiftTabKeyBehavior.store = store
    _specifyShiftSpaceKeyBehavior4CandidateWindow.store = store
    _specifyShiftSpaceKeyBehavior4EmptyState.store = store
    _specifyCmdOptCtrlEnterBehavior.store = store
    _reflectBPMFVSInCompositionBuffer.store = store
    _candidateTextFontName.store = store
    _candidateNarrationToggleType.store = store
    _usingHotKeySCPC.store = store
    _usingHotKeyAssociates.store = store
    _usingHotKeyCNS.store = store
    _usingHotKeyKanjiConversionMode.store = store
    _usingHotKeyPinyinZhuyinTypingSwitch.store = store
    _usingHotKeyHalfWidthPunctuation.store = store
    _usingHotKeyCurrencyNumerals.store = store
    _usingHotKeyCassette.store = store
    _usingHotKeyRevLookup.store = store
    _usingHotKeyInputMode.store = store
    _mixedAlphanumericalEnabled.store = store
    _mixedAlnumJudgeReadingsBySequentialRawKeyOrder.store = store
    _enableLatchedAlnumStateInMixedAlnumMode.store = store
    _furiousTypingEnabled4Pinyin.store = store
    _furiousTypingEnabled4Zhuyin.store = store
    _userPhrasesDatabaseBypassed.store = store
    _candidateListTextSize.store = store
    _popupCompositionBufferTextSize.store = store
    _readingNarrationCoverage.store = store
    _togglingAlphanumericalModeWithLShift.store = store
    _togglingAlphanumericalModeWithRShift.store = store
    _cns11643Enabled.store = store
    _symbolInputEnabled.store = store
    _cassetteEnabled.store = store
    _suppressFactoryUnigramsOfKanaSyllables.store = store
    _candidateKeys.store = store
    _useSCPCTypingMode.store = store
    _phraseReplacementEnabled.store = store
    _associatedPhrasesEnabled.store = store
  }

  // MARK: Public

  /// 依當前儲存後端取得共用之 `PrefMgr`：同一後端只會有一份實例，換過後端即換一份實例。
  /// 如此一來，測試把 `OSUtils.defaultsStore` 換成記憶體容器時，拿到的亦是綁定該容器的新實例，
  /// 不會沿用先前那個仍綁著舊後端的實例。
  public static var sharedSansDidSetOps: PrefMgr {
    let store = OSUtils.defaultsStore
    let key = ObjectIdentifier(store as AnyObject)
    return sharedSansDidSetOpsCache.withLock { cache -> PrefMgr in
      if let cached = cache[key] { return cached }
      let made = PrefMgr(store: store)
      cache[key] = made
      return made
    }
  }

  public var didAskForSyncingLMPrefs: (() -> ())?
  public var didAskForRefreshingSpeechSputnik: (() -> ())?
  public var didAskForSyncingShiftKeyDetectorPrefs: (() -> ())?
  public var candidateKeyValidator: ((String) -> String?)?

  /// 本實例所綁定之儲存後端。
  public let store: any DefaultsStore

  // MARK: - Settings (Tier 1)

  @AppProperty(userDef: .kIsDebugModeEnabled)
  public var isDebugModeEnabled: Bool

  @AppProperty(userDef: .kFailureFlagForPOMObservation)
  public var failureFlagForPOMObservation: Bool

  @AppProperty(userDef: .kCandidateServiceMenuContents)
  public var candidateServiceMenuContents: [String]

  @AppProperty(userDef: .kRespectClientAccentColor)
  public var respectClientAccentColor: Bool

  @AppProperty(userDef: .kAlwaysUsePCBWithElectronBasedClients)
  public var alwaysUsePCBWithElectronBasedClients: Bool

  @AppProperty(userDef: .kSecurityHardenedCompositionBuffer)
  public var securityHardenedCompositionBuffer: Bool

  @AppProperty(userDef: .kCheckAbusersOfSecureEventInputAPI)
  public var checkAbusersOfSecureEventInputAPI: Bool

  @AppProperty(userDef: .kSecurityAgentSessionBootedAt)
  public var securityAgentSessionBootedAt: Double

  @AppProperty(userDef: .kSecurityAgentSessionHeartbeatAt)
  public var securityAgentSessionHeartbeatAt: Double

  @AppProperty(userDef: .kSecurityAgentSessionCleanExitAt)
  public var securityAgentSessionCleanExitAt: Double

  @AppProperty(userDef: .kSecurityAgentAbnormalDeathStreak)
  public var securityAgentAbnormalDeathStreak: Int

  @AppProperty(userDef: .kDisableIMKSwiftServerControllerPruning)
  public var disableIMKSwiftServerControllerPruning: Bool

  @AppProperty(userDef: .kDisableIMKSwiftEvictedClientInvalidation)
  public var disableIMKSwiftEvictedClientInvalidation: Bool

  @AppProperty(userDef: .kDisableIMKSwiftClientWrapperTermination)
  public var disableIMKSwiftClientWrapperTermination: Bool

  @AppProperty(userDef: .kDisableIMKSwiftControllerDelayedDeallocation)
  public var disableIMKSwiftControllerDelayedDeallocation: Bool

  @AppProperty(userDef: .kDeltaOfCalendarYears)
  public var deltaOfCalendarYears: Int

  @AppProperty(userDef: .kMostRecentInputMode)
  public var mostRecentInputMode: String

  @AppProperty(userDef: .kCheckUpdateAutomatically)
  public var checkUpdateAutomatically: Bool

  @AppProperty(userDef: .kUseAftermarketCoreLexicon)
  public var useAftermarketCoreLexicon: Bool

  @AppProperty(userDef: .kCoreLexiconMMAPEnabled)
  public var coreLexiconMMAPEnabled: Bool

  @AppProperty(userDef: .kUseExternalReranker)
  public var useExternalReranker: Bool

  @AppProperty(userDef: .kExternalRerankerEffectivenessRate)
  public var externalRerankerEffectivenessRate: Int

  @AppProperty(userDef: .kExternalRerankerChineseModeBehavior)
  public var externalRerankerChineseModeBehavior: Int

  @AppProperty(userDef: .kExternalRerankerManifestPath)
  public var externalRerankerManifestPath: String

  @AppProperty(userDef: .kExternalRerankerDisabledClients)
  public var externalRerankerDisabledClients: [String]

  @AppProperty(userDef: .kReplaceSymbolMenuNodeWithUserSuppliedData)
  public var replaceSymbolMenuNodeWithUserSuppliedData: Bool

  @AppProperty(userDef: .kCassettePath)
  public var cassettePath: String

  @AppProperty(userDef: .kUserDataFolderSpecified)
  public var userDataFolderSpecified: String

  @AppProperty(userDef: .kAppleLanguages)
  public var appleLanguages: [String]

  @AppProperty(userDef: .kKeyboardParser4Pinyin)
  public var keyboardParser4Pinyin: Int

  @AppProperty(userDef: .kKeyboardParser4Dualpin)
  public var keyboardParser4Dualpin: Int

  @AppProperty(userDef: .kKeyboardParser4Zhuyin)
  public var keyboardParser4Zhuyin: Int

  @AppProperty(userDef: .kPinyinTypingEnabled)
  public var pinyinTypingEnabled: Bool

  @AppProperty(userDef: .kDualpinEnabledForPinyinTyping)
  public var dualpinEnabledForPinyinTyping: Bool

  @AppProperty(userDef: .kDualpinSchemaJSON)
  public var dualpinSchemaJSON: String

  @AppProperty(userDef: .kKanjiConversionPreferences)
  public var kanjiConversionPreferences: Int

  @AppProperty(userDef: .kBasicKeyboardLayout)
  public var basicKeyboardLayout: String

  @AppProperty(userDef: .kAlphanumericalKeyboardLayout)
  public var alphanumericalKeyboardLayout: String

  @AppProperty(userDef: .kShowModeDescriptionOnActivatingServer)
  public var showModeDescriptionOnActivatingServer: Bool

  @AppProperty(userDef: .kShowNotificationsWhenTogglingCapsLock)
  public var showNotificationsWhenTogglingCapsLock: Bool

  @AppProperty(userDef: .kShowNotificationsWhenTogglingEisu)
  public var showNotificationsWhenTogglingEisu: Bool

  @AppProperty(userDef: .kShowNotificationsWhenTogglingShift)
  public var showNotificationsWhenTogglingShift: Bool

  @AppProperty(userDef: .kSpecifiedNotifyUIColorScheme)
  public var specifiedNotifyUIColorScheme: Int

  @AppProperty(userDef: .kAlwaysExpandCandidateWindow)
  public var alwaysExpandCandidateWindow: Bool

  @AppProperty(userDef: .kCandidateWindowShowOnlyOneLine)
  public var candidateWindowShowOnlyOneLine: Bool

  @AppProperty(userDef: .kEnforceSingleLineCandidateWindowLayout4SCPC)
  public var enforceSingleLineCandidateWindowLayout4SCPC: Bool

  @AppProperty(userDef: .kShouldAutoReloadUserDataFiles)
  public var shouldAutoReloadUserDataFiles: Bool

  @AppProperty(userDef: .kUseRearCursorMode)
  public var useRearCursorMode: Bool

  @AppProperty(userDef: .kCandidateStateJKHLBehavior)
  public var candidateStateJKHLBehavior: Int

  @AppProperty(userDef: .kUseShiftQuestionToCallServiceMenu)
  public var useShiftQuestionToCallServiceMenu: Bool

  @AppProperty(userDef: .kCursorPlacementAfterSelectingCandidate)
  public var cursorPlacementAfterSelectingCandidate: Int

  @AppProperty(userDef: .kDodgeInvalidEdgeCandidateCursorPosition)
  public var dodgeInvalidEdgeCandidateCursorPosition: Bool

  @AppProperty(userDef: .kUseDynamicCandidateWindowOrigin)
  public var useDynamicCandidateWindowOrigin: Bool

  @AppProperty(userDef: .kUseHorizontalCandidateList)
  public var useHorizontalCandidateList: Bool

  @AppProperty(userDef: .kMinCellWidthForHorizontalMatrix)
  public var minCellWidthForHorizontalMatrix: Int

  @AppProperty(userDef: .kSpaceKeyBehaviorAgainstICB)
  public var spaceKeyBehaviorAgainstICB: Int

  @AppProperty(userDef: .kAllowRescoringSingleKanjiCandidates)
  public var allowRescoringSingleKanjiCandidates: Bool

  @AppProperty(userDef: .kFetchSuggestionsFromPerceptionOverrideModel)
  public var fetchSuggestionsFromPerceptionOverrideModel: Bool

  @AppProperty(userDef: .kReducePOMLifetimeToNoMoreThan12Hours)
  public var reducePOMLifetimeToNoMoreThan12Hours: Bool

  @AppProperty(userDef: .kUseFixedCandidateOrderOnSelection)
  public var useFixedCandidateOrderOnSelection: Bool

  @AppProperty(userDef: .kEnforceETenDOSCandidateSequence)
  public var enforceETenDOSCandidateSequence: Bool

  @AppProperty(userDef: .kAutoCorrectReadingCombination)
  public var autoCorrectReadingCombination: Bool

  @AppProperty(userDef: .kAlsoConfirmAssociatedCandidatesByEnter)
  public var alsoConfirmAssociatedCandidatesByEnter: Bool

  @AppProperty(userDef: .kKeepReadingUponCompositionError)
  public var keepReadingUponCompositionError: Bool

  @AppProperty(userDef: .kUpperCaseLetterKeyBehavior)
  public var upperCaseLetterKeyBehavior: Int

  @AppProperty(userDef: .kNumPadCharInputBehavior)
  public var numPadCharInputBehavior: Int

  @AppProperty(userDef: .kShiftEisuToggleOffTogetherWithCapsLock)
  public var shiftEisuToggleOffTogetherWithCapsLock: Bool

  @AppProperty(userDef: .kBypassNonAppleCapsLockHandling)
  public var bypassNonAppleCapsLockHandling: Bool

  @AppProperty(userDef: .kPreferredLetterCaseWhenCpLkIsOn)
  public var preferredLetterCaseWhenCpLkIsOn: Int

  @AppProperty(userDef: .kConsolidateContextOnCandidateSelection)
  public var consolidateContextOnCandidateSelection: Bool

  @AppProperty(userDef: .kPreferredRevolverForceLevel)
  public var preferredRevolverForceLevel: Int

  @AppProperty(userDef: .kHardenVerticalPunctuations)
  public var hardenVerticalPunctuations: Bool

  @AppProperty(userDef: .kTrimUnfinishedReadingsOnCommit)
  public var trimUnfinishedReadingsOnCommit: Bool

  @AppProperty(userDef: .kAlwaysShowTooltipTextsHorizontally)
  public var alwaysShowTooltipTextsHorizontally: Bool

  @AppProperty(userDef: .kClientTraitRulesJSON)
  public var clientTraitRulesJSON: String

  @AppProperty(userDef: .kClientManagerDisabledBuiltInRuleIDs)
  public var clientManagerDisabledBuiltInRuleIDs: [String]

  @AppProperty(userDef: .kShowTranslatedStrokesInCompositionBuffer)
  public var showTranslatedStrokesInCompositionBuffer: Bool

  @AppProperty(userDef: .kForceCassetteChineseConversion)
  public var forceCassetteChineseConversion: Int

  @AppProperty(userDef: .kShowReverseLookupInCandidateUI)
  public var showReverseLookupInCandidateUI: Bool

  @AppProperty(userDef: .kShowCodePointInCandidateUI)
  public var showCodePointInCandidateUI: Bool

  @AppProperty(userDef: .kAutoCompositeWithLongestPossibleCassetteKey)
  public var autoCompositeWithLongestPossibleCassetteKey: Bool

  @AppProperty(userDef: .kShareAlphanumericalModeStatusAcrossClients)
  public var shareAlphanumericalModeStatusAcrossClients: Bool

  @AppProperty(userDef: .kPhraseEditorAutoReloadExternalModifications)
  public var phraseEditorAutoReloadExternalModifications: Bool

  @AppProperty(userDef: .kClassicHaninKeyboardSymbolModeShortcutEnabled)
  public var classicHaninKeyboardSymbolModeShortcutEnabled: Bool

  // MARK: - Settings (Tier 2)

  @AppProperty(userDef: .kUseSpaceToCommitHighlightedCandidate4SCPC)
  public var useSpaceToCommitHighlightedCandidate4SCPC: Bool

  @AppProperty(userDef: .kEnableCandidateWindowAnimation)
  public var enableCandidateWindowAnimation: Bool

  // MARK: - Settings (Tier 3)

  @AppProperty(userDef: .kMaxCandidateLength)
  public var maxCandidateLength: Int

  @AppProperty(userDef: .kBeepSoundPreference)
  public var beepSoundPreference: Int

  @AppProperty(userDef: .kShouldNotFartInLieuOfBeep)
  public var shouldNotFartInLieuOfBeep: Bool

  @AppProperty(userDef: .kShowHanyuPinyinInCompositionBuffer)
  public var showHanyuPinyinInCompositionBuffer: Bool

  @AppProperty(userDef: .kInlineDumpPinyinInLieuOfZhuyin)
  public var inlineDumpPinyinInLieuOfZhuyin: Bool

  @AppProperty(userDef: .kFilterNonCNSReadingsForCHTInput)
  public var filterNonCNSReadingsForCHTInput: Bool

  @AppProperty(userDef: .kFilterFactoryKanjisOfNonCurrentInputMode)
  public var filterFactoryKanjisOfNonCurrentInputMode: Bool

  @AppProperty(userDef: .kRomanNumeralOutputFormat)
  public var romanNumeralOutputFormat: Int

  @AppProperty(userDef: .kCurrencyNumeralsEnabled)
  public var currencyNumeralsEnabled: Bool

  @AppProperty(userDef: .kHalfWidthPunctuationEnabled)
  public var halfWidthPunctuationEnabled: Bool

  @AppProperty(userDef: .kEscToCleanInputBuffer)
  public var escToCleanInputBuffer: Bool

  @AppProperty(userDef: .kAcceptLeadingIntonations)
  public var acceptLeadingIntonations: Bool

  @AppProperty(userDef: .kSpecifyIntonationKeyBehavior)
  public var specifyIntonationKeyBehavior: Int

  @AppProperty(userDef: .kSuppressTooltipForIntonationKeyOverrideEvents)
  public var suppressTooltipForIntonationKeyOverrideEvents: Bool

  @AppProperty(userDef: .kSpecifyShiftBackSpaceKeyBehavior)
  public var specifyShiftBackSpaceKeyBehavior: Int

  @AppProperty(userDef: .kSpecifyShiftTabKeyBehavior)
  public var specifyShiftTabKeyBehavior: Bool

  @AppProperty(userDef: .kSpecifyShiftSpaceKeyBehavior4CandidateWindow)
  public var specifyShiftSpaceKeyBehavior4CandidateWindow: Bool

  @AppProperty(userDef: .kSpecifyShiftSpaceKeyBehavior4EmptyState)
  public var specifyShiftSpaceKeyBehavior4EmptyState: Bool

  @AppProperty(userDef: .kSpecifyCmdOptCtrlEnterBehavior)
  public var specifyCmdOptCtrlEnterBehavior: Int

  @AppProperty(userDef: .kReflectBPMFVSInCompositionBuffer)
  public var reflectBPMFVSInCompositionBuffer: Bool

  // MARK: - Optional settings

  @AppProperty(userDef: .kCandidateTextFontName)
  public var candidateTextFontName: String

  @AppProperty(userDef: .kCandidateNarrationToggleType)
  public var candidateNarrationToggleType: Int

  // MARK: - Keyboard HotKey Enable / Disable

  @AppProperty(userDef: .kUsingHotKeySCPC)
  public var usingHotKeySCPC: Bool

  @AppProperty(userDef: .kUsingHotKeyAssociates)
  public var usingHotKeyAssociates: Bool

  @AppProperty(userDef: .kUsingHotKeyCNS)
  public var usingHotKeyCNS: Bool

  @AppProperty(userDef: .kUsingHotKeyKanjiConversionMode)
  public var usingHotKeyKanjiConversionMode: Bool

  @AppProperty(userDef: .kUsingHotKeyPinyinZhuyinTypingSwitch)
  public var usingHotKeyPinyinZhuyinTypingSwitch: Bool

  @AppProperty(userDef: .kUsingHotKeyHalfWidthPunctuation)
  public var usingHotKeyHalfWidthPunctuation: Bool

  @AppProperty(userDef: .kUsingHotKeyCurrencyNumerals)
  public var usingHotKeyCurrencyNumerals: Bool

  @AppProperty(userDef: .kUsingHotKeyCassette)
  public var usingHotKeyCassette: Bool

  @AppProperty(userDef: .kUsingHotKeyRevLookup)
  public var usingHotKeyRevLookup: Bool

  @AppProperty(userDef: .kUsingHotKeyInputMode)
  public var usingHotKeyInputMode: Bool

  @AppProperty(userDef: .kMixedAlphanumericalEnabled)
  public var mixedAlphanumericalEnabled: Bool

  @AppProperty(userDef: .kMixedAlnumJudgeReadingsBySequentialRawKeyOrder)
  public var mixedAlnumJudgeReadingsBySequentialRawKeyOrder: Bool

  @AppProperty(userDef: .kEnableLatchedAlnumStateInMixedAlnumMode)
  public var enableLatchedAlnumStateInMixedAlnumMode: Bool

  @AppProperty(userDef: .kFuriousTypingEnabled4Pinyin)
  public var furiousTypingEnabled4Pinyin: Bool

  @AppProperty(userDef: .kFuriousTypingEnabled4Zhuyin)
  public var furiousTypingEnabled4Zhuyin: Bool

  /// 舊版單一注拼槽 parser 屬性的相容層：依當前打字模式（注音/拼音）讀寫各自的 parser 槽位。
  ///
  /// - getter：`pinyinTypingEnabled` 時讀 `keyboardParser4Pinyin`，否則讀 `keyboardParser4Zhuyin`。
  /// - setter：依給定值的語系自動分流——拼音方案（100…105）寫入 `keyboardParser4Pinyin` 並開啟
  ///   `pinyinTypingEnabled`；雙拼方案（200 起）寫入 `keyboardParser4Dualpin` 並開啟
  ///   `pinyinTypingEnabled` 與 `dualpinEnabledForPinyinTyping`（雙拼係拼音打字之加掛模式，
  ///   故兩閘皆須開，否則該值寫入後即無處生效）；注音方案（< 100）寫入 `keyboardParser4Zhuyin`
  ///   並關閉 `pinyinTypingEnabled`。
  ///
  /// - Remark: getter 恆回拼音／注音方案，不回雙拼方案——雙拼之選擇以 `keyboardParser4Dualpin`
  ///   為單一正本（見 `InputHandlerProtocol.currentKeyboardParserType`）。
  public var keyboardParser: Int {
    get { pinyinTypingEnabled ? keyboardParser4Pinyin : keyboardParser4Zhuyin }
    set {
      if KeyboardParser(rawValue: newValue)?.isDualpin == true {
        keyboardParser4Dualpin = newValue
        pinyinTypingEnabled = true
        dualpinEnabledForPinyinTyping = true
      } else if newValue >= 100 {
        keyboardParser4Pinyin = newValue
        pinyinTypingEnabled = true
      } else {
        keyboardParser4Zhuyin = newValue
        pinyinTypingEnabled = false
      }
    }
  }

  @AppProperty(userDef: .kUserPhrasesDatabaseBypassed)
  public var userPhrasesDatabaseBypassed: Bool {
    didSet { didAskForSyncingLMPrefs?() }
  }

  @AppProperty(userDef: .kCandidateListTextSize)
  public var candidateListTextSize: Int {
    didSet {
      // 必須確立條件，否則就會是無限迴圈。
      if !(12 ... 196).contains(candidateListTextSize) {
        candidateListTextSize = max(12, min(candidateListTextSize, 196))
      }
    }
  }

  @AppProperty(userDef: .kPopupCompositionBufferTextSize)
  public var popupCompositionBufferTextSize: Int {
    didSet {
      // 必須確立條件，否則就會是無限迴圈。
      if !(18 ... 40).contains(popupCompositionBufferTextSize) {
        popupCompositionBufferTextSize = max(18, min(popupCompositionBufferTextSize, 40))
      }
    }
  }

  @AppProperty(userDef: .kReadingNarrationCoverage)
  public var readingNarrationCoverage: Int {
    didSet { didAskForRefreshingSpeechSputnik?() }
  }

  @AppProperty(userDef: .kTogglingAlphanumericalModeWithLShift)
  public var togglingAlphanumericalModeWithLShift: Bool {
    didSet { didAskForSyncingShiftKeyDetectorPrefs?() }
  }

  @AppProperty(userDef: .kTogglingAlphanumericalModeWithRShift)
  public var togglingAlphanumericalModeWithRShift: Bool {
    didSet { didAskForSyncingShiftKeyDetectorPrefs?() }
  }

  @AppProperty(userDef: .kCNS11643Enabled)
  public var cns11643Enabled: Bool {
    didSet { didAskForSyncingLMPrefs?() }
  }

  @AppProperty(userDef: .kSymbolInputEnabled)
  public var symbolInputEnabled: Bool {
    didSet { didAskForSyncingLMPrefs?() }
  }

  @AppProperty(userDef: .kCassetteEnabled)
  public var cassetteEnabled: Bool {
    didSet { didAskForSyncingLMPrefs?() }
  }

  @AppProperty(userDef: .kSuppressFactoryUnigramsOfKanaSyllables)
  public var suppressFactoryUnigramsOfKanaSyllables: Bool {
    didSet { didAskForSyncingLMPrefs?() }
  }

  @AppProperty(userDef: .kCandidateKeys)
  public var candidateKeys: String {
    didSet {
      let optimized = candidateKeys.lowercased().deduplicated
      if candidateKeys != optimized { candidateKeys = optimized }
      if candidateKeyValidator?(candidateKeys) != nil {
        candidateKeys = UserDef.kCandidateKeys.stringDefaultValue
      }
    }
  }

  @AppProperty(userDef: .kUseSCPCTypingMode)
  public var useSCPCTypingMode: Bool {
    didSet { didAskForSyncingLMPrefs?() }
  }

  @AppProperty(userDef: .kPhraseReplacementEnabled)
  public var phraseReplacementEnabled: Bool {
    didSet { didAskForSyncingLMPrefs?() }
  }

  @AppProperty(userDef: .kAssociatedPhrasesEnabled)
  public var associatedPhrasesEnabled: Bool {
    didSet { didAskForSyncingLMPrefs?() }
  }

  // MARK: Private

  /// 以儲存後端之身分為鍵之 `PrefMgr` 快取。
  private static let sharedSansDidSetOpsCache = NSMutex<[ObjectIdentifier: PrefMgr]>([:])
}

extension PrefMgr {
  /// Fix Odd Preferences for platform-independent purposes only.
  public func fixOddPreferencesCore() {
    // 自動糾正選字鍵 (利用其 didSet 特性)
    candidateKeys = candidateKeys
    // 注拼槽注音排列選項糾錯：注音／拼音／雙拼三槽各自檢查，非法值各自歸回預設。
    // 三槽之值域互斥（注音 0…10、拼音 100…105、雙拼 200…203），故不得只驗「是否為合法 enum
    // 值」——`KeyboardParser(rawValue:)` 對三族一律非 nil，混槽之值會就此矇混過關
    // （例如拼音槽裡放了 201，逐鍵驗證與夾值皆須拒絕）。
    if KeyboardParser(rawValue: keyboardParser4Zhuyin)?.isZhuyin != true {
      keyboardParser4Zhuyin = 0
    }
    if KeyboardParser(rawValue: keyboardParser4Pinyin)?.isPinyin != true {
      keyboardParser4Pinyin = 100
    }
    if KeyboardParser(rawValue: keyboardParser4Dualpin)?.isDualpin != true {
      keyboardParser4Dualpin = KeyboardParser.ofDualpinMSPY.rawValue
    }
    // 漢字轉換（當代繁體/康熙/JIS）的枚舉值糾錯。
    if ![0, 1, 2].contains(kanjiConversionPreferences) {
      kanjiConversionPreferences = 0
    }
    // 其它多元選項參數自動糾錯。
    if ![0, 1, 2].contains(specifyIntonationKeyBehavior) {
      specifyIntonationKeyBehavior = 0
    }
    if ![0, 1, 2].contains(specifyShiftBackSpaceKeyBehavior) {
      specifyShiftBackSpaceKeyBehavior = 0
    }
    if ![0, 1, 2, 3, 4].contains(upperCaseLetterKeyBehavior) {
      upperCaseLetterKeyBehavior = 0
    }
    if !(0 ... 2).contains(preferredLetterCaseWhenCpLkIsOn) {
      preferredLetterCaseWhenCpLkIsOn = 0
    }
    if ![0, 1, 2].contains(readingNarrationCoverage) {
      readingNarrationCoverage = 0
    }
    if ![0, 1, 2, 3].contains(romanNumeralOutputFormat) {
      romanNumeralOutputFormat = 0
    }
    if ![0, 1, 2, 3, 4, 5, 6].contains(specifyCmdOptCtrlEnterBehavior) {
      specifyCmdOptCtrlEnterBehavior = 0
    }
    if ![0, 1, 2].contains(beepSoundPreference) {
      beepSoundPreference = 2
    }
    if ![0, 1, 2].contains(cursorPlacementAfterSelectingCandidate) {
      cursorPlacementAfterSelectingCandidate = 0
    }
    if ![0, 1, 2].contains(candidateNarrationToggleType) {
      candidateNarrationToggleType = 0
    }
    if ![0, 1, 2].contains(candidateStateJKHLBehavior) {
      candidateStateJKHLBehavior = 0
    }
    if ![0, 1, 2].contains(preferredRevolverForceLevel) {
      preferredRevolverForceLevel = 2
    }
    // 值域以 `UserDef` 之宣告為**唯一正本**（`-1 ... 2`）。
    // - Important: 本處曾硬寫 `![0, 1, 2]` 之白名單，而該鍵之值域於 P294 擴為 `-1 ... 2` 時
    //   漏改此處 ⇒ 使用者選了「插入空白字元（內文組字區）」之後，只要
    //   `InputSession.activateServer()`（每次切換至此輸入法都會跑 `fixOddPreferences()`）
    //   即被靜默改回 1（P241 之同類病灶再現）。改讀 `validNumeralValueRange` 即免於此類漂移。
    if let range = UserDef.kSpaceKeyBehaviorAgainstICB.validNumeralValueRange,
       !range.contains(spaceKeyBehaviorAgainstICB) {
      spaceKeyBehaviorAgainstICB = 1
    }
    // 組句重排模型建議有效度之值域以 `UserDef` 宣告為唯一正本（10…100，預設 100）。
    if let range = UserDef.kExternalRerankerEffectivenessRate.validNumeralValueRange,
       !range.contains(externalRerankerEffectivenessRate) {
      externalRerankerEffectivenessRate = 100
    }
    // 繁簡行為值域（0…4，預設 0＝不刻意限定）。
    if let range = UserDef.kExternalRerankerChineseModeBehavior.validNumeralValueRange,
       !range.contains(externalRerankerChineseModeBehavior) {
      externalRerankerChineseModeBehavior = 0
    }
    migrateDeprecatedSettings()
  }

  private func migrateDeprecatedSettings() {
    // 偏好之落點一律取自注入之儲存後端（生產環境即 `UserDefaults.standard`）：
    // 以往此處直讀 `.standard`，致單元測試之遷移用例實際讀寫使用者真機之偏好檔。
    let defaults: any DefaultsStore = store
    // 移除被刻意作廢的設定。
    defaults.removeObject(forKey: "AllowBoostingSingleKanjiAsUserPhrase")
    // 遷移舊設定：客體管理名單 `[String: Bool]`／早期 `[String]` → 客體性狀規則 JSON。
    // `kClientsIMKTextInputIncapable` 已自 `PrefMgr` 之 `@AppProperty` 移除，避免每次啟動
    // 重新註冊預設值後被誤認為新舊並存、覆寫使用者規則；只有真正殘留之舊鍵才搬值並移除。
    // 舊鍵不存在且新鍵仍為空字串（新安裝或初始值）時，寫入出廠預設規則（現為空集，
    // 舊預設皆已移入內建目錄）；使用者顯式清空的 `{"version":1,"rules":[]}` 非空，故不會被重新補回。
    let legacyClientManagerKey = UserDef.kClientsIMKTextInputIncapable.rawValue
    let legacySegmentedPrefKey = "DisableSegmentedThickUnderlineInMarkingModeForManagedClients"
    let legacyDisableSegmentedForUnchecked = defaults.bool(forKey: legacySegmentedPrefKey)
    defaults.removeObject(forKey: legacySegmentedPrefKey)
    if let legacyRaw = defaults.object(forKey: legacyClientManagerKey) {
      var legacyRules: [ClientTraitRule] = []
      if let legacyDict = legacyRaw as? [String: Bool] {
        legacyRules = ClientRuleSet.rules(
          fromLegacyDictionary: legacyDict,
          legacyDisableSegmentedThickUnderlineForUnchecked: legacyDisableSegmentedForUnchecked
        )
      } else if let legacyIDs = legacyRaw as? [String] {
        legacyRules = ClientRuleSet.rules(fromLegacyIdentifiers: legacyIDs)
      } else if let legacyAnyDict = legacyRaw as? [String: Any] {
        var converted = [String: Bool]()
        for (key, value) in legacyAnyDict {
          if let boolValue = value as? Bool {
            converted[key] = boolValue
          } else if let intValue = value as? Int {
            converted[key] = intValue != 0
          }
        }
        legacyRules = ClientRuleSet.rules(
          fromLegacyDictionary: converted,
          legacyDisableSegmentedThickUnderlineForUnchecked: legacyDisableSegmentedForUnchecked
        )
      }
      clientTraitRulesJSON = ClientRuleSet(rules: legacyRules).jsonString()
      defaults.removeObject(forKey: legacyClientManagerKey)
    } else if clientTraitRulesJSON.isEmpty {
      clientTraitRulesJSON = ClientRuleSet(rules: ClientRuleSet.defaultRules).jsonString()
    }
    // 舊版預設強制 PCB 規則（LINE／Steam／ChatGPT）皆已納入內建目錄；遷移時移除等價之
    // 使用者預設規則，其餘自訂規則（含版本界或不同 traits）不動。損壞 JSON 不解碼、不覆寫。
    if let decoded = ClientRuleSet.decode(jsonString: clientTraitRulesJSON) {
      let stripped = ClientRuleSet.strippingLegacyDefaultRules(from: decoded.rules)
      if stripped != decoded.rules {
        clientTraitRulesJSON = ClientRuleSet(version: decoded.version, rules: stripped).jsonString()
      }
    }
    // 遷移舊設定：JK/HL 選字窗行為。
    if candidateStateJKHLBehavior == 0 {
      let legacyJK = defaults.bool(forKey: "UseJKtoMoveCompositorCursorInCandidateState")
      let legacyHL = defaults.bool(forKey: "UseHLtoMoveCompositorCursorInCandidateState")
      switch (legacyJK, legacyHL) {
      case (true, false): candidateStateJKHLBehavior = 1
      case (false, true): candidateStateJKHLBehavior = 2
      case (true, true): candidateStateJKHLBehavior = 1
      default: break
      }
      if legacyJK || legacyHL {
        defaults.removeObject(forKey: "UseJKtoMoveCompositorCursorInCandidateState")
        defaults.removeObject(forKey: "UseHLtoMoveCompositorCursorInCandidateState")
      }
    }
    // 遷移舊設定：Space 鍵對內文組字區的行為（舊版 Bool → 新版 Int）。
    let oldKey = "ChooseCandidateUsingSpace"
    if let oldValue = defaults.object(forKey: oldKey) {
      // oldValue 非 Bool 則忽略，避免舊版 Int 值被意外覆蓋。
      if let oldBool = oldValue as? Bool {
        if spaceKeyBehaviorAgainstICB == 1 { // 僅在仍為預設值時遷移。
          spaceKeyBehaviorAgainstICB = oldBool ? 1 : 0
        }
      }
      defaults.removeObject(forKey: oldKey)
    }
    // 遷移舊設定：單一 KeyboardParser → 注音/拼音雙槽位（P153）。
    // 依舊值的語系分流：≥100（拼音系）寫入 4Pinyin 並開啟拼音模式；
    // <100（注音系）寫入 4Zhuyin 並關閉拼音模式。遷移完畢後移除舊 key。
    if let oldParser = defaults.object(forKey: "KeyboardParser") as? Int {
      if oldParser >= 100 {
        keyboardParser4Pinyin = oldParser
        pinyinTypingEnabled = true
      } else {
        keyboardParser4Zhuyin = oldParser
        pinyinTypingEnabled = false
      }
      defaults.removeObject(forKey: "KeyboardParser")
    }
    // 遷移舊設定：康熙/JIS 兩個布林 → 漢字轉換枚舉（P153）。
    // (true, false) → 1（康熙）；(false, true)／(true, true) → 2（JIS）；其餘 → 0（不轉換）。
    if defaults.object(forKey: "ChineseConversionEnabled") != nil
      || defaults.object(forKey: "ShiftJISShinjitaiOutputEnabled") != nil {
      let oldKangXi = defaults.bool(forKey: "ChineseConversionEnabled")
      let oldJIS = defaults.bool(forKey: "ShiftJISShinjitaiOutputEnabled")
      switch (oldKangXi, oldJIS) {
      case (true, false): kanjiConversionPreferences = 1
      case (false, true), (true, true): kanjiConversionPreferences = 2
      default: kanjiConversionPreferences = 0
      }
      defaults.removeObject(forKey: "ChineseConversionEnabled")
      defaults.removeObject(forKey: "ShiftJISShinjitaiOutputEnabled")
    }
    // 遷移舊設定：半形標點熱鍵 pref 更名（"UsingHotKeyHalfWidthASCII" → "UsingHotKeyHalfWidthPunctuation"）。
    // 舊 key 的用戶設定值搬移至新 key（若使用者曾自行調整過熱鍵開關）。
    if defaults.object(forKey: "UsingHotKeyHalfWidthASCII") != nil {
      usingHotKeyHalfWidthPunctuation = defaults.bool(forKey: "UsingHotKeyHalfWidthASCII")
      defaults.removeObject(forKey: "UsingHotKeyHalfWidthASCII")
    }
    // 遷移舊設定：狂打 pref 更名並兩分
    // （"FuriousTypingEnabled" → "FuriousTypingEnabled4Pinyin" ＋ 新增 "FuriousTypingEnabled4Zhuyin"）。
    // 舊 key 之用戶設定值只搬移至**拼音**側；注音側維持其出廠預設（false）——該側在舊版並不存在，
    // 任何「推測之值」都是捏造（§6.3 之要點 2）。以「舊 key 存在與否」為閘、處理完即刪，故冪等
    // （§0.3 之約束 2：本函式於每次 `InputSession.activateServer()` 執行）。
    if defaults.object(forKey: "FuriousTypingEnabled") != nil {
      furiousTypingEnabled4Pinyin = defaults.bool(forKey: "FuriousTypingEnabled")
      defaults.removeObject(forKey: "FuriousTypingEnabled")
    }
    // 遷移舊設定：外置原廠辭典 → 副廠核心辭典（P379）。
    // 舊鍵存在即搬值並移除；兩鍵並存時以舊鍵為準（沿 `FuriousTypingEnabled` 等段之既有慣例）。
    // 以「舊鍵存在與否」為閘、處理完即刪，故冪等（本函式於每次 `activateServer()` 執行）。
    let legacyAftermarketKey = "UseExternalFactoryDict"
    if defaults.object(forKey: legacyAftermarketKey) != nil {
      useAftermarketCoreLexicon = defaults.bool(forKey: legacyAftermarketKey)
      defaults.removeObject(forKey: legacyAftermarketKey)
    }
    // 遷移舊設定：組句重排模型繁簡模式由 ...Limit 更名為 ...Behavior（P423）。
    // 舊鍵存在即搬值並移除；兩鍵並存時以舊鍵為準；以舊鍵存在與否為閘，故冪等。
    let legacyRerankChineseModeKey = "ExternalRerankerChineseModeLimit"
    if let legacyRaw = defaults.object(forKey: legacyRerankChineseModeKey) {
      if let legacyValue = legacyRaw as? Int {
        let range = UserDef.kExternalRerankerChineseModeBehavior.validNumeralValueRange ?? 0 ... 4
        externalRerankerChineseModeBehavior = range.contains(legacyValue) ? legacyValue : 0
      }
      defaults.removeObject(forKey: legacyRerankChineseModeKey)
    }
  }
}
