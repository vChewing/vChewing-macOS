// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Tekkon

// MARK: - BPMFFullMatchTypewriter

/// 注音按鍵輸入處理。
@frozen
public struct BPMFFullMatchTypewriter<Handler: InputHandlerProtocol>: TypewriterProtocol {
  // MARK: Lifecycle

  public init(_ handler: Handler) {
    self.handler = handler
  }

  // MARK: Public

  public typealias Phonabet = Tekkon.Phonabet

  public let handler: Handler
  public var onLexiconMatchFailure: ((Handler, [String], Session) -> Bool?)?
  /// Optional closure to override the tone-override feature enablement.
  /// When set and returning `false`, tone-override is force-disabled.
  public var isToneOverrideEnabled: (() -> Bool)?
  /// Optional closure to override the leading-intonation acceptance.
  /// When set and returning `false`, leading-intonation is force-disabled.
  public var isLeadingIntonationAccepted: (() -> Bool)?

  /// 用來處理 InputHandler.HandleInput() 當中的與注音输入有關的組字行為。
  /// - Parameter input: 輸入訊號。
  /// - Returns: 告知 IMK「該按鍵是否已經被輸入法攔截處理」。
  public func handle(_ input: some InputSignalProtocol) -> Bool? {
    guard let session = handler.session else { return nil }
    var inputText = (input.inputTextIgnoringModifiers ?? input.text)
    inputText = inputText.lowercased().applyingTransformFW2HW(reverse: false)
    let prefs = handler.prefs
    let existedIntonation = handler.composer.intonation
    let skipPhoneticHandling =
      input.isReservedKey || input.isNumericPadKey || input.isNonLaptopFunctionKey
        || input.isControlHeld || input.isOptionHeld || input.isShiftHeld || input.isCommandHeld
    let confirmCombination = input.isSpace || input.isEnter

    // 狂拼模式：前方候選窗顯示時，Shift+選字鍵就地選字（仿磁帶快選的路由方式）。
    // 判準見 `handleFuriousShiftCandidateSelectionIfNeeded`（雙拼側亦共用之）。
    if handler.handleFuriousShiftCandidateSelectionIfNeeded(input) { return true }

    // 狂拼模式：注拼槽尚有暫存拼音時，Enter 只固化前方讀音、停留在 Inputting 狀態
    // 留待接下來的輸入，不直接遞交全部內容。copilot 窗可見
    // 且使用者已高亮某候選時，固化該候選（等同就地選字、但不寫 POM——與 Enter 直遞
    // 的 POM 政策一致）；否則以空白鍵固化的語義只插聲調桶（保留重切分自由度）。
    // 注拼槽清空後再次 Enter（hasFuriousFrontPending 不成立）才走正常遞交路徑。
    // 雙拼之待配首鍵雖令 `hasFuriousFrontPending` 成立，然其半截之碼無可固化者
    // （`solidifyFuriousFrontReading` 讓位）⇒ 亦走本路徑、不吞本鍵。
    if confirmCombination, input.isEnter, !input.isHoldingAny([.control, .option, .shift, .command]),
       handler.hasFuriousFrontPending {
      if let highlight = handler.furiousHighlightOverride {
        handler.confirmFuriousFrontCandidate(highlight)
        session.switchState(handler.generateStateOfInputting())
        return true
      }
      // 無可固化者（如雙拼之待配首鍵：半截之碼不成音節、其桶含該鍵所能開啟之全部詞幹）
      // ⇒ 不吞本鍵，逕交下方常規路徑（雙拼之非碼鍵路徑會丟棄該首鍵並照常遞交）。
      if handler.solidifyFuriousFrontReading() {
        session.switchState(handler.generateStateOfInputting())
        return true
      }
    }

    // 先嘗試讓注拼槽消化當前按鍵（含可能的聲調覆寫），以保留既有行為。
    let consumption = consumeReadingInputIfNeeded(
      input: input,
      inputText: &inputText,
      skipPhoneticHandling: skipPhoneticHandling,
      confirmCombination: confirmCombination,
      prefs: prefs,
      session: session
    )
    if let handled = consumption.handled { return handled }

    // 若讀音已備妥，嘗試組字並進入候選或直接提交。
    if input.isSpace {}
    if let composed = composeReadingIfReady(
      input: input,
      inputText: inputText,
      confirmCombination: confirmCombination,
      existedIntonation: existedIntonation,
      prefs: prefs,
      session: session
    ) {
      return composed
    }

    // 若僅有聲調暫存，處理獨立聲調行為或清空暫存。
    if let handled = handleStandaloneIntonation(
      input: input,
      existedIntonation: existedIntonation,
      keyConsumedByReading: consumption.keyConsumed,
      session: session
    ) {
      return handled
    }
    return nil
  }

