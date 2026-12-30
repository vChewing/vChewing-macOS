// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

/// 該檔案乃輸入調度模組的用以承載「根據按鍵行為來調控模式」的各種成員函式的部分。

import Foundation

// MARK: - § 根據按鍵行為來調控模式的函式 (Functions Interact With States).

extension InputHandlerProtocol {
  // MARK: - 構築狀態（State Building）

  /// 狂拼模式（Furious Typing Mode）的前方即時預覽。
  ///
  /// 當注拼槽內留有尚未完成拼寫的拼音時，以組字器的副本（copilot）試算「把暫存拼音當作
  /// 前方讀音」之後的組句結果，並取出前方對應的文字作為即時預覽。
  /// 僅在狂拼模式啟用、且游標位於組字區最前端時生效；回傳 nil 表示維持拼音原文顯示。
  /// - Remark: 該屬性為無狀態的暫態試算，不對原組字器造成任何變更。
  var furiousTypingPreviewedReading: String? {
    furiousFrontContext?.preview
  }

  /// 狂打模式（狂拼／狂注）的前方上下文：閘門判定＋讀音桶生成＋copilot 前方預覽試算。
  ///
  /// 即時預覽（`furiousTypingPreviewedReading`）與前方候選清單
  /// （`furiousTypingFrontCandidates`）共用同一份閘門與讀音桶，確保兩者行為一致。
  /// 逐字選字模式（SCPC）啟用時狂打完全無效，故在此一併設閘。
  /// **讀音桶之來源依注拼槽之鍵盤家族分流**：拼音側由字母流反推可能之注音音節、
  /// 再展開聲調；注音側之未完成音節本身即讀音——惟該音節若僅為**合法前綴**（單聲母等），
  /// 則先以音節索引補全為完整讀音再展開聲調（與拼音側同構；見下）。
  /// 若 copilot 組句的最後節點橫跨「最後提交鍵＋前方」邊界，一併回傳該節點的完整
  /// 詞音配對（如「世界」[ㄕˋ,ㄐㄧㄝˋ]）；preedit 用的 preview 仍維持越界 suffix。
  /// `assembledMainValues` 為 copilot 全句組句的主段範圍擷取（與前方 suffix 擷取互為
  /// 鏡像），供 composition buffer 顯示與 Enter 遞交使用，確保顯示/遞交與 copilot
  /// 最佳猜測（含邊界文脈）同源。
  /// `tailReading` 為 copilot 組句當中最末節點對「前方位置」的具體選讀（含聲調），
  /// 供前方候選清單與高亮預覽／顯式選字（Shift+選字鍵）路徑使用；空白鍵固化不再以
  /// 之釘選——只插聲調桶、不覆寫，保留 LM 重切分自由度。
  /// - Returns: 含讀音桶、預覽文字、橫跨節點詞音配對、主段文字陣列與前方選讀的
  ///   暫態結果；閘門不符或試算失敗時回傳 nil。
  var furiousFrontContext: (
    bucket: [String], preview: String, crossingPair: CandidateInState?,
    assembledMainValues: [String], tailReading: String?,
    assembledSentence: [Homa.GramInPath], copilotLength: Int
  )? {
    // 閘門即「狂打之讀音素材確實存在」（純狂打之注拼槽，或中英混合輸入回退之緩衝區）。
    guard isFuriousCopilotEligible else { return nil }
    guard assembler.isCursorAtAssemblerEdge(direction: .front) else { return nil }
    // 前方讀音桶：拼音側須先由字母流反推可能之注音音節、再展開聲調；注音側之未完成
    // 音節本身即為讀音，逕行展開聲調變體即可（聲調已進注拼槽時即為唯一解）。
    let bucket: [String]
    if composer.isPinyinMode {
      // 拼音側：聲調一旦進入注拼槽，字母流之切分語義即不再單純
      // （§3.2 條件 ②），故有聲調時不提供前方上下文。
      guard composer.intonation.isEmpty else { return nil }
      let romaji = composer.romajiBuffer
      // 雙拼之首鍵尚未成碼時組音區為空，但該鍵所能開啟之諸碼已足以推算桶——狂打之
      // copilot 窗於首鍵按下時即成立，不必等次鍵（事主 2026-10-13）。
      var tonelessZhuyin: [String]
      if romaji.isEmpty {
        tonelessZhuyin = dualpinPendingPrefixReadingKeys()
        guard !tonelessZhuyin.isEmpty else { return nil }
      } else {
        tonelessZhuyin = Tekkon.PinyinTrie.shared(parser: composer.parser)
          .zhuyinReadings(forPinyinFragment: romaji)
      }
      bucket = tonelessZhuyin.flatMap { Tekkon.makeToneInsensitiveVariants(of: $0) }
    } else {
      // 注音側：未完成音節即讀音本體、無須反推；與顯示源共用同一判準（連聲調之有無
      // 一併沿用），以免「窗開了、桶卻空著」或「桶由無讀音之聲調槽生成」。
      guard let zhuyin = furiousFrontUnfinishedReading else { return nil }
      if composer.intonation.isEmpty {
        // 「未完成之合法前綴」（單聲母／單介音等，如今日之 16 條嚴格前綴）：其本身非任何
        // 詞條之讀音 ⇒ 逕行展開聲調變體只會得到一批無效鍵（實測：注音 ㄎ 自成一拍時之窗內
        // 僅有讀音回聲「ㄎ」，而拼音 k 之窗內有 376 筆真候選）。故**於簡拼路徑不適用時**
        // 以排列中立之音節索引補全為「以該前綴起首之全部完整讀音」——與拼音側
        // `zhuyinReadings(forPinyinFragment:)` 同構（實測同一拍之兩側桶同為 100 鍵：
        // 20 讀音 × 5 聲調），桶內之鍵因而是真讀音、可命中詞條。
        // - Important: **簡拼路徑（≥ 2 格）適用時不展開**：該情境下整詞候選由簡拼查詢供給、
        //   尾端之讀音原字串回退值（`rawReadingFallbackWeight`）亦賴此桶（P262）；若一併展開，
        //   該族之真候選會灌滿窗並埋掉整詞候選（實測：ㄎㄐ 之窗由 `["科技","科記","科際","ㄐ"]`
        //   變為數百筆 ㄐ 族單字）。
        // - Note: 此處之 `isComplete` 只判「是否還需要補全」，**不是**「可否提交」之依據
        //   （見 `Tekkon.SyllableIndex.isComplete(_:)` 之警告）：完整音節照舊只展開自身之
        //   聲調變體，前綴則補全——兩者之固化語義皆為「只插桶、不覆寫」。
        let index = Tekkon.SyllableIndex.shared(parser: composer.parser)
        let expands = furiousZhuyinAbbreviationCells == nil
          && !index.isComplete(zhuyin) && index.isPrefix(zhuyin)
        let stems = expands ? index.completions(of: zhuyin) : [zhuyin]
        bucket = stems.flatMap { Tekkon.makeToneInsensitiveVariants(of: $0) }
      } else {
        bucket = [zhuyin]
      }
    }
    guard !bucket.isEmpty else { return nil }
    // 以組字器副本（copilot）試算前方組句；不影響原組字器。
    let mainLength = assembler.length
    let copilot = assembler.copy
    copilot.gramQuerier = { [weak self] keyArray in
      self?.copilotFrontGrams(for: keyArray) ?? []
    }
    guard (try? copilot.insertKeyPreservingRerankOverlay(bucket, allowingTailMerge: true)) != nil
    else { return nil }
    // 一次遍歷同時擷取主段範圍與越過主段長度的前方部分。
    // 擷取紀律（與既有的「完全越界取全部、橫跨取越界部分」互為鏡像）：
    // - 完全位於主段的節點：取全部文字（節點的 value 長度不一定等於讀音數）。
    // - 完全位於前方的節點：取全部文字。
    // - 橫跨邊界的節點：主段側取「覆蓋主段鍵數」的 prefix，前方側取「覆蓋前方鍵數」的 suffix。
    var counter = 0
    var tailText = ""
    var mainValues: [String] = []
    for gram in copilot.assembledSentence {
      let segLength = gram.keyArray.count
      let nodeStart = counter
      counter += segLength
      if nodeStart >= mainLength {
        // 完全位於前方的節點：取全部文字。
        tailText += gram.value
        continue
      }
      if counter <= mainLength {
        // 完全位於主段的節點：取全部文字。
        mainValues.append(gram.value)
      } else {
        // 橫跨邊界的節點：主段側 prefix、前方側 suffix。
        let mainCovered = mainLength - nodeStart
        mainValues.append(String(gram.value.prefix(mainCovered)))
        tailText += String(gram.value.suffix(counter - mainLength))
      }
    }
    guard !tailText.isEmpty else { return nil }
    // 橫跨節點偵測：copilot 組句的最後節點若其範圍起點在前方位置（mainLength）之前，
    // 即為橫跨「最後提交鍵＋前方」邊界的節點（涵蓋最末鍵者必為最後節點）。
    var crossingPair: CandidateInState?
    var tailReading: String?
    if let lastGram = copilot.assembledSentence.last {
      tailReading = lastGram.keyArray.last // 最末節點的最後一個讀音＝前方位置的選讀。
      let lastStart = copilot.assembledSentence.totalKeyCount - lastGram.keyArray.count
      if lastStart < mainLength {
        crossingPair = (keyArray: lastGram.keyArray, value: lastGram.value)
      }
    }
    return (
      bucket, tailText, crossingPair, mainValues, tailReading,
      copilot.assembledSentence, copilot.length
    )
  }

  /// 狂拼模式的前方候選清單：置頂為 copilot 預覽猜測值，其餘取自語言模組對讀音桶的查詢。
  ///
  /// 閘門與 `furiousFrontContext` 一致；狂拼停用或預覽無法成立時回傳 nil。
  var furiousTypingFrontCandidates: [CandidateInState]? {
    guard let furiousContext = furiousFrontContext else { return nil }
    let candidates = buildFuriousFrontCandidates(from: furiousContext)
    guard !candidates.isEmpty else { return nil }
    return candidates
  }

  /// 狂打模式的前方簡拼整詞上下文（R2-α）：注拼槽整段無法展開成單一音節桶時
  /// （如「ysxb」），以 chop＋deduct 產生「每位置的 & 連接前綴候選」。
  ///
  /// 與 `furiousFrontContext` 互斥：單音節前綴走既有桶路徑，多音節簡拼走本路徑。
  /// 回傳的 cells 可直接餵給 `LXQuerier.abbreviatedWordCandidates(keysChopped:)`。
  /// 以注拼槽現況為準；R3-a 的自動套用需「含本拍字元」的版本，走 `furiousAbbreviatedCells(romaji:)`。
  /// - Important: **本屬性為拼音專屬**（cells 由拼音字母流經 `PinyinTrie` 推得）；
  ///   注音側之對位為 `furiousZhuyinAbbreviationCells`。
  ///   該專屬性**由本閘門強制**（P319）：`composer.romajiBuffer` 於注音模式下亦非空——它只是
  ///   聲介韻之拼音投影，而注音側之 `doBackSpace` 只清聲介韻調、**不回寫**該投影
  ///   （`_needsRomajiUpdate` 亦未舉），故注音狂打打字後刪鍵即得**殘留之舊投影**
  ///   （實測 ㄍㄠㄎㄜㄐㄧ 刪兩下後，注拼槽已空而投影仍為 `ji`）。該殘留值有兩個消費端，
  ///   皆只對拼音有意義：①`generateStateOfInputting` 之 Tooltip 分支（會把它當 Tooltip
  ///   內容顯示）；②簡拼整詞候選。
  var furiousAbbreviatedCells: [String]? {
    guard isFuriousTypingModeEffective, isPinyinFamilyTypingMode else { return nil }
    guard composer.intonation.isEmpty else { return nil }
    let romaji = composer.romajiBuffer
    guard !romaji.isEmpty else { return nil }
    guard assembler.isCursorAtAssemblerEdge(direction: .front) else { return nil }
    return furiousAbbreviatedCells(romaji: romaji)
  }

  /// 注音狂打之簡拼 cells（α 之**注音對位**）：逐位置之注音前綴，供整詞簡拼查詢。
  ///
  /// 取法：自組字器尾端起、向前收集**單注音鍵**（至多 3 個；遇非單注音鍵即停），
  /// 再綴上注拼槽之當前讀音 ⇒ 至多 4 格。實例：鍵入 ㄍㄋㄋ（大千 `ess`）後，
  /// 組字器尾段為 `["ㄍ","ㄋ"]`、注拼槽為「ㄋ」⇒ cells ＝ `["ㄍ","ㄋ","ㄋ"]`。
  ///
  /// - Note: **不新增任何狀態**——該序列本即完整存在於「組字器尾段 ＋ 注拼槽」，
  ///   故 P255 之「注音不寫 `furiousTrail`」斷言照舊（trail 之語義仍為拼音字母 blob）。
  /// - Note: cells 少於 2 格時回傳 `nil`：單一格即「整個聲母家族」（實測 ㄍ 有 59 筆同族
  ///   讀音），作為簡拼查詢只會灌爆候選窗、無資訊量。
  var furiousZhuyinAbbreviationCells: [String]? {
    guard isZhuyinFuriousTypingModeEffective else { return nil }
    var cells: [String] = []
    let pendingReading = composer.getComposition(isHanyuPinyin: false)
    if !pendingReading.isEmpty { cells.append(pendingReading) }
    for key in assembler.keys.reversed() {
      guard cells.count < Self.maxZhuyinAbbreviationCells else { break }
      // 單注音格之連續鏈（含固化後之聲調變體桶）；遇完整音節即停。
      guard let cell = phonabetCellText(ofKey: key) else { break }
      cells.insert(cell, at: 0)
    }
    guard cells.count >= 2 else { return nil }
    return cells
  }

  /// 注音簡拼 cells 之格數上限（含注拼槽之當前讀音）。
  ///
  /// 有界掃描：尾段之單注音鍵至多 3 個 ⇒ 連同待確認音節至多 4 格。
  /// 界線值之研議見規劃書 §十一 #18。
  static var maxZhuyinAbbreviationCells: Int { 4 }

