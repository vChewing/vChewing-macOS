// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation

// MARK: - 狂拼模式的 trail 管理與重切分 (Furious Typing Trail & Resegmentation)

/// 狂拼音節級分數查無命中時使用的地板值。
private let furiousSyllableScoreFloor: Double = -12

/// 狂拼 α 自動套用（R3-a）的「顯著勝出」門檻：頂級候選與次級候選的 log-prob 差
/// 低於此值時視為模稜兩可、不自動套用，避免誤自動。
private let kFuriousAbbreviationDominanceThreshold: Double = 3.0

/// 高亮預覽時把舊 overlay 的主段前綴與 scratch 候選結果合併。
/// 只在兩側步界對齊的共同邊界之前保留 overlay；沒有共同邊界時回 nil（退回 scratch）。
private func mergedFuriousPreviewGrams(
  overlay: Homa.CandidatePath,
  preview: [Homa.GramInPath],
  mainLength: Int
)
  -> [Homa.GramInPath]? {
  var overlayTotal = 0
  var overlayBoundaries = Set<Int>([0])
  for gram in overlay.grams {
    overlayTotal += gram.keyArray.count
    overlayBoundaries.insert(overlayTotal)
  }
  guard overlayTotal == mainLength else { return nil }
  var previewTotal = 0
  var previewBoundaries = Set<Int>([0])
  var affectedStart: Int?
  for gram in preview {
    let length = gram.keyArray.count
    if gram.isExplicit { affectedStart = previewTotal }
    previewTotal += length
    previewBoundaries.insert(previewTotal)
  }
  guard previewTotal >= mainLength else { return nil }
  let cutoff = min(affectedStart ?? mainLength, mainLength)
  let pivot = overlayBoundaries.intersection(previewBoundaries)
    .filter { $0 <= cutoff }.max() ?? 0
  guard pivot > 0 || cutoff == 0 else { return nil }

  var result = [Homa.GramInPath]()
  var cursor = 0
  for gram in overlay.grams {
    let next = cursor + gram.keyArray.count
    guard next <= pivot else { break }
    result.append(gram)
    cursor = next
  }
  guard cursor == pivot else { return nil }
  cursor = 0
  for gram in preview {
    let next = cursor + gram.keyArray.count
    if cursor >= pivot {
      result.append(gram)
    } else if next > pivot {
      return nil
    }
    cursor = next
  }
  guard cursor >= previewTotal else { return nil }
  return result
}

// MARK: - FuriousResegmentationCandidate

/// 狂拼 trail 重切的替代切分候選（P164）：已通過「桶存在性驗證＋組字器副本
/// 試算」的同音節數切分。`topReading`／`topValue` 為該切分組句時 trail 段最後
/// 節點的讀音與詞值（copilot 窗聯合重切的顯示與身分比對用）。
/// 因暫存於 `InputHandlerProtocol`（public）的屬性而需為 public 型別。
public struct FuriousResegmentationCandidate {
  let blobs: [String]
  let keyBuckets: [[String]]
  let scratchScore: Double
  let topReading: [String]
  let topValue: String
}

// MARK: - FuriousCoSegmentedOffer

/// 狂拼 copilot 窗的「trail＋注拼槽聯合重切」offer（P164）。
/// `keyArray`／`value` 為替代切分的整詞候選（組句 top-1）；`blobs` 為切分 blob
/// 序列（選取時 drop trail＋insert 音節桶＋trail 更新）；`weight` 為該候選的
/// 查詢分數（copilot 窗候選排序用）。
/// 因暫存於 `InputHandlerProtocol`（public）的屬性而需為 public 型別。
public struct FuriousCoSegmentedOffer: Sendable, Equatable {
  let keyArray: [String]
  let value: String
  let blobs: [String]
  let weight: Double
}

// MARK: - FuriousFrontApplyOutcome

/// 狂拼前方候選套用結果。
enum FuriousFrontApplyOutcome {
  /// 插入失敗（組字器未被變更）。
  case failed
  /// 插入成功但覆寫失敗（組句維持語言模型預設）。
  case inserted
  /// 插入＋覆寫皆成功。
  case overridden
}

extension InputHandlerProtocol {
  /// 狂拼模式是否有效：打字方法為注音組字且打字模式為狂拼。
  ///
  /// 這是狂拼各功能（前方預覽、copilot 候選窗、固化、重切分、就地選字等）的共用閘門；
  /// 前方特定的額外條件（游標在組字區最前端、無聲調暫存、注拼槽非空等）由
  /// `furiousFrontContext`／`hasFuriousFrontPending` 各自把守。
  /// `typingMode` 已把「狂打開關＋非磁帶＋非逐字選字＋注拼槽之鍵盤家族」打包為
  /// `.pinyinFuriousTyping`／`.zhuyinFuriousTyping` 二者之一。
  ///
  /// - Important: **雙拼（`.DualPin`）不另立狂打開關**，其狂打特性之有無一律隨**拼音側**之
  ///   狂打開關（`prefs.furiousTypingEnabled4Pinyin`）——雙拼恆屬拼音家族，`LXFacade` 之
  ///   `furiousSideEnabled` 同此口徑。否則關掉拼音狂打後，雙拼仍會開出 copilot 候選窗、
  ///   簡拼 cells 與重切分（事主實機回報）。
  public var isFuriousTypingModeEffective: Bool {
    guard currentTypingMethod == .vChewingFactory else { return false }
    switch typingMode {
    case .DualPin: return prefs.furiousTypingEnabled4Pinyin
    case .pinyinFuriousTyping, .zhuyinFuriousTyping: return true
    default: return false
    }
  }

  /// 狂打模式有效**且為拼音側**（狂拼）。
  ///
  /// - Important: 三者必須保持**拼音專屬**，故一律用本旗子而非 `isFuriousTypingModeEffective`：
  ///   ① `Typewriter_BPMFFullMatch` 之 `allowsExtendedRomajiBuffer`（該旗子只對 `romajiBuffer`
  ///   有意義）；② 同檔之 trail 記錄（trail 是拼音字母 blob）；③ `isPinyinFamilyTypingMode`
  ///   之語意（見 `InputHandler_CoreProtocol.swift`）；④ `retrievePOMSuggestions` 之容錯查詢
  ///   （讀的是拼音字母流）。
  ///
  /// - Important: **雙拼亦不屬本旗子**（`.DualPin` 僅收於 `isFuriousTypingModeEffective`），
  ///   而係 `isFuriousTypingModeEffective` 與拼音專屬諸義之**交集外**的一員：
  ///   ① 雙拼之按鍵不是逐鍵累積之字母流，`allowsExtendedRomajiBuffer` 對其無義，且其組音區
  ///   之字母流係**整段寫入**（`replacePinyinBuffer`），不需尾端續接；
  ///   ② 雙拼無 trail（trail 之語義為「同一音節之續打字母」，雙拼之音節恆為兩鍵、不成 trail）；
  ///   ③ `isPinyinFamilyTypingMode` 讀的是 `composer.isPinyinMode`，與本旗子無涉；
  ///   ④ **空白鍵之語義**：拼音側之空白鍵為「無調確認組字」（`shouldUseToneInsensitivePinyinLookup`），
  ///   而本旗子一旦成立即令 `InputHandler_TriageInput` 之空白鍵改走「固化前方讀音（只插聲調桶）」
  ///   —— 那會令雙拼使用者按下空白鍵時得到無調桶、而非其所鍵詞幹之確認組字。故雙拼不收取本旗子。
  public var isPinyinFuriousTypingModeEffective: Bool {
    currentTypingMethod == .vChewingFactory && typingMode == .pinyinFuriousTyping
  }

  /// 狂打模式有效**且為注音側**（注音狂打）。
  ///
  /// - Note: 本旗子與其兩個同族（上方之通用閘、拼音閘）**同址自 P261 起**。它先前寄居於
  ///   `Typewriter/` 內與其唯一消費者（自動切音節判準）同檔；判準遷入 `Tekkon` 之後，
  ///   本旗子隨之歸位——它**消費 `typingMode`**，是 Handler 側之模式真值，不是打字機之物。
  ///
  /// - Important: 本旗子是**注音側「連續注音」各狂打特性之閘門**（自動切音節、簡拼 cells、
  ///   前方固化），故一律用本旗子而非 `isFuriousCopilotEligible`。**中英混合輸入回退啟用時
  ///   本旗子恆為假**（P273）：彼時 ASCII 按鍵由回退之打字機接管、讀音逐鍵累積於其緩衝區，
  ///   而自動切音節與前方固化皆會把該緩衝區提早固化 ⇒ 與回退「先吸收、整段不成立才回退」
  ///   之語義相衝。此際之狂打只及於**讀音素材之消費**（copilot 候選窗、前方預覽）。
  public var isZhuyinFuriousTypingModeEffective: Bool {
    isFuriousTypingModeEffective && !composer.isPinyinMode
      && !mixedAlnumZhuyinFuriousInEffect
  }

