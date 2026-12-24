// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

// MARK: - Homa.Assembler

extension Homa {
  /// 進階組字引擎的核心處理單元，專門負責將輸入索引鍵序列轉換為最佳的資料值組合。
  ///
  /// 在輸入法應用場景中，處理器接收注音符號序列並產生最適合的中文詞彙組合。
  /// 同時具備文本分析功能：將中文字符作為輸入，輸出經過語意最佳化的詞彙分段結果。
  public final class Assembler {
    // MARK: Lifecycle

    /// 建立組字引擎處理器副本。
    /// - Parameters:
    ///   - gramQuerier: 單元圖資料存取專用介面。
    ///   - config: 引擎配置參數。
    public init(
      gramQuerier: @escaping Homa.GramQuerier,
      gramAvailabilityChecker: Homa.GramAvailabilityChecker? = nil,
      perceptor: Homa.BehaviorPerceptor? = nil,
      config: Config = Config()
    ) {
      self.gramQuerier = gramQuerier
      self.gramAvailabilityChecker = gramAvailabilityChecker
      self.config = config
      self.perceptor = perceptor
      self.gramQueryCache = [:]
      self.gramQueryCacheOrder = []
      self.pathFinderPlanCache = [:]
    }

    /// 複製指定的組字引擎處理器。
    /// - Remark: 節點以值語義深拷貝（識別碼全新），因此複製後的 Assembler 副本與
    /// 原始的 Assembler 之間的節點狀態互不干擾。
    public init(from target: Assembler) {
      self.config = target.config.hardCopy
      self.gramQuerier = target.gramQuerier
      self.gramAvailabilityChecker = target.gramAvailabilityChecker
      self.perceptor = target.perceptor
      self.gramQueryCache = target.gramQueryCache
      self.gramQueryCacheOrder = target.gramQueryCacheOrder
      self.pathFinderPlanCache = target.pathFinderPlanCache
      self.mostRecentPathScore = target.mostRecentPathScore
      self.displayedPathScore = target.displayedPathScore
      self.rerankOverlay = target.rerankOverlay
      self.overlayGeneration = target.overlayGeneration
      self.overlayCursor = target.overlayCursor
      self.editGeneration = target.editGeneration
      self.contextWordTokens = target.contextWordTokens
      self.contextFilterActive = target.contextFilterActive
      self.contextFilterNeedsRefresh = target.contextFilterNeedsRefresh
    }

    // MARK: Public

    /// 基於文字書寫習慣的方向性定義。
    public enum TypingDirection { case front, rear }
    /// 軌格調整操作模式。
    public enum ResizeBehavior { case expand, shrink }
    /// 節點資料更新模式。
    public enum NodeUpdateBehavior {
      /// 僅為目前沒有節點的幅節位置建立新節點（敲字與刪字時的預設增量行為）。
      case fillVacancies
      /// 根據語言模型目前的資料狀態重新整理所有既有節點的元圖資料。
      /// 該模式可以用於「在選字窗內屏蔽了某個詞之後，立刻生效」這樣的軟體功能需求的實現。
      case refreshExisting
    }

    /// 診斷用：全域停用前文過濾（供對照量測；預設 false）。
    ///
    /// 何以不用環境變數：Homa 本體不得依賴 Foundation。
    nonisolated(unsafe) public static var isContextFilterDisabledForTesting = false

    /// 單元圖資料存取專用介面。
    public var gramQuerier: Homa.GramQuerier
    /// 輕量級的在庫檢查 API，供 insertKeys() 快速確認讀音是否存在，
    /// 而不觸發完整的 unigramsFor() 查詢。若為 nil 則 fallback 到 queryGrams()。
    public var gramAvailabilityChecker: Homa.GramAvailabilityChecker?
    /// 用以洞察使用者字詞節點覆寫行為的 API。
    public var perceptor: BehaviorPerceptor?
    /// 組態設定。
    /// - Remark: setter 為 `internal`：組字器在模組內部需要就地改寫節點狀態（節點為
    /// Struct、無法再靠引用穿透值拷貝），但對模組外部維持唯讀。
    public internal(set) var config = Config()

    /// 最近一次組句（assemble）所得到的最佳路徑總分。
    ///
    /// 尚未組句、或組句時圖不可達（無可用的節點）時為 `Double(Int32.min)`。
    /// 組字器的任何結構性變更（insertKey／dropKey 等）都會經由 assignNodes 觸發
    /// 組句，故此數值在讀取前已是最新狀態。
    /// - Remark: setter 為 `internal`：組句邏輯位於模組內的其它檔案，需要跨檔案寫入；
    ///   對模組外部維持唯讀。
    public internal(set) var mostRecentPathScore: Double = .init(Int32.min)

    /// 最近一次可見組句結果的顯示分數。
    ///
    /// 走統計 DP 時與 `mostRecentPathScore` 同值；套用 rerank overlay 時只改此值，
    /// 不改 `mostRecentPathScore`，以保留統計路徑與 Furious baseline 的參考。
    /// - Remark: setter 為 `internal`，供組句／rerank 交易模組跨檔案寫入。
    public internal(set) var displayedPathScore: Double = .init(Int32.min)

