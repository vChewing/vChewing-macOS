// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation

// MARK: - InputHandlerProtocol

/// 該檔案乃輸入調度模組的核心部分，主要承接型別初期化內容、協定內容、以及
/// 被封裝的「與 Homa 組字引擎和 Tekkon 注拼引擎對接的」各種工具函式。
/// 注意：不要把 composer 注拼槽與 compositor 組字器這兩個概念搞混。
public protocol InputHandlerProtocol: AnyObject {
  associatedtype Session: SessionCoreProtocol & CtlCandidateDelegate
    where Session.Handler == Self
  typealias State = IMEState
  typealias Composer = Tekkon.Composer
  typealias Assembler = Homa.Assembler
  typealias KeyValuePaired = Homa.CandidatePair
  typealias Phonabet = Tekkon.Phonabet

  // MARK: - Type Properties

  static var keySeparator: String { get }

  // MARK: - Properties

  /// 委任物件 (InputSession)，以便呼叫其中的函式。
  var session: Session? { get set }

  var prefs: PrefMgrProtocol { get set }
  var errorCallback: ((String) -> ())? { get set }
  var notificationCallback: ((String) -> ())? { get set }
  var pomSaveCallback: (() -> ())? { get set }
  var filterabilityChecker: ((_ state: IMEStateData) -> Bool)? { get set }
  var markingTooltipGenerator: ((_ state: State) -> (tooltip: String, colorState: TooltipColorState))? { get set }
  var isJISKeyboard: (() -> Bool)? { get set }
  var narrator: (any SpeechNarratorProtocol)? { get set }

  var currentLM: LXAssembly.LXFacade { get set }

  /// 用來記錄「叫出選字窗前」的游標位置的變數。
  var backupCursor: Int? { get set }

  /// 當前的打字模式。
  var currentTypingMethod: TypingMethod { get set }

  var strCodePointBuffer: String { get set } // 內碼輸入專用組碼區
  var calligrapher: String { get set } // 磁帶專用組筆區
  var mixedAlnumConfig: MixedAlnumConfig { get set } // 中英混打模式之執行期狀態
  var furiousConfig: FuriousTypingConfig { get set } // 狂拼模式之執行期狀態
  var dualpinConfig: DualpinConfig? { get set } // 雙拼模式之執行期狀態（方案快取＋鍵序翻譯器）
  var composer: Tekkon.Composer { get set } // 注拼槽
  var assembler: Homa.Assembler { get set } // 組字器
}

// MARK: - InputHandlerProtocol 便利存取器

extension InputHandlerProtocol {
  /// 混輸暫存 ASCII 緩衝區（`mixedAlnumConfig` 之薄存取器；維持既有呼叫端不變）。
  public var mixedAlphanumericalBuffer: String {
    get { mixedAlnumConfig.buffer }
    set { mixedAlnumConfig.buffer = newValue }
  }

  /// 狂拼 trail（`furiousConfig` 之薄存取器；維持既有呼叫端不變）。
  public var furiousTrail: [String] {
    get { furiousConfig.trail }
    set { furiousConfig.trail = newValue }
  }

  /// 狂拼 copilot 窗高亮候選（`furiousConfig` 之薄存取器；當拍消費）。
  public var furiousHighlightOverride: CandidateInState? {
    get { furiousConfig.highlightOverride }
    set { furiousConfig.highlightOverride = newValue }
  }

  /// 狂拼 copilot 窗聯合重切 offers（`furiousConfig` 之薄存取器；生成時刷新）。
  public var furiousCoSegmentedOffers: [FuriousCoSegmentedOffer] {
    get { furiousConfig.coSegmentedOffers }
    set { furiousConfig.coSegmentedOffers = newValue }
  }
}

// MARK: - KeyDropContext

/// KeyDropContext：負責封裝在使用者手動覆寫節點時，於執行刪除鍵（dropKey）前所需
/// 的上下文資訊與重覆寫行為。
///
/// 說明：當使用者在候選節點上做手動覆寫（例如在選字窗內選字），之後若使用刪除
/// 鍵以刪除該節點內的一個子鍵（子讀音），有可能造成剩餘的子鍵被 Homa 重新
/// 分詞或依 LM 權重改選，導致原本手動覆寫不再保有。此結構會在 `dropKey` 被呼叫
/// 時嘗試捕捉目前節點資訊，提供兩種回補策略：
/// 1) `reapplyCombined`：嘗試將刪除後的新鍵陣列（整合後）以整節覆寫套用回組字引擎，
///    使其依然為使用者手動選定的候選。 此方式優先採用，若成功則可保證結果的
///    原子性與一致性。
/// 2) `reapplyPerKey`：當整節覆寫失敗時，退而求其次對刪除後的每個子鍵（remainingKeys）
///    逐一套用單鍵覆寫（single-key override）以重建使用者意圖，避免整節重新分詞
///    造成優先候選不同。
///
/// 注意：這個結構為 `InputHandlerProtocol` 的輔助型別，對 Homa 與 LM 的互動有
/// 明確依賴；在產生 context 時若無法取得需要的上下文（如被覆寫節點、節點長度
/// 與讀音對齊等），則會回傳 `nil` 表示不進行回補處理。
private struct KeyDropContext {
  /// 節點起始位置（相對於組字鍵陣列的索引）。
  let nodeStart: Int
  /// 節點內部的鍵序陣列（通常為注音或拼音鍵序）。
  let keys: [String]
  /// 節點對應的字串資料值陣列（分割成 char 的原始字元陣列）。
  let values: [String]
  /// 在節點內被移除（刪除）的子鍵索引。
  let removedIndex: Int

  /// 刪除指定子鍵後，節點剩下的鍵序陣列（不含被刪除的鍵）。
  var remainingKeys: [String] {
    keys.enumerated().compactMap { $0.offset == removedIndex ? nil : $0.element }
  }

  /// 刪除指定子鍵後，剩下的字串資料值（結合為一個字串）。
  var remainingValue: String {
    values.enumerated().compactMap { $0.offset == removedIndex ? nil : $0.element }.joined()
  }

  /// 生成手動覆寫 DropKey 的上下文。
  /// - Parameters:
  ///   - direction: DropKey 的方向（前方/後方）。
  ///   - inputHandler: 呼叫者（通常為 InputHandler 的實作）。
  /// - Returns: 當可在目前游標位置判定為「手動覆寫」且該節點可安全回補的情況下，
  ///   回傳 `KeyDropContext`；否則回傳 nil。
  static func getManualOverrideKeyDropContext<T: InputHandlerProtocol>(
    for direction: T.Assembler.TypingDirection,
    from inputHandler: T
  )
    -> Self? {
    guard inputHandler.assembler.keys.count > 1 else { return nil }
    guard !inputHandler.assembler.isCursorAtAssemblerEdge(direction: direction) else { return nil }
    let currentAssembly = inputHandler.assembler.assembledSentence
    let cursorAfterTask = switch direction {
    case .front: inputHandler.assembler.cursor + 1
    case .rear: inputHandler.assembler.cursor - 1
    }
    // 游標是否切斷節點。除「嚴格位於節點內部」之外，另有「後刪鍵恰砍在節點後端邊界」之情形：
    // 游標停在該節點首鍵之後（`cursorAfterTask` 即該節點之起點），砍掉的是首鍵、其餘各鍵左移
    // ——節點同樣被拆斷，但 `isCursorCuttingRegion` 只認「嚴格位於節點內部」者。
    // 例：三鍵節點「周杰倫」、游標停在「周」之後按 BkSp ⇒ 剩下「杰倫」；若無回補，餘下兩鍵
    // 會退回自動組句（實測得「節輪」）。此型之下 `removedIndex` 恆為 0。
    let isCuttingRegion = currentAssembly.isCursorCuttingRegion(cursor: cursorAfterTask)
    let isRearBoundaryTruncation = direction == .rear
      && cursorAfterTask == currentAssembly.contextRange(ofGivenCursor: cursorAfterTask).lowerBound
    guard isCuttingRegion || isRearBoundaryTruncation else { return nil }
    let affectedRegionID = currentAssembly.cursorRegionMap[cursorAfterTask]
    guard let affectedRegionID else { return nil }
    let affectedRegion = currentAssembly[affectedRegionID]
    guard affectedRegion.isExplicit else { return nil }
    guard !affectedRegion.isReadingMismatched else { return nil }
    let nodeRange = currentAssembly.contextRange(ofGivenCursor: cursorAfterTask)
    let nodeStart = nodeRange.lowerBound
    let nodeLength = nodeRange.count
    guard nodeLength > 0 else { return nil }
    let values = affectedRegion.asCandidatePair.value.map { String($0) }
    guard values.count == nodeLength else { return nil }
    let removedIndex = switch direction {
    case .front: inputHandler.assembler.cursor - nodeStart
    case .rear: inputHandler.assembler.cursor - 1 - nodeStart
    }
    guard (0 ..< nodeLength).contains(removedIndex) else { return nil }
    return .init(
      nodeStart: nodeStart,
      keys: affectedRegion.keyArray,
      values: values,
      removedIndex: removedIndex
    )
  }