  /// copilot 候選窗與前方預覽是否成立——即「狂打之讀音素材確實存在」之閘門。
  ///
  /// - Important: 兩條來源**互斥**（依按鍵之接管者分流）：
  ///   ① **純狂打**（`isFuriousTypingModeEffective`）：素材為注拼槽之未完成拼裝
  ///      （拼音側 `romajiBuffer`、注音側當前音節）；
  ///   ② **中英混合輸入回退**（`mixedAlnumZhuyinFuriousInEffect`）：素材為混打之 ASCII
  ///      緩衝區——它本即「當前注音排列可覆蓋之 ASCII 序列，尚待辨識為英文抑或注音」，
  ///      故與注拼槽之未完成音節是同一個東西的兩種住處。
  ///   兩者不得同時成立：回退啟用時 `handleComposition` 一律派給
  ///   `MixedAlphanumericalTypewriter`，`typingMode` 之狂打值於該情境只承載「素材之語意」。
  public var isFuriousCopilotEligible: Bool {
    isFuriousTypingModeEffective || mixedAlnumZhuyinFuriousInEffect
  }

  /// 狂打模式有效時，注拼槽內尚未固化之讀音素材（copilot 窗頂部 pane 之資料源）。
  ///
  /// 兩側之素材形態不同：拼音側為可跨音節之字母流（`romajiBuffer`）；注音側為當前
  /// 未完成之音節原字串（一鍵一符號，無跨音節字母流可言，故直接取注拼槽之組字結果）。
  /// 註：若注拼槽內只有聲調、尚無任何聲介韻，則「非空」但無讀音可示 —— 本屬性一律回
  /// `nil`，此即「未完成讀音素材」之唯一判準（見 `hasFuriousFrontPending`）。
  ///
  /// - Important: **素材之住處與量測分離**（P273）：素材可以住在注拼槽（純狂打），也可以
  ///   住在混打之 ASCII 緩衝區（中英混合輸入回退 ＋ 注音狂打）——後者之量測即
  ///   `mixedAlnumPendingReading`（它讀緩衝區，因為該情境下注拼槽只是緩衝區之投影、
  ///   且該投影可能已被打字機清空）。故本屬性先問「素材住哪裡」，再交該處量測。
  public var furiousFrontUnfinishedReading: String? {
    guard isFuriousCopilotEligible else { return nil }
    if mixedAlnumZhuyinFuriousInEffect { return mixedAlnumPendingReading }
    switch typingMode {
    case .DualPin:
      // 雙拼之組音區與拼音鍵盤同構（`romajiBuffer` 即其詞幹）；惟**首鍵即成讀音**——雙拼之音節
      // 恆為兩鍵，故半截之碼（首鍵）即「未完成之讀音」，只是其素材住翻譯狀態機
      // （`translator.pendingFirstKey`）而非注拼槽。該鍵所能開啟之諸詞幹已足以開出 copilot 窗
      // （見 `furiousFrontContext` 之雙拼首鍵分支、與 `dualpinPendingDisplayText`）。
      // 拼音專屬之旗子（`isPinyinFuriousTypingModeEffective`）另司空白鍵與 trail，此處不涉。
      let romaji = composer.romajiBuffer
      return romaji.isEmpty ? dualpinPendingDisplayText : romaji
    case .pinyinFuriousTyping:
      // 拼音側無「首鍵即成讀音」之義：空之字母流即無讀音可示。
      let romaji = composer.romajiBuffer
      return romaji.isEmpty ? nil : romaji
    case .zhuyinFuriousTyping:
      // 「非空」不足以代表「有讀音可示」：只有聲調時注拼槽非空、但無聲介韻可言。
      guard composer.isPronounceable else { return nil }
      let zhuyin = composer.getComposition(isHanyuPinyin: false)
      return zhuyin.isEmpty ? nil : zhuyin
    default:
      return nil
    }
  }

  /// 選字窗頂部 pane 之「未完成讀音」顯示字串（`unfinishedReading` 之資料源）。
  ///
  /// - Important: **顯示與判準分離**——`furiousFrontUnfinishedReading` 是「讀音素材」本身，
  ///   另有讀音桶生成與語言模型查詢在消費；本屬性只為窗頂 pane 而設。兩者不得互換，
  ///   否則顯示用之原文會滲進查詢。
  /// - Note: **中英混合輸入回退與注音狂打並存**時（`mixedAlnumZhuyinFuriousInEffect`），
  ///   素材住在混打之 ASCII 緩衝區，而該緩衝之原文在此之前無從於窗頂顯現（該處只顯示
  ///   消化後之讀音）⇒ 本屬性於該情境顯示「原文 → 消化後之讀音」，俾使用者看得見自己
  ///   敲下了哪些鍵。
  /// - Note: **「拼音並擊（組字區內顯示漢語拼音）」啟用時，注音素材改以漢語拼音呈現**
  ///   （與組字區讀音欄**逐字同式**：數字標調附於尾端、`ü` 作 `v`、無調者不附）
  ///   ——窗頂 pane 與組字區之讀音欄同語義：兩者不得一處注音、一處拼音，亦不得兩式拼音並陳。
  ///   該 pane 恆以橫排繪製，故**不問呈現方向**（Tooltip 另問，見 `convertReadingForTooltip`）。
  ///   拼音素材（romaji 字母流）本即拼音，原樣轉發；磁帶模式亦原樣。
  public var furiousFrontUnfinishedReadingForDisplay: String? {
    guard let reading = furiousFrontUnfinishedReading else { return nil }
    // 雙拼之首鍵：素材係半截之碼（音節未定、無單一讀音可示），故窗頂 pane 改示
    // 「原始碼 → 該鍵於首鍵之位之意義」（聲母，或零聲母政策所定之韻母首字元）；
    // 前綴詞幹之窮舉太寬、次鍵之韻母又非其義，皆不可用。
    if typingMode == .DualPin, composer.romajiBuffer.isEmpty,
       let paneText = dualpinPendingFirstKeyPaneText {
      return paneText
    }
    let displayed = IMEStateParsed.convertReadingForHanyuPinyinDisplay(
      reading,
      isHanyuPinyin: !composer.isPinyinMode
        && !prefs.cassetteEnabled
        && prefs.showHanyuPinyinInCompositionBuffer
    )
    guard mixedAlnumZhuyinFuriousInEffect else { return displayed }
    let raw = mixedAlphanumericalBuffer
    // 素材住緩衝區者，其成立之必要條件即緩衝非空；此處僅為免於顯示出空原文。
    guard !raw.isEmpty else { return displayed }
    return "\(raw) → \(displayed)"
  }

  /// 狂打模式有效且注拼槽尚有未固化之讀音素材（前方待確認讀音）。
  ///
  /// - Important: 本旗子即「`furiousFrontUnfinishedReading != nil`」——二者共用同一判準，
  ///   以免出現「旗子說有、顯示源說沒有」之狀態（copilot 窗開了卻無讀音可示）。
  ///   P255 之前本旗子為拼音專屬之 `!romajiBuffer.isEmpty`；注音狂打接入 copilot 窗時
  ///   改為依 `typingMode` 分流，並收斂為此單一判準。
  ///   **P273 起「素材之住處」不再限於注拼槽**：中英混合輸入回退啟用時，素材住在混打之
  ///   ASCII 緩衝區（該緩衝區已被投影進注拼槽，故量測處不變）。使用者可見之義為
  ///   「前方有一個待確認之讀音」，與它住在哪裡無涉。
  ///   **2026-10-14（事主裁定）起雙拼之首鍵亦屬之**：雙拼之音節恆為兩鍵，故首鍵（半截之碼）
  ///   即「未完成之讀音」，copilot 窗於該拍即成立、Shift+選字鍵亦可提前選字
  ///   （見 `furiousFrontUnfinishedReading` 之 `.DualPin` 臂）。
  public var hasFuriousFrontPending: Bool { furiousFrontUnfinishedReading != nil }