    /// 目前套用的 rerank 路徑。`nil` 表示走原 DP。
    public internal(set) var rerankOverlay: Homa.CandidatePath?
    /// 套用 overlay 時的 generation；與 `editGeneration` 相同才有效。
    public internal(set) var overlayGeneration: Int = 0

    /// 目前編輯世代。任何結構性編輯、游標移動、覆寫、清空都會遞增。
    public var rerankGeneration: Int { editGeneration }

    /// 目前是否有仍對應現況的 rerank overlay。
    public var isRerankOverlayActive: Bool {
      guard let overlay = rerankOverlay else { return false }
      return overlayGeneration == editGeneration
        && overlayCursor == cursor
        && overlay.steps.count == overlay.grams.count
    }

    /// 最近一次組句結果。
    public var assembledSentence: [GramInPath] {
      get { config.assembledSentence }
      set { config.assembledSentence = newValue }
    }

    /// 該組字器已經插入的的索引鍵，以陣列的形式存放。
    public private(set) var keys: [PossibleKey] {
      get { config.keys }
      set { config.keys = newValue }
    }

    /// 回傳當前組句結果所對應的真實讀音索引鍵陣列。
    ///
    /// 護摩引擎支援對讀音鍵的部分比對，所以需要這個 API 以返回真實結果。
    public var actualKeys: [String] {
      config.assembledSentence.keyArrays.flatMap { $0 }
    }

    /// 該組字器的幅節單元陣列。
    /// - Remark: setter 為 `internal`：組字器在模組內部需要就地改寫節點狀態（節點為
    /// Struct、無法再靠引用穿透值拷貝），但對模組外部維持唯讀。
    public internal(set) var segments: [Segment] {
      get { config.segments }
      set { config.segments = newValue }
    }

    /// 該組字器的敲字游標位置。
    public var cursor: Int {
      get { config.cursor }
      set {
        guard newValue != config.cursor else { return }
        config.cursor = newValue
        invalidateRerankOverlay()
      }
    }

    /// 該組字器的標記器（副游標）位置。
    public var marker: Int {
      get { config.marker }
      set {
        guard newValue != config.marker else { return }
        config.marker = newValue
        invalidateRerankOverlay()
      }
    }

    /// 該軌格內可以允許的最大幅節長度。
    public var maxSegLength: Int {
      get { config.maxSegLength }
      set {
        guard newValue != config.maxSegLength else { return }
        config.maxSegLength = newValue
        // 幅節上限改變會改變可用節點與候選集，既有 overlay／快照不再代表同一格網。
        invalidateRerankOverlay()
      }
    }

    /// 該組字器的長度，組字器內已經插入的單筆索引鍵的數量，也就是內建漢字讀音的數量（唯讀）。
    /// - Remark: 理論上而言，segments.count 也是這個數。
    /// 但是，為了防止萬一，就用了目前的方法來計算。
    public var length: Int { config.length }

    /// 組字器是否為空。
    public var isEmpty: Bool { segments.isEmpty && keys.isEmpty }

    /// 該組字器的硬拷貝。
    /// - Remark: 節點以值語義深拷貝（識別碼全新），因此拷貝與原組字器的節點狀態互不干擾。
    public var copy: Assembler { .init(from: self) }

    /// 生成用以交給 GraphViz 診斷的資料檔案內容，純文字。
    public func dumpDOT(verticalGraph: Bool = false) -> String {
      let rankDirection = verticalGraph ? "TB" : "LR"
      var strOutput = "digraph {\ngraph [ rankdir=\(rankDirection) ];\nBOS;\n"
      segments.enumerated().forEach { p, segment in
        segment.keys.sorted().forEach { ni in
          guard let np = segment[ni], let npValue = np.value else { return }
          if p == 0 { strOutput.append("BOS -> \(npValue);\n") }
          strOutput.append("\(npValue);\n")
          if (p + ni) < segments.count {
            let destinationSegment = segments[p + ni]
            destinationSegment.keys.sorted().forEach { q in
              guard let dnValue = destinationSegment[q]?.value else { return }
              strOutput.append(npValue + " -> " + dnValue + ";\n")
            }
          }
          guard (p + ni) == segments.count else { return }
          strOutput.append(npValue + " -> EOS;\n")
        }
      }
      strOutput.append("EOS;\n}\n")
      return strOutput.description
    }

    /// 重置包括游標在內的各項參數，且清空各種由組字器生成的內部資料。
    ///
    /// 將已經被插入的索引鍵陣列與幅節單元陣列（包括其內的節點）全部清空。
    /// 最近一次的組句結果陣列也會被清空。游標跳轉換算表也會被清空。
    public func clear() {
      invalidateRerankOverlay()
      config.clear()
      gramQueryCache.removeAll(keepingCapacity: true)
      gramQueryCacheOrder.removeAll(keepingCapacity: true)
      contextWordTokens.removeAll(keepingCapacity: true)
      contextFilterActive = true
      contextFilterNeedsRefresh = false
      mostRecentPathScore = Double(Int32.min)
      displayedPathScore = Double(Int32.min)
    }

