// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import SwiftExtension

// MARK: - Session + SessionProtocol

extension SessionProtocol {
  public var clientMitigationLevel: Int {
    if prefs.securityHardenedCompositionBuffer || effectiveClientTraits.forcePopupCompositionBuffer {
      return 2
    }
    return 0
  }

  /// 已解析快照併入 Electron 動態 suite（依當前偏好即時求值，避免偏好切換後快照過時）。
  public var effectiveClientTraits: ClientTraits {
    var traits = resolvedClientTraits
    traits.merge(
      ClientTraitResolver.electronSuiteTraits(
        isElectronBasedApp: isClientElectronBased,
        alwaysUsePCBWithElectronBasedClients: prefs.alwaysUsePCBWithElectronBasedClients
      )
    )
    return traits
  }

  /// 依當前客體與偏好重新解析並快照 traits。
  ///
  /// 快照僅含內建目錄與使用者規則；Electron 動態 suite 於 `effectiveClientTraits` 併入，
  /// 故切換 Electron 偏好可立即生效。Client Manager 寫入新規則後呼叫此方法可即時更新。
  public func refreshClientTraits() {
    let bundleID = clientBundleIdentifier
    let version = bundleID.isEmpty ? nil : host.clientAppShortVersion(bundleID)
    let rules = ClientRuleSet.rules(fromJSONString: prefs.clientTraitRulesJSON)
    resolvedClientTraits = ClientTraitResolver.resolve(
      bundleIdentifier: bundleID,
      shortVersion: version,
      userRules: rules,
      catalogEntries: nil,
      isElectronBasedApp: false,
      alwaysUsePCBWithElectronBasedClients: false,
      disabledBuiltInRuleIDs: prefs.clientManagerDisabledBuiltInRuleIDs
    )
  }

  public func candidateController() -> CtlCandidateProtocol? { ui?.candidateUI }

  public func performUserPhraseOperation(addToFilter: Bool) -> Bool {
    guard let inputHandler = inputHandler, state.type == .ofMarking else { return false }

    let kvPair = state.data.userPhraseKVPair
    var userPhrase = UserPhraseInsertable(
      keyArray: kvPair.keyArray,
      value: kvPair.value,
      inputMode: inputMode
    )
    var action = CandidateContextMenuAction.toBoost
    if Self.areWeNerfing { action = .toNerf }
    if addToFilter { action = .toFilter }
    userPhrase = host.updateUserPhraseWeight(userPhrase, action)
    guard host.writeUserPhrasesAtOnce(userPhrase, action == .toFilter) else { return false }
    // 控頻之成效不在這條回呼鏈路上驗（落盤已非同步），故另排一次延後查核。
    schedulePhraseOperationPostCheck(for: userPhrase, action: action)

    // 後續操作。
    let valueCurrent = userPhrase.value
    let valueReversed = host.crossConvert(valueCurrent)
    let separator = inputHandler.keySeparator.isEmpty
      ? Homa.Assembler.theSeparator
      : inputHandler.keySeparator
    let headReading = userPhrase.keyArray.joined(separator: separator)
    var candidateTargets = inputHandler.activePOMCandidateValues()
    if !valueCurrent.isEmpty {
      candidateTargets.append(valueCurrent)
    }
    let uniqueCandidateTargets = Array(Set(candidateTargets.filter { !$0.isEmpty }))

    // 因為上述操作要等語言模組資料重載完成才會生效（除非遞交組字區），
    // 所以先暫時塞入臨時資料記錄，令當前組字器立刻用得上剛寫入的內容。
    // 該臨時資料記錄會在接下來的語言模組資料重載過程中被自動清除。
    inputHandler.currentLM.insertTemporaryData(
      unigram: .init(
        keyArray: userPhrase.keyArray,
        value: userPhrase.value,
        score: userPhrase.weight ?? 0
      ),
      isFiltering: addToFilter
    )

    // 更新組字器內的單元圖資料。
    // 註：如果已經排除的內容是該讀音下唯一的記錄的話，
    // 則該內容的節點會繼續殘留在組字區內，只是無法再重新輸入了。
    // 次序不得顛倒：該更新會清空組字器的查詢快取、並就地重查所有既有節點，
    // 臨時資料記錄必須先入庫，否則本次重查的結果不含剛寫入的詞、也就無從立刻生效。
    _ = inputHandler.updateUnigramData()

    // 將清詞（bleach）延遲至 asyncOnMain 執行，避免同步 JSON encode + disk write 阻塞 main thread。
    let bleachTargets = uniqueCandidateTargets
    let bleachHeadReadings = headReading
    let bleachReversedValue = valueReversed
    if !bleachTargets.isEmpty || !bleachHeadReadings.isEmpty {
      asyncOnMain {
        if !bleachTargets.isEmpty {
          self.host.bleachSpecifiedSuggestions(bleachTargets, nil, IMEApp.currentInputMode)
        }
        if !bleachHeadReadings.isEmpty {
          self.host.bleachSpecifiedSuggestions([], [bleachHeadReadings], IMEApp.currentInputMode)
        }
        self.host.bleachSpecifiedSuggestions(
          [bleachReversedValue], nil, IMEApp.currentInputMode.reversed
        )
      }
    }
    return true
  }
}