  /// 「讀音原字串回退值」於 copilot 窗排序時所取之權重地板值（P261）。
  ///
  /// 用於：前方預覽值恰為讀音原字串（語言模組查無詞條）時，令其與同長度之真詞相比
  /// 恆居末位——但仍保留於清單內（使用者仍可顯式選取該讀音）。
  static var rawReadingFallbackWeight: Double { -1e9 }

  /// copilot 候選窗對 CNS／GBEX 之補充供給上限（每查詢、每來源）。
  ///
  /// **何以需要**：狂打之未完成讀音以「合法前綴之全體補全」為桶（單聲母即可展開為 20–300
  /// 個音節鍵），CNS 開啟時每個鍵再各取全字庫之全部字（單一讀音可達數百、單鍵可達數千格）
  /// ⇒ 單一按鍵即得 2.5k–10k 格候選；而同一批元圖每拍還要被重排三次（copilot 預覽、POM
  /// 建議各建一個組字器副本，加上候選清單本身）。實測（P368）單鍵中位由 2.35 ms 升至
  /// 17.5 ms、最壞 36.8 ms。
  ///
  /// **何以只砍尾**：CNS 元圖之權重恆為 −11（原廠核心多在 −5…−9.9），故其只落在清單尾端；
  /// 實測上限 0／200／無限三者之前 60 名候選逐字相同，僅尾端長度不同。200 之額度仍留五頁
  /// 以上之 CNS 尾，兼顧「CNS 開啟者仍見得到全字庫字」。
  ///
  /// **界線**：只施用於 copilot 窗之建構（預覽之投機插入與候選清單）；標準選字窗、組字器
  /// 之 `gramQuerier` 與 `hasGrams` 一概不受限。CNS／GBEX 各計一份額度（二者同為 −11，且在
  /// 「先插入者勝」之去重下 GBEX 恆在 CNS 之後）。
  static var copilotSupplementalSupplyLimit: Int { 200 }

  /// 以 copilot 窗之供給上限查詢元圖：供 copilot 組字器副本之 `gramQuerier` 與本窗諸查詢使用。
  func copilotFrontGrams(for keyArray: [Homa.PossibleKey]) -> [Homa.Gram] {
    currentLM.lxQuerier.grams(
      for: keyArray,
      supplyLimit: Self.copilotSupplementalSupplyLimit,
      perKeyEntryLimit: LXAssembly.FuriousCopilotLimits.perKeyEntryLimit
    )
  }

  /// 以給定拼音字母流計算簡拼整詞的 cells（前述閘門由呼叫方把守）。
  /// 跨檔案 extension（`InputHandler_FuriousResegmentation` 的 α 自動套用）亦需使用，
  /// 故不設為 private。
  func furiousAbbreviatedCells(romaji: String) -> [String]? {
    let trie = Tekkon.PinyinTrie.shared(parser: composer.parser)
    let chopped = trie.chop(romaji)
    guard chopped.count >= 2 else { return nil }
    let cells = trie.deductChoppedPinyinToZhuyin(chopped)
    guard cells.count >= 2, cells.allSatisfy({ !$0.isEmpty }) else { return nil }
    return cells
  }

  /// 以整詞簡拼查詢（R2-α）生成前方候選。
  ///
  /// 依分數降冪排序（置頂為最佳整詞猜測），詞值去重已由語言模組完成。
  func buildFuriousAbbreviatedCandidates(cells: [String]) -> [CandidateInState] {
    currentLM.lxQuerier.abbreviatedWordCandidates(keysChopped: cells).map {
      (keyArray: $0.keyArray, value: $0.current)
    }
  }

  /// 依據已通過閘門的前方上下文生成候選清單。
  ///
  /// 清單結構：置頂段（POM 建議→組句預覽，保持原順序）＋其餘候選，後者按
  /// 「詞長（segLength）降冪 → 同段數內：語境候選先於簡拼整詞候選 → 各依自身之順序」
  /// stable-sort——長詞（含替代切分整詞如「反感」）浮於大量單音節候選之前，避免被擠到
  /// 選字窗末頁；「語境候選」指由已提交鍵／待確認音節推得者（跨邊界雙鍵查詢、前方單音節
  /// 查詢、trail＋注拼槽聯合重切整詞），其內依查詢分數降冪；「簡拼整詞候選」為一個區塊、
  /// 其內依**語言模組回傳之分數序**（原廠命中與使用者片語命中合併排序、不再分區陳列），
  /// 與拼音 α 窗同源同序。
  /// 全程按 value 去重（保留先出現者）。
  private func buildFuriousFrontCandidates(
    from furiousContext: (
      bucket: [String], preview: String, crossingPair: CandidateInState?,
      assembledMainValues: [String], tailReading: String?,
      assembledSentence: [Homa.GramInPath], copilotLength: Int
    )
  )
    -> [CandidateInState] {
    let bucket = furiousContext.bucket
    // 注音簡拼 cells（≥2 格時成立）與其整詞候選。置頂與排序皆須知悉「當前輸入是否跨
    // 多個簡拼位置、且語言模組確有整詞命中」，故只算一次——同一判準不得在本函式內出現
    // 兩份，查詢亦不得重複。
    let zhuyinAbbreviationCells = furiousZhuyinAbbreviationCells
    let zhuyinAbbreviationGrams = zhuyinAbbreviationCells.map {
      currentLM.lxQuerier.abbreviatedWordCandidates(keysChopped: $0)
    } ?? []
    var seenValues = Set<String>()
    // 置頂段：組句預覽（crossingPair／preview）與 POM 建議——保持原順序置頂。
    var anchored: [CandidateInState] = []
    // 其餘候選（跨邊界／尾段／聯合重切／簡拼整詞）：帶查詢分數與簡拼區塊序；
    // `abbreviationOrder` 非 nil 者即「簡拼整詞候選」，其值為該詞在語言模組自身順序中之位次。
    var ranked: [(keyArray: [String], value: String, weight: Double, abbreviationOrder: Int?)] = []
    // T1：copilot 窗置頂 POM 建議——以組字器副本＋虛擬尾段做唯讀查詢（不套用、不寫記憶），
    // 狂拼容錯模式（逐段去聲調等值）取回記憶，使聲調桶／無調形代表鍵不致落空；
    // 依分數降冪、按 value 去重置頂。
    // 「以固定順序來陳列選字窗內的候選字」啟用時亦不置頂（POM 不影響候選陳列順序）。
    if prefs.fetchSuggestionsFromPerceptionOverrideModel, !prefs.useFixedCandidateOrderOnSelection {
      // 組句預覽的 copilot 與此處所需的 copilot 是同一份（同一讀音桶、同一組字器現況），
      // 故直接沿用其組句結果，不再另開一個副本重跑一次推導。
      let copilotSentence = furiousContext.assembledSentence
      let copilotLength = furiousContext.copilotLength
      if !copilotSentence.isEmpty {
        let suggestion = currentLM.fetchPOMSuggestion(
          assembledResult: copilotSentence,
          cursor: copilotLength - 1,
          timestamp: Date().timeIntervalSince1970,
          matchMode: .toneInsensitivePrefix
        )
        // P182 收斂：僅置頂 unigram（無前後文）記憶——contextual 記憶已由 DP 組句預覽
        // （n-gram 餵入）自然居首、此處重複置頂屬 shadow 冗餘（S4「自動置頂降級」方向）；
        // unigram 記憶不進引擎餵入，故保留此 LibVanguard 通道（句首記憶單字直接浮現）。
        let pomCandidates = suggestion.candidates
          .filter { $0.previous == nil }
          .sorted { $0.probability > $1.probability }
          .map { (keyArray: $0.keyArray, value: $0.value) }
        // 段數上限（P169）：POM 建議的 keyArray 段數不得超過 copilot 可承接鍵數
        // （組字器鍵數＋注拼槽 1 鍵）——否則「tama」類（copilot 2 鍵）會撈回 3 段
        // 「他媽的」記憶，就地選中後插入完整 keyArray 與組字器既有鍵讀音重疊。
        let maxSyllableCount = assembler.keys.count + 1
        for candidate in pomCandidates {
          guard !candidate.value.isEmpty else { continue }
          guard candidate.keyArray.count <= maxSyllableCount else { continue }
          guard seenValues.insert(candidate.value).inserted else { continue }
          anchored.append(candidate)
        }
      }
    }
    // 置頂候選：有橫跨節點時用完整詞音配對（最佳猜測含邊界文脈）；否則用前方預覽值。
    // 與已置頂候選（POM 建議等）同值時跳過——copilot 窗去重：狂拼容錯查詢
    // 與組句橫跨節點可能對同一詞各回傳一次（如「tamade」的 POM 建議與 crossingPair 皆為
    // 「他媽的」），保留先出現者（POM 建議置頂語義不變）。
    //
    // P261：**唯有「預覽值確為語言模組之真詞」時才置頂**。若預覽值恰落在前方讀音桶內
    // （＝語言模組對此讀音查無任何詞條，組句退回讀音原字串），則不置頂、改與其餘候選
    // 一同按「詞長降冪 → 分數降冪」排序（其讀音僅一鍵，自然沉於長詞之後）。
    // 事主 2026-09-26 之實機：注音狂打下鍵入 ㄍㄋㄋ 時，待確認音節 ㄋ 之組句預覽即原字串
    // 「ㄋ」，若仍置頂則三音節之「狗男女」等真詞恆被壓於其下。
    if let crossingPair = furiousContext.crossingPair {
      if seenValues.insert(crossingPair.value).inserted {
        anchored.append(crossingPair)
      }
    } else if !zhuyinAbbreviationGrams.isEmpty {
      // 簡拼格鏈（≥2 格）成立且**確有整詞命中**時，此「前方預覽」只覆蓋尾端一個
      // 音節，而輸入實際跨多個位置（如 ㄋ｜ㄔ 之 ㄔ）——它不是整段輸入之組句結果，置頂
      // 會把整詞簡拼候選壓後一名（實測 ㄋㄔ：窗首為單音節猜測「吃」、整詞之首「農場」
      // 退居第 2、奶茶第 7）。故與原字串回退值同級降權，俾簡拼區塊之首居首，與拼音 α
      // 窗同序（P262）。無整詞命中時則不降權——彼時尾端猜測仍是唯一有意義之候選。
      if seenValues.insert(furiousContext.preview).inserted {
        ranked.append(
          (
            keyArray: bucket, value: furiousContext.preview,
            weight: Self.rawReadingFallbackWeight, abbreviationOrder: nil
          )
        )
      }
    } else if bucket.contains(furiousContext.preview) {
      // 原字串回退值：降級入 `ranked`，權重取地板值俾其沉於同長度之真詞之後。
      if seenValues.insert(furiousContext.preview).inserted {
        ranked.append(
          (
            keyArray: bucket, value: furiousContext.preview,
            weight: Self.rawReadingFallbackWeight, abbreviationOrder: nil
          )
        )
      }
    } else {
      if seenValues.insert(furiousContext.preview).inserted {
        anchored.append((keyArray: bucket, value: furiousContext.preview))
      }
    }
    // 跨邊界候選：最後提交鍵＋前方桶的雙鍵查詢（組字器為空時不查）。
    if let lastKey = assembler.keys.last {
      for gram in copilotFrontGrams(for: [lastKey, .multipleKeys(bucket)]) {
        guard !gram.current.isEmpty else { continue }
        guard seenValues.insert(gram.current).inserted else { continue }
        ranked.append(
          (keyArray: gram.keyArray, value: gram.current, weight: gram.probability, abbreviationOrder: nil)
        )
      }
    }
    // 跨邊界整詞候選（P183）：前段為「多鍵節點／多音節」（如「電腦」）時，既有 L=1
    // 查詢涵蓋不到「覆蓋整段前鍵＋尾段」的詞——以「尾端 L 鍵（L≥2）＋尾段桶」為鍵鏈
    // 再列舉（「電腦班／電腦版」）。上限取前段鍵數與 3 之較小者，循 DP 詞長防禦。
    if assembler.keys.count >= 2 {
      let maxSuffixLength = min(assembler.keys.count, 3)
      for suffixLength in 2 ... maxSuffixLength {
        let suffixKeys = Array(assembler.keys.suffix(suffixLength))
        for gram in copilotFrontGrams(for: suffixKeys + [.multipleKeys(bucket)]) {
          guard !gram.current.isEmpty else { continue }
          guard seenValues.insert(gram.current).inserted else { continue }
          ranked.append(
            (keyArray: gram.keyArray, value: gram.current, weight: gram.probability, abbreviationOrder: nil)
          )
        }
      }
    }
    // 前方單音節候選：語言模組對讀音桶的查詢結果，依原順序取用、按 value 去重（保留先出現者）。
    for gram in copilotFrontGrams(for: [.multipleKeys(bucket)]) {
      guard !gram.current.isEmpty else { continue }
      guard seenValues.insert(gram.current).inserted else { continue }
      ranked.append(
        (keyArray: gram.keyArray, value: gram.current, weight: gram.probability, abbreviationOrder: nil)
      )
    }
    // P260：注音狂打之**簡拼整詞候選**（α 之注音對位）。cells 取自「組字器尾段之單注音鍵
    // ＋ 注拼槽之當前讀音」；`abbreviatedWordCandidates` 對各 cell 作逐位置 byte 前綴匹配
    // （單次有界 Trie 查詢，無展開表、無笛卡爾積）。與前方候選同一清單 ⇒ 沿用本函式之
    // 置頂／排序／去重；選取時由 `applyFuriousFrontCandidate` 之簡拼覆寫路徑處理。
    if !zhuyinAbbreviationGrams.isEmpty {
      for (order, gram) in zhuyinAbbreviationGrams.enumerated() {
        guard !gram.current.isEmpty else { continue }
        guard seenValues.insert(gram.current).inserted else { continue }
        ranked.append(
          (
            keyArray: gram.keyArray, value: gram.current, weight: gram.probability,
            abbreviationOrder: order
          )
        )
      }
    }
    // trail＋注拼槽聯合重切候選——「fangan」連打時 copilot 窗即呈現「反感」
    // （fan|gan）類替代切分整詞候選（與「fan gan」分開打的體驗一致）。
    furiousCoSegmentedOffers = buildFuriousCoSegmentedOffers()
    for offer in furiousCoSegmentedOffers {
      guard seenValues.insert(offer.value).inserted else { continue }
      ranked.append(
        (keyArray: offer.keyArray, value: offer.value, weight: offer.weight, abbreviationOrder: nil)
      )
    }
    // 排序鍵之「段數」：`keyArray` 為前方讀音桶本身者（桶釘候選）代表**一個**位置、
    // 其 `keyArray.count` 是桶內諸多讀音而非段數——故一律折算為 1（P261）。
    func effectiveSegmentCount(_ keyArray: [String]) -> Int {
      keyArray == bucket ? 1 : keyArray.count
    }
    let combined = anchored.map { ($0.keyArray, $0.value) } + ranked
      .stableSort { lhs, rhs in
        let lhsLength = effectiveSegmentCount(lhs.keyArray)
        let rhsLength = effectiveSegmentCount(rhs.keyArray)
        guard lhsLength == rhsLength else { return lhsLength > rhsLength }
        // 同段數：語境候選（由已提交鍵／待確認音節推得者）先於簡拼整詞候選；前者依查詢
        // 分數降冪，後者依語言模組回傳之分數序（兩來源合併排序）——如此簡拼整詞候選之
        // 相對順序與拼音 α 窗一致。
        switch (lhs.abbreviationOrder, rhs.abbreviationOrder) {
        case let (lhsOrder?, rhsOrder?): return lhsOrder < rhsOrder
        case (nil, _?): return true
        case (_?, nil): return false
        case (nil, nil): return lhs.weight > rhs.weight
        }
      }
      .map { ($0.keyArray, $0.value) }
    return combined
  }