  /// 試圖以「整節」覆寫的方式回補刪除後的節點（若節點已被分割或不存在則失敗）。
  /// - Parameters:
  ///   - target: InputHandler 實例目標。
  /// - Returns: 覆寫成功與否的布林值。
  func reapplyCombined<T: InputHandlerProtocol>(to target: T) -> Bool {
    let startPosition = min(max(nodeStart, 0), target.assembler.length)
    return target.assembler.overrideCandidate(
      .init(keyArray: remainingKeys, value: remainingValue),
      at: startPosition,
      overrideType: .withSpecified,
      isExplicitlyOverridden: true, // <- 此處標記為顯式覆寫存有疑義。
      enforceRetokenization: true
    )
  }

  /// 逐鍵覆寫：當整節回補失敗時，對每個剩餘子鍵試圖進行單鍵覆寫，以恢復原先的節點
  /// 中所選定的字面值。該方法不會變動游標或 marker。
  /// - Parameters:
  ///   - target: InputHandler 實例目標。
  func reapplyPerKey<T: InputHandlerProtocol>(to target: T) {
    for (index, key) in keys.enumerated() where index != removedIndex {
      let value = values[index]
      let newPosition = nodeStart + (index > removedIndex ? index - 1 : index)
      _ = target.assembler.overrideCandidate(
        .init(keyArray: [key], value: value),
        at: min(max(newPosition, 0), target.assembler.length),
        overrideType: .withSpecified,
        isExplicitlyOverridden: true, // <- 此處標記為顯式覆寫存有疑義。
        enforceRetokenization: true
      )
    }
  }
}

extension InputHandlerProtocol {
  // MARK: - Functions dealing with Homa.

  public var isCompositorEmpty: Bool { assembler.isEmpty }

  public var isComposerUsingPinyin: Bool { composer.isPinyinMode }

  /// 鍵盤佈局翻譯守衛：當前打字模式是否為「拼音系」（拼音鍵盤或狂拼）。
  ///
  /// 拼音系（含狂拼）直接接收 ASCII 字母鍵，不需要將鍵盤佈局翻譯為美規鍵盤。
  ///
  /// - Important: **本旗子之語意恆為「注拼槽是否為拼音」，與狂打開關無關。** 原實作為
  ///   `isComposerUsingPinyin || isFuriousTypingModeEffective`；該析取之所以多餘，是因
  ///   `.pinyinFuriousTyping` 之成立本身即蘊含 `composer.isPinyinMode`。惟自狂打兩分起
  ///   （P254），`isFuriousTypingModeEffective` 亦可能於**注音**注拼槽上成立
  ///   （`.zhuyinFuriousTyping`）——若沿用原析取，注音狂打一開即令本旗子為真，鍵盤佈局
  ///   翻譯被跳過、**注音完全打不出字**。故收緊為單一條件：此為**等價**變換（非放寬），
  ///   且自此對新值免疫。
  public var isPinyinFamilyTypingMode: Bool {
    isComposerUsingPinyin
  }

  public var moveCursorAfterSelectingCandidate: Bool {
    /// prefs.cursorPlacementAfterSelectingCandidate 的參數說明：
    /// 此設定用來指定候選字在選字窗內被確認後，游標應該位於何處。
    /// 請注意，「呼出選字窗之前的游標位置」指的是選字窗出現前所記錄的游標位置。
    /// 如果選擇向前推進一格，實際推進的距離會因您偏好的選字游標操作樣式而有所不同。
    /// 有效值只有 0, 1, 2 這三個值。
    /// 0: 什麼也不做；1: 向前推進一格；2: 復原呼出選字窗之前的游標位置。
    prefs.cursorPlacementAfterSelectingCandidate == 1
  }

  public var restoreCursorAfterSelectingCandidate: Bool {
    prefs.cursorPlacementAfterSelectingCandidate == 2
  }

  // MARK: - Extracted methods and functions (Homa).

  public var keySeparator: String { assembler.separator }

  public func clear() {
    clearComposerAndCalligrapher()
    // 閂滯旗標不隨 `clear()` 清除：`switchState(.ofCommitting)` 亦會呼叫本函式，
    // 而閂滯於英打時每一顆 ASCII 按鍵都即刻遞交、也就都會走一次 `clear()`。
    // 閂滯之解除一律走 `releaseLatchedAlnumState(announce:)`。
    assembler.clear()
    currentLM.purgeInputTokenHashMap()
    currentTypingMethod = .vChewingFactory
    backupCursor = nil
    furiousConfig.resetAll() // 狀態重置：狂拼之整批執行期狀態（trail＋當拍狀態）一併失效。
    dualpinConfig?.resetAll() // 狀態重置：雙拼之待配首鍵一併失效（方案快取不動）。
  }

  /// 解除中英混打之「閂滯於英打」狀態。
  ///
  /// - Parameter announce: 是否以 StatusUI 提示告知使用者。
  ///   靜默解除（會話邊界、`resetInputHandler()`、`isASCIIMode` 之切換）不提示；
  ///   使用者之明確解除鍵（Enter／BkSp／Delete／Esc／Option+BkSp）則提示。
  public func releaseLatchedAlnumState(announce: Bool) {
    guard mixedAlnumConfig.isLatchedToAlnum else { return }
    // 以 `resetAll()` 收斂：本函式即「閂滯之解除」之唯一出口，故「解除」＝「連緩衝一併重設」。
    // 閂滯態下緩衝區恆空（每顆可列印 ASCII 皆即刻遞交、不進緩衝），故此處無行為變化。
    mixedAlnumConfig.resetAll()
    guard announce, let session else { return }
    // 提示改由 StatusUI 承載（`SessionCoreProtocol.showStatusHint`），不走 state：
    // ① `.ofCommitting` 之 tooltip 錨定不可靠（其錨點為組字區最前方之矩形，而遞交後無以量得）；
    // ② `generateStateOfInputting(guarded:)` 於空內容時會塞入一顆空白字元、且狀態恆為
    //    `.ofInputting`——如此則 inline preedit 非空（殘留一顆空白），且隨後的 BkSp／Delete／Esc
    //    會落進各函式之 `.ofInputting` 護欄而被攔截（因閂滯已解除、不再走閂滯分支）；
    // ③ `.ofEmpty` 之 tooltip 雖無上述二問題，但會被緊接的按鍵事件之 `switchState` 一併換掉，
    //    連續打字時提示遂不可見。
    // StatusUI 與 state 脫鉤：本函式不觸碰 state，故解除後之狀態型別與攔截語意皆不受影響。
    session.showStatusHint(
      "i18n:StateOfInputting.Tooltip.MixedAlnumLatchedStateReleased".i18n,
      duration: 1.5
    )
  }

  public func removeBackupCursor() {
    backupCursor = nil
  }

  public func dodgeInvalidEdgeCursorForCandidateState() {
    guard !prefs.useSCPCTypingMode else { return }
    guard prefs.dodgeInvalidEdgeCandidateCursorPosition else { return }
    guard isInvalidEdgeCursorSituation() else { return }
    backupCursor = assembler.cursor
    switch prefs.useRearCursorMode {
    case false where !assembler.isCursorAtAssemblerEdge(direction: .front):
      try? assembler.moveCursorStepwise(to: .front)
    case true where !assembler.isCursorAtAssemblerEdge(direction: .rear):
      try? assembler.moveCursorStepwise(to: .rear)
    default: break
    }
  }

  public func restoreBackupCursor() {
    guard let theBackupCursor = backupCursor else { return }
    assembler.cursor = Swift.max(Swift.min(theBackupCursor, assembler.length), 0)
    backupCursor = nil
  }