  // MARK: Private

  private var intonationKeyBehavior: IntonationKeyBehavior {
    if let closure = isToneOverrideEnabled, !closure() {
      return .alwaysTypeIntonationsToTheCompositionBuffer
    }
    return .init(pref: handler.prefs)
  }

  private var effectiveAcceptLeadingIntonations: Bool {
    isLeadingIntonationAccepted?() ?? handler.prefs.acceptLeadingIntonations
  }

  /// 生成本次組字查詢要使用的讀音索引鍵。
  ///
  /// 若本次是拼音無調的確認組字，則會將單一讀音擴成同音節的聲調候選桶；
  /// 否則維持既有的單一 full-match 索引鍵。
  /// 雙拼模式下，同碼重碼詞幹之讀音亦一併併入（雙拼之一碼可能對應多條詞幹）。
  /// - Parameters:
  ///   - confirmCombination: 是否為用來確認組字的按鍵。
  ///   - existedIntonation: 接收本拍按鍵之前，composer 內既有的聲調狀態。
  ///   - prefs: 與讀音查詢相關的偏好設定。
  /// - Returns: 可供語言模組檢索的讀音索引鍵；若目前讀音尚不可查詢則回傳 nil。
  private func readingKeyForQuery(
    confirmCombination: Bool,
    existedIntonation: Tekkon.Phonabet,
    prefs: some PrefMgrProtocol
  )
    -> [String]? {
    guard let readingKey = handler.composer.phonabetKeyForQuery(
      pronounceableOnly: effectiveAcceptLeadingIntonations
    ) else {
      return nil
    }
    guard shouldUseToneInsensitivePinyinLookup(
      confirmCombination: confirmCombination,
      existedIntonation: existedIntonation
    ) else {
      return [readingKey] + handler.dualpinSiblingReadingKeys(toneInsensitiveExpansion: false)
    }
    let toneInsensitiveKeys = Tekkon.makeToneInsensitiveVariants(of: readingKey)
    let siblings = handler.dualpinSiblingReadingKeys(toneInsensitiveExpansion: true)
    guard !siblings.isEmpty else { return toneInsensitiveKeys }
    var seen = Set(toneInsensitiveKeys)
    return toneInsensitiveKeys + siblings.filter { seen.insert($0).inserted }
  }

  /// 判斷本次是否應將無調拼音改以聲調候選桶查詢。
  /// - Parameters:
  ///   - confirmCombination: 是否為用來確認組字的按鍵。
  ///   - existedIntonation: 接收本拍按鍵之前，composer 內既有的聲調狀態。
  /// - Returns: 僅當本次為拼音模式下的無調確認組字時回傳 true。
  private func shouldUseToneInsensitivePinyinLookup(
    confirmCombination: Bool,
    existedIntonation: Tekkon.Phonabet
  )
    -> Bool {
    let composer = handler.composer
    return confirmCombination
      && composer.isPinyinMode
      && composer.isPronounceable
      && existedIntonation.isEmpty
  }