  /// 狂打模式之前方讀音素材是否已全數結算入 main assembler（非狂打模式恆真）。
  /// 未結算時，main assembler 僅反映前綴，不可作為 DOTF rerank 的快照或套用對象。
  public var isFuriousFrontReadingSettledForRerank: Bool {
    !isFuriousCopilotEligible || (!hasFuriousFrontPending && isComposerOrCalligrapherEmpty)
  }

  /// 狂打 copilot 窗顯示中，Shift＋選字鍵就地選字（提前確認前方讀音）。
  ///
  /// 注音側與雙拼側**共用同一份判準**：該鍵須確為選字鍵（與 `handleCandidate` 之
  /// `checkSelectionKey` 同語義），否則 Shift＋方向鍵／Shift＋字母會誤入
  /// `handleCandidate` 之取消選字分支、造成重 triage 之無限遞迴
  /// （注拼槽未動、候選恆在，事件反覆回到路由器）。
  ///
  /// - Note: 雙拼側**必須**經本處受理：雙拼之按鍵一律由 `InputHandler_HandleComposition`
  ///   直接分派給 `DualpinTypewriter`，`BPMFFullMatchTypewriter` 之同名前置判斷於該路徑
  ///   不復見——若不在雙拼側另設本處，Shift＋選字鍵會先被雙拼之「非碼鍵」分支作廢待配首鍵、
  ///   再落入 BPMF 之符號輸入（實測：雙拼首鍵之拍按 Shift+1 會插入「！」）。
  /// - Returns: 是否已消費本鍵。
  func handleFuriousShiftCandidateSelectionIfNeeded(_ input: some InputSignalProtocol) -> Bool {
    guard let session = session else { return false }
    guard input.isShiftHeld, hasFuriousFrontPending,
          session.state.type == .ofInputting, !session.state.candidates.isEmpty
    else { return false }
    let selectionKeyMatched = input.inputTextIgnoringModifiers.map {
      session.selectionKeys.lowercased().contains($0.lowercased())
    } ?? false
    guard selectionKeyMatched else { return false }
    return handleCandidate(input: input, ignoringModifiers: true)
  }

  /// 注音狂打：**標準選字窗**用之簡拼整詞候選。
  ///
  /// copilot 窗顯示期間，使用者以「會叫出選字窗」之鍵（方向鍵／翻頁鍵等）固化前方讀音之後，
  /// 焦點即交棒給標準選字窗；彼時組字器內只有**單注音格鍵**（含固化後之聲調變體桶），而該窗
  /// 之候選係由組字器既成節點推得（`assembler.fetchCandidates`）⇒ 皆為 full match 之檢索結果
  /// （多為注音文回聲條目），整詞候選遂消失。本屬性以與 copilot 窗同源之簡拼查詢（逐位置
  /// 前綴＝partial 語義）補上該批候選，供標準窗併入（見 `generateArrayOfCandidates`）。
  ///
  /// - Important: 此舉**不**動 `config.partialMatchEnabled`——該旗標是全域查詢閘、含組字器之
  ///   `gramQuerier`，一開即令 DP 採納「keyArray ≠ 所敲鍵」之元圖而改寫鍵鏈（實測：鍵入
  ///   ㄍㄋㄋ 之際即顯示成「狗男女年」）。故 partial 語義只施用於**候選清單**、不施於組字。
  var furiousZhuyinAbbreviationCandidatesForStandardWindow: [Homa.CandidatePair] {
    guard isZhuyinFuriousTypingModeEffective else { return [] }
    guard let cells = furiousZhuyinAbbreviationCells else { return [] }
    return currentLM.lxQuerier.abbreviatedWordCandidates(keysChopped: cells)
      .map { .init(keyArray: $0.keyArray, value: $0.current) }
  }

  /// 清空狂拼 trail。
  ///
  /// 任何使用者顯式干涉（選字、輪替、游標離開組字區最前端、手動確認讀音等）
  /// 之後都必須讓 trail 失效，否則重切分可能動到使用者確認過的內容。
  /// **本函式為 trail 之唯一清除出口**（`FuriousTypingConfig.resetTrail()`）。
  func invalidateFuriousTrail() {
    furiousConfig.resetTrail()
  }

  /// 狂打簡拼用之「單注音格」判讀：該鍵是否代表**一個**注音位置，若是則回其格文本。
  ///
  /// 兩種形態：① 單注音鍵（非 `isMultiple`、值為單一注音符號）；② **聲調變體桶**——固化
  /// 前方待確認音節時所插入之 `.multipleKeys`（其值恰為同一單符號之各聲調變體），在狂打
  /// 語義下即「已固化之單注音」，故同視為一格（格文本取無調形態）。
  /// 後者為 P265 所補：copilot 交棒至標準選字窗之後，使用者所敲之單注音鏈尾端即此桶。
  /// 因兩檔案（本檔與 `InputHandler_HandleStates.swift`）之簡拼路徑共用，故不設為 `private`。
  func phonabetCellText(ofKey key: Homa.PossibleKey) -> String? {
    if !key.isMultiple {
      return key.first.count == 1 ? key.first : nil
    }
    guard let toneless = key.allValues.first(where: { $0.count == 1 }),
          key.allValues == Tekkon.makeToneInsensitiveVariants(of: toneless) else { return nil }
    return toneless
  }

  /// 從 trail 尾端移除給定數量的拼音字母 blob。
  ///
  /// 用於「注拼槽為空時以 BackSpace 刪除組字器尾鍵」的場合：
  /// 被刪除的鍵必然是 trail 所對應的尾鍵，因此精確同步、而非全清。
  /// - Parameter count: 欲移除的筆數（預設 1）；超過 trail 長度時全部移除。
  func popFuriousTrail(_ count: Int = 1) {
    guard count > 0, !furiousTrail.isEmpty else { return }
    furiousTrail.removeLast(Swift.min(count, furiousTrail.count))
  }