    /// 在游標位置插入給定的索引鍵（單一讀音，無聲調替代）。
    /// - Parameter key: 要插入的索引鍵。
    public func insertKey(_ key: String) throws {
      try insertKeys([.singleKey(key)])
    }

    /// 在游標末端追加單一索引鍵，保留已套用的 rerank overlay。
    ///
    /// 僅在目前游標位於末端、且 overlay 與現況相符時生效；插入後為新鍵挑選統計最佳延續，
    /// 並允許新鍵與尾端既有步驟合併成多字詞，其餘既有路徑維持原樣。
    /// 非末端追加或 overlay 失效時退回一般插入語義。
    /// - Parameter key: 要追加的索引鍵。
    public func insertKeyPreservingRerankOverlay(_ key: String) throws {
      let oldOverlay = (isRerankOverlayActive && cursor == keys.count) ? rerankOverlay : nil
      let oldBaseline = oldOverlay == nil ? nil : nBest(limit: 1).first
      try insertKey(key)
      guard let oldOverlay else { return }
      _ = restoreRerankOverlayAfterAppendAllowingTailMerge(
        oldOverlay,
        previousBaseline: oldBaseline,
        currentBaseline: nBest(limit: 1).first
      )
    }

    /// 在游標末端追加給定索引鍵（可含聲調替代桶），保留已套用的 rerank overlay。
    ///
    /// 供狂打 copilot 試算與固化路徑使用：主段維持 overlay 的既定選句；
    /// 預設允許新鍵與尾端既有步驟合併成跨邊界詞——否則暫留 overlay 後的新輸入
    /// 會被鎖成逐字單字，多字詞再也組不出來。`allowingTailMerge` 為假時退回
    /// 逐鍵延續（僅供相容用途）。
    /// 無合法延續或非末端追加時退回一般插入語義。
    public func insertKeyPreservingRerankOverlay(
      _ key: [String],
      allowingTailMerge: Bool = true
    ) throws {
      let oldOverlay = (isRerankOverlayActive && cursor == keys.count) ? rerankOverlay : nil
      let oldBaseline = oldOverlay == nil || !allowingTailMerge ? nil : nBest(limit: 1).first
      try insertKey(key)
      guard let oldOverlay else { return }
      if allowingTailMerge {
        _ = restoreRerankOverlayAfterAppendAllowingTailMerge(
          oldOverlay,
          previousBaseline: oldBaseline,
          currentBaseline: nBest(limit: 1).first
        )
      } else {
        _ = restoreRerankOverlayAfterAppend(oldOverlay)
      }
    }

    /// 在游標位置插入給定的索引鍵（含聲調替代）。
    /// - Parameter key: 要插入的索引鍵（一個位置的所有可能讀音）。
    public func insertKey(_ key: [String]) throws {
      let possibleKey: PossibleKey = key.count == 1 ? .singleKey(key[0]) : .multipleKeys(key)
      try insertKeys([possibleKey])
    }

    /// 在游標位置插入給定的多個索引鍵。
    /// - Parameter keys: 要插入的多個索引鍵。
    public func insertKeys(_ givenKeys: [PossibleKey]) throws {
      guard !givenKeys.isEmpty, givenKeys.allSatisfy(\.isValid) else {
        throw Homa.Exception.givenKeyIsEmpty
      }
      invalidateRerankOverlay()
      let gridBackup = segments
      if cursor != keys.count {
        // 中途插入會令既有前綴變更：下次重建須走無過濾之全量路徑。
        contextFilterNeedsRefresh = true
      }
      var keyExistenceChecked = [GramQueryCacheKey: Bool]()
      for (cursorAdvancedPosition, possibleKey) in givenKeys.enumerated() {
        let altValues = possibleKey.allValues
        let cacheKey = GramQueryCacheKey(altValues.map { PossibleKey.singleKey($0) })
        if !(keyExistenceChecked[cacheKey] ?? false) {
          let hasAnyResult: Bool
          if let checker = gramAvailabilityChecker {
            hasAnyResult = altValues.contains { checker([$0]) }
          } else {
            hasAnyResult = altValues.contains { alt in
              !queryGrams(using: [PossibleKey.singleKey(alt)]).isEmpty
            }
          }
          guard hasAnyResult else {
            throw Homa.Exception.givenKeyHasNoResults
          }
          keyExistenceChecked[cacheKey] = true
        }
        let insertionIndex = cursor + cursorAdvancedPosition
        keys.insert(possibleKey, at: insertionIndex)
        config.adjustProtectedSpansForInsertion(at: insertionIndex)
        resizeGrid(at: insertionIndex, do: .expand)
      }
      do {
        try assignNodes()
      } catch {
        // 防呆：若 assignNodes() 失敗，恢復被搞壞的 segments。
        segments = gridBackup
        throw error
      }
      cursor += givenKeys.count // 游標必須得在執行 assignNodes() 之後才可以變動。
    }

    /// 在游標位置插入給定的多個索引鍵（由外部傳入的 [[String]] 陣列）。
    /// - Parameter keys: 要插入的多個索引鍵。
    public func insertKeys(_ givenKeys: [[String]]) throws {
      let possibleKeys = givenKeys.map { key -> PossibleKey in
        key.count == 1 ? .singleKey(key[0]) : .multipleKeys(key)
      }
      try insertKeys(possibleKeys)
    }