  private func consumeReadingInputIfNeeded(
    input: some InputSignalProtocol,
    inputText: inout String,
    skipPhoneticHandling: Bool,
    confirmCombination: Bool,
    prefs: some PrefMgrProtocol,
    session: Session
  )
    -> (handled: Bool?, keyConsumed: Bool) {
    // 讓注拼槽先嘗試吸收鍵入內容，並在必要時套用「後置聲調覆寫」。
    var keyConsumedByReading = false
    if (!skipPhoneticHandling && handler.composer.inputValidityCheck(charStr: inputText))
      || confirmCombination {
      if let overrideHandled = performRearIntonationOverrideIfNeeded(
        input,
        inputText: &inputText
      ) {
        return (overrideHandled, keyConsumedByReading)
      }
      if let autoChopHandled = performPinyinAutoChopIfNeeded(
        inputText: inputText,
        prefs: prefs,
        session: session
      ) {
        return (autoChopHandled, true)
      }
      // 注音狂打之自動切音節（判準住 `Tekkon`：`shouldAutoChopPhonabets`）。
      // 與拼音側互斥（依注拼槽之鍵盤家族），故兩者先後無妨。
      if let phonabetAutoChopHandled = performPhonabetAutoChopIfNeeded(
        inputText: inputText,
        prefs: prefs,
        session: session
      ) {
        return (phonabetAutoChopHandled, true)
      }
      // 狂拼等多音節簡拼字母流可超過注拼槽的單音節長度上限（預設 6 碼、超出會
      // 自動丟棄最早輸入的音頭），此處依當前打字模式即時設定旗子、讓注拼槽
      // 完整保留字母流（「slliang」不得被截斷成「lliang」而丟失前導字母）。
      handler.composer.allowsExtendedRomajiBuffer = handler.isPinyinFuriousTypingModeEffective
      handler.composer.receiveKey(fromString: confirmCombination ? " " : inputText)
      keyConsumedByReading = true
      narrateTheComposer(
        narrator: handler.narrator,
        when: prefs.readingNarrationCoverage >= 2,
        allowDuplicates: false
      )
      if !handler.composer.hasIntonation() {
        session.switchState(handler.generateStateOfInputting())
        return (true, keyConsumedByReading)
      }
    }
    return (nil, keyConsumedByReading)
  }

  private func performPinyinAutoChopIfNeeded(
    inputText: String,
    prefs: some PrefMgrProtocol,
    session: Session
  )
    -> Bool? {
    // 逐字選字模式（SCPC）下不啟用狂打特性：拼音連打之自動切音節屬狂打語義
    // （其孿生 `performPhonabetAutoChopIfNeeded` 由狂打閘門把守；此處之拼音側
    // 因歷史緣故無閘門，故顯式補上 SCPC 這一條）。磁帶模式不經本型別
    // （`handleComposition` 之打字模式分派：`.cassette` → `CassetteTypewriter`），
    // 故無須在此另設磁帶閘。
    // SCPC 下之逐音節選字不受影響：讀音完成（聲調鍵／空白鍵）時仍走
    // `composeReadingIfReady` → `handleTypewriterSCPCTasks()`。
    guard !prefs.useSCPCTypingMode else { return nil }
    guard let autoChop = handler.composer.pinyinAutoChopResult(appending: inputText) else {
      // R3-a：完整音節自動 chop 不可行時，嘗試狂拼 α 自動套用——注拼槽整段為多音節
      // 簡拼（如「ysxb」）且整詞簡拼查詢有明確勝出的頂級候選時，自動把其實際讀音
      // 單鍵寫入組字器（本拍被消費、不再送入注拼槽）；模稜兩可時回傳 nil、維持
      // 既有流程（按鍵送入注拼槽、copilot 窗繼續顯示候選）。
      if handler.autoApplyFuriousAbbreviationIfClearWinner(appending: inputText) {
        return true
      }
      return nil
    }

    let choppedReadingKeys = autoChop.committedReadings.map {
      Tekkon.makeToneInsensitiveVariants(of: $0)
    }
    guard choppedReadingKeys.allSatisfy({ key in
      key.contains(where: { handler.currentLM.lxQuerier.hasGrams(for: [$0]) })
    }) else {
      return nil
    }

    for readingKey in choppedReadingKeys {
      let insertionSucceeded: Bool
      if handler.isFuriousCopilotEligible {
        insertionSucceeded = (try? handler.assembler.insertKeyPreservingRerankOverlay(readingKey))
          != nil
      } else {
        insertionSucceeded = (try? handler.assembler.insertKey(readingKey)) != nil
      }
      guard insertionSucceeded else {
        errorCallback(
          "6C2CBEE8: Pinyin auto-chop generated an insertion key rejected by the assembler."
        )
        return true
      }
    }

    // 狂拼模式：記錄本次自動 chop 提交的讀音鍵所對應的拼音字母 blob（trail）。
    // 拼音專屬：trail 是拼音字母 blob，注音側不寫（§8.6 之 IH163）。
    if handler.isPinyinFuriousTypingModeEffective {
      let fullLetters = handler.composer.romajiBuffer + inputText
      let consumedLetters = String(fullLetters.dropLast(autoChop.remainingRomaji.count))
      let blobs = Array(
        Tekkon.PinyinTrie.shared(parser: handler.composer.parser)
          .chop(consumedLetters).prefix(autoChop.committedReadings.count)
      )
      // 重切段數與提交讀音數一致才記錄，避免 trail 與組字器鍵數脫鉤。
      if blobs.count == autoChop.committedReadings.count {
        handler.furiousTrail.append(contentsOf: blobs)
      }
    }

    let textToCommit = handler.commitOverflownComposition
    handler.retrievePOMSuggestions(apply: true)
    handler.composer.replacePinyinBuffer(with: autoChop.remainingRomaji)
    narrateTheComposer(
      narrator: handler.narrator,
      when: prefs.readingNarrationCoverage >= 2,
      allowDuplicates: false
    )

    var inputting = handler.generateStateOfInputting()
    inputting.textToCommit = textToCommit
    session.switchState(inputting)
    handler.handleTypewriterSCPCTasks()
    // 狂拼模式：語言模型引導的重切分（僅在 trail 達標時起作用）。
    handler.resegmentFuriousTrailIfNeeded()
    return true
  }