  /// 狂拼模式的前方固化：把注拼槽的投機讀音固化進組字器（投機→實體）。
  ///
  /// 由「可能叫出選字窗」的觸發鍵（Space／翻頁／候選導航方向鍵）在 triage 早段觸發：
  /// 只把前方聲調桶插入組字器、**不覆寫**——保留 LM 重切分自由度，
  /// 使後續音節可自動合併成長詞（如「xi 空白鍵 an 空白鍵」→「西安」），
  /// 最後清空注拼槽。
  /// 聲調桶鍵保留 ⇒ 隨後開出的選字窗仍陳列其他 tone-fuzzy（全調）候選；顯示則由
  /// 真組字器組句決定（與 copilot 預覽同源：copilot 與真組字器使用同一 LM 與同一組
  /// keys，單音節顯示必然一致）。
  /// 完整音節固化後 trail 累積該拼音 blob，供語言模型引導的重切分使用；不完整前綴
  /// （如「z」）固化後 trail 失效（無法作為合法切分素材）。
  /// α 路徑（R2-α）：注拼槽整段無法展開成單一音節桶（如「xqr」→「星期日」）時，
  /// 改以整詞簡拼候選之首的「實際讀音」單鍵插入組字器（同樣不覆寫、保留 LM 重切分
  /// 自由度），簡拼前綴非完整音節故 trail 失效——固化語義與單音節前綴一致。
  /// 失敗時靜默退回、不主動 switchState（後續正常流程會生成新狀態）。
  ///
  /// - Note: **注音狂打之簡拼格鏈**（P266）：若窗內之整詞簡拼候選之首恰對齊整條簡拼格鏈
  ///   （見 `solidifyZhuyinAbbreviationCells`），則固化時改以**該詞之讀音**取代該批單注音
  ///   格鍵（同樣不覆寫）——與拼音 α 之固化同構。否則交棒後組字器只剩單注音格鍵，其節點
  ///   僅有注音文回聲條目可選 ⇒ 組字區之顯示會由 copilot 之預覽退回讀音原文（實測：ㄎㄐㄐ
  ///   之窗內雖有「科技獎」，顯示卻為「ㄎㄐㄐ」）。窗層之補救
  ///   （`furiousZhuyinAbbreviationCandidatesForStandardWindow`）只能補候選、改不了組句結果，
  ///   故須在此就鍵鏈層處理。
  /// - Note: **中英混合輸入回退之讀音素材**（P273）：素材住混打緩衝區，故固化成功後除清空
  ///   注拼槽外、**尚須清空該緩衝區**——否則同一批 ASCII 會在其後被當英文再遞交一次。
  ///   本情境下 `furiousZhuyinAbbreviationCells` 恆為 `nil`（簡拼屬「連續注音」語義，於
  ///   回退下封印），故固化語義與純狂打之完整音節一致：只插讀音桶、不覆寫。
  /// - Returns: 本拍是否確實被固化所消費（`true` ⇒ 呼叫端應整拍結束、不再續走分診；
  ///   `false` ⇒ 本鍵仍屬呼叫端，例如 α 路徑查無候選）。**拼音側與中英混打側之「已消費」
  ///   語義不同**：前者之判準為「注拼槽是否仍有未完成讀音」，後者為「混打緩衝是否已清空」
  ///   ——後者之素材住緩衝區，而 `hasFuriousFrontPending` 讀的正是該緩衝，故固化後仍為真。
  @discardableResult
  func solidifyFuriousFrontReading() -> Bool {
    // ★ P309：雙拼之待配首鍵亦屬「未完成之讀音」——雙拼之音節恆為兩鍵，故半截之碼即拼音側
    // 「未完成前綴」之同構物，其桶即「該首鍵所能開啟之諸詞幹之諸讀音」
    // （`dualpinPendingPrefixReadingKeys`：已依碼序去重，規模與拼音之未完成前綴同級）。
    // 故本函式對雙拼**不再讓位**：非碼鍵之處置一律比照非雙拼之拼音（事主 2026-10-14 裁定
    // 「雙拼的非碼鍵全部按照漢語拼音（非雙拼）的處理方式」），於本處先結算、再由呼叫端落本鍵。
    // 素材住翻譯狀態機而非注拼槽，故固化成功後須連帶消費之（見本函式末）。
    guard let furiousContext = furiousFrontContext else {
      let succeeded = solidifyAbbreviatedFrontReading()
      if succeeded { commitOverflownCompositionAsIntermediateIfNeeded() }
      return succeeded
    }
    let bucket = furiousContext.bucket
    let isPinyin = composer.isPinyinMode
    let romaji = composer.romajiBuffer
    // 中英混合輸入回退：讀音素材住在混打緩衝區、固化時須一併消費之。
    // 不消費則「讀音已成為組字器內的節點」與「緩衝區仍留著同一批 ASCII」並存，
    // 其後任何遞交路徑都會把該批 ASCII 當英文再遞交一次（重複輸入）。
    let isMixedAlnumReading = mixedAlnumZhuyinFuriousInEffect
    // 完整音節與否須在清空注拼槽之前判定（重切分 trail 不變量所需）。
    // 注音側不寫 trail（§8.6 之 IH163），故整段 trail bookkeeping 為拼音專屬。
    let isCompleteSyllable = isPinyin && composer.parser.mapZhuyinPinyin?[romaji] != nil
    // 注音狂打之簡拼格鏈（P266）：以 copilot 之猜測讀音取代格鍵（失敗則照舊插桶）。
    if !isPinyin, solidifyZhuyinAbbreviationCells() {
      composer.clear()
      furiousHighlightOverride = nil // 高亮覆寫僅供當拍消費。
      retrievePOMSuggestions(apply: true)
      commitOverflownCompositionAsIntermediateIfNeeded()
      return true
    }
    guard (try? assembler.insertKeyPreservingRerankOverlay(bucket)) != nil else { return false }
    composer.clear()
    // ★ P309：雙拼之未完成素材住翻譯狀態機（非注拼槽）⇒ 固化成功即須連帶消費之。
    // 不消費則該半截之碼仍待配，下一個碼鍵會被當成「首鍵」而非「次鍵」，與已固化之讀音重複入庫。
    if typingMode == .DualPin { dualpinFlushPending() }
    if isMixedAlnumReading { mixedAlnumConfig.resetContent() }
    furiousHighlightOverride = nil // 高亮覆寫僅供當拍消費。
    if isPinyin {
      if isCompleteSyllable {
        furiousTrail.append(romaji)
        // 注意：此處不做重切分——單音節 trail（如「xian」）在打字中途即被拆開會
        // 誤傷「先生」類的後續多音節組句（「xian 空白鍵 sheng」應為「先生」而非
        // 「西 安 生」）。重切分僅由 auto-chop 提交路徑觸發、且 trail 至少兩段時
        // 才執行（見 `resegmentFuriousTrailIfNeeded`）。
      } else {
        invalidateFuriousTrail()
      }
    }
    retrievePOMSuggestions(apply: true)
    commitOverflownCompositionAsIntermediateIfNeeded()
    return true
  }

  /// 注音狂打之交棒（P266）：把組字器尾端之簡拼格鏈換成整詞候選之讀音。
  ///
  /// - Important: 適用條件（全部成立才動作）：① 組字器尾端存在已提交之單注音格鍵；② 簡拼
  ///   查詢有候選（其序即名次）且其首選之讀音數為「格鏈鍵數 ＋ 1」
  ///   （末格即注拼槽之待確認音節）；③ 該批格鍵逐位為該詞讀音之起頭（簡拼語義）。
  ///   動作內容：drop 該批格鍵、再以單鍵序列插入該詞之讀音——**不覆寫**，保留 LM 重切分自由度
  ///   （與拼音 α 之固化語義一致）。
  ///
  /// - Note: 此處**不能**改用 copilot 之橫跨節點：簡拼格鏈為單注音鍵，詞條讀音為完整音節，
  ///   兩者不同源 ⇒ 組字器之查詢（full match）看不到該詞、DP 自然組不出「科技獎」而只組出回聲
  ///   原文（實測：`crossingPair == nil`、`preview == "ㄐ"`）。故本路徑與拼音 α 同構：直接以
  ///   **簡拼查詢之結果**入庫。
  /// - Returns: 是否已處理（false＝交由呼叫端照舊只插聲調桶）。
  private func solidifyZhuyinAbbreviationCells() -> Bool {
    guard let cells = furiousZhuyinAbbreviationCells else { return false }
    // 取查詢之首＝copilot 窗之首選（`abbreviatedWordCandidates` 已按分數降冪）。
    guard let topCandidate = currentLM.lxQuerier.abbreviatedWordCandidates(keysChopped: cells).first,
          !topCandidate.current.isEmpty
    else { return false }
    let wordPair: CandidateInState = (keyArray: topCandidate.keyArray, value: topCandidate.current)
    var cellKeys: [String] = []
    for key in assembler.keys.reversed() {
      guard cellKeys.count < Self.maxZhuyinAbbreviationCells - 1 else { break }
      guard let cell = phonabetCellText(ofKey: key) else { break }
      cellKeys.insert(cell, at: 0)
    }
    guard !cellKeys.isEmpty,
          wordPair.keyArray.count == cellKeys.count + 1,
          zip(cellKeys, wordPair.keyArray).allSatisfy({ $1.hasPrefix($0) })
    else { return false }
    let cellKeysToDrop = cellKeys.count
    var dropped = 0
    while dropped < cellKeysToDrop, (try? assembler.dropKey(direction: .rear)) != nil {
      dropped += 1
    }
    guard dropped == cellKeysToDrop else {
      // 失敗防禦：把已 drop 之格鍵補回（單鍵序列），維持原狀。
      _ = (try? assembler.insertKeys(cellKeys.dropLast(dropped).map { .singleKey($0) }))
      return false
    }
    guard (try? assembler.insertKeys(wordPair.keyArray.map { .singleKey($0) })) != nil else {
      _ = (try? assembler.insertKeys(cellKeys.map { .singleKey($0) }))
      return false
    }
    return true
  }

  /// 狂拼 α 路徑（R2-α）的前方固化：把整詞簡拼候選之**分數最高者**的實際讀音以單鍵插入組字器。
  ///
  /// 對應單音節前綴的「只插讀音、不覆寫」語義；查無候選時靜默退回（注拼槽保留，
  /// 由呼叫端依 `hasFuriousFrontPending` 決定是否直接消費觸發鍵）。
  /// - Important: 名次一律**按分數取**，非清單之第一筆——本查詢之呈現順序係分區制
  ///   （原廠命中先、其後使用者片語命中），清單序≠分數序；取清單首筆即會令分數更高之
  ///   使用者片語候選（如其讀音互異）永遠無法經空白鍵／Tab 浮現。
  @discardableResult
  private func solidifyAbbreviatedFrontReading() -> Bool {
    guard let cells = furiousAbbreviatedCells else { return false }
    let romaji = composer.romajiBuffer
    guard !romaji.isEmpty else { return false }
    guard let topCandidate = currentLM.lxQuerier.abbreviatedWordCandidates(keysChopped: cells)
      .max(by: { $0.probability < $1.probability }) else { return false }
    let readings = topCandidate.keyArray
    guard !readings.isEmpty else { return false }
    do {
      for reading in readings {
        try assembler.insertKeyPreservingRerankOverlay(reading)
      }
    } catch {
      return false
    }
    composer.replacePinyinBuffer(with: "")
    furiousHighlightOverride = nil // 高亮覆寫僅供當拍消費。
    invalidateFuriousTrail() // 簡拼前綴非完整音節：trail 失效（同「z」政策）。
    return true
  }