  /// 在組字器內，以給定之候選字（詞音配對）、來試圖在給定游標位置所在之處指定選字處理過程。
  /// 然後再將對應的節錨內的節點標記為「已經手動選字過」。我們稱之為「固化節點」。
  /// - Parameters:
  ///   - value: 給定之候選字（詞音配對）。
  ///   - respectCursorPushing: 若該選項為 true，則會在選字之後始終將游標推送至選字後的節錨的前方。
  ///   - preConsolidate: 在固化節點之前，先鞏固上下文。該選項可能會破壞在內文組字區內就地輪替候選字詞時的體驗。
  ///   - skipObservation: 不要讓漸退記憶模組對此做出觀察。
  public func consolidateNode(
    candidate: CandidateInState,
    respectCursorPushing: Bool = true,
    preConsolidate: Bool = false,
    skipObservation: Bool = false,
    explicitlyChosen: Bool = false
  ) {
    invalidateFuriousTrail() // 選字為使用者顯式干涉：狂拼 trail 失效。
    let theCandidate: Homa.CandidatePair = .init(candidate)
    let preservedSentenceBeforeConsolidation = assembler.assembledSentence
    let preservedCursorPosition = actualNodeCursorPosition

    /// 必須先鞏固當前組字器游標上下文、以消滅意料之外的影響，但在內文組字區內就地輪替候選字詞時除外。
    if preConsolidate { consolidateCursorContext(with: theCandidate) }

    // 先嘗試用 POM 建議覆寫（如果有完全匹配的記憶）。
    let pomSuggestion = retrievePOMSuggestions(apply: false)
      .first(where: {
        $0.0 == theCandidate.keyArray.joined(separator: assembler.separator)
          && $0.1.current == theCandidate.value
      })
    var overrideTaskResult = false
    if pomSuggestion != nil {
      // 強制 retokenization 並用 withSpecified 覆寫
      overrideTaskResult = assembler.overrideCandidate(
        .init(keyArray: theCandidate.keyArray, value: theCandidate.value),
        at: actualNodeCursorPosition,
        overrideType: .withSpecified,
        isExplicitlyOverridden: explicitlyChosen,
        enforceRetokenization: true
      )
    }
    // 若無 POM 建議或覆寫失敗，走原有覆寫流程
    if !overrideTaskResult {
      var pomObservation: Homa.PerceptionIntel?
      var pomObservationPrimary: Homa.PerceptionIntel?
      var pomObservation2ndary: Homa.PerceptionIntel?
      var attempt = 0
      while attempt < 4, !overrideTaskResult {
        attempt += 1
        let enforce = attempt % 2 == 0 // 偶數次強制 retokenization
        overrideTaskResult = assembler.overrideCandidate(
          theCandidate, at: actualNodeCursorPosition,
          overrideType: .withSpecified,
          isExplicitlyOverridden: explicitlyChosen,
          enforceRetokenization: enforce
        ) { perceptionIntel in
          if attempt % 2 == 1 {
            pomObservationPrimary = perceptionIntel
          } else {
            pomObservation2ndary = perceptionIntel
          }
        }
        // 若首輪覆寫失敗且尚未鞏固上下文（preConsolidate==false），
        // 可能是因為多段詞節點不含單段詞 keyArray（例：「多期」多段詞
        // 無法直接匹配「奇」的單段詞 keyArray）。此時先鞏固上下文以拆分多段詞，
        // 後續重試才能成功匹配 keyArray 並觸發 POM 記憶。
        if !overrideTaskResult, attempt == 1, !preConsolidate {
          consolidateCursorContext(with: theCandidate)
        }
        if !overrideTaskResult, attempt == 2 {
          let contextualTargets = [
            pomObservationPrimary
              .map { (ngramKey: $0.contextualizedGramKey, candidate: $0.candidate) },
            pomObservation2ndary
              .map { (ngramKey: $0.contextualizedGramKey, candidate: $0.candidate) },
          ].compactMap { $0 }
          if !contextualTargets.isEmpty {
            currentLM.bleachSpecifiedPOMSuggestions(
              targets: contextualTargets, saveCallback: pomSaveCallback
            )
          }
          let candidateTargets = [
            pomObservationPrimary?.candidate,
            pomObservation2ndary?.candidate,
          ].compactMap { $0 }
          if !candidateTargets.isEmpty {
            currentLM.bleachSpecifiedPOMSuggestions(
              targets: Array(Set(candidateTargets)), saveCallback: pomSaveCallback
            )
          }
          pomObservationPrimary = nil
          pomObservation2ndary = nil
        }
      }
      if !overrideTaskResult { return }
      pomObservation = pomObservation2ndary ?? pomObservationPrimary
      if let adjustedObservation = Homa.makePerceptionIntel(
        previouslyAssembled: preservedSentenceBeforeConsolidation,
        currentAssembled: assembler.assembledSentence,
        cursor: preservedCursorPosition
      ) {
        pomObservation = adjustedObservation
      }
      guard let pomObservation else { return }
      pomProcessing: if pomObservation.scoreFromLM > -12,
                        prefs.fetchSuggestionsFromPerceptionOverrideModel {
        if skipObservation { break pomProcessing }
        vCLog("POM: Start Observation.")
        prefs.failureFlagForPOMObservation = true
        currentLM.memorizePerception(
          (pomObservation.contextualizedGramKey, pomObservation.candidate),
          timestamp: Date().timeIntervalSince1970,
          saveCallback: pomSaveCallback
        )
        prefs.failureFlagForPOMObservation = false
      }
    }

    if moveCursorAfterSelectingCandidate, respectCursorPushing {
      try? assembler.jumpCursorBySegment(to: .front)
    }
  }

  public func previewCurrentCandidateAtCompositionBuffer() {
    guard let session = session, session.state.type == .ofCandidates,
          let highlightedPair = session.state.currentCandidate
    else {
      return
    }
    var theState = session.state
    // 高亮預覽是純試算交易：組句、分數、overlay 與世代、游標／標記全數還原，
    // 不得因反白候選而作廢現行 DOTF overlay 或推進世代。
    assembler.withRestoredState {
      consolidateNode(
        candidate: highlightedPair,
        respectCursorPushing: false,
        preConsolidate: prefs.consolidateContextOnCandidateSelection,
        skipObservation: true
      )
      theState.data.displayTextSegments = compositionBufferDisplayTextSegments()
      theState.data.rawDisplayTextSegments = rawDisplayTextSegmentsIfNeeded
      theState.data.cursor = convertCursorForDisplay(assembler.cursor)
      let markerBackup = assembler.marker
      if assembler.isCursorAtAssemblerEdge(direction: .front) {
        try? assembler.jumpCursorBySegment(to: .rear, isMarker: true)
      } else if assembler.isCursorAtAssemblerEdge(direction: .rear) {
        try? assembler.jumpCursorBySegment(to: .front, isMarker: true)
      } else {
        try? assembler.jumpCursorBySegment(
          to: prefs.useRearCursorMode ? .front : .rear,
          isMarker: true
        )
      }
      theState.data.marker = assembler.marker
      assembler.marker = markerBackup
    }
    session.state = theState // 直接就地取代，不經過 switchState 處理，免得選字窗被重新載入。
    session.updateCompositionBufferDisplay()
  }

  /// 給注拼槽指定注音排列或拼音輸入種類之後，將注拼槽內容清空。
  /// 若注拼槽現行排列與偏好所要求者不合，則就地重建。
  ///
  /// 只該在「注拼槽必為空」的時機呼叫（例如啟用）：`ensureKeyboardParser()` 會清空注拼槽，
  /// 於組字途中呼叫即丟失未成音之緩衝（P364 之兩次失敗嘗試即此）。
  public func ensureKeyboardParserIfNeeded() {
    guard composer.parser != mandarinParserForCurrentType else { return }
    ensureKeyboardParser()
  }

  /// 當前偏好所對應之注音／拼音排列。
  var mandarinParserForCurrentType: Tekkon.MandarinParser {
    switch currentKeyboardParserType {
    case .ofStandard: return .ofDachen
    case .ofDachen26: return .ofDachen26
    case .ofETen: return .ofETen
    case .ofHsu: return .ofHsu
    case .ofETen26: return .ofETen26
    case .ofIBM: return .ofIBM
    case .ofMiTAC: return .ofMiTAC
    case .ofFakeSeigyou: return .ofFakeSeigyou
    case .ofSeigyou: return .ofSeigyou
    case .ofStarlight: return .ofStarlight
    case .ofAlvinLiu: return .ofAlvinLiu
    case .ofHanyuPinyin: return .ofHanyuPinyin
    case .ofSecondaryPinyin: return .ofSecondaryPinyin
    case .ofYalePinyin: return .ofYalePinyin
    case .ofHualuoPinyin: return .ofHualuoPinyin
    case .ofUniversalPinyin: return .ofUniversalPinyin
    case .ofWadeGilesPinyin: return .ofWadeGilesPinyin
    // 雙拼之組音區恆為漢語拼音：雙拼方案之選擇另由 `prefs.keyboardParser4Dualpin` 與
    // `prefs.dualpinSchemaJSON` 承載（見 `currentKeyboardParserType`）。
    case .ofDualpinCustom, .ofDualpinGBT17, .ofDualpinMSPY, .ofDualpinShoudao: return .ofHanyuPinyin
    }
  }