  /// 注音狂打之自動切音節：本鍵是否應先把當前音節固化進組字器。
  ///
  /// - Returns: 已固化則 `true`；不應固化則 `nil`（呼叫方照常把按鍵送入注拼槽）。
  ///
  /// 判準見 `Tekkon.Composer.shouldAutoChopPhonabets(byTyping:)`（規格 v7，實作住
  /// `Sources/Tekkon/Tekkon_PhonabetAutoChop.swift`）。本函式只負責
  /// 「取出當前讀音 → 寫入組字器 → 清空注拼槽 → 刷新狀態」。
  ///
  /// - Note: 注音側**不**寫 `furiousTrail`——trail 是拼音字母 blob，注音鍵流無此概念
  ///   （§8.6 之 IH163）。
  private func performPhonabetAutoChopIfNeeded(
    inputText: String,
    prefs: some PrefMgrProtocol,
    session: Session
  )
    -> Bool? {
    guard handler.isZhuyinFuriousTypingModeEffective else { return nil }
    guard let key = inputText.first else { return nil }
    guard handler.composer.shouldAutoChopPhonabets(byTyping: key) else { return nil }
    guard let readingKey = handler.composer.phonabetKeyForQuery(pronounceableOnly: true) else {
      return nil
    }
    // 照 `composeReadingIfReady` 之既有政策：組字器認不得該讀音則不提交（例：15 條嚴格前綴中之
    // `ㄈㄧ`——它不可能再延伸，故判準會判切，但辭典內無此讀音）。回 `nil` 讓本鍵照常送入注拼槽，
    // 由既有流程處置，語義與今日一致。
    guard handler.currentLM.lxQuerier.hasGrams(for: [readingKey]) else { return nil }
    guard (try? handler.assembler.insertKeyPreservingRerankOverlay(readingKey)) != nil else {
      errorCallback(
        "7A1C4E30: Zhuyin auto-chop generated an insertion key rejected by the assembler."
      )
      return true
    }
    let textToCommit = handler.commitOverflownComposition
    handler.retrievePOMSuggestions(apply: true)
    handler.composer.clear()
    // 清空注拼槽**然後才把本鍵送入**（§3.2）。本函式回傳 `true` 即代表本拍已消費，
    // 呼叫方不會再送鍵——故本鍵必須在此親手補回，否則它會憑空消失。
    // （拼音側之 `performPinyinAutoChopIfNeeded` 不需此步：它自己以 `replacePinyinBuffer`
    //  重建緩衝、把尾段字母留在槽內。）
    handler.composer.receiveKey(fromString: inputText)
    narrateTheComposer(
      narrator: handler.narrator,
      when: prefs.readingNarrationCoverage >= 2,
      allowDuplicates: false
    )
    var inputting = handler.generateStateOfInputting()
    inputting.textToCommit = textToCommit
    session.switchState(inputting)
    handler.handleTypewriterSCPCTasks()
    return true
  }