  /// 狂打模式（狂拼／狂注）：就地確認前方候選，將其詞音配對覆寫至組字器尾端的新插入 span。
  ///
  /// 先清空注拼槽、把候選的讀音（或讀音桶）插入組字器，再對 anchor 起的新 span 覆寫
  /// 使用者指定的詞音配對。任一環節失敗時靜默退回，不更動既有狀態語義。
  /// **注拼槽之清空與還原為兩側通用**（整體快照／還原，而非拼音專屬之 `replacePinyinBuffer`）
  /// ——注音狂打亦有前方待確認音節，本函式不再假設注拼槽內是拼音字母流。
  /// 注意：僅當確認來自**使用者顯式選字**（Shift+選字鍵／滑鼠點選，`memorizePOM: true`）
  /// 時才收集 POM 觀察；Enter 固化高亮候選（`memorizePOM` 預設 false）不寫入——copilot 未經
  /// 使用者逐字確認的最佳猜測不應寫入漸退記憶模組（否則記憶的短詞會綁架長詞的組句，
  /// 如「是嗎」綁架「是媽媽」→「是嗎嗎」）。
  /// - Parameters:
  ///   - candidate: 使用者選中的前方候選。
  ///   - memorizePOM: 是否收集 POM 觀察（僅使用者顯式選字的確認路徑傳入 true）。
  public func confirmFuriousFrontCandidate(
    _ candidate: CandidateInState,
    memorizePOM: Bool = false
  ) {
    // 閘門再驗：與預覽／候選清單共用同一套守衛。
    guard hasFuriousFrontPending else { return }
    let selectionLocation = actualNodeCursorPosition
    let previousOverlay = assembler.isRerankOverlayActive ? assembler.rerankOverlay : nil
    func restorePreviousOverlayPrefix() {
      guard let previousOverlay else { return }
      _ = assembler.restoreRerankOverlayPreservingPrefix(previousOverlay)
    }
    // P164 補修：聯合重切候選（trail＋注拼槽替代切分）確認——執行切分替換、
    // trail 更新為新切分、清注拼槽；不遞交、不寫 POM 觀察（讀音層變更）。
    let sentenceBeforeCoSegmentedOffer = assembler.assembledSentence
    if applyFuriousCoSegmentedOfferIfAny(candidate: candidate) {
      if assembler.assembledSentence != sentenceBeforeCoSegmentedOffer {
        assembler.protectSpan(matching: candidate.value, near: selectionLocation)
        restorePreviousOverlayPrefix()
      }
      commitOverflownCompositionAsIntermediateIfNeeded()
      return
    }
    // α 路徑：注拼槽整段無法展開成單一音節桶（如「ysxb」）時，以簡拼整詞候選確認。
    let furiousContext = furiousFrontContext
    let abbreviatedCells = furiousContext == nil ? furiousAbbreviatedCells : nil
    guard furiousContext != nil || abbreviatedCells != nil else { return }
    invalidateFuriousTrail() // 就地選字為使用者顯式干涉：狂拼 trail 失效。
    furiousHighlightOverride = nil // 高亮覆寫僅供當拍消費。
    let bucket = furiousContext?.bucket ?? []
    guard !candidate.value.isEmpty else { return }
    let preservedSentenceBeforeConsolidation = assembler.assembledSentence
    let preservedCursorPosition = selectionLocation
    // 注拼槽暫存整體快照：拼音側為待切分之字母流、注音側為未完成之音節。
    // 前方候選一旦套用，該暫存即被候選之讀音覆蓋，故先清空；失敗時整槽還原
    // （比逐欄重建更忠實，且兩側共用同一段碼）。
    let composerBackup = composer
    // 雙拼：該拍之「未完成讀音」即待配之首鍵（碼未成，故組音區尚空）。使用者既已顯式選字，
    // 翻譯狀態機之該首鍵即告消耗——否則緊接之次鍵會與同一首鍵再次成碼（同一音節重複入庫）。
    let consumesDualpinFirstKey = typingMode == .DualPin && composer.romajiBuffer.isEmpty
    composer.clear()
    // 中英混合輸入回退側：讀音素材住混打緩衝區。候選一旦套用，該緩衝即被候選之讀音
    // 取代（與注拼槽同理）⇒ 一併清空；套用失敗時整段還原（與 `composerBackup` 同構）。
    let mixedAlnumBackup = mixedAlnumConfig.buffer
    let clearsMixedAlnumBuffer = mixedAlnumZhuyinFuriousInEffect
    if clearsMixedAlnumBuffer { mixedAlnumConfig.resetContent() }
    // 三路徑套用（置頂無橫跨／跨邊界／前方單音節）共用於真實確認與高亮預覽。
    var pomObservation: Homa.PerceptionIntel?
    let outcome = applyFuriousFrontCandidate(
      candidate, to: assembler, bucket: bucket,
      appendsPendingAbbreviation: abbreviatedCells != nil,
      perceptionHandler: memorizePOM ? { pomObservation = $0 } : nil
    )
    switch outcome {
    case .failed:
      // 失敗防禦：復原注拼槽暫存（與混打緩衝），靜默退回。
      composer = composerBackup
      if clearsMixedAlnumBuffer { mixedAlnumConfig.buffer = mixedAlnumBackup }
      return
    case .inserted:
      // 覆寫失敗：保留已插入讀音（組句結果與 copilot 預覽一致）。
      assembler.protectSpan(matching: candidate.value, near: preservedCursorPosition)
      restorePreviousOverlayPrefix()
      if consumesDualpinFirstKey { dualpinFlushPending() }
      commitOverflownCompositionAsIntermediateIfNeeded()
      return
    case .overridden:
      assembler.protectSpan(matching: candidate.value, near: preservedCursorPosition)
      restorePreviousOverlayPrefix()
    }
    if consumesDualpinFirstKey { dualpinFlushPending() }
    // 僅使用者顯式選字（memorizePOM）才進入 POM 觀察；Enter 固化高亮候選不寫入。
    if memorizePOM {
      memorizeFuriousPOMObservation(
        pomObservation,
        previouslyAssembled: preservedSentenceBeforeConsolidation,
        cursor: preservedCursorPosition
      )
    }
    commitOverflownCompositionAsIntermediateIfNeeded()
  }

  /// 標準選字窗內所選之候選若屬注音狂打之「簡拼整詞候選」，則改走狂打之套用路徑。
  ///
  /// copilot 窗交棒至標準選字窗之後，組字器內只有單注音格鍵，而該窗所見之整詞候選係由
  /// `furiousZhuyinAbbreviationCandidatesForStandardWindow` 併入者（其檢索為逐位置前綴）。
  /// 該批候選之 keyArray 與組字器鍵鏈**不同源** ⇒ 普通路徑之 `consolidateNode` 會因 `Homa`
  /// 之守衛（目標節點須已含該 keyArray）而**靜默落空**（P258 已實錄同型之坑），故須改走本路徑：
  /// 先移除尾段之單注音格鍵、再整段插入該詞之讀音、末了覆寫。
  /// - Returns: 是否已處理（true＝呼叫端不再走普通候選路徑）。
  @discardableResult
  public func confirmFuriousAbbreviatedCandidateFromStandardWindow(_ candidate: CandidateInState) -> Bool {
    let frontCandidates = furiousZhuyinAbbreviationCandidatesForStandardWindow
    guard !candidate.value.isEmpty,
          frontCandidates.contains(where: {
            $0.keyArray == candidate.keyArray && $0.value == candidate.value
          })
    else { return false }
    invalidateFuriousTrail() // 使用者顯式選字：狂打狀態失效（與 copilot 之就地選字同義）。
    furiousHighlightOverride = nil // 高亮覆寫僅供當拍消費。
    let preservedSentenceBeforeConsolidation = assembler.assembledSentence
    let preservedCursorPosition = actualNodeCursorPosition
    var pomObservation: Homa.PerceptionIntel?
    let outcome = applyFuriousFrontCandidate(
      candidate, to: assembler, bucket: [],
      perceptionHandler: { pomObservation = $0 }
    )
    switch outcome {
    case .failed:
      return false // 靜默退回：交還普通候選路徑（其失敗亦不更動組字器）。
    case .inserted, .overridden:
      assembler.protectSpan(matching: candidate.value, near: preservedCursorPosition)
    }
    memorizeFuriousPOMObservation(
      pomObservation,
      previouslyAssembled: preservedSentenceBeforeConsolidation,
      cursor: preservedCursorPosition
    )
    commitOverflownCompositionAsIntermediateIfNeeded()
    return true
  }