  public func ensureKeyboardParser() {
    composer.ensureParser(arrange: mandarinParserForCurrentType)
    composer.clear()
    composer.phonabetCombinationCorrectionEnabled = prefs.autoCorrectReadingCombination
      && !prefs.mixedAlphanumericalEnabled
  }

  public func clearComposerAndCalligrapher() {
    calligrapher.removeAll()
    composer.clear()
    // 僅重設內容：閂滯旗標之生命週期與緩衝區不同（見 `MixedAlnumConfig` 之註解）。
    mixedAlnumConfig.resetContent()
    strCodePointBuffer.removeAll()
  }

  func syncComposerWithMixedAlphanumericalBuffer() {
    var rebuiltComposer = composer
    rebuiltComposer.clear()
    guard !mixedAlphanumericalBuffer.isEmpty else {
      composer = rebuiltComposer
      return
    }
    let isFullyParserCovered = mixedAlphanumericalBuffer.allSatisfy {
      rebuiltComposer.inputValidityCheck(charStr: $0.description)
    }
    guard isFullyParserCovered else {
      composer = rebuiltComposer
      return
    }
    // 逐鍵消化時是否強制聲介韻調之輸入順序，**隨「依槽序鍵入判定讀音」之偏好啟停**（P274）：
    // 啟用時（預設）凡槽序倒退之鍵即應被拒（`receiveSequence` 於拒絕處 `break`，故槽內只留
    // 最長之合法前段）——不設此閘則「以別鍵補滿槽位」之殘段會被就地吸納而看似合法（實測：
    // `us` 之投影成 ㄋㄧ、與 `su` 無從分辨），下游遂把非讀音之緩衝當成讀音素材。停用者
    // 回到舊制，該投影照舊以計數式消化、亂序之鍵就地吸納（聲韻並擊）。
    let judgesByRawKeyOrder = prefs.mixedAlnumJudgeReadingsBySequentialRawKeyOrder
    let isDynamicLayout = rebuiltComposer.parser.isDynamic
    rebuiltComposer.enforceCSVTOrdering = judgesByRawKeyOrder && !isDynamicLayout
    rebuiltComposer.receiveSequence(mixedAlphanumericalBuffer, isRomaji: false)
    if judgesByRawKeyOrder, isDynamicLayout,
       !rebuiltComposer.isSequentiallyTypedRawKeyOrder(mixedAlphanumericalBuffer) {
      rebuiltComposer.clear()
    }
    if !rebuiltComposer.isPronounceable {
      rebuiltComposer.clear()
    }
    composer = rebuiltComposer
  }

  /// 就地增刪詞之後，需要就地更新游標上下文單元圖資料。
  public func updateUnigramData() -> Bool {
    (try? assembler.assignNodes(updateBehavior: .refreshExisting)) != nil
  }

  /// 警告：該參數僅代指組音區/組筆區域與組字區在目前狀態下被視為「空」。
  public var isConsideredEmptyForNow: Bool {
    switch currentTypingMethod {
    case .haninKeyboardSymbol:
      true
    case .codePoint, .romanNumerals:
      strCodePointBuffer.isEmpty
    case .vChewingFactory:
      assembler.isEmpty
        && isComposerOrCalligrapherEmpty
    }
  }

  /// 要拿給 Homa 使用的特殊游標位址，用於各種與節點判定有關的操作。
  /// - Remark: 該參數僅用於節點判定與 POM 查詢，不得直接替代候選字詞清單 API 所需的原始 cursor 資料。
  public var actualNodeCursorPosition: Int {
    // 防止指向虛位；`assembler.length` 表示最前端的虛位（cursor 可達）。
    // `actualNodeCursorPosition` 應回傳對應 `assembler.keys.indices` 的真實索引。
    let validIndices = assembler.keys.indices
    let atFrontEdge = assembler.isCursorAtAssemblerEdge(direction: .front)
    let atRearEdge = assembler.isCursorAtAssemblerEdge(direction: .rear)
    let delta = ((atFrontEdge || !prefs.useRearCursorMode) && !atRearEdge ? 1 : 0)
    let pos = Swift.min(
      assembler.cursor - delta,
      validIndices.last ?? validIndices.upperBound
    )
    return Swift.max(pos, 0)
  }

  public var homaCandidateCursorType: Homa.Assembler.CandidateCursor {
    switch prefs.useRearCursorMode {
    case false where assembler.isCursorAtAssemblerEdge(direction: .rear): .placedRear
    case true where assembler.isCursorAtAssemblerEdge(direction: .front): .placedFront
    case false: .placedFront
    case true: .placedRear
    }
  }

  public func activePOMCandidateValues() -> [String] {
    retrievePOMSuggestions(apply: false).map { $0.1.current }
  }

  // MARK: - Extracted methods and functions (Tekkon).

  var isComposerOrCalligrapherEmpty: Bool {
    if !strCodePointBuffer.isEmpty { return false }
    if !mixedAlphanumericalBuffer.isEmpty { return false }
    // 雙拼之待配首鍵雖不住注拼槽，仍是已經顯示於組字區的組字素材（同混打緩衝之理）。
    if dualpinPendingDisplayText != nil { return false }
    return prefs.cassetteEnabled ? calligrapher.isEmpty : composer.isEmpty
  }

  /// 獲取與當前注音排列或拼音輸入種類有關的標點索引鍵，以英數下畫線「_」結尾。
  var currentKeyboardParser: String { currentKeyboardParserType.name + "_" }
  /// 標點／符號查表所用之方案名前綴（通常與 `currentKeyboardParser` 同值）。
  ///
  /// ★ P309：雙拼雖有自己的方案槽，**其標點資料仍住漢語拼音方案之下**
  /// （`_punct_HanyuPinyin_,`）：語言模型內既無 `_punct_DualpinMSPY_,`、
  /// 亦無裸前綴之 `_punct_,` 可退（實測兩者 `hasUnigrams` 皆為 false，遂令雙拼狂打之
  /// 標點鍵一律落於 `A9BFF20E` 之 error 退回、且素材不被消費）。事主 2026-10-14 裁定
  /// 「雙拼的標點走漢語拼音標點處理方法」，故**雙拼狂打生效時**改報拼音槽之方案名。
  ///
  /// 非狂打之雙拼**不在**此列：彼時標點之查表本即落空，其後之 error 退回亦不觸發
  /// （素材已於退位時消費），故本鍵逕交使用者端插入——正是 P302 之語意，不可奪之。
  var punctuationQueryParser: String {
    guard currentKeyboardParserType.isDualpin, isFuriousTypingModeEffective else {
      return currentKeyboardParser
    }
    let parser = KeyboardParser(rawValue: prefs.keyboardParser) ?? .ofHanyuPinyin
    return parser.name + "_"
  }

  /// 當前實際採用之注拼槽排列。
  ///
  /// 雙拼係**拼音打字之加掛模式**，不自成一種打字中樞：拼音側方案（`parser.isPinyin`）成立、
  /// 且 `prefs.dualpinEnabledForPinyinTyping` 開啟時，實際佈局改由 `keyboardParser4Dualpin`
  /// 承載；否則一概沿用 `prefs.keyboardParser`。如此一來，「拼音方案之選擇」與「雙拼方案之
  /// 選擇」各自獨立、互不覆寫（詳見 `UserDef.kKeyboardParser4Dualpin`）。
  var currentKeyboardParserType: KeyboardParser {
    let parser = KeyboardParser(rawValue: prefs.keyboardParser) ?? .ofStandard
    guard parser.isPinyin, prefs.dualpinEnabledForPinyinTyping else { return parser }
    guard let dualpin = KeyboardParser(rawValue: prefs.keyboardParser4Dualpin),
          dualpin.isDualpin
    else { return .ofDualpinMSPY }
    return dualpin
  }

  /// 返回前一個游標位置的可解析的漢字筆畫。
  /// 返回的內容分別是：「完整讀音」「去掉聲調的讀音」「是否有聲調」。
  var previousParsableCalligraph: String? {
    if assembler.cursor == 0 { return nil }
    let cursorPrevious = max(assembler.cursor - 1, 0)
    return assembler.actualKeys[cursorPrevious]
  }