  private func composeReadingIfReady(
    input: some InputSignalProtocol,
    inputText: String,
    confirmCombination: Bool,
    existedIntonation: Tekkon.Phonabet,
    prefs: some PrefMgrProtocol,
    session: Session
  )
    -> Bool? {
    // 讀音齊備時，檢索 LM、寫入組字器並刷新狀態；同時維持旁白朗讀行為。
    var composeReading = handler.composer.hasIntonation()
      && handler.composer.inputValidityCheck(charStr: inputText)
    composeReading = composeReading || (!handler.composer.isEmpty && confirmCombination)
    guard composeReading else { return nil }

    if input.isControlHeld, input.isCommandHeld, input.isEnter,
       !input.isOptionHeld, !input.isShiftHeld, handler.assembler.isEmpty {
      return handler.handleEnter(input: input, readingOnly: true)
    }

    guard let readingKey = readingKeyForQuery(
      confirmCombination: confirmCombination,
      existedIntonation: existedIntonation,
      prefs: prefs
    ) else { return nil }

    let hasAnyResult = readingKey.contains { alt in
      handler.currentLM.lxQuerier.hasGrams(for: [alt])
    }
    if !hasAnyResult {
      if let injectedResult = onLexiconMatchFailure?(handler, readingKey, session) {
        return injectedResult
      }
      errorCallback("B49C0979：語彙庫內無「\(readingKey.joined(separator: "/"))」的匹配記錄。")

      if prefs.keepReadingUponCompositionError {
        if handler.composer.hasIntonation() { handler.composer.doBackSpace() }
        session.switchState(handler.generateStateOfInputting())
        return true
      }

      handler.composer.clear()
      switch handler.assembler.isEmpty {
      case false: session.switchState(handler.generateStateOfInputting())
      case true: session.switchState(State.ofAbortion())
      }
      return true
    }

    if input.isInvalid {
      errorCallback("22017F76: 不合規的按鍵輸入。")
      return true
    }
    // 手動確認讀音為使用者顯式干涉：狂拼 trail 失效，避免重切動到已確認內容。
    handler.invalidateFuriousTrail()
    let confirmedReadingSucceeded: Bool
    if handler.isFuriousCopilotEligible {
      confirmedReadingSucceeded = (
        try? handler.assembler
          .insertKeyPreservingRerankOverlay(readingKey)
      ) != nil
    } else {
      confirmedReadingSucceeded = (try? handler.assembler.insertKey(readingKey)) != nil
    }
    if !confirmedReadingSucceeded {
      errorCallback(
        "3CF278C9-A: 得檢查對應的語言模組的 hasUnigramsFor() 是否有誤判之情形。"
      )
      return true
    }

    let targetIndex = handler.assembler.cursor - 1
    narrateTheComposer(
      narrator: handler.narrator,
      with: handler.assembler.actualKeys.indices.contains(targetIndex)
        ? handler.assembler.actualKeys[targetIndex] : nil,
      when: prefs.readingNarrationCoverage == 1
    )
    let textToCommit = handler.commitOverflownComposition
    handler.retrievePOMSuggestions(apply: true)
    handler.composer.clear()

    var inputting = handler.generateStateOfInputting()
    inputting.textToCommit = textToCommit
    session.switchState(inputting)

    // 處理逐字選字。
    handler.handleTypewriterSCPCTasks()
    return true
  }

  private func handleStandaloneIntonation(
    input: some InputSignalProtocol,
    existedIntonation: Tekkon.Phonabet,
    keyConsumedByReading: Bool,
    session: Session
  )
    -> Bool? {
    // 專門處理僅有聲調暫存的情況：嘗試將聲調作為讀音或提示使用。
    guard keyConsumedByReading else { return nil }
    if handler.composer.phonabetKeyForQuery(pronounceableOnly: false) == nil {
      if !handler.composer.isPinyinMode, input.isSpace,
         (try? handler.assembler.insertKey(existedIntonation.value)) != nil {
        var theInputting = handler.generateStateOfInputting()
        theInputting.textToCommit = handler.commitOverflownComposition
        handler.composer.clear()
        session.switchState(theInputting)
        return true
      }
      if !handler.composer.isPinyinMode, input.isEnter, existedIntonation.isValid {
        handler.composer.clear()
        session.switchState(State.ofCommitting(textToCommit: existedIntonation.value))
        return true
      }
      handler.composer.clear()
      return nil
    }

    var resultState = handler.generateStateOfInputting()
    resultState.tooltip = handler.tooltipForStandaloneIntonationMark
    resultState.tooltipDuration = 0
    resultState.data.tooltipColorState = .prompt
    session.switchState(resultState)
    return true
  }
}