  /// 狂打之就地選字（copilot 窗）與標準窗選字所共用之 POM 觀察寫入。
  ///
  /// 兩者皆屬「使用者顯式選字」，故共用同一段；Enter 固化高亮候選不經此路徑。
  private func memorizeFuriousPOMObservation(
    _ rawObservation: Homa.PerceptionIntel?,
    previouslyAssembled: [Homa.GramInPath],
    cursor: Int
  ) {
    var pomObservation = rawObservation
    if let adjustedObservation = Homa.makePerceptionIntel(
      previouslyAssembled: previouslyAssembled,
      currentAssembled: assembler.assembledSentence,
      cursor: cursor
    ) {
      pomObservation = adjustedObservation
    }
    if let pomObservation, pomObservation.scoreFromLM > -12,
       prefs.fetchSuggestionsFromPerceptionOverrideModel {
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

  /// 生成「正在輸入」狀態。相關的內容會被拿給狀態機械用來處理在電腦螢幕上顯示的內容。
  /// - Parameters:
  ///   - sansReading: 不顯示組音區/組筆區。
  ///   - guarded: 是否在該狀態的顯示文字為空的時候顯示替補空白字元，否則 InputMethodKit 無法正常攔截方向鍵事件。
  /// - Returns: 生成的「正在輸入」狀態。
  public func generateStateOfInputting(
    sansReading: Bool = false,
    guarded: Bool = false
  )
    -> State {
    furiousHighlightOverride = nil // 高亮覆寫僅供當拍消費（高亮預覽不走本函數）。
    if isConsideredEmptyForNow, !guarded { return State.ofAbortion() }
    restoreBackupCursor() // 只要叫了 Inputting 狀態，就盡可能還原游標備份。
    var segHighlightedAt: Int?
    let handleAsCodePointInput = currentTypingMethod == .codePoint && !sansReading
    let handleAsRomanNumeralInput = currentTypingMethod == .romanNumerals && !sansReading
    // 先提出來讀音資料，減輕運算負擔。
    let noReading = sansReading || [.codePoint, .romanNumerals].contains(currentTypingMethod)
    let furiousContext: (
      bucket: [String], preview: String, crossingPair: CandidateInState?,
      assembledMainValues: [String], tailReading: String?,
      assembledSentence: [Homa.GramInPath], copilotLength: Int
    )? = noReading ? nil : furiousFrontContext
    let furiousPreview: String? = furiousContext?.preview
    /// 「更新內文組字區 (Update the composing buffer)」是指要求客體軟體將組字緩衝區的內容
    /// 換成由此處重新生成的原始資料在 IMEStateData 當中生成的 NSAttributeString。
    var displayTextSegments: [String] = handleAsCodePointInput || handleAsRomanNumeralInput
      ? [strCodePointBuffer]
      : compositionBufferDisplayTextSegments(reflectBPMFVS: !sansReading)
    // 狂拼模式：主段顯示與前方預覽同源於 copilot 全句組句（含邊界文脈），取代 main
    // 組字器自身的組句結果；主段節點數可能與 main 組字器不同，故原始片段同步退位。
    if let furiousContext {
      displayTextSegments = furiousContext.assembledMainValues
    }
    // 原始（未經 BPMFVS 投影）的文字片段。僅在 BPMFVS 投影啟用時才需要額外追蹤。
    var rawSegments: [String]? = (!handleAsCodePointInput && !handleAsRomanNumeralInput && !sansReading)
      ? rawDisplayTextSegmentsIfNeeded
      : nil
    if furiousContext != nil { rawSegments = nil }
    var cursor = handleAsCodePointInput || handleAsRomanNumeralInput
      ? displayTextSegments.joined().count
      : convertCursorForDisplay(assembler.cursor)
    // 狂拼模式：游標恆在組字區最前端（= 主段範圍末端），直接以主段字數定位，
    // 避免 main 組字器組句與 copilot 主段分段差異造成顯示游標偏移。
    if furiousContext != nil {
      cursor = displayTextSegments.joined().count
    }
    let cursorSansReading = cursor
    // ★ 中英混合輸入回退：**組字區之讀音欄顯示混打緩衝之原文**（該緩衝即「當前正在
    // 組裝的讀音」，故與純注音／拼音之讀音欄語義一致）。此前該原文只以 Tooltip 呈現；
    // 本調整對混打**全局生效**（與注音狂打之開關無涉）——狂打未啟用時讀音欄同樣顯示之。
    // 純狂打側不受影響：其素材住注拼槽，`readingForDisplay` 本即取該處。
    let mixedAlnumReading: String? = {
      guard prefs.mixedAlphanumericalEnabled, !mixedAlphanumericalBuffer.isEmpty else { return nil }
      return mixedAlphanumericalBuffer
    }()
    // ★ 雙拼模式：待配之首鍵**原樣顯示**（雙拼使用者未必識得注音，故不作文音前綴之展開）。
    // 此顯示只入組字區、不入注拼槽；`dualpinPendingDisplayText` 不觸發方案解析。
    let dualpinReading = dualpinPendingDisplayText
    let reading: String = noReading
      ? ""
      : (dualpinReading ?? mixedAlnumReading ?? furiousPreview ?? readingForDisplay)
    if !reading.isEmpty {
      var newDisplayTextSegments = [String]()
      var temporaryNode = ""
      var charCounter = 0
      for node in displayTextSegments {
        for char in node {
          if charCounter == cursor {
            newDisplayTextSegments.append(temporaryNode)
            temporaryNode = ""
            // 處理在組字區中間或者最後方插入游標的情形。
            segHighlightedAt = newDisplayTextSegments.count
            newDisplayTextSegments.append(reading)
          }
          temporaryNode += String(char)
          charCounter += 1
        }
        newDisplayTextSegments.append(temporaryNode)
        temporaryNode = ""
      }
      if newDisplayTextSegments == displayTextSegments {
        // 處理在組字區最前方插入游標的情形。
        segHighlightedAt = newDisplayTextSegments.count
        newDisplayTextSegments.append(reading)
      }
      displayTextSegments = newDisplayTextSegments
      cursor += reading.count
      // 同步將讀音插入到原始文字片段。
      if let raw = rawSegments {
        rawSegments = Self.insertReadingIntoSegments(
          in: raw,
          reading: reading,
          at: cursorSansReading
        )
      }
    }
    for i in 0 ..< displayTextSegments.count {
      displayTextSegments[i] = displayTextSegments[i].trimmingCharacters(in: .newlines)
    }
    if var raw = rawSegments {
      for i in 0 ..< raw.count {
        raw[i] = raw[i].trimmingCharacters(in: .newlines)
      }
      rawSegments = raw
    }
    /// 這裡生成準備要拿來回呼的「正在輸入」狀態。
    var result = State.ofInputting(
      displayTextSegments: displayTextSegments,
      cursor: cursor, highlightAt: segHighlightedAt
    )
    result.marker = cursorSansReading
    result.data.rawDisplayTextSegments = rawSegments
    /// 選字窗角色：狂打之讀音素材確實存在時，本狀態即是 copilot 窗之狀態。
    /// 角色隨狀態而走——窗體自此只問角色，不再自行以「`unfinishedReading` 是否為 nil」反推。
    /// 一般 `.ofInputting` 狀態無候選窗可言，故角色留白（`.ofNone`）。
    if hasFuriousFrontPending { result.data.candidatePanelRole = .ofFuriousCopilot }
    /// 特殊情形，否則方向鍵事件無法正常攔截。
    if guarded, result.displayTextSegments.joined().isEmpty {
      result.data.displayTextSegments = [" "]
      result.cursor = 0
      result.marker = 0
    }
    /// 未完成讀音後方之游標位置：凡生成 `.ofInputting` 狀態皆賦值。
    /// 未完成讀音（組字區內顯示的那段讀音）非空時，該值即其插入處（該讀音自該處起向前展開）；
    /// 讀音為空時，直接繼承當前輸入游標位置——如此一來，本值於輸入狀態恆有定義，
    /// 消費端（如 Tooltip 之錨定）無須再分辨「有無未完成讀音」。
    /// 該插入處亦即上文的 `cursorSansReading`（先前已寫入 `result.marker`）；之所以須另行留存，
    /// 是因為 Session 端之 `getMitigatedState(_:)` 於 `clientMitigationLevel < 2` 時會把
    /// 狀態之 `marker` 拉平至 `cursor`（IMK 要求 selectionRange 之長度為 0）。
    result.data.cursorPosRightBehindTheUnfinishedReading = reading.isEmpty
      ? result.cursor
      : cursorSansReading
    /// 中英混打模式：以 Tooltip 顯示目前 ASCII buffer 的原始內容，方便使用者識別輸入狀態。
    /// 第二行顯示游標最前方正在組裝的注音讀音預覽（注拼槽為空時不附加該行）；
    /// 該讀音之呈現沿用 Tooltip 既有規則，故「以漢語拼音顯示組字區讀音」與直排與否一體適用。
    /// 狂拼模式：預覽啟用時附加前方候選清單，使候選窗常駐顯示。
    if let furiousContext {
      let tailCandidates = buildFuriousFrontCandidates(from: furiousContext)
      if !tailCandidates.isEmpty { result.candidates = tailCandidates }
    }
    /// 狂拼模式：注拼槽整段無法展開成單一音節桶（如「ysxb」）時，
    /// 以整詞簡拼查詢（R2-α）生成候選，使簡拼整詞在 copilot 窗中可選。
    if furiousContext == nil, let abbreviatedCells = furiousAbbreviatedCells {
      let abbreviatedCandidates = buildFuriousAbbreviatedCandidates(cells: abbreviatedCells)
      if !abbreviatedCandidates.isEmpty { result.candidates = abbreviatedCandidates }
    }
    /// 讀音原文之落點：**copilot 候選窗在場時由該窗頂端之「未完成讀音」區域承載**
    /// （見 `unfinishedReading` 之資料源），Tooltip 讓位——兩者本即重疊於畫面同一處，
    /// 一併顯示即同一段原文說兩次。
    /// 候選窗缺席時則分兩側：**中英混合輸入回退**以 Tooltip 承載其讀音（注拼槽之讀音預覽
    /// 行）；拼音狂打側則以 Tooltip 承載注拼槽暫存之原始拼音，讓使用者仍能核對自己實際
    /// 敲下的字母（候選窗顯示時抑制之，原文之可見性改由固化後正常選字窗的 revlookup 承擔）。
    /// α 路徑查無命中時亦顯示暫存拼音。
    ///
    /// - Important: **混打側之 Tooltip 只承載讀音、不承載其 ASCII 原文**：該原文自 P273 起
    ///   已由組字區之**讀音欄**全局承載（本檔上方之 `mixedAlnumReading`），而該欄與本 Tooltip
    ///   同拍並陳於畫面 ⇒ 原文再入 Tooltip 即同一段內容說兩次。讀音則非重複——組字區讀音欄
    ///   於混打態承載的是原文，讀音本身只另有（狂打並存時之）copilot 窗可示。
    /// - Important: 本段須**置於候選清單生成之後**——混打側之判準即「窗在不在場」，
    ///   而窗之有無取決於 `result.candidates`，故提前判讀會把「窗將開」誤判為「窗不在場」。
    if result.tooltip.isEmpty, result.candidates.isEmpty {
      if prefs.mixedAlphanumericalEnabled, !mixedAlphanumericalBuffer.isEmpty {
        result.tooltip = inlineReadingPreview
      } else if furiousPreview != nil || (furiousContext == nil && furiousAbbreviatedCells != nil) {
        result.tooltip = composer.romajiBuffer
      }
      result.tooltipDuration = 0 // 設為 0 使 Tooltip 恆久顯示，直到該原文被確認或清除。
    }
    return result
  }

  func compositionBufferDisplayTextSegments(reflectBPMFVS: Bool = true) -> [String] {
    guard reflectBPMFVS,
          prefs.reflectBPMFVSInCompositionBuffer,
          prefs.specifyCmdOptCtrlEnterBehavior == 4
    else {
      return assembler.assembledSentence.values
    }
    return assembler.assembledSentence.map {
      guard !$0.isReadingMismatched else { return $0.value }
      return BPMFVS.convert(value: $0.value, readings: Array($0.keyArray))
    }
  }

  /// 當 BPMFVS 投影處於啟用狀態時，回傳原始（未投影）的組字區文字片段。否則回傳 nil。
  var rawDisplayTextSegmentsIfNeeded: [String]? {
    guard prefs.reflectBPMFVSInCompositionBuffer,
          prefs.specifyCmdOptCtrlEnterBehavior == 4
    else { return nil }
    return assembler.assembledSentence.values
  }

  /// 將讀音插入到文字片段陣列的指定游標位置。
  static func insertReadingIntoSegments(
    in segments: [String],
    reading: String,
    at cursor: Int
  )
    -> [String] {
    var newSegments = [String]()
    var temporaryNode = ""
    var charCounter = 0
    for node in segments {
      for char in node {
        if charCounter == cursor {
          newSegments.append(temporaryNode)
          temporaryNode = ""
          newSegments.append(reading)
        }
        temporaryNode += String(char)
        charCounter += 1
      }
      newSegments.append(temporaryNode)
      temporaryNode = ""
    }
    if newSegments == segments {
      newSegments.append(reading)
    }
    return newSegments
  }

  /// 組字區可以投影成 BPMFVS 顯示，但一般遞交流程只能吃原始內容。
  public func committableDisplayText(sansReading: Bool = false) -> String {
    let handleAsCodePointInput = currentTypingMethod == .codePoint && !sansReading
    let handleAsRomanNumeralInput = currentTypingMethod == .romanNumerals && !sansReading
    var displayTextSegments: [String] = handleAsCodePointInput || handleAsRomanNumeralInput
      ? [strCodePointBuffer]
      : compositionBufferDisplayTextSegments(reflectBPMFVS: false)
    displayTextSegments = displayTextSegments.map { $0.trimmingCharacters(in: .newlines) }
    var displayedText = displayTextSegments.joined()
    let noReading = sansReading || [.codePoint, .romanNumerals].contains(currentTypingMethod)
    // ★ 中英混打緩衝之原文**不屬本存取器**：該原文一律由呼叫端自行追加（P280 之語義
    // ——逃生口先取出原文、再清空緩衝、最後取已組字之中文），故 `reading` 不得再把它
    // 當成「未完成讀音」插入，否則同一段原文會被遞交兩次（實測：關閉
    // `trimUnfinishedReadingsOnCommit` 後，`su` 之遞交得 `susu`）。
    let hasPendingMixedAlnumBuffer = !mixedAlphanumericalBuffer.isEmpty
    // 狂拼模式：遞交內容與 composition buffer 顯示同源於 copilot 全句組句
    // （主段＋前方預覽），確保 IMK 強制遞交（CpLk 等）與所見一致。狂拼的前方
    // 預覽是 copilot 組句後的中文文字、並非未完成拼寫的原文拼音，故 sansReading
    // （剔除未完成讀音）不適用於此分支——否則 CpLk 等強制遞交會遞交組字器自身的
    // 組句結果、與內文組字區顯示不符。
    // （Enter 直遞已定案為「固化＋停留」，不再走此全句遞交路徑。）
    if let furiousContext = [.codePoint, .romanNumerals].contains(currentTypingMethod)
      ? nil : furiousFrontContext {
      let mainText = furiousContext.assembledMainValues.joined()
      // ★ 中英混打＋注音狂打並存時，前方讀音素材住**混打緩衝區**、非 copilot 之投機預覽
      // ——該情境下組字區讀音欄所示即緩衝原文，故遞交內容只取 copilot 之主段，原文由
      // 呼叫端追加（上述語義）。純狂打側照舊：該側之顯示與遞交同為前方預覽。
      if mixedAlnumZhuyinFuriousInEffect { return mainText }
      return mainText + furiousContext.preview
    }
    let reading: String = (noReading || hasPendingMixedAlnumBuffer)
      ? ""
      : (furiousTypingPreviewedReading ?? readingForDisplay)
    guard !reading.isEmpty else { return displayedText }
    let cursor = max(min(convertCursorForDisplay(assembler.cursor), displayedText.count), 0)
    let insertionIndex = displayedText.index(displayedText.startIndex, offsetBy: cursor)
    displayedText.insert(contentsOf: reading, at: insertionIndex)
    return displayedText
  }

  /// 生成「在有單獨的前置聲調符號輸入時」的工具提示。
  var tooltipForStandaloneIntonationMark: String {
    guard !isComposerUsingPinyin else { return "" }
    guard composer.hasIntonation(withNothingElse: true) else { return "" }
    guard composer.intonation.value != " " else { return "" }
    var result = ContiguousArray<String>()
    result
      .append(
        "i18n:StateOfInputting.Tooltip.IntonationMarkInstruction".i18n
      )
    if prefs.acceptLeadingIntonations {
      result.append("\n")
      result.append("i18n:StateOfInputting.Tooltip.AttemptCombinePhonabet".i18n)
    }
    return result.joined()
  }

  /// 將組字器內的游標位置資料轉換成可以正確顯示的游標位置資料。
  /// - Parameter rawCursor: 原始游標。
  /// - Returns: 用以顯示的游標。
  func convertCursorForDisplay(_ rawCursor: Int) -> Int {
    var composedStringCursorIndex = 0
    var readingCursorIndex = 0
    for theNode in assembler.assembledSentence {
      let strNodeValue = theNode.value
      /// 藉下述步驟重新將「可見游標位置」對齊至「組字器內的游標所在的讀音位置」。
      /// 每個節錨（NodeAnchor）都有自身的幅節長度（segLength），可以用來
      /// 累加、以此為依據，來校正「可見游標位置」。
      let segLength: Int = theNode.keyArray.count
      if readingCursorIndex + segLength <= rawCursor {
        composedStringCursorIndex += strNodeValue.count
        readingCursorIndex += segLength
        continue
      }
      if !theNode.isReadingMismatched {
        strNodeValue.forEach { _ in
          if readingCursorIndex < rawCursor {
            composedStringCursorIndex += 1
            readingCursorIndex += 1
          }
        }
        continue
      }
      guard readingCursorIndex < rawCursor else { continue }
      composedStringCursorIndex += strNodeValue.count
      readingCursorIndex += segLength
      readingCursorIndex = min(readingCursorIndex, rawCursor)
    }
    return composedStringCursorIndex
  }

  // MARK: - 用以生成候選詞陣列及狀態

  /// 拿著給定的候選字詞陣列資料內容，切換至選字狀態。
  /// - Returns: 回呼一個新的選詞狀態，來就給定的候選字詞陣列資料內容顯示選字窗。
  public func generateStateOfCandidates(dodge: Bool = true) -> State {
    guard let session = session else { return State.ofAbortion() }
    let cursorPriorToCandidateSelection = assembler.cursor
    if dodge, session.state.type == .ofInputting {
      dodgeInvalidEdgeCursorForCandidateState()
    }
    if restoreCursorAfterSelectingCandidate, backupCursor == nil {
      backupCursor = cursorPriorToCandidateSelection
    }
    var result = State.ofCandidates(
      candidates: generateArrayOfCandidates(fixOrder: prefs.useFixedCandidateOrderOnSelection),
      displayTextSegments: compositionBufferDisplayTextSegments(),
      cursor: assembler.cursor
    )
    result.data.rawDisplayTextSegments = rawDisplayTextSegmentsIfNeeded
    // 圈選範圍：前置模式把 marker 往 `.rear` 推、覆蓋「結束於游標」的那個節點；
    // 後置模式則相反，游標停在待選節點之後端，須把 marker 往 `.front` 推。
    // 游標若已在前方盡頭（`cursor == length`），往 `.front` 推會 `cursorAlreadyAtBorder`。
    // 此時待選節點即「結束於游標」者（與 `fetchRawQueriedCandidatesFromAssembler` 之
    // `.endAt` 臂同源），故改往 `.rear` 推；不得以 `min(cursor + 1, length)` 一類寫法
    // 繞過節點邊界（那會把範圍截在半個節點上）。
    // 圈選範圍在副本上演算。marker 的 setter 會使 rerank overlay 失效；候選窗重建
    // 不得清掉同回合剛套用的 overlay，也不得 bump generation。
    let markerAssembler = assembler.copy
    if prefs.useRearCursorMode {
      let isAtFrontEdge = markerAssembler.isCursorAtAssemblerEdge(direction: .front)
      try? markerAssembler.jumpCursorBySegment(
        to: isAtFrontEdge ? .rear : .front,
        isMarker: true
      )
    } else {
      try? markerAssembler.jumpCursorBySegment(to: .rear, isMarker: true)
    }
    result.marker = markerAssembler.marker
    return result
  }

  // MARK: - 用以接收關聯詞語陣列且生成狀態

  /// 拿著給定的關聯詞語陣列資料內容，切換至關聯詞語狀態。
  ///
  /// 這次重寫時，針對「generateStateOfAssociates」這個（用以生成帶有
  /// 關聯詞語候選清單的結果的狀態回呼的）函式進行了小幅度的重構處理，使其始終
  /// 可以從 Core 部分的「generateArrayOfAssociates」函式獲取到一個內容類型
  /// 為「String」的標準 Swift 陣列。這樣一來，該關聯詞語狀態回呼函式將始終能
  /// 夠傳回正確的結果形態、永遠也無法傳回 nil。於是，所有在用到該函式時以
  /// 回傳結果類型判斷作為合法性判斷依據的函式，全都將依據改為檢查傳回的陣列
  /// 是否為空：如果陣列為空的話，直接回呼一個空狀態。
  ///
  /// 該函式僅用於 InputSession，因為 InputHandler 內部可以直接存取 generateArrayOfAssociates().
  /// - Parameters:
  ///   - key: 給定的索引鍵（也就是給定的關聯詞語的開頭字）。
  /// - Returns: 回呼一個新的關聯詞語狀態，來就給定的關聯詞語陣列資料內容顯示選字窗。
  public func generateStateOfAssociates(withPair pair: KeyValuePaired) -> State {
    State.ofAssociates(candidates: generateArrayOfAssociates(withPair: pair))
  }

  // MARK: - 用以處理就地新增自訂語彙時的行為

  /// 用以處理就地新增自訂語彙時的行為。
  /// - Parameters:
  ///   - input: 輸入按鍵訊號。
  /// - Returns: 將按鍵行為「是否有處理掉」藉由 IMKInputSessionController 回報給 IMK。
  func handleMarkingState(input: InputSignalProtocol) -> Bool {
    guard let session = session else { return false }
    let state = session.state

    if input.isEsc {
      session.switchState(generateStateOfInputting())
      return true
    }

    // 阻止用於行內注音輸出的熱鍵。
    if input.isHoldingAll([.control, .command]), input.isEnter {
      errorCallback?("1198E3E5")
      return true
    }

    // Enter
    if input.isEnter {
      var tooltipMessage = "i18n:PhraseOperation.AddBoostUserPhraseSucceeded"
      var tooltipColorState: TooltipColorState = .normal
      // 先判斷是否是在摁了降權組合鍵的時候目標不在庫。
      if input.isHoldingAll([.shift, .command]) {
        tooltipMessage = "i18n:PhraseOperation.NerfUserPhraseSucceeded"
        tooltipColorState = .succeeded
      }
      if !state.isMarkedLengthValid {
        errorCallback?("9AAFAC00")
        return true
      }
      let areWeUnfiltering = state.markedTargetIsCurrentlyFiltered
      if !session.performUserPhraseOperation(addToFilter: false) {
        errorCallback?("5B69CC8D")
        return true
      }
      if areWeUnfiltering {
        tooltipMessage = "i18n:PhraseOperation.UnfilterPhraseSucceeded"
        tooltipColorState = .succeeded
      }
      // 就地加詞／控頻成功時，附記本次寫入之記錄（詞與讀音分列兩行；只取當前繁簡模式那一列）。
      // 移出濾除清單者並非添入或控頻，故不附記。
      var tooltipText = tooltipMessage.i18n
      if !areWeUnfiltering {
        let recordLine = IMEStateParsed(state).userPhraseOperationRecordLine
        if !recordLine.isEmpty {
          tooltipText += "\n" + recordLine
        }
      }
      var newState = generateStateOfInputting()
      newState.tooltip = tooltipText
      newState.data.tooltipColorState = tooltipColorState
      newState.tooltipDuration = 1.85
      session.switchState(newState)
      return true
    }

    // BackSpace & Delete
    if input.isBackSpace || input.isDelete {
      let tooltipMessage = "i18n:PhraseOperation.FilterUserPhraseSucceeded"
      guard let filterabilityChecker else {
        errorCallback?("FF333223")
        return true
      }
      let isMarkingFilterable = filterabilityChecker(state.data)
      if !isMarkingFilterable {
        errorCallback?("1F88B191")
        return true
      }
      if !session.performUserPhraseOperation(addToFilter: true) {
        errorCallback?("68D3C6C8")
        return true
      }
      var newState = generateStateOfInputting()
      newState.tooltip = tooltipMessage.i18n
      newState.data.tooltipColorState = .warning
      newState.tooltipDuration = 1.85
      session.switchState(newState)
      return true
    }

    // Shift + BackwardArrow
    if input.isCursorBackward, input.isShiftHeld {
      let moved: Bool = {
        if input.isHoldingAny([.command, .option]) {
          return (try? assembler.jumpCursorBySegment(to: .rear, isMarker: true)) != nil
        } else {
          return (try? assembler.moveCursorStepwise(to: .rear, isMarker: true)) != nil
        }
      }()
      guard moved else {
        errorCallback?("D326DEA3")
        return true
      }
      var marking = State.ofMarking(
        displayTextSegments: state.displayTextSegments,
        markedReadings: Array(assembler.actualKeys[currentMarkedRange()]),
        cursor: convertCursorForDisplay(assembler.cursor),
        marker: convertCursorForDisplay(assembler.marker),
        rawDisplayTextSegments: state.data.rawDisplayTextSegments
      )
      marking.tooltipBackupForInputting = state.tooltipBackupForInputting
      if let generator = markingTooltipGenerator {
        let result = generator(marking)
        marking.data.tooltip = result.tooltip
        marking.data.tooltipColorState = result.colorState
      }
      session.switchState(marking.markedRange.isEmpty ? marking.convertedToInputting : marking)
      return true
    }

    // Shift + ForwardArrow
    if input.isCursorForward, input.isShiftHeld {
      let moved: Bool = {
        if input.isHoldingAny([.command, .option]) {
          return (try? assembler.jumpCursorBySegment(to: .front, isMarker: true)) != nil
        } else {
          return (try? assembler.moveCursorStepwise(to: .front, isMarker: true)) != nil
        }
      }()
      guard moved else {
        errorCallback?("9B51408D")
        return true
      }
      var marking = State.ofMarking(
        displayTextSegments: state.displayTextSegments,
        markedReadings: Array(assembler.actualKeys[currentMarkedRange()]),
        cursor: convertCursorForDisplay(assembler.cursor),
        marker: convertCursorForDisplay(assembler.marker),
        rawDisplayTextSegments: state.data.rawDisplayTextSegments
      )
      marking.tooltipBackupForInputting = state.tooltipBackupForInputting
      if let generator = markingTooltipGenerator {
        let result = generator(marking)
        marking.data.tooltip = result.tooltip
        marking.data.tooltipColorState = result.colorState
      }
      session.switchState(marking.markedRange.isEmpty ? marking.convertedToInputting : marking)
      return true
    }

    // 波浪符號鍵：以當前標記內容調出服務選單。
    if input.isSymbolMenuPhysicalKey, !state.markedRange.isEmpty {
      let kvPair = state.data.userPhraseKVPair
      let handled = handleServiceMenuInitiation(candidateText: kvPair.value, reading: kvPair.keyArray)
      if handled { return true }
    }

    return false
  }

  // MARK: - 標點輸入的處理

  /// 標點輸入的處理。
  /// - Parameters:
  ///   - customPunctuation: 自訂標點索引鍵頭。
  /// - Returns: 將按鍵行為「是否有處理掉」藉由 IMKInputSessionController 回報給 IMK。
  func handlePunctuation(_ customPunctuation: String) -> Bool {
    guard let session = session else { return false }

    if !currentLM.lxQuerier.hasUnigrams(for: [customPunctuation]) {
      return false
    }

    // 狂拼模式：注拼槽尚有未完成讀音（hasFuriousFrontPending）時，先把前方讀音固化進
    // 組字器（與空白鍵／Tab／Enter 同語義），再讓標點正常插入——未完成讀音不再擋下標點
    // 輸入（消除 A9B69908D 蜂鳴）。固化失敗（如無法展開成讀音桶的無效前綴）時維持
    // 既有蜂鳴行為。
    if !isComposerOrCalligrapherEmpty, hasFuriousFrontPending {
      solidifyFuriousFrontReading()
    }

    guard isComposerOrCalligrapherEmpty else {
      // 注音沒敲完的情況下，無視標點輸入。
      errorCallback?("A9B69908D")
      return true
    }

    guard (try? assembler.insertKeyPreservingRerankOverlay(customPunctuation)) != nil else {
      errorCallback?("C0793A6D: 得檢查對應的語言模組的 hasUnigramsFor() 是否有誤判之情形。")
      return true
    }

    // 一邊吃一邊屙（僅對位列黑名單的 App 用這招限制組字區長度）。
    let textToCommit = commitOverflownComposition
    var inputting = generateStateOfInputting()
    inputting.textToCommit = textToCommit
    session.switchStatePreservingRerankOverlay(inputting, caller: #function, line: #line)

    // 從這一行之後開始，就是針對逐字選字模式的單獨處理。
    guard prefs.useSCPCTypingMode, isComposerOrCalligrapherEmpty else { return true }

    let candidateState = generateStateOfCandidates()
    switch candidateState.candidates.count {
    case 2...:
      session.switchStatePreservingRerankOverlay(candidateState, caller: #function, line: #line)
    case 1:
      clear() // 這句不要砍，因為下文可能會回呼 candidateState。
      if let strToCommit = candidateState.candidates.first?.value, !strToCommit.isEmpty {
        session.switchState(State.ofCommitting(textToCommit: strToCommit))
      } else {
        session.switchState(candidateState)
      }
    default: errorCallback?("8DA4096E")
    }
    return true
  }

  // MARK: - Enter 鍵的處理，包括對其他修飾鍵的應對。

  /// Enter 鍵的處理。
  /// - Parameters:
  ///   - input: 輸入按鍵訊號。
  ///   - readingOnly: 是否僅遞交讀音。
  ///   - associatesData: 給定的關聯詞語資料陣列。
  ///   該部分僅對 .ofInputting() 狀態有效、且不能是漢音符號模式與內碼輸入模式。
  /// - Returns: 將按鍵行為「是否有處理掉」藉由 IMKInputSessionController 回報給 IMK。
  @discardableResult
  func handleEnter(
    input: InputSignalProtocol, readingOnly: Bool = false,
    associatesData: () -> ([CandidateInState]) = { [] }
  )
    -> Bool {
    guard let session = session else { return false }
    // 閂滯於英打時：Enter 為解除鍵。
    // 解除後放行：此刻緩衝恆空、無物可遞交，若攔截則使用者在終端機情境下會喫不到換行。
    // 本分支須置於 `.ofInputting` 護欄之前——閂滯態之 state 恆為 `.ofEmpty`。
    if mixedAlnumConfig.isLatchedToAlnum {
      releaseLatchedAlnumState(announce: true)
      return false
    }
    let state = session.state

    // Special handling for roman numerals mode with buffer content
    if currentTypingMethod == .romanNumerals, !strCodePointBuffer.isEmpty {
      return commitRomanNumeral(session: session)
    }

    guard currentTypingMethod == .vChewingFactory else {
      return revolveTypingMethod(to: .vChewingFactory)
    }

    guard state.type == .ofInputting else { return false }

    if prefs.mixedAlphanumericalEnabled, !mixedAlphanumericalBuffer.isEmpty {
      composer.clear()
      let asciiText = mixedAlphanumericalBuffer
      mixedAlphanumericalBuffer.removeAll()
      // 一併 commit 組字區中已組好的中文（若有）。
      let chineseText = committableDisplayText(sansReading: true)
      session.switchState(State.ofCommitting(textToCommit: chineseText + asciiText))
      return true
    }

    var displayedText = committableDisplayText()

    if input.commonKeyModifierFlags == [.option, .shift] {
      displayedText = displayedText.map(\.description).joined(separator: " ")
    } else if readingOnly {
      displayedText = commissionByCtrlCommandEnter()
    } else if input.isHoldingAll([.command, .control]) {
      displayedText = input.isOptionHeld
        ? commissionByCtrlOptionCommandEnter(isShiftPressed: input.isShiftHeld)
        : commissionByCtrlCommandEnter(isShiftPressed: input.isShiftHeld)
    }

    session.switchState(State.ofCommitting(textToCommit: displayedText))

    associatedPhrases: if !prefs.useSCPCTypingMode, prefs.associatedPhrasesEnabled {
      guard input.commonKeyModifierFlags == .shift else { break associatedPhrases }
      guard isComposerOrCalligrapherEmpty else { break associatedPhrases }
      let associatedCandidates = associatesData()
      guard !associatedCandidates.isEmpty else { break associatedPhrases }
      session.switchState(State.ofAssociates(candidates: associatedCandidates))
    }

    return true
  }

  // MARK: - 處理 BackSpace (macOS Delete) 按鍵行為

  /// 處理 BackSpace (macOS Delete) 按鍵行為。
  /// - Parameters:
  ///   - input: 輸入按鍵訊號。
  /// - Returns: 將按鍵行為「是否有處理掉」藉由 IMKInputSessionController 回報給 IMK。
  func handleBackSpace(input: InputSignalProtocol) -> Bool {
    guard let session = session else { return false }
    // 閂滯於英打時：BkSp 與 Option+BkSp 皆為解除鍵。
    // Option+BkSp **不攔截**（其語意為清空整段，放行讓客體自行處理）；其餘 BkSp **攔截**。
    // 本分支須置於 `.ofInputting` 護欄之前——閂滯態之 state 恆為 `.ofEmpty`。
    if mixedAlnumConfig.isLatchedToAlnum {
      let isOptionHeld = input.commonKeyModifierFlags == .option
      releaseLatchedAlnumState(announce: true)
      return !isOptionHeld
    }
    let state = session.state
    guard state.type == .ofInputting else {
      currentTypingMethod = .vChewingFactory
      return false
    }

    if currentTypingMethod == .vChewingFactory, !mixedAlphanumericalBuffer.isEmpty {
      // 混輸 ASCII 緩衝區的內容皆屬「尚待辨識」（尚未定案為英文抑或注音）：
      // 不帶 Option 者僅刪除最末字元；帶 Option 者（Option+BkSp）一次清空整段內容——
      // 此與內碼／數字模式之 Option+BkSp 語義（清空整個緩衝區）對齊。
      if input.commonKeyModifierFlags == .option {
        mixedAlphanumericalBuffer.removeAll()
      } else {
        mixedAlphanumericalBuffer = mixedAlphanumericalBuffer.dropLast().description
      }
      syncComposerWithMixedAlphanumericalBuffer()
      switch isConsideredEmptyForNow {
      case false: session.switchState(generateStateOfInputting())
      case true: session.switchState(State.ofAbortion())
      }
      return true
    }

    if currentTypingMethod == .codePoint {
      if !strCodePointBuffer.isEmpty {
        func refreshState() {
          var updatedState = generateStateOfInputting(guarded: true)
          updatedState.tooltipDuration = 0
          updatedState.tooltip = session.state.tooltip
          session.switchState(updatedState)
        }
        strCodePointBuffer = strCodePointBuffer.dropLast(1).description
        if input.commonKeyModifierFlags == .option {
          return revolveTypingMethod(to: .codePoint)
        }
        if !strCodePointBuffer.isEmpty {
          refreshState()
          return true
        }
      }
      return revolveTypingMethod(to: .vChewingFactory)
    }

    if currentTypingMethod == .romanNumerals {
      if !strCodePointBuffer.isEmpty {
        func refreshState() {
          var updatedState = generateStateOfInputting(guarded: true)
          updatedState.tooltipDuration = 0
          updatedState.tooltip = session.state.tooltip
          session.switchState(updatedState)
        }
        strCodePointBuffer = strCodePointBuffer.dropLast(1).description
        if input.commonKeyModifierFlags == .option {
          return revolveTypingMethod(to: .romanNumerals)
        }
        if !strCodePointBuffer.isEmpty {
          refreshState()
          return true
        }
      }
      return revolveTypingMethod(to: .vChewingFactory)
    }

    // 引入 macOS 內建注音輸入法的行為，允許用 Shift+BackSpace 解構前一個漢字的讀音。
    shiftBksp: if input.commonKeyModifierFlags == .shift {
      switch prefs.specifyShiftBackSpaceKeyBehavior {
      case 0:
        if prefs.cassetteEnabled {
          guard input.isShiftHeld, calligrapher.isEmpty else { break shiftBksp }
          guard let prevReading = previousParsableCalligraph else { break shiftBksp }
          // 此處刻意使用 Assembler 的 API（assembler.dropKey）以避免呼叫
          // InputHandler 的 dropKey 中所包含的 KeyDropContext 回補邏輯。
          try? assembler.dropKey(direction: .rear)
          calligrapher = prevReading
        } else {
          guard input.isShiftHeld, isComposerOrCalligrapherEmpty else { break shiftBksp }
          guard let prevReading = previousParsableReading else { break shiftBksp }
          // prevReading 的內容分別是：「完整讀音」「去掉聲調的讀音」「是否有聲調」。
          // 此處刻意使用 Assembler 的 API（assembler.dropKey）以避免呼叫
          // InputHandler 的 dropKey 中所包含的 KeyDropContext 回補邏輯。
          try? assembler.dropKey(direction: .rear)
          popFuriousTrail(1) // 注拼槽為空時刪除組字器尾鍵：狂拼 trail 精確同步。
          prevReading.1.map(\.description).forEach {
            composer.receiveKey(fromPhonabet: $0.unicodeScalars.first)
          }
        }
        session.switchState(generateStateOfInputting())
        return true
      case 1:
        session.switchState(State.ofAbortion())
        return true
      default: break
      }
    }

    let steps = getStepsToNearbyNodeBorder(direction: .rear)
    var actualSteps = 1

    switch input.commonKeyModifierFlags {
    case .shift:
      session.switchState(State.ofAbortion())
      return true
    case .option:
      actualSteps = steps
    default: break
    }

    if isComposerOrCalligrapherEmpty {
      if assembler.cursor <= 0 || actualSteps <= 0 {
        errorCallback?("9D69908D")
        return true
      }
      var isConsolidated = false
      for _ in 0 ..< actualSteps {
        if !isConsolidated {
          dropKey(direction: .rear)
          isConsolidated = true
        } else {
          try? assembler.dropKey(direction: .rear)
        }
      }
      // 注拼槽為空時刪除組字器尾鍵：狂拼 trail 精確同步（尾鍵必然為 trail 所對應）。
      popFuriousTrail(actualSteps)
    } else {
      _ = input.commonKeyModifierFlags == .option
        ? clearComposerAndCalligrapher()
        : letComposerAndCalligrapherDoBackSpace()
    }

    switch isConsideredEmptyForNow {
    case false:
      var result = generateStateOfInputting()
      if prefs.cassetteEnabled,
         let fetched = currentLM.lxQuerier.cassetteQuickSets(
           for: calligrapher,
           strategy: .configuredLookup
         )?.split(separator: "\t") {
        let quickSets: [CandidateInState] = fetched.enumerated().map {
          (keyArray: ["_"], value: $0.element.description)
        }
        result.candidates = quickSets
        // 角色由注入者寫入：這批候選「為什麼在這裡」只有注入者知道。
        // 注入空清單時不寫——空清單不成候選容器，角色自會被 I1 收斂為 `.ofNone`。
        if !quickSets.isEmpty { result.data.candidatePanelRole = .ofCassetteQuickSet }
      }
      session.switchState(result)
    case true: session.switchState(State.ofAbortion())
    }
    return true
  }

  // MARK: - 處理 PC Delete (macOS Fn+BackSpace) 按鍵行為

  /// 處理 PC Delete (macOS Fn+BackSpace) 按鍵行為。
  /// - Parameters:
  ///   - input: 輸入按鍵訊號。
  /// - Returns: 將按鍵行為「是否有處理掉」藉由 IMKInputSessionController 回報給 IMK。
  func handleDelete(input: InputSignalProtocol) -> Bool {
    guard let session = session else { return false }
    // 閂滯於英打時：Delete 為解除鍵，且**攔截**（放行會令客體刪字，與「不刪字只解除」相悖）。
    // 本分支須置於 `.ofInputting` 護欄之前——閂滯態之 state 恆為 `.ofEmpty`。
    if mixedAlnumConfig.isLatchedToAlnum {
      releaseLatchedAlnumState(announce: true)
      return true
    }
    let state = session.state

    guard currentTypingMethod == .vChewingFactory else {
      return revolveTypingMethod(to: .vChewingFactory)
    }

    guard state.type == .ofInputting else { return false }

    let steps = getStepsToNearbyNodeBorder(direction: .front)
    var actualSteps = 1

    // macOS 認為 PC Delete 鍵訊號是必然有 .function 這個修飾鍵在起作用的。
    // 總之處理起來非常機車就是了。
    switch input.commonKeyModifierFlags {
    case .shift:
      session.switchState(State.ofAbortion())
      return true
    case .option:
      actualSteps = steps
    default: break
    }

    if isComposerOrCalligrapherEmpty {
      if assembler.cursor >= assembler.length || actualSteps <= 0 {
        errorCallback?("9B69938D")
        return true
      }
      var isConsolidated = false
      for _ in 0 ..< actualSteps {
        if !isConsolidated {
          dropKey(direction: .front)
          isConsolidated = true
        } else {
          try? assembler.dropKey(direction: .front)
        }
      }
    } else {
      clearComposerAndCalligrapher()
      // ★ P309：雙拼之未完成素材（待配首鍵）住翻譯狀態機、而非注拼槽，故清組音區時須連帶消費，
      // 否則該首鍵會以幽靈讀音留在顯示上（與 BkSp 之撤銷分支同一口徑）。
      if typingMode == .DualPin { dualpinFlushPending() }
    }

    let inputting = generateStateOfInputting()
    // 這裡不用「count > 0」，因為該整數變數只要「!isEmpty」那就必定滿足這個條件。
    switch inputting.displayedText.isEmpty {
    case false: session.switchState(inputting)
    case true: session.switchState(State.ofAbortion())
    }
    return true
  }

  // MARK: - 處理與當前文字輸入排版前後方向呈 90 度的那兩個方向鍵的按鍵行為

  /// 處理與當前文字輸入排版前後方向呈 90 度的那兩個方向鍵的按鍵行為。
  /// - Returns: 將按鍵行為「是否有處理掉」藉由 IMKInputSessionController 回報給 IMK。
  func handleClockKey() -> Bool {
    guard let session = session else { return false }
    let state = session.state
    guard state.type == .ofInputting else { return false }
    if !isComposerOrCalligrapherEmpty { errorCallback?("9B6F908D") }
    return true
  }

  // MARK: - 處理 Home 鍵的行為

  /// 處理 Home 鍵的行為。
  /// - Returns: 將按鍵行為「是否有處理掉」藉由 IMKInputSessionController 回報給 IMK。
  func handleHome() -> Bool {
    guard let session = session else { return false }
    let state = session.state
    guard state.type == .ofInputting else { return false }
    invalidateFuriousTrail() // 游標離開組字區最前端：狂拼 trail 失效。

    if !isComposerOrCalligrapherEmpty {
      errorCallback?("ABC44080")
      return true
    }

    if assembler.cursor != 0 {
      assembler.cursor = 0
      session.switchState(generateStateOfInputting())
    } else {
      errorCallback?("66D97F90")
    }

    return true
  }

  // MARK: - 處理 End 鍵的行為

  /// 處理 End 鍵的行為。
  /// - Returns: 將按鍵行為「是否有處理掉」藉由 IMKInputSessionController 回報給 IMK。
  func handleEnd() -> Bool {
    guard let session = session else { return false }
    let state = session.state
    guard state.type == .ofInputting else { return false }
    invalidateFuriousTrail() // 游標離開組字區最前端：狂拼 trail 失效。

    if !isComposerOrCalligrapherEmpty {
      errorCallback?("9B69908D")
      return true
    }

    if assembler.cursor != assembler.length {
      assembler.cursor = assembler.length
      session.switchState(generateStateOfInputting())
    } else {
      errorCallback?("9B69908E")
    }

    return true
  }

  // MARK: - 處理 Esc 鍵的行為

  /// 處理 Esc 鍵的行為。
  /// - Returns: 將按鍵行為「是否有處理掉」藉由 IMKInputSessionController 回報給 IMK。
  func handleEsc() -> Bool {
    guard let session = session else { return false }
    // 閂滯於英打時：Esc 為解除鍵，且**攔截**（與既有 `escToCleanInputBuffer` 之攔截慣例同向）。
    // 本分支須置於 `.ofInputting` 護欄之前——閂滯態之 state 恆為 `.ofEmpty`。
    if mixedAlnumConfig.isLatchedToAlnum {
      releaseLatchedAlnumState(announce: true)
      return true
    }
    let state = session.state

    guard currentTypingMethod == .vChewingFactory else {
      return revolveTypingMethod(to: .vChewingFactory)
    }

    guard state.type == .ofInputting else { return false }

    if !mixedAlphanumericalBuffer.isEmpty {
      clearComposerAndCalligrapher()
      if prefs.escToCleanInputBuffer {
        session.switchState(State.ofAbortion())
      } else {
        switch assembler.isEmpty {
        case false: session.switchState(generateStateOfInputting())
        case true: session.switchState(State.ofAbortion())
        }
      }
      return true
    }

    if prefs.escToCleanInputBuffer {
      /// 若啟用了該選項，則清空組字器的內容與注拼槽的內容。
      /// 此乃 macOS 內建注音輸入法預設之行為，但不太受 Windows 使用者群體之待見。
      session.switchState(State.ofAbortion())
    } else {
      if isComposerOrCalligrapherEmpty {
        let commitText = committableDisplayText(sansReading: true)
        session.switchState(State.ofCommitting(textToCommit: commitText))
        return true
      }
      /// 如果注拼槽或組筆區不是空的話，則清空之。
      clearComposerAndCalligrapher()
      switch assembler.isEmpty {
      case false: session.switchState(generateStateOfInputting())
      case true: session.switchState(State.ofAbortion())
      }
    }
    return true
  }

  // MARK: - 處理向前方向鍵的行為

  /// 注拼槽有未完成拼裝的讀音時，前後方向鍵不受理游標移動的專屬規則。
  ///
  /// 僅攔「不含 Ctrl/Option/Command」的前後方向鍵（Shift 組合亦在此列；其餘修飾
  /// 組合維持既有行為）。注拼槽為空時回傳 nil、交由既有流程處理：
  /// - Shift+前後方向鍵：僅狂拼 copilot 窗可見時先固化前方（成功後注拼槽清空），
  ///   再放行續走 Shift 標記流程；其餘情況直接放行、落回既有守衛
  ///   （`!isComposerOrCalligrapherEmpty` 會以 errorCallback 退回）。
  /// - 無修飾前後方向鍵（W3 規則）：狂拼 copilot 窗可見 → 固化＋開出正常選字窗＋
  ///   同一事件交給 `handleCandidate` 導航候選高亮；否則直接 error 退回。
  private func handlePendingReadingCursorKeys(_ input: InputSignalProtocol) -> Bool? {
    guard let session = session else { return nil }
    // ★ P309：未完成之讀音未必住注拼槽——雙拼之半截之碼住翻譯狀態機、注拼槽恆為空，
    // 其「未完成」之憑據即狂拼 copilot 窗之可見性。若只問注拼槽，雙拼狂打之無修飾前後
    // 方向鍵即越過本函式而落回下方之 error 退回（實測 `6ED95318`／`B3BA5257`），與拼音
    // 狂打之「固化＋開窗＋導航」不一致（事主 2026-10-14 裁定）。
    // 非狂打之雙拼不在此列：彼時半碼雖待配，然非「狂拼之未完成讀音」，其語意另定於 P302。
    let hasPendingReadingMaterial = !composer.isEmpty
      || (session.isFuriousCopilotCandidateWindowVisible && dualpinPendingDisplayText != nil)
    guard hasPendingReadingMaterial else { return nil }
    guard !input.isHoldingAny([.control, .option, .command]) else { return nil }
    if input.isShiftHeld {
      // Shift+前後方向鍵：僅狂拼窗可見時固化前方；放行後 handleForward/Backward 的
      // Shift 分支自然生成 marking state（無需遞迴）。非狂拼落回既有守衛。
      if session.isFuriousCopilotCandidateWindowVisible {
        solidifyFuriousFrontReading()
      }
      return nil
    }
    // 無修飾前後方向鍵（W3 規則不變）。
    if session.isFuriousCopilotCandidateWindowVisible {
      solidifyFuriousFrontReading()
      session.switchState(generateStateOfCandidates())
      return handleCandidate(input: input)
    }
    errorCallback?("C4D7F3E9")
    return true
  }

  /// 處理向前方向鍵的行為。
  /// - Parameters:
  ///   - input: 輸入按鍵訊號。
  /// - Returns: 將按鍵行為「是否有處理掉」藉由 IMKInputSessionController 回報給 IMK。
  func handleForward(input: InputSignalProtocol) -> Bool {
    guard let session = session else { return false }
    let state = session.state
    guard state.type == .ofInputting else { return false }
    // 注拼槽有未完成拼裝的讀音時，不受理無修飾前後方向鍵的游標移動：
    // 狂拼 copilot 窗可見 → 固化＋開正常選字窗＋同一事件導航高亮；否則 error 退回。
    if let handled = handlePendingReadingCursorKeys(input) { return handled }
    invalidateFuriousTrail() // 游標移動：狂拼 trail 失效。

    if !isComposerOrCalligrapherEmpty {
      errorCallback?("B3BA5257")
      return true
    }

    if input.isShiftHeld {
      // Shift + ForwardArrow
      if assembler.cursor < assembler.length {
        assembler.marker = assembler.cursor
        if input.isHoldingAny([.command, .option]) {
          try? assembler.jumpCursorBySegment(to: .front, isMarker: true)
        } else {
          assembler.marker += 1
          if isCursorCuttingChar(isMarker: true) {
            try? assembler.jumpCursorBySegment(to: .front, isMarker: true)
          }
        }
        var marking = State.ofMarking(
          displayTextSegments: compositionBufferDisplayTextSegments(),
          markedReadings: Array(assembler.actualKeys[currentMarkedRange()]),
          cursor: convertCursorForDisplay(assembler.cursor),
          marker: convertCursorForDisplay(assembler.marker),
          rawDisplayTextSegments: rawDisplayTextSegmentsIfNeeded
        )
        marking.tooltipBackupForInputting = state.tooltip
        if let generator = markingTooltipGenerator {
          let result = generator(marking)
          marking.data.tooltip = result.tooltip
          marking.data.tooltipColorState = result.colorState
        }
        session.switchState(marking)
      } else {
        errorCallback?("BB7F6DB9")
      }
    } else if input.isOptionHeld, !input.isShiftHeld {
      if input.isControlHeld {
        return handleEnd()
      }
      // 游標跳轉動作無論怎樣都會執行，但如果出了執行失敗的結果的話則觸發報錯流程。
      if (try? assembler.jumpCursorBySegment(to: .front)) == nil {
        errorCallback?("33C3B580")
        return true
      }
      session.switchState(generateStateOfInputting())
    } else {
      if !input.isCommandHeld, !input.isControlHeld,
         splitPairedPunctuationIfCursorWouldCross(direction: .front) {
        commitOverflownCompositionAsIntermediateIfNeeded()
        session.switchState(generateStateOfInputting())
        return true
      }
      if (try? assembler.moveCursorStepwise(to: .front)) != nil {
        session.switchState(generateStateOfInputting())
      } else {
        errorCallback?("A96AAD58")
      }
    }

    return true
  }

  // MARK: - 處理向後方向鍵的行為

  /// 處理向後方向鍵的行為。
  /// - Parameters:
  ///   - input: 輸入按鍵訊號。
  /// - Returns: 將按鍵行為「是否有處理掉」藉由 IMKInputSessionController 回報給 IMK。
  func handleBackward(input: InputSignalProtocol) -> Bool {
    guard let session = session else { return false }
    let state = session.state
    guard state.type == .ofInputting else { return false }
    // 注拼槽有未完成拼裝的讀音時，不受理無修飾前後方向鍵的游標移動：
    // 狂拼 copilot 窗可見 → 固化＋開正常選字窗＋同一事件導航高亮；否則 error 退回。
    if let handled = handlePendingReadingCursorKeys(input) { return handled }
    invalidateFuriousTrail() // 游標移動：狂拼 trail 失效。

    if !isComposerOrCalligrapherEmpty {
      errorCallback?("6ED95318")
      return true
    }

    if input.isShiftHeld {
      // Shift + BackwardArrow
      if assembler.cursor > 0 {
        assembler.marker = assembler.cursor
        let moved: Bool = {
          if input.isHoldingAny([.command, .option]) {
            return (try? assembler.jumpCursorBySegment(to: .rear, isMarker: true)) != nil
          } else {
            return (try? assembler.moveCursorStepwise(to: .rear, isMarker: true)) != nil
          }
        }()
        guard moved else {
          errorCallback?("D326DEA3")
          return true
        }
        var marking = State.ofMarking(
          displayTextSegments: compositionBufferDisplayTextSegments(),
          markedReadings: Array(assembler.actualKeys[currentMarkedRange()]),
          cursor: convertCursorForDisplay(assembler.cursor),
          marker: convertCursorForDisplay(assembler.marker),
          rawDisplayTextSegments: rawDisplayTextSegmentsIfNeeded
        )
        marking.tooltipBackupForInputting = state.tooltip
        if let generator = markingTooltipGenerator {
          let result = generator(marking)
          marking.data.tooltip = result.tooltip
          marking.data.tooltipColorState = result.colorState
        }
        session.switchState(marking)
      } else {
        errorCallback?("D326DEA3")
      }
    } else if input.isOptionHeld, !input.isShiftHeld {
      if input.isControlHeld { return handleHome() }
      // 游標跳轉動作無論怎樣都會執行，但如果出了執行失敗的結果的話則觸發報錯流程。
      if (try? assembler.jumpCursorBySegment(to: .rear)) == nil {
        errorCallback?("8D50DD9E")
        return true
      }
      session.switchState(generateStateOfInputting())
    } else {
      if !input.isCommandHeld, !input.isControlHeld,
         splitPairedPunctuationIfCursorWouldCross(direction: .rear) {
        commitOverflownCompositionAsIntermediateIfNeeded()
        session.switchState(generateStateOfInputting())
        return true
      }
      if (try? assembler.moveCursorStepwise(to: .rear)) != nil {
        session.switchState(generateStateOfInputting())
      } else {
        errorCallback?("7045E6F3")
      }
    }

    return true
  }

  // MARK: - 處理上下文候選字詞輪替（Tab 按鍵，或者 Shift+Space）

  /// 以給定之參數來處理上下文候選字詞之輪替。
  /// - Parameters:
  ///   - reverseOrder: 是否有控制輪替方向的修飾鍵輸入。
  ///   - softRevolve: 是否啟用 soft revolve（避免跨越鄰近已覆寫節點）。預設 false。
  /// - Returns: 將按鍵行為「是否有處理掉」藉由 IMKInputSessionController 回報給 IMK。
  func revolveCandidate(reverseOrder: Bool, softRevolve: Bool = false) -> Bool {
    guard let session = session else { return false }
    let state = session.state
    invalidateFuriousTrail() // 輪替為使用者顯式干涉：狂拼 trail 失效。
    if isComposerOrCalligrapherEmpty,
       assembler.isEmpty || assembler.assembledSentence.isEmpty { return false }
    guard state.type == .ofInputting else {
      guard state.type == .ofEmpty else {
        errorCallback?("6044F081")
        return true
      }
      // 不妨礙使用者平時輸入 Tab 的需求。
      return false
    }

    guard isComposerOrCalligrapherEmpty else {
      errorCallback?("A2DAF7BC")
      return true
    }

    typealias TooltipPayload = (value: String, current: Int, total: Int)

    let previousSentence = assembler.assembledSentence
    let shouldSkipInitialConsolidation: Bool = switch homaCandidateCursorType {
    case .placedFront: assembler.isCursorAtAssemblerEdge(direction: .front)
    case .placedRear: assembler.isCursorAtAssemblerEdge(direction: .rear)
    }
    var tooltipPayload: TooltipPayload?
    var errorCode: String?
    var debugIntel: String?
    let syncLocation = actualNodeCursorPosition

    do {
      let revolution = try assembler.revolveCandidate(
        cursorType: homaCandidateCursorType,
        counterClockwise: reverseOrder,
        softRevolve: softRevolve,
        skipInitialConsolidation: shouldSkipInitialConsolidation
      ) { debugIntelRetrieved in
        debugIntel = debugIntelRetrieved
      }
      if previousSentence.map(\.value) != assembler.assembledSentence.map(\.value) {
        tooltipPayload = (revolution.0.pair.value, revolution.current, revolution.total)
      } else {
        errorCode = "040CDB2A"
      }
    } catch let error as Homa.Exception {
      errorCode = "AFF90ACB" + " - \(error)"
    } catch {
      errorCode = "AFF90ACB"
    }

    if let debugIntel, errorCode != nil {
      errorCode? += "  INTEL:\n\(debugIntel)"
    }

    if tooltipPayload != nil {
      synchronizePairedPunctuationIfNeeded(at: syncLocation)
    }

    guard let tooltipPayload else {
      errorCallback?(errorCode ?? "040CDB2A")
      return true
    }

    // 該動態函式僅用於此場合。
    func isContextVertical() -> Bool {
      session.updateVerticalTypingStatus()
      return session.isVerticalTyping
    }

    var newState = generateStateOfInputting()
    // 本模組以動態庫身分被裝載時，宿主未必有任何本地化資源；取不到時退回英文。
    let locID = Bundle.main.preferredLocalizations.first ?? "en"
    var newTooltip = ContiguousArray<String>()
    newTooltip.insert("　" + tooltipPayload.value, at: 0)
    if #available(macOS 10.13, *), isContextVertical(), locID != "en" {
      newTooltip.insert(
        (tooltipPayload.current + 1).i18n(loc: locID)
          + "・" + tooltipPayload.total.i18n(loc: locID),
        at: 0
      )
    } else {
      newTooltip.insert(
        (tooltipPayload.current + 1).description + " / " + tooltipPayload.total.description,
        at: 0
      )
    }
    newState.tooltip = newTooltip.joined()
    vCLog(newState.tooltip)
    newState.tooltipDuration = 0
    session.switchState(newState)
    return true
  }

  // MARK: - 處理符號選單（Symbol Menu Input）

  /// 處理符號選單。
  /// - Parameters:
  ///   - alternative: 使用另一個模式。
  ///   - JIS: 是否為 JIS 鍵盤。
  /// - Returns: 將按鍵行為「是否有處理掉」藉由 IMKInputSessionController 回報給 IMK。
  func handlePunctuationList(alternative: Bool, isJIS: Bool = false) -> Bool {
    guard let session = session, session.state.type != .ofDeactivated else { return false }
    if alternative {
      if currentLM.lxQuerier.hasUnigrams(for: ["_punct_list"]) {
        if isComposerOrCalligrapherEmpty, (try? assembler.insertKey("_punct_list")) != nil {
          // 一邊吃一邊屙（僅對位列黑名單的 App 用這招限制組字區長度）。
          let textToCommit = commitOverflownComposition
          var inputting = generateStateOfInputting()
          inputting.textToCommit = textToCommit
          session.switchState(inputting)
          // 開始決定是否切換至選字狀態。
          let newState = generateStateOfCandidates(dodge: false)
          _ = newState.candidates.isEmpty ? errorCallback?("B5127D8A") : session
            .switchState(newState)
        } else { // 不要在注音沒敲完整的情況下叫出統合符號選單。
          errorCallback?("17446655")
        }
        return true
      } else {
        let errorMessage =
          "i18n:InfoMessage.ManuallyImplementSymbols".i18n
        vCLog("8EB3FB1A: " + errorMessage)
        let textToCommit = committableDisplayText(sansReading: true)
        session.switchState(State.ofCommitting(textToCommit: textToCommit))
        session.switchState(State.ofCommitting(textToCommit: isJIS ? "_" : "`"))
        return true
      }
    } else {
      // 得在這裡先 commit buffer，不然會導致「在摁 ESC 離開符號選單時會重複輸入上一次的組字區的內容」的不當行為。
      let textToCommit = committableDisplayText(sansReading: true)
      session.switchState(State.ofCommitting(textToCommit: textToCommit))
      session.switchState(State.ofSymbolTable(node: CandidateNode.root))
      return true
    }
  }

  // MARK: - 處理選字窗服務選單 (Service Menu)

  func handleServiceMenuInitiation(candidateText: String, reading: [String]) -> Bool {
    guard let session = session, session.state.type != .ofDeactivated else { return false }
    guard !candidateText.isEmpty else { return false }
    let rootNode = CandidateTextService.getCurrentServiceMenu(
      candidate: candidateText,
      reading: reading
    )
    guard let rootNode = rootNode else { return false }
    // 得在這裡先 commit buffer，不然會導致「在摁 ESC 離開符號選單時會重複輸入上一次的組字區的內容」的不當行為。
    let textToCommit = committableDisplayText(sansReading: true)
    session.switchState(State.ofCommitting(textToCommit: textToCommit))
    session.switchState(State.ofSymbolTable(node: rootNode))
    return true
  }

  // MARK: - 處理 Caps Lock 與英數輸入模式（Caps Lock and Alphanumerical mode）

  /// 處理 Caps Lock 與英數模式：Caps Lock 亮燈時，字母鍵改以 ASCII 遞交。
  /// 這裡的處理仍舊有用，不然 Caps Lock 英文模式無法直接鍵入字母。
  /// Caps Lock 亮燈時的大小寫由 `preferredLetterCaseWhenCpLkIsOn` 決定：
  /// 0 僅按住 Shift 時大寫、1 僅未按 Shift 時大寫、2 一律大寫。
  /// - Parameter input: 輸入訊號。
  /// - Returns: 已攔截者回 `true`／`false`；`nil` 表示本函式不處理、交回呼叫端分診。
  func handleCapsLockAndAlphanumericalMode(input: InputSignalProtocol) -> Bool? {
    guard let session = session else { return nil }
    let handleCapsLock = !prefs.bypassNonAppleCapsLockHandling && input.isCapsLockOn
    guard handleCapsLock || session.isASCIIMode else { return nil }

    // macOS 12 以前取不到可靠的 Caps Lock 狀態，先歸零，
    // 以免沿用上一個客體留下的殘留狀態。
    session.switchState(State.ofEmpty())

    guard handleCapsLock else { return false }

    // ASCII 控制字元不經 insertText:replacementRange: 遞交：
    // 部分客體會拒絕非列印字元，故直接放行。
    if input.isASCII, !input.charCode.isPrintableASCII { return false }

    // 依偏好直接遞交大小寫；不得放行給客體：
    // 自帶之 Ukelele 佈局將 Caps Lock 單獨亮燈映為小寫，放行只會遞交小寫。
    let prefersUppercase: Bool = switch prefs.preferredLetterCaseWhenCpLkIsOn {
    case 1: !input.isShiftHeld
    case 2: true
    default: input.isShiftHeld
    }
    let textToCommit = prefersUppercase ? input.text.uppercased() : input.text.lowercased()
    session.switchState(State.ofCommitting(textToCommit: textToCommit))
    return true
  }

  // MARK: - 呼叫選字窗（Intentionally Call Candidate Window）

  /// 手動呼叫選字窗。
  /// - Parameter input: 輸入訊號。
  /// - Returns: 告知 IMK「該按鍵是否已經被輸入法攔截處理」。
  func callCandidateState(input: InputSignalProtocol) -> Bool {
    guard let session = session else { return false }
    var state: State { session.state }
    // 用上下左右鍵呼叫選字窗。
    // 僅憑藉 state.hasComposition 的話，並不能真實把握組字器的狀況。
    // 另外，這裡不要用「!input.isFunctionKeyHeld」，
    // 否則會導致對上下左右鍵與翻頁鍵的判斷失效。
    let notEmpty = state.hasComposition && !assembler.isEmpty && isComposerOrCalligrapherEmpty
    let bannedModifiers: KBEvent.ModifierFlags = [.option, .shift, .command, .control]
    let noBannedModifiers = !input.isHoldingAny(bannedModifiers)
    var triggered = input.isCursorClockLeft || input.isCursorClockRight
    // 判準取 `effectiveSpaceKeyBehaviorAgainstICB`（而非 `prefs` 之原值）：中英混打層生效時
    // 值 `-1` 一律讀作 `0`，故不落入本處之「空白鍵呼叫選字窗」——那正是 `-1` 不得與混打層
    // 爭奪同一顆空白鍵之另一處落實（詳見該屬性之註）。
    triggered = triggered || (input.isSpace && effectiveSpaceKeyBehaviorAgainstICB == 1)
    triggered = triggered || input.isPageDown || input.isPageUp
    triggered = triggered || (input.isTab && prefs.specifyShiftTabKeyBehavior)
    guard notEmpty, noBannedModifiers, triggered else { return false }
    // 開始決定是否切換至選字狀態。
    let candidateState: State = generateStateOfCandidates()
    _ = candidateState.candidates.isEmpty ? errorCallback?("3572F238") : session
      .switchState(candidateState)
    return true
  }

  // MARK: - 處理全形/半形阿拉伯數字輸入（FW/HW Arabic Numerals）

  /// 處理全形/半形阿拉伯數字輸入。
  ///
  /// 半形標點模式啟用時略過此功能（不做數字鍵攔截），
  /// 讓當下鍵盤佈局（例如 Ukelele 自訂佈局）所定義的字元可以透傳出去。
  /// - Parameter input: 輸入訊號。
  /// - Returns: 告知 IMK「該按鍵是否已經被輸入法攔截處理」。
  func handleArabicNumeralInputs(input: InputSignalProtocol) -> Bool {
    guard let session = session else { return false }
    guard !prefs.halfWidthPunctuationEnabled else { return false }
    guard session.state.type == .ofEmpty, input.isMainAreaNumKey else { return false }
    guard input.isOptionHeld, !input.isHoldingAny([.command, .control]) else { return false }
    guard let strRAW = input.mainAreaNumKeyChar else { return false }
    let newString: String = {
      if input.isShiftHeld {
        return strRAW.applyingTransformFW2HW(reverse: !prefs.halfWidthPunctuationEnabled)
      }
      return strRAW.applyingTransformFW2HW(reverse: false)
    }()
    session.switchState(State.ofCommitting(textToCommit: newString))
    return true
  }

  // MARK: - 處理「摁住 SHIFT 敲字母鍵」的輸入行為（Shift + Letter keys）

  /// 處理「摁住 SHIFT 敲字母鍵」的輸入行為。
  /// - Parameter input: 輸入訊號。
  /// - Returns: 告知 IMK「該按鍵是否已經被輸入法攔截處理」。
  func handleLettersWithShiftHold(input: InputSignalProtocol) -> Bool {
    guard let session = session else { return false }
    let inputText = input.text
    if input.isUpperCaseASCIILetterKey, !input.isHoldingAny([.command, .control]) {
      if input.isShiftHeld { // 這裡先不要判斷 isOptionHeld。
        switch prefs.upperCaseLetterKeyBehavior {
        case 1, 3:
          if prefs.upperCaseLetterKeyBehavior == 3, !isConsideredEmptyForNow { break }
          let commitText = committableDisplayText(sansReading: true)
          session
            .switchState(State.ofCommitting(textToCommit: commitText + inputText.lowercased()))
          return true
        case 2, 4:
          if prefs.upperCaseLetterKeyBehavior == 4, !isConsideredEmptyForNow { break }
          let commitText = committableDisplayText(sansReading: true)
          session
            .switchState(State.ofCommitting(textToCommit: commitText + inputText.uppercased()))
          return true
        default: // 包括 case 0。
          break
        }
        // 直接塞給組字區。
        let letter = "_letter_\(inputText)"
        if handlePunctuation(letter) {
          return true
        }
      }
    }
    return false
  }

  // MARK: - 處理羅馬數字提交（Roman Numeral Commit）

  /// 轉換並提交緩衝區內的羅馬數字
  func commitRomanNumeral(session: Session) -> Bool {
    let inputStr = strCodePointBuffer

    func handleErrorState(msg: String) {
      var newErrorState = State.ofAbortion()
      if !msg.isEmpty {
        newErrorState.tooltip = msg
        newErrorState.tooltipDuration = 2
        newErrorState.data.tooltipColorState = .redAlert
        session.switchState(newErrorState)
      }
    }

    // 將輸入解析為整數
    guard let number = parseRomanNumeralInput(inputStr) else {
      handleErrorState(msg: "i18n:TypingMethod.RomanNumerals.ErrorInvalidInput".i18n)
      errorCallback?("A3D5B7F9")
      return true
    }

    // 從偏好設定取得輸出格式
    let formatValue = prefs.romanNumeralOutputFormat
    let format = RomanNumeralOutputFormat(rawValue: formatValue) ?? .uppercaseASCII

    // 轉換為羅馬數字
    guard let romanNumeral = RomanNumeralConverter.convert(number, format: format) else {
      handleErrorState(msg: "i18n:TypingMethod.RomanNumerals.ErrorValueOutOfRange".i18n)
      errorCallback?("2E8C4D61")
      return true
    }

    // 提交結果
    session.switchState(State.ofCommitting(textToCommit: romanNumeral))
    // 羅馬數字提交後切換到 Empty 狀態，因為羅馬數字不是連續輸入的內容。
    // 這些步驟已由 State Machine 自動完成。
    // session.switchState(State.ofEmpty())
    // currentTypingMethod = .vChewingFactory
    return true
  }

  /// 將輸入字串解析為整數
  private func parseRomanNumeralInput(_ input: String) -> Int? {
    // 解析為整數（羅馬數字不支援零）
    Int(input)
  }

  // MARK: - 處理數字小鍵盤的文字輸入行為（NumPad）

  /// 處理數字小鍵盤的文字輸入行為。
  /// - Parameter input: 輸入訊號。
  /// - Returns: 告知 IMK「該按鍵是否已經被輸入法攔截處理」。
  func handleNumPadKeyInput(input: InputSignalProtocol) -> Bool {
    guard let session = session, input.isNumericPadKey else { return false }
    let inputText = input.text
    guard inputText.count == 1, input.isASCII else { return false }
    guard KeyCode(rawValue: input.keyCode) == nil else { return false } // 排除功能鍵。
    // 閂滯於英打時：小鍵盤之字元鍵一律直接遞交其**半形 ASCII** 字元，
    // 不受 `numPadCharInputBehavior` 影響——與「閂滯態下一切可列印 ASCII 即刻遞交」同源。
    if mixedAlnumConfig.isLatchedToAlnum {
      let halfWidthChar = inputText.applyingTransformFW2HW(reverse: false)
      guard halfWidthChar.range(of: "^[ -~]$", options: .regularExpression) != nil else {
        return false
      }
      session.switchState(State.ofCommitting(textToCommit: halfWidthChar))
      return true
    }
    let behaviorValue = prefs.numPadCharInputBehavior
    let fullWidthResult = behaviorValue % 2 != 0 // 能被二整除的都是半形。
    triagePrefs: switch (behaviorValue, isConsideredEmptyForNow) {
    case (2, _), (3, _), (4, false), (5, false):
      currentLM.setOptions { config in
        config.numPadFWHWStatus = fullWidthResult
      }
      if handlePunctuation("_NumPad_\(inputText)") { return true }
    default: break triagePrefs // 包括 case 0 & 1。
    }
    currentLM.setOptions { config in
      config.numPadFWHWStatus = nil
    }
    session.switchState(State.ofEmpty())
    let charToCommit = inputText.applyingTransformFW2HW(reverse: fullWidthResult)
    session.switchState(State.ofCommitting(textToCommit: charToCommit))
    return true
  }

  // MARK: - 處理磁帶模式的符號選單輸入

  func handleCassetteSymbolTable(input: InputSignalProtocol) -> Bool {
    guard let session = session else { return false }
    guard prefs.cassetteEnabled else { return false }
    let inputText = input.text
    guard !inputText.isEmpty else { return false }
    let queryString = calligrapher + inputText
    let maybeResult = currentLM.cassetteSymbolDataFor(key: queryString)
    guard let result = maybeResult else { return false }
    let root = CandidateNode(name: queryString, symbols: result)
    // 得在這裡先 commit buffer，不然會導致「在摁 ESC 離開符號選單時會重複輸入上一次的組字區的內容」的不當行為。
    let textToCommit = committableDisplayText(sansReading: true)
    session.switchState(State.ofCommitting(textToCommit: textToCommit))
    session.switchState(State.ofSymbolTable(node: root))
    return true
  }
}