    /// 在游標位置插入給定的多個索引鍵（相容舊版 [String] 介面）。
    /// - Parameter keys: 要插入的多個索引鍵。
    @available(*, deprecated, message: "Use insertKeys(_: [PossibleKey]) instead")
    public func insertKeys(_ givenKeys: [String]) throws {
      try insertKeys(givenKeys.map { .singleKey($0) })
    }

    /// 朝著指定方向砍掉一個與游標相鄰的讀音。
    ///
    /// 在護摩引擎所遵循的術語體系當中，「與文字輸入方向相反的方向」為向後（Rear），反之則為向前（Front）。
    /// 如果是朝著與文字輸入方向相反的方向砍的話，游標位置會自動遞減。
    /// - Parameter direction: 指定方向（相對於文字輸入方向而言）。
    public func dropKey(direction: TypingDirection) throws {
      guard !keys.isEmpty else { throw Homa.Exception.assemblerIsEmpty }
      guard !isCursorAtAssemblerEdge(direction: direction) else {
        throw Homa.Exception.deleteKeyAgainstBorder
      }
      invalidateRerankOverlay()
      let isBackSpace: Bool = direction == .rear ? true : false
      let removedIndex = cursor - (isBackSpace ? 1 : 0)
      // 刪鍵**不必**令前文過濾失效：候選詞集合只增不減（超集），而刪鍵只會令
      // 「可能被選為前驗詞」的集合縮小；既有節點當初是以更大的超集過濾，故不可能
      // 漏掉刪鍵後才可達的詞。位置平移亦不影響——集合是全域的，非逐位置。
      // （新增鍵才可能令前綴集合變大，故 insertKeys 仍保留失效標記。）
      keys.remove(at: removedIndex)
      config.adjustProtectedSpansForDeletion(at: removedIndex)
      cursor -= isBackSpace ? 1 : 0 // 在縮節之前。
      resizeGrid(at: cursor, do: .shrink)
      do {
        try assignNodes()
      } catch {
        // 此處拋出的異常已無利用之意義，放行即可。
        // 然而，assignNodes 可能因範圍內已有現成節點而拋出 noNodesAssigned，此時仍須重新組句。
        assemble()
      }
    }

    /// 獲取當前標記得範圍。這個函式只能是函式、而非只讀變數。
    /// - Returns: 當前標記範圍。
    public func currentMarkedRange() -> Range<Int> {
      // 這必須得是 `[A,B)` 型區間，因為這是用來從 assembledSentence 拿取 KeySequenceSlice 時所使用的。
      min(cursor, marker) ..< max(cursor, marker)
    }

    /// 偵測是否出現游標切斷組字區內字元的情況。
    public func isCursorCuttingChar(isMarker: Bool = false) -> Bool {
      let index = isMarker ? marker : cursor
      return assembledSentence.isCursorCuttingChar(cursor: index)
    }

    /// 判斷游標是否可以繼續沿著給定方向移動。
    /// - Parameters:
    ///   - direction: 指定方向（相對於文字輸入方向而言）。
    ///   - isMarker: 是否為標記游標。
    public func isCursorAtAssemblerEdge(
      direction: TypingDirection,
      isMarker: Bool = false
    )
      -> Bool {
      let pos = isMarker ? marker : cursor
      switch direction {
      case .front: return pos == length
      case .rear: return pos == 0
      }
    }

    /// 按步移動游標。如果遇到游標切斷組字區內字元的情況，則繼續移動行為、直至該情況消失為止。
    /// - Parameters:
    ///   - direction: 指定方向（相對於文字輸入方向而言）。
    ///   - isMarker: 是否為標記游標。
    public func moveCursorStepwise(
      to direction: TypingDirection,
      isMarker: Bool = false
    ) throws {
      let delta: Int = switch direction {
      case .front: 1
      case .rear: -1
      }
      var pos: Int {
        get { isMarker ? marker : cursor }
        set { isMarker ? { marker = newValue }() : { cursor = newValue }() }
      }
      guard !isCursorAtAssemblerEdge(direction: direction, isMarker: isMarker) else {
        throw Exception.cursorAlreadyAtBorder
      }
      pos += delta
      if isCursorCuttingChar(isMarker: isMarker) {
        try jumpCursorBySegment(to: direction, isMarker: isMarker)
      }
    }