  /// 返回前一個游標位置的可解析的漢字讀音。
  /// 返回的內容分別是：「完整讀音」「去掉聲調的讀音」「是否有聲調」。
  var previousParsableReading: (String, String, Bool)? {
    if assembler.cursor == 0 { return nil }
    let cursorPrevious = max(assembler.cursor - 1, 0)
    let rawData = assembler.actualKeys[cursorPrevious]
    let components = rawData.map(\.description)
    var hasIntonation = false
    for neta in components {
      let char = neta.unicodeScalars.first
      guard let char else { return nil }
      if !Tekkon.allowedPhonabets.contains(char) || neta == " " { return nil }
      if Tekkon.allowedIntonations.contains(char) { hasIntonation = true }
    }
    if hasIntonation, components.count == 1 { return nil } // 剔除純聲調之情形
    let rawDataSansIntonation = hasIntonation ? components.dropLast(1).joined() : rawData
    return (rawData, rawDataSansIntonation, hasIntonation)
  }

  var readingForDisplay: String {
    let currentReading = inlineReadingForCompositionBuffer
    guard !prefs.cassetteEnabled else { return currentReading }
    return currentReading.isEmpty ? mixedAlphanumericalBuffer : currentReading
  }

  /// 游標最前方正在組裝的注音讀音預覽。供中英混打模式的 Tooltip 使用。
  ///
  /// 呈現規則沿用 Tooltip 既有之讀音呈現：注音以教科書式呈現（輕聲前置）；
  /// 僅當「以漢語拼音顯示組字區讀音」偏好啟用、且該 Tooltip 以橫排呈現時，才改以漢語拼音
  /// 呈現——而該式即**組字區讀音欄那一式**（數字標調附於尾端、`ü` 作 `v`）。
  ///
  /// - Important: **讀音之來源優先取混打緩衝之量測**（`mixedAlnumBufferPendingReading`）——
  ///   混打側之素材住 ASCII 緩衝區，而注拼槽只是其投影，且該投影於「整段未被詞庫採納」時
  ///   即被打字機清空（實測 `su;`＝ㄋㄧㄤ 之投影已空、緩衝仍在）⇒ 只讀注拼槽者，凡多鍵之
  ///   混打緩衝皆無讀音可示、Tooltip 遂整窗收起（P277 起「Tooltip 只承載讀音」即顯此病）。
  ///   緩衝非讀音（殘段）時才退回注拼槽之內容（單鍵起頭者兩者同值）。
  /// - Important: 轉換取「**未完成讀音**」專用之版本（`convertReadingForHanyuPinyinDisplay`，
  ///   不補陰平記號、**不**轉教材式標調）：該讀音可能只是單聲母之前綴，補記會得 `m1`
  ///   這類無母音可附調號之殘形。該選擇與選字窗頂端之「未完成讀音」pane 同源，兩處不得
  ///   各養一份判準；標記狀態之完整讀音則另走 `IMEStateParsed.convertReadingForTooltip(_:)`。
  /// 與 `readingForDisplay` 之差別：本值不做「注拼槽為空時回退為混輸 ASCII 緩衝**原文**」
  /// 的處置——回退者僅及該緩衝之**讀音**量測。
  var inlineReadingPreview: String {
    // 磁帶模式之讀音鍵不是注音、拼音模式之顯示來自羅馬字緩衝：兩者皆沿用組字區呈現。
    guard !prefs.cassetteEnabled, !composer.isPinyinMode else {
      return inlineReadingForCompositionBuffer
    }
    let prefersHanyuPinyin = prefs.showHanyuPinyinInCompositionBuffer
      && (prefs.alwaysShowTooltipTextsHorizontally || !InputSession.isVerticalTyping)
    if let pending = mixedAlnumBufferPendingReading {
      return IMEStateParsed.convertReadingForHanyuPinyinDisplay(
        pending,
        isHanyuPinyin: prefersHanyuPinyin
      )
    }
    return IMEStateParsed.convertReadingForHanyuPinyinDisplay(
      composer.getComposition(isHanyuPinyin: false),
      isHanyuPinyin: prefersHanyuPinyin
    )
  }

  /// 注拼槽（磁帶模式下為組筆區）當前內容之原始讀音，供組字區顯示使用。
  /// 不含 Tooltip 之教科書式標調轉換。
  private var inlineReadingForCompositionBuffer: String {
    if !prefs.cassetteEnabled {
      return composer.getInlineCompositionForDisplay(
        isHanyuPinyin: prefs.showHanyuPinyinInCompositionBuffer
      )
    }
    if !prefs.showTranslatedStrokesInCompositionBuffer { return calligrapher }
    return calligrapher.map(\.description).map {
      currentLM.convertCassetteKeyToDisplay(char: $0)
    }.joined()
  }

  func isInvalidEdgeCursorSituation(givenCursor: Int? = nil) -> Bool {
    let cursorToCheck = givenCursor ?? assembler.cursor
    // prefs.useRearCursorMode 為 0 (false) 時（macOS 注音選字），最後方的游標位置不合邏輯。
    // prefs.useRearCursorMode 為 1 (true) 時（微軟新注音選字），最前方的游標位置不合邏輯。
    // 註（沿文字書寫方向）：cursor == 0 為最後方（後端）、cursor == length 為最前方（前端）；行文有歧義時可改稱「後方盡頭」「前方盡頭」。
    // 方法遵循 `assembler.isCursorAtAssemblerEdge(` 的實作（`.front` ⇔ `cursor == length`、`.rear` ⇔ `cursor == 0`）。
    switch prefs.useRearCursorMode {
    case false where cursorToCheck == 0: return true
    case true where cursorToCheck == assembler.length: return true
    default: return false
    }
  }

  /// 獲取當前標記得範圍。這個函式只能是函式、而非只讀變數。
  /// - Returns: 當前標記範圍。
  func currentMarkedRange() -> Range<Int> {
    assembler.currentMarkedRange()
  }

  /// 偵測是否出現游標切斷組字區內字符的情況
  func isCursorCuttingChar(isMarker: Bool = false) -> Bool {
    assembler.isCursorCuttingChar(isMarker: isMarker)
  }

  /// 用以組建關聯詞語陣列的函式，生成的內容不包含重複的結果。
  /// - Parameter pairs: 給定的詞音配對陣列。
  /// - Returns: 抓取到的關聯詞語陣列。
  /// 不會是 nil，但那些負責接收結果的函式會對空白陣列結果做出正確的處理。
  func generateArrayOfAssociates(withPairs pairs: [Homa.CandidatePair]) -> [(
    keyArray: [String],
    value: String
  )] {
    currentLM.lxQuerier.associatedCandidates(forPairs: pairs)
  }

  /// 用以組建關聯詞語陣列的函式，生成的內容不包含重複的結果。
  /// - Parameter pair: 給定的詞音配對。
  /// - Returns: 抓取到的關聯詞語陣列。
  /// 不會是 nil，但那些負責接收結果的函式會對空白陣列結果做出正確的處理。
  func generateArrayOfAssociates(withPair pair: Homa.CandidatePair) -> [(
    keyArray: [String],
    value: String
  )] {
    currentLM.lxQuerier.associatedCandidates(forPair: pair)
  }

  /// 用來計算離當前游標最近的一個節點邊界的距離的函式。
  /// - Parameter direction: 文字輸入方向意義上的方向。
  /// - Returns: 邊界距離。
  func getStepsToNearbyNodeBorder(direction: Homa.Assembler.TypingDirection) -> Int {
    let (currentCursor, currentMarker) = (assembler.cursor, assembler.marker)
    try? assembler.jumpCursorBySegment(to: direction)
    let newCursor = assembler.cursor
    let result = abs(newCursor - currentCursor)
    // 還原游標位置。
    assembler.cursor = currentCursor
    assembler.marker = currentMarker
    return result
  }