extension BPMFFullMatchTypewriter {
  /// 以結構化形式返回前一個游標位置的讀音與字面資訊。
  /// - Returns: 可用於聲調覆寫的讀音快照。
  func getPreviousRearSyllableSnapshot() -> RearSyllableSnapshot? {
    let assembler = handler.assembler
    if assembler.cursor == 0 { return nil }
    let cursorPrevious = max(assembler.cursor - 1, 0)
    guard assembler.keys.indices.contains(cursorPrevious) else { return nil }
    let readingKey = assembler.actualKeys[cursorPrevious]
    guard !readingKey.isEmpty else { return nil }
    var playbackComposer = handler.composer
    playbackComposer.clear()
    // 直接使用注音符號重建 composer 狀態，繞過鍵盤佈局轉換。
    // 注意：actualKeys 永遠是注音符號，與 parser 模式無關。
    for scalar in readingKey.unicodeScalars {
      playbackComposer.receiveKey(fromPhonabet: scalar)
    }
    // 後節點必須真的是讀音音節。否則（例如字面標點節 `_punct_1`）此處
    // 不得吞掉聲調鍵，而得放行給後續處置，讓同一按鍵繼續走標點鏈。
    guard playbackComposer.phonabetKeyForQuery(pronounceableOnly: true) != nil else {
      return nil
    }
    let cachedIntonation = playbackComposer.intonation.isValid ? playbackComposer.intonation : nil
    if playbackComposer.hasIntonation() { playbackComposer.doBackSpace() }
    // 注意：移除聲調後的 composer 可能無法查詢，但仍可用於重建讀音。
    let surfaceText: String? = {
      let gramHit = assembler.assembledSentence.findGram(at: cursorPrevious)
      guard let gramHit else { return nil }
      let offset = cursorPrevious - gramHit.range.lowerBound
      let characters = gramHit.gram.value.map(\.description)
      if characters.indices.contains(offset) { return characters[offset] }
      return gramHit.gram.value
    }()
    return RearSyllableSnapshot(
      readingKey: readingKey,
      composerSansIntonation: playbackComposer,
      intonation: cachedIntonation,
      surfaceText: surfaceText
    )
  }

  func narrateTheComposer(
    narrator: (any SpeechNarratorProtocol)?,
    with maybeKey: String? = nil,
    when condition: Bool,
    allowDuplicates: Bool = true
  ) {
    guard condition, let narrator else { return }
    let composer = handler.composer
    guard var keyToNarrate = maybeKey ?? composer
      .phonabetKeyForQuery(pronounceableOnly: effectiveAcceptLeadingIntonations)
    else { return }

    // 防禦性轉換：若內容含 ASCII 字母（可能是拼音殘留），嘗試轉為注音
    if keyToNarrate.contains(where: { $0.isASCII && $0.isLetter }) {
      let converted = Tekkon.cnvHanyuPinyinToPhona(targetJoined: keyToNarrate, newFirstTone: "")
      if !converted.contains(where: { $0.isASCII && $0.isLetter }) {
        keyToNarrate = converted
      } else {
        let fallback = composer.value.replacingOccurrences(of: " ", with: "")
        guard !fallback.isEmpty else { return }
        keyToNarrate = fallback
      }
    }

    // 若 key 本身無明確聲調記號，補上 ˉ（陰平）以便 TTS 正確朗讀
    let hasExplicitTone = keyToNarrate.unicodeScalars.last.map {
      ["ˊ", "ˇ", "ˋ", "˙"].contains($0.description)
    } ?? false
    if !hasExplicitTone {
      keyToNarrate.append("ˉ")
    }

    narrator.narrate(keyToNarrate, allowDuplicates: allowDuplicates)
  }

  /// 偵測某個傳入的按鍵訊號是否為聲調鍵。
  /// - Parameter input: 傳入的按鍵訊號。
  /// - Returns: 判斷結果：是否為聲調鍵。
  func isIntonationKey(_ input: InputSignalProtocol) -> Bool {
    var theComposer = handler.composer // 複製一份用來做實驗。
    theComposer.clear() // 清空各種槽的內容。
    theComposer.receiveKey(fromString: input.text)
    return theComposer.hasIntonation(withNothingElse: true)
  }