    /// 按幅節來前後移動游標。
    ///
    /// 在護摩引擎所遵循的術語體系當中，「與文字輸入方向相反的方向」為向後（Rear），反之則為向前（Front）。
    /// - Parameters:
    ///   - direction: 指定移動方向（相對於文字輸入方向而言）。
    ///   - isMarker: 要移動的是否為作為選擇標記的副游標（而非敲字用的主游標）。
    /// 具體用法可以是這樣：你在標記模式下，
    /// 如果出現了「副游標切了某個字音數量不相等的節點」的情況的話，
    /// 則直接用這個函式將副游標往前推到接下來的正常的位置上。
    public func jumpCursorBySegment(
      to direction: TypingDirection,
      isMarker: Bool = false
    ) throws {
      var target = isMarker ? marker : cursor
      switch (direction, target) {
      case (.front, length), (.rear, 0):
        throw Homa.Exception.cursorAlreadyAtBorder
      default: break
      }
      guard let currentRegion = assembledSentence.cursorRegionMap[target] else {
        throw Homa.Exception.cursorRegionMapMatchingFailure
      }
      let guardedCurrentRegion = min(assembledSentence.count - 1, currentRegion)
      let aRegionForward = max(currentRegion - 1, 0)
      let currentRegionBorderRear: Int = assembledSentence[
        0 ..< currentRegion
      ].map(\.segLength).reduce(0, +)
      switch target {
      case currentRegionBorderRear:
        switch direction {
        case .front:
          target = (currentRegion > assembledSentence.count)
            ? keys.count
            : assembledSentence[0 ... guardedCurrentRegion].map(\.segLength).reduce(0, +)
        case .rear:
          target = assembledSentence[0 ..< aRegionForward].map(\.segLength).reduce(0, +)
        }
      default:
        switch direction {
        case .front:
          target = currentRegionBorderRear + assembledSentence[guardedCurrentRegion].segLength
        case .rear:
          target = currentRegionBorderRear
        }
      }
      switch isMarker {
      case false: cursor = target
      case true: marker = target
      }
    }

    /// 根據當前狀況更新整個組字器的節點文脈。
    /// - Parameter updateBehavior: 節點資料更新模式，預設僅為空缺幅節建立新節點。
    public func assignNodes(updateBehavior: NodeUpdateBehavior = .fillVacancies) throws {
      invalidateRerankOverlay()
      var effectiveBehavior = updateBehavior
      if contextFilterNeedsRefresh {
        effectiveBehavior = .refreshExisting
        contextFilterNeedsRefresh = false
      }
      let refreshingExisting = effectiveBehavior == .refreshExisting
      // 全量重建時停用過濾：令重建後的節點與候選詞集合都是完整超集；重建後再開回過濾。
      // 環境變數僅供對照量測（過濾前後之組句結果須逐位相同）。
      let filtering =
        contextFilterActive && !refreshingExisting && !Self.isContextFilterDisabledForTesting
      if refreshingExisting {
        gramQueryCache.removeAll(keepingCapacity: true)
        gramQueryCacheOrder.removeAll(keepingCapacity: true)
        pathFinderPlanCache.removeAll(keepingCapacity: true)
      }
      var maxSegLength = maxSegLength
      let rangeOfPositions: Range<Int>
      if refreshingExisting {
        rangeOfPositions = segments.indices
      } else {
        let lowerbound = Swift.max(0, cursor - maxSegLength)
        let upperbound = Swift.min(cursor + maxSegLength, keys.count)
        rangeOfPositions = lowerbound ..< upperbound
      }
      // 若掃描半徑 > 4 且窗內各鍵讀音數的乘積超過預算，動態縮減 maxSegLength 以避免笛卡爾積爆炸。
      // 以「乘積」取代過往的「見桶即縮」：只針對真實超標的場合縮減，
      // 讓全拼長詞（含免聲調的 5 音節以下組合）得以正常組句。
      // 此預算與 LexiconAssembly 的笛卡爾積防禦閾值一致（625，P167 依末代
      // Intel 硬體實測再校準：4,000 仍卡、625（=5⁴）順暢——維持免聲調 4 音節
      // 可組、砍掉 5 音節以上）。
      if maxSegLength > 4 {
        let kCartesianBudgetLimit = 625
        var product = 1
        var budgetExceeded = false
        for position in rangeOfPositions {
          guard keys.indices.contains(position) else { continue }
          let count = keys[position].count
          guard count > 1 else { continue }
          // 飽和乘法：一旦超過預算即早停，避免乘積溢出。
          if product > kCartesianBudgetLimit / count {
            budgetExceeded = true
            break
          }
          product *= count
        }
        if budgetExceeded {
          maxSegLength = 4
        }
      }
      var nodesChangedCounter = 0
      rangeOfPositions.forEach { position in
        let rangeOfLengths = 1 ... min(maxSegLength, rangeOfPositions.upperBound - position)
        rangeOfLengths.forEach { theLength in
          guard position + theLength <= keys.count, position >= 0 else { return }
          let alternativesSlice = keys[position ..< (position + theLength)]
          let queriedGrams = queryGramsForAlternatives(
            alternativesSlice,
            filter: filtering ? contextWordTokens : nil
          )
          if filtering {
            for gram in queriedGrams {
              contextWordTokens.insert(.init(gram.current))
            }
          }
          if (0 ..< segments.count).contains(position),
             let theNode = segments[position][theLength] {
            if !refreshingExisting { return }
            // 自動銷毀無效的節點。
            if queriedGrams.isEmpty {
              if theNode.keyArray.count == 1 { return }
              segments[position][theLength] = nil
            } else {
              segments[position][theLength]?.syncingGrams(
                from: queriedGrams.map { $0.withNewIdentity() }
              )
            }
            nodesChangedCounter += 1
            return
          }
          guard !queriedGrams.isEmpty else { return }
          // 這裡原本用 SegmentUnit.addNode 來完成的，但直接當作字典來互動的話也沒差。
          // 快取命中的查詢結果會被不同節點共享，收治時須重新賦予元圖識別碼以確保位置唯一性。
          let representativeKeyArray = alternativesSlice.map(\.first)
          segments[position][theLength] = .init(
            keyArray: representativeKeyArray,
            grams: queriedGrams.map { $0.withNewIdentity() }
          )
          nodesChangedCounter += 1
        }
      }
      if refreshingExisting {
        rebuildContextWordTokens()
        contextFilterActive = true
      }
      guard nodesChangedCounter != 0 else { throw Homa.Exception.noNodesAssigned }
      assemble()
    }