  /// 獲取候選字詞（包含讀音）陣列資料內容。
  func generateArrayOfCandidates(fixOrder: Bool = true) -> [CandidateInState] {
    /// 警告：不要對游標前置風格使用 nodesCrossing，否則會導致游標行為與 macOS 內建注音輸入法不一致。
    /// 微軟新注音輸入法的游標後置風格也是不允許 nodeCrossing 的。
    let rawCandidates = fetchRawQueriedCandidatesFromAssembler()
    var arrCandidates = rawCandidates.map(\.pair)
    // 半形成對標點：辭典只收單邊；完整成對候選由編譯進 Shared 的對照表注入。
    let halfWidthPairs = halfWidthPairedPunctuationCandidatesForCurrentNode()
    if !halfWidthPairs.isEmpty {
      arrCandidates = deduplicateCandidatesPreservingOrder(arrCandidates + halfWidthPairs)
    }
    // 注音狂打之簡拼整詞候選：由 copilot 窗交棒至標準選字窗之後，組字器內只剩單注音格鍵，
    // 該窗之候選係由既成節點推得（full match 之檢索）⇒ 整詞候選會消失。此處以與 copilot 窗
    // 同源之簡拼查詢（逐位置前綴）補上並置前；其後之去重與段數降冪排序沿用既有管線。
    let furiousFrontCandidates = furiousZhuyinAbbreviationCandidatesForStandardWindow
    if !furiousFrontCandidates.isEmpty {
      arrCandidates = furiousFrontCandidates + arrCandidates
    }

    /// 原理：nodes 這個回饋結果包含一堆子陣列，分別對應不同詞長的候選字。
    /// 這裡先對陣列排序、讓最長候選字的子陣列的優先權最高。
    /// 這個過程不會傷到子陣列內部的排序。
    if arrCandidates.isEmpty { return .init() }
    // 決定是否根據漸退記憶模組的建議來調整候選字詞的順序。
    let skipPOMHandling: Bool = fixOrder
      || !prefs.fetchSuggestionsFromPerceptionOverrideModel
      || prefs.useSCPCTypingMode
      || currentTypingMethod != .vChewingFactory
    switch skipPOMHandling {
    case false:
      let arrSuggestedUnigrams: [(String, Homa.Gram)] = retrievePOMSuggestions(
        apply: false,
        rawCandidates: rawCandidates
      )
      let arrSuggestedCandidates: [Homa.CandidatePair] = arrSuggestedUnigrams.map {
        Homa.CandidatePair(
          keyArray: $0.1.keyArray,
          value: $0.1.current
        )
      }

      let rawCandidateSignatures: Set<Homa.CandidatePair> = Set(
        arrCandidates.map(makeCanonicalPair(from:))
      )
      let filteredSuggestedCandidates = arrSuggestedCandidates.filter {
        rawCandidateSignatures.contains(makeCanonicalPair(from: $0))
      }
      arrCandidates = filteredSuggestedCandidates + arrCandidates
      arrCandidates = deduplicateCandidatesPreservingOrder(arrCandidates)
      arrCandidates = arrCandidates.stableSort { $0.keyArray.count > $1.keyArray.count }
    case true: break
    }

    if currentTypingMethod == .vChewingFactory,
       let eTenCandidates = segregateCandidatesForETenDOS(from: arrCandidates) {
      // 使用者自訂候選序：其優先權高於倚天中文 DOS 之候選序。
      // 逐字選字（SCPC）與磁帶模式下不生效：前者之倚天序即其肌肉記憶本體，
      // 後者之候選由磁帶供給，皆不容使用者序介入。
      let userSequence: [String] = {
        guard !prefs.useSCPCTypingMode, typingMode != .cassette else { return [] }
        return currentLM.lxQuerier.candidateSequenceValues(for: eTenCandidates.reading)
      }()
      if !userSequence.isEmpty {
        // 先求得「若無使用者序時、倚天管線會陳列的單讀音候選」，再以使用者序重排之。
        let eTenSingles = eTenSequencedSingleSegments(for: eTenCandidates)
          ?? eTenCandidates.singleSegments
        arrCandidates = eTenCandidates.longerSegments
          + applyingCandidateSequence(userSequence, to: eTenSingles)
      } else {
        eTenSequenceEnforcement: if prefs.enforceETenDOSCandidateSequence || prefs.useSCPCTypingMode {
          let seq4ETen = currentLM.lxQuerier.supplementalValues(
            for: eTenCandidates.reading,
            strategy: .configuredLookup
          )
          guard !seq4ETen.isEmpty else { break eTenSequenceEnforcement }
          let arrSeq4ETen: [Homa.CandidatePair] = seq4ETen.map {
            .init(key: eTenCandidates.reading, value: $0)
          }
          arrCandidates = eTenCandidates.longerSegments + deduplicateCandidatesPreservingOrder(
            arrSeq4ETen + eTenCandidates.singleSegments
          )
        } else {
          let supplementalCandidates = supplementalETenSingleKanjiCandidates(
            reading: eTenCandidates.reading,
            existingSingleSegments: eTenCandidates.singleSegments
          )
          // 關閉強制排序時，保留既有候選順序，只把倚天獨有的單漢字候選補到尾端。
          if !supplementalCandidates.isEmpty {
            arrCandidates.append(contentsOf: supplementalCandidates)
          }
        }
      }
    }

    return arrCandidates.map { ($0.keyArray, $0.value) }
  }

  /// 移除重複候選字詞（以讀音 + 詞值做鍵），維持原順序。
  func deduplicateCandidatesPreservingOrder(
    _ candidates: [Homa.CandidatePair]
  )
    -> [Homa.CandidatePair] {
    var seen = Set<Homa.CandidatePair>()
    return candidates.filter { candidate in
      let signature = makeCanonicalPair(from: candidate)
      if seen.contains(signature) { return false }
      seen.insert(signature)
      return true
    }
  }

  private func segregateCandidatesForETenDOS(
    from candidates: [Homa.CandidatePair]
  )
    -> (singleSegments: [Homa.CandidatePair], longerSegments: [Homa.CandidatePair], reading: String)? {
    var (singleSegments, longerSegments): ([Homa.CandidatePair], [Homa.CandidatePair]) = ([], [])
    var singleReadings = Set<String>()
    candidates.forEach { currentPair in
      switch currentPair.keyArray.count {
      case 1:
        if let currentReading = currentPair.keyArray.first {
          singleReadings.insert(currentReading)
          singleSegments.append(currentPair)
        }
      case 2...: longerSegments.append(currentPair)
      default: break // 空 keyArray 候選不合規，直接跳過。
      }
    }
    guard singleReadings.count == 1, let reading = singleReadings.first else { return nil }
    return (singleSegments, longerSegments, reading)
  }

  /// 倚天中文 DOS 管線下、單讀音候選之最終陳列序。
  ///
  /// 使用者自訂候選序須以此為基底：其序只重排、不新增，故須先知道「若無自訂序時
  /// 倚天管線會陳列哪些候選」。強制排序開啟而倚天表無此讀音時回傳 `nil`，
  /// 表示「無須更動」（沿用呼叫端既有之候選序）。
  private func eTenSequencedSingleSegments(
    for candidates: (
      singleSegments: [Homa.CandidatePair],
      longerSegments: [Homa.CandidatePair],
      reading: String
    )
  )
    -> [Homa.CandidatePair]? {
    if prefs.enforceETenDOSCandidateSequence || prefs.useSCPCTypingMode {
      let seq4ETen = currentLM.lxQuerier.supplementalValues(
        for: candidates.reading,
        strategy: .configuredLookup
      )
      guard !seq4ETen.isEmpty else { return nil }
      let arrSeq4ETen: [Homa.CandidatePair] = seq4ETen.map {
        .init(key: candidates.reading, value: $0)
      }
      return deduplicateCandidatesPreservingOrder(arrSeq4ETen + candidates.singleSegments)
    }
    return deduplicateCandidatesPreservingOrder(
      candidates.singleSegments + supplementalETenSingleKanjiCandidates(
        reading: candidates.reading,
        existingSingleSegments: candidates.singleSegments
      )
    )
  }

  /// 以使用者自訂候選序重排單讀音候選：列出的候選依序前置，其餘維持原本之相對順序。
  /// 序列中查無於候選者一律略過——本表只調次序，不新增辭典內查無的候選。
  private func applyingCandidateSequence(
    _ sequence: [String],
    to candidates: [Homa.CandidatePair]
  )
    -> [Homa.CandidatePair] {
    guard !sequence.isEmpty, !candidates.isEmpty else { return candidates }
    var remaining = candidates
    var head: [Homa.CandidatePair] = []
    sequence.forEach { value in
      guard let index = remaining.firstIndex(where: { $0.value == value }) else { return }
      head.append(remaining.remove(at: index))
    }
    return head + remaining
  }

  private func supplementalETenSingleKanjiCandidates(
    reading: String,
    existingSingleSegments: [Homa.CandidatePair]
  )
    -> [Homa.CandidatePair] {
    let existingValues = Set(existingSingleSegments.map(\.value))
    var insertedValues = Set<String>()
    return currentLM.lxQuerier.supplementalValues(
      for: reading,
      strategy: .configuredLookup
    ).compactMap { currentValue in
      guard currentValue.count == 1 else { return nil }
      guard currentValue.unicodeScalars.allSatisfy({ $0.properties.isIdeographic }) else {
        return nil
      }
      guard !existingValues.contains(currentValue), !insertedValues.contains(currentValue) else {
        return nil
      }
      insertedValues.insert(currentValue)
      return .init(key: reading, value: currentValue)
    }
  }