  /// 引入 macOS 內建注音輸入法的行為，允許用除了陰平以外的聲調鍵覆寫前一個漢字的讀音。
  /// 但如果要覆寫的內容會導致游標身後的字音沒有對應的辭典記錄的話，那就只蜂鳴警告一下。
  func performRearIntonationOverrideIfNeeded(
    _ input: InputSignalProtocol,
    inputText: inout String
  )
    -> Bool? {
    guard let session = handler.session else { return nil }
    guard !intonationKeyBehavior.skipHandling else { return nil }
    guard handler.composer.isEmpty else { return nil }
    guard !input.isSpace else { return nil }
    guard isIntonationKey(input) else { return nil }
    guard let snapshot = getPreviousRearSyllableSnapshot() else { return nil }
    // 將輸入的按鍵轉換為實際的聲調符號，以便與快照中的聲調進行比較。
    var tempComposer = handler.composer
    tempComposer.clear()
    tempComposer.receiveKey(fromString: inputText)
    let incomingIntonation = tempComposer.intonation
    guard incomingIntonation.isValid else { return true }
    if let existingIntonation = snapshot.intonation,
       existingIntonation == incomingIntonation,
       intonationKeyBehavior.onlyOverrideDifferentTones {
      return nil
    }
    guard let overrideRequest = snapshot.makeOverrideRequest(
      newIntonation: incomingIntonation
    ) else {
      errorCallback("E2FAD61C：覆寫聲調時無法生成讀音快照。")
      return true
    }
    switch overrideRearKey(with: overrideRequest) {
    case .success:
      handler.invalidateFuriousTrail() // 聲調覆寫為使用者顯式干涉：狂拼 trail 失效。
      handler.retrievePOMSuggestions(apply: true)
      let textToCommit = handler.commitOverflownComposition
      let targetIndex = handler.assembler.cursor - 1
      if handler.assembler.actualKeys.indices.contains(targetIndex) {
        narrateTheComposer(
          narrator: handler.narrator,
          with: handler.assembler.actualKeys[targetIndex],
          when: handler.prefs.readingNarrationCoverage >= 1,
          allowDuplicates: true
        )
      }
      var refreshedState = handler.generateStateOfInputting()
      refreshedState.textToCommit = textToCommit
      // 是否顯示「已覆寫游標身後的漢字的音調」提示由偏好決定；抑制時不留殘餘的提示與其色彩狀態。
      if !handler.prefs.suppressTooltipForIntonationKeyOverrideEvents {
        // 陰平在引擎內以 U+0020 空白字元儲存，於提示字串內改以 `ˉ`（U+02C9）呈現；
        // 其餘四聲之注音本身即為其所對應之聲調記號。
        let toneMark = incomingIntonation.value == " " ? "ˉ" : incomingIntonation.value
        let tooltipText = "i18n:StateOfInputting.Tooltip.PreviousIntonationOverridden".i18n
        // 於提示字串末尾另附本次覆寫所採之聲調記號，以免使用者無從得知覆寫成了哪個聲調。
        refreshedState.tooltip = "\(tooltipText) (\(toneMark))"
        refreshedState.tooltipDuration = 2
        refreshedState.data.tooltipColorState = .normal
      }
      session.switchState(refreshedState)
      return true
    case .noLexiconRecord:
      let replacementReading = overrideRequest.replacementReading
      errorCallback(
        "4B0DD2D4：語彙庫內無「\(replacementReading)」的匹配記錄，放棄覆寫游標身後的內容。"
      )
      return true
    case .cursorAtRearestPosition, .stateMismatch:
      return nil
    case .failedToFinalize:
      errorCallback("E0F67CE5：覆寫聲調時發生非預期錯誤。")
      return true
    }
  }