    /// 生成所有節點的覆寫狀態鏡照。
    /// - Returns: 節點 ID 與覆寫狀態的對應字典。
    public func createNodeOverrideStatusMirror() -> [FIUUID: Homa.NodeOverrideStatus] {
      config.createNodeOverrideStatusMirror()
    }

    /// 從鏡照資料恢復所有節點的覆寫狀態。
    /// - Parameter mirror: 節點 ID 與覆寫狀態的對應字典。
    public func restoreFromNodeOverrideStatusMirror(_ mirror: [FIUUID: Homa.NodeOverrideStatus]) {
      config.restoreFromNodeOverrideStatusMirror(mirror)
      // 節點選取與覆寫狀態已變：既有 overlay／在途快照一律作廢。
      invalidateRerankOverlay()
    }

    /// 在完整的乾操控交易中執行 `body`；結束（含拋錯）時還原組字器全部可見與內隱狀態。
    ///
    /// 還原項目涵蓋節點覆寫狀態與目前選取、組句、分數、overlay 與世代、游標／標記與感知器。
    /// 供候選高亮預覽這類「只為試算、不得留下任何狀態或使快照過期」的呼叫端使用。
    public func withRestoredState<R>(_ body: () throws -> R) rethrows -> R {
      let gridOverrideStatusMirror = createNodeOverrideStatusMirror()
      let currentAssembledSentence = assembledSentence
      let mostRecentPathScoreBackup = mostRecentPathScore
      let displayedPathScoreBackup = displayedPathScore
      let rerankOverlayBackup = rerankOverlay
      let overlayGenerationBackup = overlayGeneration
      let overlayCursorBackup = overlayCursor
      let editGenerationBackup = editGeneration
      let cursorBackup = cursor
      let markerBackup = marker
      let perceptorBackup = perceptor
      perceptor = nil
      defer {
        config.restoreFromNodeOverrideStatusMirror(gridOverrideStatusMirror)
        config.assembledSentence = currentAssembledSentence
        config.cursor = cursorBackup
        config.marker = markerBackup
        mostRecentPathScore = mostRecentPathScoreBackup
        displayedPathScore = displayedPathScoreBackup
        rerankOverlay = rerankOverlayBackup
        overlayGeneration = overlayGenerationBackup
        overlayCursor = overlayCursorBackup
        editGeneration = editGenerationBackup
        perceptor = perceptorBackup
      }
      return try body()
    }

    /// 作廢目前的 rerank overlay；不改句、不改分數，只讓下一次 `assemble()` 走 DP。
    public func invalidateRerankOverlay() {
      editGeneration &+= 1
      rerankOverlay = nil
      overlayGeneration = 0
      overlayCursor = 0
    }

    // MARK: Internal

    /// 內部編輯世代；`rerankGeneration` 對外唯讀。
    var editGeneration: Int = 0
    /// overlay 套用時的游標；游標一動即失效。
    var overlayCursor: Int = 0

    /// 依節點元圖陣列之首筆識別碼快取的組句候選索引。
    ///
    /// 識別碼於節點每次重新收治時都會更新，故舊條目自然失效、不會誤用；組字器副本
    /// （copilot）以值拷貝繼承本快取，未經重新收治的節點因此不必重編索引。
    internal var pathFinderPlanCache: [FIUUID: Homa.PathFinder.CachedPlan] = [:]

    /// 前文過濾用之候選詞 token 集合。
    ///
    /// 僅在「只追加」之組字狀態下有效：此時所有既有節點的前綴都不會再變，故把
    /// 「不可能被選為前驗詞」的帶前文元圖在排序前剔除是安全的。集合只增不減
    /// （超集），故即使個別詞被移出也不影響正確性、只少一點過濾。
    internal var contextWordTokens: Set<Homa.PathFinder.ContextToken> = []
    /// 是否容許前文過濾。
    internal var contextFilterActive = true
    /// 是否需要在下次 assignNodes 先做一次無過濾之全量重建。
    internal var contextFilterNeedsRefresh = false

    // MARK: Private

    private struct GramQueryCacheKey: Hashable {
      // MARK: Lifecycle

      init(_ keyArray: ArraySlice<PossibleKey>) {
        self.keyArray = keyArray
      }

      init(_ keyArray: [PossibleKey]) {
        self.keyArray = keyArray[...]
      }

      // MARK: Internal