  /// 狂拼 α 路徑（R3-a）的自動套用：注拼槽整段（含本拍字元）無法展開成完整音節
  /// 序列、但整詞簡拼查詢有「明確勝出」的頂級候選時，自動把其實際讀音以單鍵序列
  /// 插入組字器——使「ysxb」類輸入全程自動出整詞「野獸先輩」、不必等使用者
  /// Shift+選字鍵確認。
  ///
  /// 明確勝出條件（避免誤自動）：
  /// 1) 頂級候選的讀音數與簡拼段數一致（整詞完全匹配）——簡拼查詢端已保證候選**不長於**
  ///    格數，本條件補足「不短於格數」之要求：前綴殘缺者若被自動套用，尾段字母會隨
  ///    注拼槽之清空而失落；
  /// 2) 無其他候選（唯一匹配），或頂級候選分數顯著高於次級（log-prob 差 ≥ 3.0，
  ///    即「一世雄霸」類近分競爭者不得自動套用）。
  /// 套用語義與 `solidifyAbbreviatedFrontReading` 一致：不覆寫、保留 LM 重切分自由度、
  /// 清空注拼槽、trail 失效（簡拼前綴非完整音節）。自動套用為「最佳猜測」、非使用者
  /// 顯式選字，故不觸發 POM 觀察；「模稜兩可不得自動」由上述條件 2 把守。
  /// - Parameter inputText: 本拍正在處理的拼音字元（尚未送入注拼槽）——cells 計算
  ///   須涵蓋之，否則最後一鍵永遠不被納入簡拼整詞判定。
  /// - Returns: 是否已自動套用（true＝本拍已被消費，呼叫端不再把按鍵送入注拼槽）。
  ///
  /// - Important: **拼音專屬**（P319）——cells 由拼音字母流推得，而注音側之字母流只是聲介韻之
  ///   拼音投影（且刪鍵後不回寫，見 `furiousAbbreviatedCells`），故注音側不得自動套用：
  ///   注音側之簡拼對位（`furiousZhuyinAbbreviationCells`）僅供候選陳列、從不自動套用。
  @discardableResult
  func autoApplyFuriousAbbreviationIfClearWinner(appending inputText: String) -> Bool {
    guard isFuriousTypingModeEffective, isPinyinFamilyTypingMode else { return false }
    guard composer.intonation.isEmpty else { return false }
    guard assembler.isCursorAtAssemblerEdge(direction: .front) else { return false }
    let romaji = composer.romajiBuffer + inputText
    guard !romaji.isEmpty else { return false }
    guard let cells = furiousAbbreviatedCells(romaji: romaji) else { return false }
    // 按分數降冪排名後再取頂級與次級——本查詢之呈現順序係分區制（原廠命中先、其後使用者
    // 片語命中），清單序≠分數序；「次級」於規範中之語義為分數上之次高者。
    let grams = currentLM.lxQuerier.abbreviatedWordCandidates(keysChopped: cells)
      .sorted { $0.probability > $1.probability }
    guard let top = grams.first, !top.current.isEmpty else { return false }
    // 條件 1：整詞完全匹配（讀音數與簡拼段數一致）——查詢端已保證不長於格數，
    // 此處攔截「前綴殘缺」（短於格數）之自動套用。
    guard top.keyArray.count == cells.count else { return false }
    // 條件 1′（P266）：**控頻覆寫之配對**（使用辭典與原廠同值同音）不得觸發自動套用。
    // 控頻係使用者為「候選陳列排序」所設之權重偏好，不足以作為「輸入明確」之證據；若不設此閘，
    // 一經控頻之詞即會在鍵入其簡拼時被靜默套用、連 copilot 窗都不出現（實錄：kjj ⇒ 科技獎）。
    // 使用者**專有**之詞（原廠無此配對）不受此限。
    guard !currentLM.isFrequencyControlledPair(
      (keyArray: top.keyArray, value: top.current)
    ) else { return false }
    // 條件 2：唯一匹配或顯著勝出（`grams` 已按分數降冪 ⇒ 次級即其第二筆）。若改以清單位置
    // 取次級（即分區制之原序），則被降頻之原廠條目居次、真正之近分競爭者反居其後時，
    // 會誤判「明確勝出」而把該拍逕行消費。
    if let runnerUp = grams.dropFirst().first {
      guard top.probability - runnerUp.probability >= kFuriousAbbreviationDominanceThreshold else {
        return false
      }
    }
    // 套用：以實際讀音單鍵序列插入組字器（不覆寫）。
    guard (try? assembler.insertKeys(top.keyArray.map { .singleKey($0) })) != nil else { return false }
    composer.replacePinyinBuffer(with: "")
    furiousHighlightOverride = nil // 高亮覆寫僅供當拍消費。
    invalidateFuriousTrail() // 簡拼前綴非完整音節：trail 失效（同「z」政策）。
    let textToCommit = commitOverflownComposition
    var inputting = generateStateOfInputting()
    inputting.textToCommit = textToCommit
    session?.switchState(inputting)
    return true
  }