// MARK: - Session + CtlCandidateDelegate

extension SessionProtocol {
  /// 當前選字窗是否為縱向。（縱排輸入時，只會啟用縱排選字窗。）
  ///
  /// 角色只貢獻「不問偏好亦須縱排」之部分（服務選單）；其餘仍由偏好與縱排輸入決定。
  public var isVerticalCandidateWindow: Bool {
    isVerticalTyping
      || !prefs.useHorizontalCandidateList
      || candidatePanelRole.prefersVertical
  }

  public var isCandidateWindowSingleLine: Bool {
    isVerticalTyping
      || prefs.candidateWindowShowOnlyOneLine
      || (prefs.enforceSingleLineCandidateWindowLayout4SCPC && prefs.useSCPCTypingMode)
      || candidatePanelRole.prefersSingleLine
  }

  public var localeForFontFallbacks: String {
    switch inputMode {
    case .imeModeCHS: return "zh-Hans"
    case .imeModeCHT:
      if prefs.kanjiConversionPreferences == 0 {
        return "zh-Hant"
      }
      return "ja"
    default: return ""
    }
  }

  public var clientAccentColor: HSBA? {
    var nullResponse = !prefs.respectClientAccentColor
    nullResponse = nullResponse || prefs.kanjiConversionPreferences != 0
    guard !nullResponse else { return nil }
    guard !host.isAccentColorCustomized() else { return nil }
    if #unavailable(macOS 10.14) { return nil }
    // 使用現成的 clientBundleIdentifier（已在 performServerActivation 期間記載）。
    return host.findAccentColor(clientBundleIdentifier)
  }

  public var shouldAutoExpandCandidates: Bool {
    guard !prefs.alwaysExpandCandidateWindow else { return true }
    switch candidatePanelRole {
    case .ofAssociates: return true
    case .ofCandidates:
      guard let candidateUI = ui?.candidateUI else { return false }
      return candidateUI.visible && candidateUI.expanded
    case .ofServiceMenu, .ofSymbolMenu: return state.node.previous != nil
    case .ofCassetteQuickSet, .ofFuriousCopilot, .ofNone: return false
    }
  }

  public var isCandidateContextMenuEnabled: Bool {
    // 兩軸各驗：角色是否允許右鍵（窗之頁面契約） × 客體是否禁用右鍵（客體 trait）。
    // 客體禁用不屬角色——它與「這扇窗為什麼存在」無關。
    guard candidatePanelRole.allowsContextMenu else { return false }
    return !effectiveClientTraits.disableCandidateContextMenu
  }

  public func getCandidate(at index: Int) -> CandidateInState? {
    guard state.candidates.indices.contains(index) else { return nil }
    return state.candidates[index]
  }