      // 直接存放切片（內容比對），避免每次查詢都配置一次性 Array。
      let keyArray: ArraySlice<PossibleKey>
    }

    private static let maxCachedGramQueries = 512

    // 針對連續 insertKey() 的 query 結果快取，避免完整 lexicon partial match 重複查詢。
    // 保留預先計算的雜湊值，但仍以完整 keyArray 判等，避免 Int 雜湊碰撞誤命中。
    private var gramQueryCache: [GramQueryCacheKey: [Homa.Gram]]
    // 記錄插入順序，供淘汰使用（最舊的鍵在最前面）。
    private var gramQueryCacheOrder: [GramQueryCacheKey]

    private static func sortGram(_ lhs: Homa.Gram, _ rhs: Homa.Gram) -> Bool {
      if lhs.keyArray.count != rhs.keyArray.count {
        return lhs.keyArray.count > rhs.keyArray.count
      }
      if lhs.probability != rhs.probability {
        return lhs.probability > rhs.probability
      }
      if lhs.keyArray != rhs.keyArray {
        return lhs.keyArray.lexicographicallyPrecedes(rhs.keyArray)
      }
      if (lhs.previous ?? "") != (rhs.previous ?? "") {
        return (lhs.previous ?? "") < (rhs.previous ?? "")
      }
      return (lhs.anterior ?? "") < (rhs.anterior ?? "")
    }

    /// 元圖身分雜湊：自家 FNV-1a（只讀 UTF-8 bytes）。
    ///
    /// 標準 `String` 雜湊會先做正規化邊界檢查，對大量 CJK 詞值是此處的熱點；
    /// 身分僅需「同欄位同雜湊」，故改用不需正規化的 FNV。0xFF 不會出現在合法
    /// UTF-8，用作欄位與陣列元素之界。
    private static func makeGramIdentityHash(_ gram: Homa.Gram) -> Int {
      var hash: UInt64 = 0xCBF2_9CE4_8422_2325
      func combine(_ string: String) {
        for byte in string.utf8 {
          hash ^= UInt64(byte)
          hash = hash &* 0x0000_0100_0000_01B3
        }
        hash ^= 0xFF
        hash = hash &* 0x0000_0100_0000_01B3
      }
      for key in gram.keyArray { combine(key) }
      combine(gram.current)
      if let previous = gram.previous { combine(previous) }
      if let anterior = gram.anterior { combine(anterior) }
      return Int(bitPattern: UInt(truncatingIfNeeded: hash))
    }

    /// 由現有節點重建候選詞 token 集合（全量重建後呼叫）。
    private func rebuildContextWordTokens() {
      var tokens = Set<Homa.PathFinder.ContextToken>()
      for segment in config.segments {
        for node in segment.values {
          for gram in node.grams {
            tokens.insert(.init(gram.current))
          }
        }
      }
      contextWordTokens = tokens
    }

    /// 對給定替代讀音陣列查詢並合併結果。
    private func queryGramsForAlternatives(
      _ alternativesSlice: ArraySlice<PossibleKey>,
      filter: Set<Homa.PathFinder.ContextToken>?
    )
      -> [Homa.Gram] {
      queryGrams(using: alternativesSlice, filter: filter)
    }

    /// 從元圖存取專用 API 將獲取的結果轉為元圖、以供 Nodes 使用。
    ///
    /// 查詢結果以讀音陣列為索引鍵快取，相同內容的後續查詢直接重用、不再重複查詢。
    /// 節點收治查詢結果時會重新賦予元圖識別碼，以確保其在組句結果當中的位置唯一性。
    /// - Parameter keyArray: 讀音陣列。
    /// - Returns: 元圖陣列。
    private func queryGrams(
      using keyArray: [PossibleKey],
      filter: Set<Homa.PathFinder.ContextToken>? = nil
    )
      -> [Homa.Gram] {
      queryGrams(using: keyArray[...], filter: filter)
    }