  /// 將前方候選套用至給定的組字器實例（真實確認與高亮預覽共用）。
  ///
  /// 四路徑判定順序（互不誤判）：
  /// 1) 置頂無橫跨：keyArray 即前方桶本身（count ≥ 2，但首讀音隸屬提交鍵桶會造成
  ///    泛化判定誤判，故先行排除）。
  /// 2) 跨邊界：候選的「前 n-1 個讀音」逐位隸屬組字器「最後 n-1 個提交鍵」的讀音桶
  ///    （n = keyArray.count ≥ 2），結構性判定候選橫跨最後 n-1 個提交鍵＋前方。
  /// 3) 首段重合：候選的「前 k 段讀音」（k ≥ 1、k < n）逐位隸屬組字器「最後一鍵」的
  ///    讀音桶——單一尾鍵即可承接（如「他媽的」[ㄊㄚ,ㄇㄚ,ㄉㄜ˙] 與尾鍵「他」ㄊㄚ 桶
  ///    的 k=1 重合；組字器鍵數不足 span 時跨邊界無法成立、由本路徑接手）。
  /// 4) 前方單音節 grams：keyArray.count == 1，前三者皆不成立。
  /// 套用：跨邊界僅插入前方讀音（單鍵）並覆寫 anchor-(n-1) 起的 n 鍵 span；首段重合
  /// 僅插入重合段之後的讀音（單鍵）並覆寫 anchor-1 起的 n 鍵 span（重合讀音全部落於
  /// 最後一鍵）；其餘沿用既有語義（置頂無橫跨＝讀音桶單一位置多讀音，否則逐讀音單鍵）
  /// 並覆寫 anchor 起的 span。
  /// 覆寫為 `.withSpecified`＋`isExplicitlyOverridden`；`perceptionHandler` 僅在覆寫成功時
  /// 被呼叫，供「使用者顯式選字」的確認路徑（Shift+選字鍵／滑鼠點選）收集 POM 觀察。
  /// Enter 直遞／高亮預覽不傳入——copilot 未經使用者逐字確認的最佳猜測
  /// 不應寫入漸退記憶模組（否則記憶的短詞會綁架長詞的組句，如「是嗎」綁架
  /// 「是媽媽」→「是嗎嗎」）。空白鍵固化自同日起不再走本函式
  /// （只插聲調桶、不覆寫，保留重切分自由度）。
  /// - Parameter preservingFuzzyKeys: 為 true 時一律插入整組聲調桶（保留 tone-fuzzy
  ///   候選窗），僅以覆寫釘住顯示——用於空白鍵固化的「模擬選字窗選字」路徑。
  /// - Parameter appendsPendingAbbreviation: 為 true 時，候選之讀音**整段**代表注拼槽內
  ///   待確認之多音節簡拼素材（`furiousContext == nil` 之 R2-α 路徑）⇒ 一律接在組字器
  ///   尾端、覆寫該段，**不**參與跨邊界／首段重合之判定。此二判定係為「候選橫跨已提交鍵」
  ///   而設；簡拼素材仍全程住注拼槽、尚未進入組字器，故對它作該判定即可能把候選首段
  ///   誤併入上一個已提交之鍵，亦會觸發 P169 之段數上限（其「1」係單一前方音節之語義）
  ///   而靜默退回（實測：`tasll` 之 Shift+2／Shift+3 無反應）。
  @discardableResult
  func applyFuriousFrontCandidate(
    _ candidate: CandidateInState,
    to targetAssembler: Homa.Assembler,
    bucket: [String],
    preservingFuzzyKeys: Bool = false,
    appendsPendingAbbreviation: Bool = false,
    perceptionHandler: ((Homa.PerceptionIntel) -> ())? = nil
  )
    -> FuriousFrontApplyOutcome {
    guard !candidate.value.isEmpty else { return .failed }
    // R2-α 簡拼整詞：待確認素材（注拼槽之多音節字母流）尚未進入組字器，故候選之讀音
    // 全部都是新位置 ⇒ 逐讀音接在游標後、再覆寫該 span。此路徑必須先於跨邊界與 P169
    // 之段數上限——後兩者以「前方只有一個音節」為前提。
    if appendsPendingAbbreviation {
      let anchor = targetAssembler.cursor
      let keysToInsert = candidate.keyArray.map { Homa.PossibleKey.singleKey($0) }
      guard !keysToInsert.isEmpty,
            (try? targetAssembler.insertKeys(keysToInsert)) != nil else { return .failed }
      let success = (try? targetAssembler.overrideCandidate(
        .init(keyArray: candidate.keyArray, value: candidate.value),
        at: anchor,
        type: .withSpecified,
        isExplicitlyOverridden: true,
        enforceRetokenization: true,
        perceptionHandler: perceptionHandler
      )) != nil
      return success ? .overridden : .inserted
    }
    let isBucketPinned = candidate.keyArray == bucket
    var isCrossBoundary = false
    var crossBoundarySpan = 0
    if !isBucketPinned, candidate.keyArray.count >= 2 {
      let span = candidate.keyArray.count - 1
      if targetAssembler.keys.count >= span {
        isCrossBoundary = (0 ..< span).allSatisfy { i in
          targetAssembler.keys[targetAssembler.keys.count - span + i]
            .allValues.contains(candidate.keyArray[i])
        }
        if isCrossBoundary { crossBoundarySpan = span }
      }
    }
    // 首段重合（P165）：候選的「前 k 段讀音」逐位隸屬組字器「最後一鍵」的讀音桶
    // （k ≥ 1 且 k < keyArray.count）。與 isCrossBoundary 互斥：後者需「最後 n-1 鍵」
    // 逐位承接前 n-1 段讀音、組字器鍵數不足 span 時不成立；本路徑僅以單一尾鍵承接。
    // 例：「他媽的」[ㄊㄚ,ㄇㄚ,ㄉㄜ˙] 與尾鍵「他」ㄊㄚ 桶 k=1 重合——若全段插入會
    // 複製「他」→「他他媽的」，本路徑只插入重合段之後的 [ㄇㄚ,ㄉㄜ˙] 再覆寫全詞。
    // 收斂（P169）：k 恆為 1——僅當候選首段 ∈ 尾鍵桶、且第二段不 ∈ 尾鍵桶時生效。
    // 不做 `prefix(while:)` 連續數算：多讀音桶下前兩段同屬一桶時 k 若數到 2，
    // `dropFirst(k)` 的插入鍵數與「anchor-1 起 n 鍵」的覆寫 span 會錯位。
    var leadingOverlapCount = 0
    if !isBucketPinned, !isCrossBoundary, candidate.keyArray.count >= 2,
       let lastKey = targetAssembler.keys.last,
       let firstReading = candidate.keyArray.first,
       lastKey.allValues.contains(firstReading) {
      // 第二段若也 ∈ 尾鍵桶（多讀音桶誤判防線）：不認定為首段重合。
      if candidate.keyArray.count == 2
        || !lastKey.allValues.contains(candidate.keyArray[1]) {
        leadingOverlapCount = 1
      }
    }
    // P260 注音簡拼之**尾段前綴重合**：候選之前 n-1 段讀音，逐位與組字器尾端之 n-1 個
    // **單注音鍵**「前綴相符」（簡拼語義：該鍵係該讀音之起頭，如鍵「ㄍ」之於讀音「ㄍㄡˇ」）。
    // 命中時只插入尾段讀音一枚、覆寫起點退至 `anchor - span`（與跨邊界路徑同構）——
    // 亦即把「尾段單注音鍵 ＋ 注拼槽之當前音節」整段換成該詞之讀音。
    // 註音專屬：拼音側之尾鍵為完整讀音、不存在「鍵是讀音之前綴」之情形，故以模式旗標設閘。
    var abbreviatedOverlapSpan = 0
    var abbreviatedTailKeys: [String] = []
    if isZhuyinFuriousTypingModeEffective, !isBucketPinned, !isCrossBoundary,
       leadingOverlapCount == 0, candidate.keyArray.count >= 2 {
      let tailLimit = Self.maxZhuyinAbbreviationCells - 1
      for key in targetAssembler.keys.reversed() {
        guard abbreviatedTailKeys.count < tailLimit else { break }
        guard let cell = phonabetCellText(ofKey: key) else { break }
        abbreviatedTailKeys.insert(cell, at: 0)
      }
      // 逐位前綴對齊：尾段之每個單注音鍵須為候選對應讀音之起頭（簡拼語義）。
      // 要求「全部尾鍵皆對齊」——若有殘鍵未消費，覆寫 span 會把它留成孤鍵。
      if !abbreviatedTailKeys.isEmpty, candidate.keyArray.count >= abbreviatedTailKeys.count {
        let isPrefixAligned = zip(abbreviatedTailKeys, candidate.keyArray).allSatisfy { key, reading in
          reading.hasPrefix(key)
        }
        if isPrefixAligned { abbreviatedOverlapSpan = abbreviatedTailKeys.count }
      }
    }
    // 目標組字器的游標即新插入 span 的錨點（狂拼語義下位於組字區最前端）。
    let anchor = targetAssembler.cursor
    // P260 注音簡拼之獨立路徑：尾段之單注音鍵係「簡拼前綴」、**不是**該詞之讀音 ⇒
    // 先移除該批尾鍵、再把候選之讀音整段插入，令組字器之鍵鏈恰為該詞之讀音——
    // 語言模組方得為其建立節點（`overrideCandidate` 之 `.withSpecified` 要求目標節點
    // 已含該 keyArray；鍵鏈不符時該覆寫必然落空）。
    if abbreviatedOverlapSpan > 0 {
      var dropped = 0
      while dropped < abbreviatedOverlapSpan,
            (try? targetAssembler.dropKey(direction: .rear)) != nil {
        dropped += 1
      }
      guard dropped == abbreviatedOverlapSpan else { return .failed }
      let keysToInsert = candidate.keyArray.map { Homa.PossibleKey.singleKey($0) }
      guard !keysToInsert.isEmpty,
            (try? targetAssembler.insertKeys(keysToInsert)) != nil else { return .failed }
      let success = (try? targetAssembler.overrideCandidate(
        .init(keyArray: candidate.keyArray, value: candidate.value),
        at: Swift.max(anchor - abbreviatedOverlapSpan, 0),
        type: .withSpecified,
        isExplicitlyOverridden: true,
        enforceRetokenization: true,
        perceptionHandler: perceptionHandler
      )) != nil
      return success ? .overridden : .inserted
    }
    let inserted: Bool
    if preservingFuzzyKeys {
      inserted = (try? targetAssembler.insertKeys([.multipleKeys(bucket)])) != nil
    } else if isCrossBoundary, let tailReading = candidate.keyArray.last {
      inserted = (try? targetAssembler.insertKeys([.singleKey(tailReading)])) != nil
    } else if leadingOverlapCount > 0 {
      inserted = (try? targetAssembler.insertKeys(
        candidate.keyArray.dropFirst(leadingOverlapCount).map { .singleKey($0) }
      )) != nil
    } else if !isBucketPinned, !targetAssembler.keys.isEmpty,
              candidate.keyArray.count > targetAssembler.keys.count + 1 {
      // 收斂（P169）：組字器非空、候選段數大於「組字器鍵數＋注拼槽 1 鍵」的承接上限、
      // 且前三路徑皆不命中（置頂無橫跨／跨邊界鍵數不足／首段不重合）——此時插入完整
      // keyArray 會讓候選與組字器既有鍵讀音重疊（如組字器 [ㄇㄚ桶]＋候選「他媽的」
      // →「嗎他媽的」）。靜默退回、不更動組字器；呼叫端
      // （confirmFuriousFrontCandidate）已有注拼槽復原承接。
      // （組字器為空時不攔截：R2-α 整詞簡拼「ysxb」→「野獸先輩」即為組字器空、
      // 候選多段的合法情境；`isBucketPinned` 時 keyArray 為前方桶本身——keyArray.count
      // 是桶內讀音數、非段數，插入語義為單鍵多讀音，亦不受攔截。）
      inserted = false
    } else {
      let keysToInsert: [Homa.PossibleKey] = candidate.keyArray == bucket
        ? [.multipleKeys(bucket)]
        : candidate.keyArray.map { .singleKey($0) }
      inserted = !keysToInsert.isEmpty && (try? targetAssembler.insertKeys(keysToInsert)) != nil
    }
    guard inserted else { return .failed }
    let overrideAnchor: Int
    if isCrossBoundary {
      overrideAnchor = Swift.max(anchor - crossBoundarySpan, 0)
    } else if leadingOverlapCount > 0 {
      // 首段重合：重合讀音全部落於「最後一鍵」上，覆寫自該鍵起（anchor-1）的 n 鍵 span。
      overrideAnchor = Swift.max(anchor - 1, 0)
    } else {
      overrideAnchor = anchor
    }
    let overrideSucceeded = (try? targetAssembler.overrideCandidate(
      .init(keyArray: candidate.keyArray, value: candidate.value),
      at: overrideAnchor,
      type: .withSpecified,
      isExplicitlyOverridden: true,
      enforceRetokenization: true,
      perceptionHandler: perceptionHandler
    )) != nil
    return overrideSucceeded ? .overridden : .inserted
  }