  /// 將 POM 建議過濾成適合覆寫的單元圖，會剔除分數低於當前原始候選的項目。
  func filterPOMAppendables(
    from suggestion: LXAssembly.OverrideSuggestion,
    rawCandidates: [Homa.CandidatePairWeighted]
  )
    -> [(String, Homa.Gram)] {
    guard !suggestion.isEmpty else { return [] }

    let separator = assembler.separator
    let rawLookup = rawCandidates.reduce(into: [Homa.CandidatePair: Double]()) { partialResult, item in
      let signature = makeCanonicalPair(from: item.pair)
      let currentScore = item.weight
      if let existingScore = partialResult[signature] {
        partialResult[signature] = max(existingScore, currentScore)
      } else {
        partialResult[signature] = currentScore
      }
    }

    return suggestion.candidates.compactMap { candidate in
      let keyString = candidate.keyArray.joined(separator: separator)
      let suggestedUnigram = Homa.Gram(
        keyArray: candidate.keyArray,
        value: candidate.value,
        score: candidate.probability
      )
      let signature = makeCanonicalPair(keyArray: candidate.keyArray, value: suggestedUnigram.current)
      if let rawScore = rawLookup[signature], suggestedUnigram.probability < rawScore {
        return nil
      }
      return (keyString, suggestedUnigram)
    }
  }

  /// 向漸退引擎詢問可能的選字建議、且套用給組字器內的當前游標位置。
  @discardableResult
  func retrievePOMSuggestions(
    apply: Bool,
    rawCandidates: [Homa.CandidatePairWeighted]? = nil
  )
    -> [(String, Homa.Gram)] {
    var arrResult = [(String, Homa.Gram)]()
    /// 如果逐字選字模式有啟用的話，直接放棄執行這個函式。
    if prefs.useSCPCTypingMode { return arrResult }
    /// 如果這個開關沒打開的話，直接放棄執行這個函式。
    if !prefs.fetchSuggestionsFromPerceptionOverrideModel { return arrResult }
    /// 獲取來自漸退記憶模組的建議結果
    /// 狂拼模式下以容錯查詢（逐段去聲調等值）取回記憶，使聲調桶／無調形代表鍵不致落空。
    let suggestion = currentLM.fetchPOMSuggestion(
      assembledResult: assembler.assembledSentence,
      cursor: actualNodeCursorPosition,
      timestamp: Date().timeIntervalSince1970,
      matchMode: isPinyinFuriousTypingModeEffective ? .toneInsensitivePrefix : .exact
    )
    // 以組字器實際返回的候選字詞權重來過濾 POM 建議：
    // 若建議的分數比當前候選的最高權重還低，則忽略以避免覆寫。
    let rawCandidates = rawCandidates ?? fetchRawQueriedCandidatesFromAssembler()
    let appendables = filterPOMAppendables(from: suggestion, rawCandidates: rawCandidates)
    arrResult.append(contentsOf: appendables)
    if apply {
      // P162／P181：POM 記憶對組句的影響已移交「統計路徑＋override 兜底」體系——n-gram 餵入
      // 隨 `kFetchSuggestionsFromPerceptionOverrideModel` 主開關（P182 起已無獨立開關）。
      // 此處為 contextual 記憶的自動套用處理：
      if let newestSuggestedCandidate = suggestion.candidates.last {
        if isFuriousTypingModeEffective {
          // P162（狂拼）：自動套用一律移交統計路徑——override 錨定會與狂拼的
          // trail／retokenization 語義衝突；contextual 記憶已由 DP 以 n-gram 自然選中。
          // 唯讀提取（arrResult）仍回傳、供候選窗置頂等消費端使用。
          return arrResult.stableSort { $0.1.probability > $1.1.probability }
        }
        // P181（非狂拼）：override 轉為統計路徑的兜底——當 DP 已於游標節點自然選中
        // 同一記憶詞時，不再重複以 override 錨定（消除「n-gram 加分＋override 錨定」
        // 雙重加成）；反之 DP 未選中時仍走下方 override 套用，維持「記憶詞必出」的
        // 既有 recall 體驗（P158 D.2.6 前置驗證：一般拼音／注音依賴 override 的直接浮現）。
        if newestSuggestedCandidate.previous != nil,
           assembler.assembledSentence
           .findGram(at: suggestion.overrideCursor ?? actualNodeCursorPosition)?
           .gram.value == newestSuggestedCandidate.value {
          return arrResult.stableSort { $0.1.probability > $1.1.probability }
        }
      }
      if !suggestion.isEmpty, let newestSuggestedCandidate = suggestion.candidates.last {
        let overrideBehavior: Homa.Node.OverrideType = suggestion.forceHighScoreOverride
          ? .withSpecified
          : .withTopGramScore
        let cursorForOverride = suggestion.overrideCursor ?? actualNodeCursorPosition
        var effectiveCursorForOverride = cursorForOverride
        if let gramHit = assembler.assembledSentence.findGram(at: cursorForOverride) {
          if gramHit.gram.keyArray.count > newestSuggestedCandidate.keyArray.count {
            // 當現有節點比 POM 建議長時（例：多段詞「多期」vs 單段詞「奇」），
            // 先將多段詞拆分為獨立單段詞，後續 literal override 才能正確匹配。
            let grams = gramHit.gram
            let values = grams.value.map(String.init)
            var pos = gramHit.range.lowerBound
            for (i, key) in grams.keyArray.enumerated() where i < values.count {
              _ = assembler.overrideCandidate(
                .init(keyArray: [key], value: values[i]),
                at: pos,
                overrideType: overrideBehavior,
                enforceRetokenization: false
              )
              // 記錄與 POM 建議 keyArray 一致的子位置，供後續 override 使用。
              if [key] == newestSuggestedCandidate.keyArray { effectiveCursorForOverride = pos }
              pos += 1
            }

            // 若建議會將現有節點縮短（short->long 替換），要求建議的分數
            // 必須明顯高於既有節點分數才允許套用（避免微小差異導致惡性覆寫）。
            let existingScore = gramHit.gram.score
            let suggestedScore = newestSuggestedCandidate.probability
            // 預設門檻：需要至少超越既有節點 0.5 分（可視為安全餘量）
            if !pomShortToLongAllowed(existingScore: existingScore, suggestedScore: suggestedScore) {
              return arrResult.stableSort { $0.1.probability > $1.1.probability }
            }
          }
        }
        // POM 建議的 keyArray 僅含 head reading（可能與實際候選的完整 keyArray 不符），
        // 因此一律使用 literal override（不查 keyArray）讓 Homa 按 value 搜尋重疊節點。
        _ = try? assembler.overrideCandidateLiteral(
          newestSuggestedCandidate.value,
          at: effectiveCursorForOverride,
          overrideType: overrideBehavior,
          enforceRetokenization: true
        )
      }
    }
    arrResult = arrResult.stableSort { $0.1.probability > $1.1.probability }
    return arrResult
  }

  // MARK: - POM short->long replacement helper

  /// 判斷是否允許 POM 建議將現有節點由短取代為長（short->long）。
  ///
  /// 條件：建議分數必須超過既有節點分數加上安全餘量（margin）。
  func pomShortToLongAllowed(existingScore: Double, suggestedScore: Double) -> Bool {
    let requiredMargin = 0.5
    return suggestedScore > existingScore + requiredMargin
  }

  func letComposerAndCalligrapherDoBackSpace() {
    _ = prefs.cassetteEnabled
      ? calligrapher = String(calligrapher.dropLast(1))
      : composer.doBackSpace()
  }

  /// 生成標點符號索引鍵頭。
  /// - Parameter input: 輸入的按鍵訊號。
  /// - Returns: 生成的標點符號索引鍵頭。
  func generatePunctuationNamePrefix(withKeyCondition input: InputSignalProtocol) -> String? {
    if prefs.halfWidthPunctuationEnabled {
      let hasCtrlOrOption = input.isHoldingAny([.control, .option])
      return hasCtrlOrOption ? nil : "_half_punct_"
    }
    // 注意：這一行為 SHIFT+ALT+主鍵盤數字鍵專用，強制無視不同地區的鍵盤在這個按鍵組合下的符號輸入差異。
    // 但如果去掉「input.isMainAreaNumKey」這個限定條件的話，可能會影響其他依賴 Shift 鍵輸入的符號。
    if input.isMainAreaNumKey,
       input.commonKeyModifierFlags == [.option, .shift] {
      return "_shift_alt_punct_"
    }
    switch (input.isControlHeld, input.isOptionHeld) {
    case (true, true): return "_alt_ctrl_punct_"
    case (true, false): return "_ctrl_punct_"
    case (false, true): return "_alt_punct_"
    case (false, false): return "_punct_"
    }
  }