  public func checkIsMacroTokenResult(_ index: Int) -> Bool {
    guard state.isCandidateContainer else { return false }
    guard state.candidates.indices.contains(index) else { return false }
    let target = state.candidates[index]
    let keyChain = target.keyArray.joined(separator: "-")
    let hashKey = "\(keyChain)\t\(target.value)".hashValue
    let result = Set(currentLexicon.inputTokenHashesArray).contains(hashKey)
    if result { host.soundBuzz() }
    return result
  }

  public func candidateToolTip(shortened: Bool) -> String {
    switch candidatePanelRole.tooltipStyle(cassetteEnabled: prefs.cassetteEnabled) {
    case .none: return ""
    case .associates:
      return shortened ? "⇧" : "i18n:StateOfInputting.Tooltip.HoldShiftChooseAssociates".i18n
    case .furiousCopilot:
      // 狂拼 copilot 候選窗：就地選字需 Shift＋選字鍵（IH117C 語義不變）。
      // 該窗常駐於 Inputting 狀態、與 tooltip 窗重疊，故以專屬 Shift 提示取代
      // 「⚡️ 快速候選」（後者原為非磁帶下 quick-candidates 分支的顯示內容）。
      return "i18n:CandidateWindow.Tooltip.HoldShiftToSelect".i18n
    case .quickCandidates:
      let useShift = currentLexicon.areCassetteCandidateKeysShiftHeld
      let theEmoji = useShift ? "⬆️" : "⚡️"
      return shortened ? theEmoji : "\(theEmoji) " + "i18n:StateOfInputting.Tooltip.QuickCandidates".i18n
    case .cassette:
      return shortened ? "📼" : "📼 " + "i18n:UserDef.kUsingHotKeyCassette.shortTitle".i18n
    case .serviceMenu:
      return shortened ? "🌎" : "🌎 " + "i18n:Menu.ServiceMenu".i18n
    }
  }

  /// 狂打 copilot 候選窗的「未完成讀音」顯示資料（選字窗頂部 pane 用；nullable）。
  /// 由 data provider 這一側決定何時提供：僅在狂打 copilot 候選窗顯示、且注拼槽尚有
  /// 未固化之讀音素材時回傳該素材；其餘場合一律 nil（選字窗側隱藏頂部 pane）。
  /// 自 P184 起，狂拼模式的讀音回顯由底部反查欄位移交此專用資料源
  /// （原回顯為 tooltip 因與候選窗重疊而被抑制時的敲鍵內容唯一可見管道）。
  /// 素材之取得（拼音字母流／注音音節）與其**顯示字串之組裝**（中英混合輸入回退並存時
  /// 之「原文 → 讀音」）一律交由 `InputHandlerProtocol` 分流，本處與 `MockSession` 皆只做
  /// 轉發，以免同一份判準兩處各自演化。
  /// - Note: **雙拼之待配首鍵**亦屬「未完成讀音」：彼時碼未成、素材住翻譯狀態機而非注拼槽，
  ///   然雙拼之音節恆為兩鍵，故首鍵即待確認之讀音（事主 2026-10-14 裁定）——
  ///   `isFuriousCopilotCandidateWindowVisible` 於該拍即成立，窗頂 pane 之資料源
  ///   （「原始碼 → 全等碼義」）與其顯示字串之組裝一併由 `InputHandlerProtocol` 處置。
  public var unfinishedReading: String? {
    // 頂部 pane 是否在場，是角色之頁面契約（`showsTopCaptionPane`）；素材則由 handler 分流。
    guard candidatePanelRole.showsTopCaptionPane else { return nil }
    return inputHandler?.furiousFrontUnfinishedReadingForDisplay
  }

  @discardableResult
  public func reverseLookup(for value: String) -> [String] {
    let blankResult: [String] = []
    // 這一段專門處理「反查」。
    if !prefs.showReverseLookupInCandidateUI { return blankResult }
    if state.type == .ofInputting, state.isCandidateContainer,
       inputHandler?.currentLM.nullCandidateInCassette == value {
      return blankResult
    }
    // 縱排輸入的場合，選字窗沒有足夠的空間顯示反查結果。
    if isVerticalTyping { return blankResult }
    if value.isEmpty { return blankResult } // 空字串沒有需要反查的東西。
    if value.contains("_") { return blankResult }
    // 因為唯音輸入法的反查結果僅由磁帶模組負責，所以相關運算挪至 LXFacade 內處理。
    return currentLexicon.cassetteReverseLookup(for: value)
  }