    /// 以讀音陣列切片查詢：快取命中時零配置，未命中時才為 gramQuerier 具體化 Array。
    private func queryGrams(
      using keyArraySlice: ArraySlice<PossibleKey>,
      filter: Set<Homa.PathFinder.ContextToken>? = nil
    )
      -> [Homa.Gram] {
      let cacheKey = GramQueryCacheKey(keyArraySlice)
      // 過濾結果取決於當下的候選詞集合，故不進共用快取；未過濾之路徑照舊快取。
      if filter == nil, let cached = gramQueryCache[cacheKey] {
        return cached
      }
      var newResult = gramQuerier(Array(keyArraySlice))
      if let filter {
        // 只剔除「previous 必不可能被選中」的帶前文元圖；萬用符與無前文者保留。
        newResult.removeAll { gram in
          guard let previous = gram.previous else { return false }
          if gram.hasWildcardPrevious { return false }
          return !filter.contains(Homa.PathFinder.ContextToken(previous))
        }
      }
      // 穩定排序：同分（且同長、同鍵、同前文）者維持供給端之次序。
      //
      // SE-0372 自 Swift 5.8 起保證 `sort`／`sorted` 為穩定排序，故 `stableSorted` 與直接
      // `sort(by:)` 的結果逐位相同（`stableSorted` 仍保留：意圖外顯，命名亦與呼叫端相容）。
      // 供給端之次序本身即語義——使用者片語先於原廠、且新寫入之列先於舊列（見
      // `LXAssembly.LXFacade` 之單元圖查詢）——故同分時「最近一次控頻」者勝出；
      // 若此處打亂，同一讀音下同分的兩個詞就會隨機翻盤。去重緊接其後，故穩定性
      // 同時決定「同身份者保留哪一筆」。
      // 以「索引排序 + 一次物化」取代直接排序元圖陣列：`Homa.Gram` 帶有多個
      // 參照型別欄位，直接排序會在每次搬移時 retain／release；改排 `Int` 索引後
      // 只物化一次，且 `stableSorted` 之穩定性仍使同分者保序。
      let unsortedResult = newResult
      let sortedIndices = Array(unsortedResult.indices)
        .stableSorted { Self.sortGram(unsortedResult[$0], unsortedResult[$1]) }
      newResult = sortedIndices.map { unsortedResult[$0] }
      // 就地去重（依身份雜湊），與舊版「sorted + compactMap」的語義完全一致：
      // 依排序後的順序保留每個身份的第一個出現，且不額外建立一次性陣列。
      var insertedIntel = Set<Int>(minimumCapacity: newResult.count)
      newResult.removeAll { gram in
        !insertedIntel.insert(Self.makeGramIdentityHash(gram)).inserted
      }
      if gramQueryCache.count >= Self.maxCachedGramQueries {
        // 淘汰最舊的一半，而非全量清空，以保留最近常用的快取項目。
        let halfCount = gramQueryCacheOrder.count / 2
        gramQueryCacheOrder.prefix(halfCount).forEach { gramQueryCache.removeValue(forKey: $0) }
        gramQueryCacheOrder.removeFirst(halfCount)
      }
      if filter == nil {
        gramQueryCache[cacheKey] = newResult
        gramQueryCacheOrder.append(cacheKey)
      }
      return newResult
    }
  }
}

// MARK: - Internal Methods (Maybe Public)

extension Homa.Assembler {
  /// 在該軌格的指定幅節座標擴增或減少一個幅節單元。
  /// - Parameters:
  ///   - location: 給定的幅節座標。
  ///   - action: 指定是擴張還是縮減一個幅節。
  private func resizeGrid(at location: Int, do action: ResizeBehavior) {
    let location = max(min(location, segments.count), 0) // 防呆
    switch action {
    case .expand:
      segments.insert(.init(), at: location)
      if [0, segments.count].contains(location) { return }
    case .shrink:
      if segments.count == location { return }
      segments.remove(at: location)
    }
    dropWreckedNodes(at: location)
  }

  /// 對指定座標的節點執行原地修改（內部與測試輔助用）。
  ///
  /// 節點為 Struct，對外取得的節點值都是拷貝；需要改動節點狀態時，
  /// 一律透過此函式以「讀取 → 修改 → 寫回」的方式經由座標定址修改。
  /// - Parameters:
  ///   - location: 幅節座標（起始位置）。
  ///   - segLength: 節點幅節長度。
  ///   - body: 對節點進行的原地修改閉包。
  internal func withNode(
    at location: Int,
    segLength: Int,
    _ body: (inout Homa.Node) -> ()
  ) {
    guard segments.indices.contains(location),
          var node = segments[location][segLength]
    else { return }
    body(&node)
    segments[location][segLength] = node
  }

  /// 扔掉所有被 resizeGrid() 損毀的節點。
  ///
  /// 拿新增幅節來打比方的話，在擴增幅節之前：
  /// ```
  /// Segment Index 0   1   2   3
  ///                (---)
  ///                (-------)
  ///            (-----------)
  /// ```
  /// 在幅節座標 2 (SegmentIndex = 2) 的位置擴增一個幅節之後:
  /// ```
  /// Segment Index 0   1   2   3   4
  ///                (---)
  ///                (XXX?   ?XXX) <-被扯爛的節點
  ///            (XXXXXXX?   ?XXX) <-被扯爛的節點
  /// ```
  /// 拿縮減幅節來打比方的話，在縮減幅節之前：
  /// ```
  /// Segment Index 0   1   2   3
  ///                (---)
  ///                (-------)
  ///            (-----------)
  /// ```
  /// 在幅節座標 2 的位置就地砍掉一個幅節之後:
  /// ```
  /// Segment Index 0   1   2   3   4
  ///                (---)
  ///                (XXX? <-被砍爛的節點
  ///            (XXXXXXX? <-被砍爛的節點
  /// ```
  /// - Parameter location: 給定的幅節座標。
  internal func dropWreckedNodes(at location: Int) {
    let location = max(min(location, segments.count), 0) // 防呆
    guard !segments.isEmpty else { return }
    let affectedLength = maxSegLength - 1
    let begin = max(0, location - affectedLength)
    guard location >= begin else { return }
    (begin ..< location).forEach { delta in
      ((location - delta + 1) ... maxSegLength).forEach { theLength in
        segments[delta][theLength] = nil
      }
    }
  }
}