  /// 處理游標身後單一讀音的聲調覆寫需求。
  /// - Parameter request: 聲調覆寫請求資料。
  /// - Returns: 覆寫結果狀態。
  fileprivate func overrideRearKey(with request: ToneOverrideRequest) -> ToneOverrideResult {
    let assembler = handler.assembler
    guard assembler.cursor > 0 else { return .stateMismatch }
    let targetIndex = assembler.cursor - 1
    guard assembler.keys.indices.contains(targetIndex) else { return .stateMismatch }
    guard assembler.actualKeys[targetIndex] == request.originalReading else { return .stateMismatch }
    guard handler.currentLM.lxQuerier.hasUnigrams(for: [request.replacementReading]) else {
      return .noLexiconRecord
    }
    guard (try? assembler.dropKey(direction: .rear)) != nil else { return .cursorAtRearestPosition }
    guard (try? assembler.insertKey(request.replacementReading)) != nil else {
      try? assembler.dropKey(direction: .front)
      try? assembler.insertKey(request.originalReading)
      return .failedToFinalize
    }
    return .success
  }

  // MARK: - RearSyllableSnapshot

  struct RearSyllableSnapshot {
    /// 組字器當中的既有讀音索引鍵。
    let readingKey: String
    /// 不含聲調的注拼槽狀態，供覆寫運算重建讀音字串。
    let composerSansIntonation: Tekkon.Composer
    /// 原本的聲調內容（若有）。
    let intonation: Tekkon.Phonabet?
    /// 對應的字面顯示內容（若可取得）。
    let surfaceText: String?

    /// 生成對應的聲調覆寫請求資料。
    /// - Parameter newIntonation: 使用者新指定的聲調。
    /// - Returns: 供組字器消化的覆寫請求。
    func makeOverrideRequest(newIntonation: Tekkon.Phonabet) -> ToneOverrideRequest? {
      var composerCopy = composerSansIntonation
      // 直接使用注音符號，繞過鍵盤佈局轉換。
      if let scalar = newIntonation.value.unicodeScalars.first {
        composerCopy.receiveKey(fromPhonabet: scalar)
      }
      guard let replacementReading = composerCopy
        .phonabetKeyForQuery(pronounceableOnly: true)
      else {
        return nil
      }
      return ToneOverrideRequest(
        originalReading: readingKey,
        replacementReading: replacementReading,
        newIntonation: newIntonation,
        surfaceText: surfaceText
      )
    }
  }

  // MARK: - ToneOverrideRequest

  struct ToneOverrideRequest {
    /// 原本存在於組字器內的讀音索引鍵。
    let originalReading: String
    /// 準備覆寫的新讀音索引鍵。
    let replacementReading: String
    /// 使用者指定的新聲調內容。
    let newIntonation: Tekkon.Phonabet
    /// 供未來延伸用途的字面顯示內容。
    let surfaceText: String?
  }

  // MARK: - ToneOverrideResult

  enum ToneOverrideResult {
    /// 覆寫成功。
    case success
    /// 缺少對應的語彙記錄。
    case noLexiconRecord
    /// 游標或讀音狀態不符預期。
    case stateMismatch
    /// 游標身後沒有位置了，也就是說游標已經位於最後方的位置。
    case cursorAtRearestPosition
    /// 插入新讀音時未能完成必要的節點更新。
    case failedToFinalize
  }

  // MARK: - IntonationKeyBehavior

  enum IntonationKeyBehavior: Int {
    /// 嘗試對游標正後方的字音覆寫聲調，且重設其選字狀態。
    case overridePreviousPosIntonationWithCandidateReset = 0
    /// 僅在鍵入的聲調與游標正後方的字音不同時，嘗試覆寫。
    case onlyOverridePreviousPosIfDifferentTone = 1
    /// 始終在內文組字區內鍵入聲調符號。
    case alwaysTypeIntonationsToTheCompositionBuffer = 2

    // MARK: Lifecycle

    init(pref: (any PrefMgrProtocol)? = nil) {
      self = .init(
        rawValue: (pref ?? PrefMgr.sharedSansDidSetOps).specifyIntonationKeyBehavior
      ) ?? .overridePreviousPosIntonationWithCandidateReset
    }

    // MARK: Internal

    /// 僅在鍵入的聲調與游標正後方的字音不同時，嘗試覆寫。
    var onlyOverrideDifferentTones: Bool {
      self == .onlyOverridePreviousPosIfDifferentTone
    }

    var skipHandling: Bool {
      self == .alwaysTypeIntonationsToTheCompositionBuffer
    }
  }
}