  public func candidatePairs(conv: Bool = false) -> [CandidateInState] {
    if !state.isCandidateContainer || state.candidates.isEmpty { return [] }
    let keyChainOfFirstCandidate = state.candidates[0].keyArray.joined()
    let punctuationKeyHeaderMatched = keyChainOfFirstCandidate.contains("_punct")
    if !conv || prefs.cns11643Enabled || punctuationKeyHeaderMatched {
      return state.candidates
    }
    let convertedCandidates = state.candidates.map {
      theCandidatePair -> (
        keyArray: [String],
        value: String
      ) in
      var theCandidatePair = theCandidatePair
      theCandidatePair.value = host.kanjiConversionIfRequired(
        theCandidatePair.value
      )
      return theCandidatePair
    }
    return convertedCandidates
  }

  public func candidatePairHighlightChanged(at theIndex: Int?) {
    guard let inputHandler = inputHandler else { return }
    guard state.highlightedCandidateIndex != theIndex else { return }
    state.highlightedCandidateIndex = theIndex
    guard state.isCandidateContainer, let theIndex else { return }
    // 狂拼 copilot 窗：高亮即時反映到組字區（scratch 預覽、不計 POM、不動真組字器）。
    if isFuriousCopilotCandidateWindowVisible,
       (0 ..< state.candidates.count).contains(theIndex) {
      let candidate = state.candidates[theIndex]
      inputHandler.furiousHighlightOverride = candidate
      inputHandler.previewFuriousHighlightedCandidate(candidate)
      return
    }
    switch state.type {
    case .ofCandidates where (0 ..< state.candidates.count).contains(theIndex):
      inputHandler.previewCurrentCandidateAtCompositionBuffer()
    case .ofSymbolTable where (0 ..< state.node.members.count).contains(theIndex):
      let node = state.node.members[theIndex]
      if node.members.isEmpty {
        state.data.displayTextSegments = [node.name] // 會同步更新 `displayedText`。
        state.data.cursor = node.name.count
        state.data.marker = state.data.cursor
      } else {
        state.data.displayTextSegments.removeAll() // 會同步更新 `displayedText`。
        state.data.cursor = 0
        state.data.marker = 0
      }
      updateCompositionBufferDisplay()
    default: break
    }

    voiceOverTask: if voiceOverIsOn() {
      let narratable = currentLexicon.prepareCandidateNarrationPair(state)
      guard let narratable else { break voiceOverTask }
      host.narrate(narratable.readingToNarrate)
    }
  }