  /// 狂拼 copilot 窗的高亮即時預覽：把候選套用至組字器副本（scratch）並以組句結果
  /// 就地更新 session 的顯示狀態（繞過 switchState，避免選字窗重載）。
  /// 不觸碰真組字器、不計 POM、不動 trail、不清注拼槽。
  public func previewFuriousHighlightedCandidate(_ candidate: CandidateInState) {
    guard let session = session else { return }
    // α 路徑（R2-α）：前方無法形成單一音節桶（如「ysxb」）時，以空桶試算簡拼整詞候選。
    let fetchedContext = furiousFrontContext
    let abbreviatedCells = fetchedContext == nil ? furiousAbbreviatedCells : nil
    guard fetchedContext != nil || abbreviatedCells != nil else { return }
    let furiousContext: (
      bucket: [String],
      preview: String,
      crossingPair: CandidateInState?,
      assembledMainValues: [String],
      tailReading: String?,
      assembledSentence: [Homa.GramInPath],
      copilotLength: Int
    ) = fetchedContext ?? ([], "", nil, [], nil, [], 0)
    let scratch = assembler.copy
    let outcome = applyFuriousFrontCandidate(
      candidate, to: scratch, bucket: furiousContext.bucket,
      appendsPendingAbbreviation: abbreviatedCells != nil
    )
    switch outcome {
    case .failed: return // 插入失敗：不更新預覽。
    case .inserted, .overridden: break
    }
    let rawPreviewGrams = scratch.assembledSentence
    let previewGrams: [Homa.GramInPath] = {
      guard assembler.isRerankOverlayActive,
            let overlay = assembler.rerankOverlay,
            let merged = mergedFuriousPreviewGrams(
              overlay: overlay,
              preview: rawPreviewGrams,
              mainLength: assembler.length
            )
      else { return rawPreviewGrams }
      return merged
    }()
    var theState = session.state
    let previewSegments = previewGrams.values
    theState.data.displayTextSegments = previewSegments
    theState.data.rawDisplayTextSegments = nil
    theState.data.cursor = previewSegments.joined().count
    theState.data.marker = theState.data.cursor
    session.state = theState // 直接就地取代，不經過 switchState，免得選字窗被重新載入。
    session.updateCompositionBufferDisplay()
  }

  /// 枚舉 trail 的同音節數替代切分（共用於自動重切與重切候選入窗，P164）。
  ///
  /// 閘門與驗證沿襲 `resegmentFuriousTrailIfNeeded`：trail ≥ 2、組字器尾端與 trail
  /// 逐段對應（trail span 無 explicit override 的保證）、每段桶皆有在庫命中；每個
  /// 替代切分以組字器副本（scratch）drop trail 全長＋insert 候選桶試算，並取組句時
  /// trail 段最後節點的讀音／詞值。回傳按 scratch 整句路徑總分降冪排序（不含現狀
  /// trail）。任何環節不符預期時回傳空陣列（不失效 trail——失效與否由呼叫方依語義
  /// 決定）。
  func enumerateFuriousResegmentationCandidates() -> [FuriousResegmentationCandidate] {
    guard isFuriousTypingModeEffective else { return [] }
    guard furiousTrail.count >= 2 else { return [] }
    guard assembler.length >= furiousTrail.count else {
      invalidateFuriousTrail() // 自癒：trail 與組字器鍵數脫鉤時失效。
      return []
    }
    guard assembler.isCursorAtAssemblerEdge(direction: .front) else { return [] }
    guard let readingMap = composer.parser.mapZhuyinPinyin else { return [] }

    // 組字器尾端必須恰好是 trail 全長（trail 存續本身就是 trail span 無 explicit
    // override 的保證）；不一致時視為 trail 失效，絕不重切動到 trail 以外的內容。
    let trailBuckets: [[String]] = furiousTrail.compactMap { blob in
      guard let zhuyin = readingMap[blob] else { return nil }
      return Tekkon.makeToneInsensitiveVariants(of: zhuyin)
    }
    guard trailBuckets.count == furiousTrail.count else {
      invalidateFuriousTrail() // 自癒：trail 含無法展開的段時失效。
      return []
    }
    let expectedTrailingKeys = trailBuckets.map { Homa.PossibleKey.multipleKeys($0) }
    guard Array(assembler.keys.suffix(furiousTrail.count)) == expectedTrailingKeys else {
      invalidateFuriousTrail() // 自癒：組字器尾鍵與 trail 不符時失效。
      return []
    }

    // 以 trail 字母流枚舉同音節數的合法切分。
    let letters = furiousTrail.joined()
    let segmentor = FuriousTypingSegmentor(
      isValidSyllable: { readingMap[$0] != nil },
      syllableScore: { [weak self] syllable in
        guard let self, let zhuyin = readingMap[syllable] else {
          return furiousSyllableScoreFloor
        }
        let bucket = Tekkon.makeToneInsensitiveVariants(of: zhuyin)
        let grams = self.copilotFrontGrams(for: [.multipleKeys(bucket)])
        return grams.map(\.probability).max() ?? furiousSyllableScoreFloor
      }
    )
    var candidates = segmentor.candidateSegmentations(
      of: letters, syllableCount: furiousTrail.count
    )
    // 現狀（當前 trail）併入去重，避免 limit 截斷把它排擠掉（供排除比較用）。
    if !candidates.contains(where: { $0 == furiousTrail }) {
      candidates.append(furiousTrail)
    }
    guard candidates.count > 1 else { return [] } // 僅有現狀，無從比較。

    var result: [FuriousResegmentationCandidate] = []
    for candidate in candidates where candidate != furiousTrail {
      // 逐音節展開六聲調桶，且每個桶都須有在庫命中；驗證失敗整個候選跳過。
      let keyBuckets: [[String]] = candidate.compactMap { blob in
        guard let zhuyin = readingMap[blob] else { return nil }
        return Tekkon.makeToneInsensitiveVariants(of: zhuyin)
      }
      guard keyBuckets.count == candidate.count,
            keyBuckets.allSatisfy({ bucket in
              bucket.contains(where: { currentLM.lxQuerier.hasGrams(for: [$0]) })
            })
      else { continue }
      // 以組字器副本（scratch）評分：從後方 drop trail 全長、插入候選鍵。
      let scratch = assembler.copy
      var droppedAll = true
      for _ in 0 ..< furiousTrail.count {
        guard (try? scratch.dropKey(direction: .rear)) != nil else {
          droppedAll = false
          break
        }
      }
      guard droppedAll, (try? scratch.insertKeys(keyBuckets)) != nil else { continue }
      _ = scratch.assemble()
      result.append(.init(
        blobs: candidate,
        keyBuckets: keyBuckets,
        scratchScore: scratch.mostRecentPathScore,
        topReading: scratch.assembledSentence.last?.keyArray ?? [],
        topValue: scratch.assembledSentence.last?.value ?? ""
      ))
    }
    return result.sorted { $0.scratchScore > $1.scratchScore }
  }