  /// 生成用以在詞庫內檢索標點符號按鍵資料的檢索字串陣列。
  /// - Parameter input: 輸入的按鍵訊號。
  /// - Returns: 生成的標點符號索引字串。
  func punctuationQueryStrings(input: InputSignalProtocol) -> [String]? {
    /// 如果仍無匹配結果的話，先看一下：
    /// - 是否是針對當前注音排列/拼音輸入種類專門提供的標點符號。
    /// - 是否是需要摁修飾鍵才可以輸入的那種標點符號。
    guard let punctuationNamePrefix = generatePunctuationNamePrefix(withKeyCondition: input) else {
      return nil
    }
    var result: [String] = []
    let inputText = input.text
    let parser = punctuationQueryParser
    let arrCustomPunctuations: [String] = [punctuationNamePrefix, parser, inputText]
    let customPunctuation: String = arrCustomPunctuations.joined()
    result.append(customPunctuation)
    /// 如果仍無匹配結果的話，看看這個輸入是否是不需要修飾鍵的那種標點鍵輸入。
    let arrPunctuations: [String] = [punctuationNamePrefix, inputText]
    let punctuation: String = arrPunctuations.joined()
    result.append(punctuation)
    return result
  }

  private func fetchRawQueriedCandidatesFromAssembler(
    filterOverride givenFilter: Assembler.CandidateFetchFilter? = nil
  )
    -> [Homa.CandidatePairWeighted] {
    if let givenFilter {
      return assembler.fetchCandidates(filter: givenFilter)
    }
    switch prefs.useRearCursorMode {
    case false,
         true where assembler.isCursorAtAssemblerEdge(direction: .front):
      return assembler.fetchCandidates(filter: .endAt)
    case true,
         false where assembler.isCursorAtAssemblerEdge(direction: .rear):
      return assembler.fetchCandidates(filter: .beginAt)
    }
  }
}

extension InputHandlerProtocol {
  /// Homa 已內建上下文鞏固邏輯；LibVanguard 僅負責將當前游標風格轉譯給 Homa。
  func consolidateCursorContext(with theCandidate: Homa.CandidatePair) {
    try? assembler.consolidateCandidateCursorContext(
      for: theCandidate,
      cursorType: homaCandidateCursorType
    )
  }

  /// 刪除鍵（dropKey）處理：該函式會在必要時判定「當前游標旁是否存在被手動覆寫的
  /// 節點（overridden node）」。若該情形成立，則會嘗試以兩個步驟回補使用者的手動
  /// 覆寫意圖，以防止 LM 或 Homa 重新分詞後導致選字被改變。
  ///
  /// 假設游標/候選/刪除方向的範例為：`(0, A1-B1-C1, front)` 與 `(3, X1-Y1-Z1, rear)`。
  /// 在刪除其中一個鍵後，期望的結果分別為 `(0, B1-C1)` 以及 `(2, X1-Y1)`。
  /// 然而，實際上，由於不同候選項之分數可能會導致排序變化，結果可能會變成
  /// `(0, B2-C2)` 與 `(2, X2-Y2)`。
  /// 類似情形還有：`(1, A1-B1-C1, front)` 與 `(2, X1-Y1-Z1, rear)`，
  /// 預期結果為 `(1, A1-C1)` 與 `(1, X1-Z1)`，但實際上可能因候選分數差異
  /// 而變成 `(1, A2-C2)` 與 `(1, X2-Z2)`。敝 API 得負責避免上述情況發生、
  /// 以維持使用者對手動覆寫（override）之預期行為。
  ///
  /// 又有一型同屬「拆斷節點」、但游標恰停在該節點之**後端邊界**：`(1, A1-B1-C1, rear)`。
  /// 後刪鍵砍掉的是該節點的首鍵 `A1`、其餘各鍵左移，期望結果為 `(0, B1-C1)`；
  /// `isCursorCuttingRegion` 只認「嚴格位於節點內部」者，故該型須另行放行
  /// （見 `getManualOverrideKeyDropContext`）。
  ///
  /// 回補策略：
  /// 1) 先判斷該刪除是否會導致游標切斷目前覆寫的節點（含游標恰在該節點後端邊界之型）。
  ///    若是，則產生 KeyDropContext 上下文。
  /// 2) 若產生上下文成功，則先執行 `assembler.dropKey(direction:)`，再依序嘗試：
  ///    a. `reapplyCombined`：以整節新鍵陣列做整體覆寫，若成功則早早返回 true。
  ///    b. `reapplyPerKey`：若整節覆寫失敗，則對剩下每個子鍵做單鍵覆寫，嘗試維持使用者之覆寫意圖。
  ///
  /// 其他注意事項：
  /// - 當上下文無法建立時（例如該節點非手動覆寫、節點長度與讀音不對齊、或游標並非
  ///   位於切斷節點的情況），會回退至直接呼叫 `assembler.dropKey` 的行為。
  @discardableResult
  func dropKey(direction: Assembler.TypingDirection) -> Bool {
    // 先嘗試生成手動覆寫的上下文（如果是從選字窗手動覆寫而來），
    // 若無上下文，直接讓 Homa 處理 dropKey。
    let context = KeyDropContext.getManualOverrideKeyDropContext(
      for: direction,
      from: self
    )
    guard let context else {
      guard (try? assembler.dropKey(direction: direction)) != nil else { return false }
      return true
    }
    guard (try? assembler.dropKey(direction: direction)) != nil else { return false }
    guard !context.remainingKeys.isEmpty else { return true }

    if context.reapplyCombined(to: self) {
      return true
    }
    context.reapplyPerKey(to: self)
    return true
  }

  private func makeCanonicalPair(from pair: Homa.CandidatePair) -> Homa.CandidatePair {
    makeCanonicalPair(keyArray: pair.keyArray, value: pair.value)
  }

  private func makeCanonicalPair(keyArray: [String], value: String) -> Homa.CandidatePair {
    Homa.CandidatePair(keyArray: keyArray, value: value)
  }
}

// MARK: - Components for Popup Composition Buffer (PCB) Window.

/// 組字區文字上限。
/// - Remark: 該選項僅對不支援 IMKTextInput 協定的應用有用，就不交給 PrefMgr 了。
private let compositorWidthLimit = 20

extension InputHandlerProtocol {
  /// 在爬取組字結果之前，先將即將從組字區溢出的內容遞交出去。
  ///
  /// 在理想狀況之下，組字區多長都無所謂。但是，螢幕浮動組字窗的尺寸是有限的。
  /// 於是，有必要限定組字區的長度。超過該長度的內容會在組句之前先遞交出去，
  /// 使其不再記入最大相似度估算的估算對象範圍。
  /// 用比較形象且生動卻有點噁心的解釋的話，蒼蠅一邊吃一邊屙。
  var commitOverflownComposition: String {
    guard !assembler.assembledSentence.isEmpty,
          assembler.length > compositorWidthLimit,
          let session = session,
          session.clientMitigationLevel >= 2
    else { return "" }
    // 溢出行徑與 rerank overlay 互斥。先作廢 overlay、丟棄在途結果、
    // 再用統計路徑重組句，避免把 overlay 的前綴當成可遞交文字。
    assembler.invalidateRerankOverlay()
    assembler.assemble()
    invalidateFuriousTrail() // 溢出遞交涉及組字器結構變更：狂拼 trail 失效。
    // 回頭在這裡插上對 Steam 的 Client Identifier 的要求。
    var textToCommit = ""
    while assembler.length > compositorWidthLimit {
      var delta = assembler.length - compositorWidthLimit
      let node = assembler.assembledSentence[0]
      if node.isReadingMismatched {
        delta = node.keyArray.count
        textToCommit += node.asCandidatePair.value
      } else {
        delta = min(delta, node.keyArray.count)
        textToCommit += node.asCandidatePair.value.map(\.description)[0 ..< delta].joined()
      }
      let newCursor = max(assembler.cursor - delta, 0)
      assembler.cursor = 0
      if !node.isReadingMismatched { consolidateCursorContext(with: node.asCandidatePair) }
      // 唯音不支援 Bigram，所以無須考慮前後節點「是否需要鞏固」。
      for _ in 0 ..< delta { try? assembler.dropKey(direction: .front) }
      assembler.cursor = newCursor
    }
    return textToCommit
  }

  /// 若組字器超過 PCB 上限，立即以「中間遞交」送出溢出前綴。
  ///
  /// 供固化前方讀音、就地選字、成對標點拆對等不經 `.ofInputting` 之 `textToCommit`
  /// 管線的路徑使用；同步裁切組字器並記錄 pending 前文，避免 PCB 客體上組字區超過 20 鍵。
  @discardableResult
  func commitOverflownCompositionAsIntermediateIfNeeded() -> String {
    let overflow = commitOverflownComposition
    guard !overflow.isEmpty, let session else { return overflow }
    session.commitIntermediate(text: overflow)
    return overflow
  }
}