  public func candidatePairSelectionConfirmed(at index: Int) {
    guard let inputHandler = inputHandler else { return }
    guard state.isCandidateContainer else { return }
    switch state.type {
    case .ofSymbolTable where (0 ..< state.node.members.count).contains(index):
      let node = state.node.members[index]
      if !node.members.isEmpty {
        switchState(.ofSymbolTable(node: node))
      } else if let serviceNode = node.asServiceMenuNode {
        switch serviceNode.service.value {
        case let .url(theURL):
          // 雖然 Safari 理論上是啟動速度最快的，但這裡還是尊重一下使用者各自電腦內的偏好設定好了。
          host.openURL(theURL)
        case .selector:
          if let response = host.responseFromSelector(serviceNode.service) {
            host.setPasteboardString(response)
            host
              .notify("i18n:candidateServiceMenu.selectorResponse.succeeded".i18n)
          } else {
            callError("4DFDC487: Candidate Text Service Selector Responsiveness Failure.")
            host.notify("i18n:candidateServiceMenu.selectorResponse.failed".i18n)
          }
        }
        switchState(.ofAbortion())
      } else {
        switchState(.ofCommitting(textToCommit: node.name))
      }
    case .ofCandidates where (0 ..< state.candidates.count).contains(index):
      let selectedValue = state.candidates[index]
      let selectionLocation = inputHandler.actualNodeCursorPosition
      // 注音狂打：由 copilot 窗交棒後併入之簡拼整詞候選須走狂打之套用路徑——其 keyArray 與
      // 組字器鍵鏈不同源，普通路徑之 consolidateNode／overrideCandidate 會靜默落空。
      if inputHandler.confirmFuriousAbbreviatedCandidateFromStandardWindow(selectedValue) {
        switchState(inputHandler.generateStateOfInputting())
        return
      }
      if inputHandler.splitPairedPunctuationIfNeeded(
        candidate: selectedValue, at: selectionLocation
      ) {
        inputHandler.assembler.protectSpan(
          at: selectionLocation, length: 2, matching: selectedValue.value
        )
        inputHandler.commitOverflownCompositionAsIntermediateIfNeeded()
        switchState(inputHandler.generateStateOfInputting())
        return
      }
      let syncLocation = selectionLocation
      inputHandler.consolidateNode(
        candidate: selectedValue,
        respectCursorPushing: true,
        preConsolidate: prefs.consolidateContextOnCandidateSelection,
        skipObservation: !prefs.fetchSuggestionsFromPerceptionOverrideModel,
        explicitlyChosen: true
      )
      inputHandler.synchronizePairedPunctuationIfNeeded(at: syncLocation)
      inputHandler.assembler.protectSpan(
        matching: selectedValue.value,
        near: syncLocation,
        lengthHint: selectedValue.keyArray.count
      )
      var result: State = inputHandler.generateStateOfInputting()
      defer { switchState(result) } // 這是最終輸出結果。
      if prefs.useSCPCTypingMode {
        switchState(.ofCommitting(textToCommit: inputHandler.committableDisplayText(sansReading: true)))
        // 此時是逐字選字模式，所以「selectedValue.value」是單個字、不用追加處理。
        if prefs.associatedPhrasesEnabled {
          let associates = inputHandler.generateStateOfAssociates(
            withPair: .init(keyArray: selectedValue.keyArray, value: selectedValue.value)
          )
          result = associates.candidates.isEmpty ? .ofEmpty() : associates
        } else {
          result = .ofEmpty()
        }
      }
    case .ofAssociates where (0 ..< state.candidates.count).contains(index):
      let selectedValue = state.candidates[index]
      var result: State = .ofEmpty()
      defer { switchState(result) } // 這是最終輸出結果。
      switchState(.ofCommitting(textToCommit: selectedValue.value))
      guard prefs.associatedPhrasesEnabled else { return }
      // 此時是關聯詞語選字模式，所以「selectedValue.value」必須只保留最後一個字。
      // 不然的話，一旦你選中了由多個字組成的聯想候選詞，則連續聯想會被打斷。
      guard let valueKept = selectedValue.value.last?.description else { return }
      let associates = inputHandler.generateStateOfAssociates(
        withPair: .init(keyArray: selectedValue.keyArray, value: valueKept)
      )
      if !associates.candidates.isEmpty { result = associates }
    case .ofInputting where (0 ..< state.candidates.count).contains(index):
      // 狂打 copilot 窗：前方候選就地選字（滑鼠點選／Shift+選字鍵亦走這裡）。
      // 使用者顯式選字＝符合 POM 記憶的明確意志，故傳入 memorizePOM: true。
      // 用 copilot 之閘而非 `isFuriousTypingModeEffective`：回退與注音狂打並存時後者為真、
      // 而本窗仍可顯示（見 `isFuriousCopilotEligible`）。
      if inputHandler.isFuriousCopilotEligible {
        let selectedValue = state.candidates[index]
        inputHandler.confirmFuriousFrontCandidate(selectedValue, memorizePOM: true)
        switchState(inputHandler.generateStateOfInputting())
        return
      }
      // 以下為磁帶語義。
      let chosenStr = state.candidates[index].value
      guard !chosenStr.isEmpty, chosenStr != inputHandler.currentLM.nullCandidateInCassette else {
        callError("907F9F64")
        return
      }
      let strToCommitFirst = inputHandler.committableDisplayText(sansReading: true)
      switchState(.ofCommitting(textToCommit: strToCommitFirst + chosenStr))
    default: return
    }
  }