  /// 構建狂拼 copilot 窗的「trail＋注拼槽聯合重切」offers（P164）：
  /// 把 trail 字母流與注拼槽字母流合併、以 `FuriousTypingSegmentor` 枚舉「同音節數」
  /// （trail 段數＋1——copilot 語義下注拼槽整段為一音節）的合法切分，每個替代切分
  /// 以「整詞查詢」（切分全部段的音節桶、只取整段匹配的完整詞）取組句 top-1 詞為
  /// offer——使「fangan」連打（trail=fang、注拼槽=an）時 copilot 窗即呈現「反感」
  /// （fan|gan）類候選，與「fan gan」分開打的體驗一致。同音節數約束延續 P163 收斂：
  /// 不產生拆開型重切（「xiansheng」→「xi, an, sheng」為 3 音節、被過濾）。
  func buildFuriousCoSegmentedOffers() -> [FuriousCoSegmentedOffer] {
    guard isFuriousTypingModeEffective else { return [] }
    guard composer.intonation.isEmpty else { return [] }
    let romaji = composer.romajiBuffer
    guard !romaji.isEmpty else { return [] }
    guard !furiousTrail.isEmpty else { return [] }
    guard assembler.isCursorAtAssemblerEdge(direction: .front) else { return [] }
    guard let readingMap = composer.parser.mapZhuyinPinyin else { return [] }
    // 現狀切分：trail 段＋注拼槽整段（copilot 語義下 1 段）。
    let currentSegmentation = furiousTrail + [romaji]
    let letters = furiousTrail.joined() + romaji
    let expectedSyllableCount = furiousTrail.count + 1
    let segmentor = FuriousTypingSegmentor(
      isValidSyllable: { readingMap[$0] != nil },
      syllableScore: { [weak self] syllable in
        guard let self, let zhuyin = readingMap[syllable] else {
          return furiousSyllableScoreFloor
        }
        let bucket = Tekkon.makeToneInsensitiveVariants(of: zhuyin)
        let grams = self.copilotFrontGrams(for: [.multipleKeys(bucket)])
        return grams.map(\.probability).max() ?? furiousSyllableScoreFloor
      }
    )
    let segmentations = segmentor.candidateSegmentations(
      of: letters, syllableCount: expectedSyllableCount
    )
    var result: [FuriousCoSegmentedOffer] = []
    for candidate in segmentations where candidate != currentSegmentation {
      // 逐段展開六聲調桶，且每個桶都須有在庫命中；驗證失敗整個切分跳過。
      let keyBuckets: [[String]] = candidate.compactMap { blob in
        guard let zhuyin = readingMap[blob] else { return nil }
        return Tekkon.makeToneInsensitiveVariants(of: zhuyin)
      }
      guard keyBuckets.count == candidate.count,
            keyBuckets.allSatisfy({ bucket in
              bucket.contains(where: { currentLM.lxQuerier.hasGrams(for: [$0]) })
            })
      else { continue }
      // 整詞查詢：該切分全部段的音節桶——只取「整段匹配」的完整詞（段數一致）。
      let grams = copilotFrontGrams(for: keyBuckets.map { .multipleKeys($0) })
      guard let top = grams
        .filter({ $0.keyArray.count == candidate.count })
        .max(by: { $0.probability < $1.probability }),
        !top.current.isEmpty
      else { continue }
      result.append(.init(
        keyArray: top.keyArray, value: top.current, blobs: candidate, weight: top.probability
      ))
    }
    return result
  }

  /// 聯合重切候選確認（P164 補修）：被選 copilot 候選匹配「聯合重切 offer」時，
  /// drop trail 全長＋insert 替代切分音節桶＋清空注拼槽＋trail 更新為新切分——
  /// 「fangan」連打選中「反感」後組字器變為 fan|gan 桶、組句「反感」。
  /// 不遞交、不寫 POM 觀察（讀音層變更、非字詞確認）；失敗防禦復原 trail 鍵。
  /// - Returns: 是否已處理（true＝呼叫端不應再走普通前方候選確認）。
  @discardableResult
  func applyFuriousCoSegmentedOfferIfAny(candidate: CandidateInState) -> Bool {
    guard let offer = furiousCoSegmentedOffers.first(where: {
      $0.keyArray == candidate.keyArray && $0.value == candidate.value
    }) else { return false }
    guard !furiousTrail.isEmpty, !composer.romajiBuffer.isEmpty else { return false }
    guard let readingMap = composer.parser.mapZhuyinPinyin else { return false }
    let keyBuckets: [[String]] = offer.blobs.compactMap { blob in
      guard let zhuyin = readingMap[blob] else { return nil }
      return Tekkon.makeToneInsensitiveVariants(of: zhuyin)
    }
    guard keyBuckets.count == offer.blobs.count else { return false }
    // 替換：drop trail 全長、insert 替代切分音節桶。
    for _ in 0 ..< furiousTrail.count {
      guard (try? assembler.dropKey(direction: .rear)) != nil else { return false }
    }
    guard (try? assembler.insertKeys(keyBuckets)) != nil else {
      // 失敗防禦：復原原 trail 鍵；trail 一併失效。
      _ = (try? assembler.insertKeys(furiousTrailKeyBuckets()))
      invalidateFuriousTrail()
      return true // 已嘗試處理：呼叫端不應再走普通前方候選確認。
    }
    composer.replacePinyinBuffer(with: "")
    furiousHighlightOverride = nil // 高亮覆寫僅供當拍消費。
    furiousTrail = offer.blobs
    retrievePOMSuggestions(apply: false)
    return true
  }

  /// 將 trail 展開為音節桶序列（與 auto-chop／空白鍵固化插入語義一致；失敗防禦用）。
  private func furiousTrailKeyBuckets() -> [[String]] {
    guard let readingMap = composer.parser.mapZhuyinPinyin else { return [] }
    return furiousTrail.compactMap { blob in
      guard let zhuyin = readingMap[blob] else { return nil }
      return Tekkon.makeToneInsensitiveVariants(of: zhuyin)
    }
  }

  /// 語言模型引導的拼音重切分（furious resegmentation）。
  ///
  /// 當 trail 記錄了至少兩個由自動 chop 提交的讀音鍵時，把 trail 的字母流重新枚舉成
  /// 各種同音節數的合法切分，以組字器副本（scratch）逐一評分，僅在候選的整句路徑總分
  /// 嚴格高於現狀時，才對真組字器做 drop+insert 替換。任何環節不符預期皆靜默退回。
  /// 候選枚舉與試算統一交由 `enumerateFuriousResegmentationCandidates`（與重切候選
  /// 入窗共用；P164）。
  ///
  /// **範圍收斂（P163 補修）**：本函式刻意只做「同音節數」重切、且 trail 至少兩段——
  /// 跨音節數重切（`xian`→`[xi, an]`）在打字中途即把單音節 trail 拆開，會誤傷
  /// 「先生」類的後續多音節組句（「xian 空白鍵 sheng」被拆成「西 安 生」）；「每音節
  /// 平均」正規化亦偏好多音節切分（普通單字平均分高於合併詞）。跨音節數的枚舉能力
  /// 仍保留於 `FuriousTypingSegmentor.candidateSegmentations(of:syllableCount: nil)`，
  /// 供今後經設計的觸發條件使用。
  func resegmentFuriousTrailIfNeeded() {
    // 閘門與候選枚舉（含 scratch 試算）統一交由共用 helper。
    let candidates = enumerateFuriousResegmentationCandidates()
    guard !candidates.isEmpty else { return }
    // 基線：真組字器目前的整句路徑總分（顯式組句以確保讀取前已刷新）。
    _ = assembler.assemble()
    let baselineScore = assembler.mostRecentPathScore
    // 嚴格更高才替換；否則維持現狀（enumerate 已按分數降冪）。
    guard let bestCandidate = candidates.first(where: { $0.scratchScore > baselineScore }) else {
      return
    }

    // 替換：對真組字器做同樣的 drop+insert，更新 trail，並重取 POM 建議。
    for _ in 0 ..< furiousTrail.count {
      guard (try? assembler.dropKey(direction: .rear)) != nil else { return }
    }
    guard (try? assembler.insertKeys(bestCandidate.keyBuckets)) != nil else {
      // 失敗防禦：復原原 trail 鍵以維持既有組句；trail 一併失效。
      _ = (try? assembler.insertKeys(furiousTrailKeyBuckets()))
      invalidateFuriousTrail()
      return
    }
    furiousTrail = bestCandidate.blobs
    retrievePOMSuggestions(apply: false)
  }
}