  public func candidatePairContextMenuActionTriggered(
    at index: Int, action: CandidateContextMenuAction
  ) {
    guard isCandidateContextMenuEnabled else { return }
    candidatePairManipulated(at: index, action: action)
  }

  public func candidatePairManipulated(
    at index: Int,
    action: CandidateContextMenuAction
  ) {
    guard let inputHandler = inputHandler else { return }

    let rawPair = state.candidates[index]
    var userPhrase = UserPhraseInsertable(
      keyArray: rawPair.keyArray,
      value: rawPair.value,
      inputMode: inputMode
    )
    userPhrase = host.updateUserPhraseWeight(userPhrase, action)

    let succeeded = host.writeUserPhrasesAtOnce(userPhrase, action == .toFilter)
    if succeeded { schedulePhraseOperationPostCheck(for: userPhrase, action: action) }

    // 直接同步重載目前使用中的語言模組，以避免單元測試時不同 LM 實例之間資料不同步。
    if OSUtils.isRunningUnitTests {
      let phrasesPath = host.userDictDataURL(inputMode, .thePhrases).path
      if action == .toFilter {
        inputHandler.currentLM.reloadUserFilterDirectly(
          path: host.userDictDataURL(inputMode, .theFilter).path
        )
      } else {
        inputHandler.currentLM.loadUserPhrasesData(path: phrasesPath, filterPath: nil)
      }
    }

    // 後續操作。
    let valueCurrent = userPhrase.value
    let valueReversed = host.crossConvert(valueCurrent)

    // 因為上述操作不會立即生效（除非遞交組字區），所以暫時塞入臨時資料記錄。
    // 該臨時資料記錄會在接下來的語言模組資料重載過程中被自動清除。
    currentLexicon.insertTemporaryData(
      unigram: .init(
        keyArray: userPhrase.keyArray,
        value: userPhrase.value,
        score: userPhrase.weight ?? 0
      ),
      isFiltering: action == .toFilter
    )

    // 開始針對使用者漸退模組的清詞處理
    host.bleachSpecifiedSuggestions([valueCurrent], nil, IMEApp.currentInputMode)
    host.bleachSpecifiedSuggestions(
      [valueReversed], nil, IMEApp.currentInputMode.reversed
    )
    // 更新組字器內的單元圖資料。
    let updateResult = inputHandler.updateUnigramData()
    // 清詞完畢

    var newState: State =
      updateResult
        ? inputHandler.generateStateOfCandidates(dodge: false)
        : .ofCommitting(textToCommit: inputHandler.committableDisplayText(sansReading: true))
    newState.tooltipDuration = 1.85
    var tooltipMessage = ""
    switch action {
    case .toBoost:
      newState.data.tooltipColorState = .normal
      tooltipMessage = succeeded
        ? "i18n:PhraseOperation.BoostCandidateSucceeded"
        : "i18n:PhraseOperation.BoostCandidateFailed"
    case .toNerf:
      newState.data.tooltipColorState = .succeeded
      tooltipMessage = succeeded
        ? "i18n:PhraseOperation.NerfCandidateSucceeded"
        : "i18n:PhraseOperation.NerfCandidateFailed"
    case .toFilter:
      newState.data.tooltipColorState = .warning
      tooltipMessage = succeeded
        ? "i18n:PhraseOperation.FilterCandidateSucceeded"
        : "i18n:PhraseOperation.FilterCandidateFailed"
    }
    if !succeeded { newState.data.tooltipColorState = .redAlert }
    newState.tooltip = tooltipMessage.i18n
    switchState(newState)
  }
}

extension SessionProtocol {
  // 0: Always Off, 1: Always On, 2: Only When VoiceOver is On
  private func voiceOverIsOn() -> Bool {
    switch prefs.candidateNarrationToggleType {
    case 1: return true
    case 2: return host.isVoiceOverEnabled()
    default: return false
    }
  }
}
