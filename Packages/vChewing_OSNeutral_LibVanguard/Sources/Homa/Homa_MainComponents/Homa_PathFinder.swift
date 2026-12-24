// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

extension Homa.Assembler {
  /// 組句函式，會以 DAG (Directed Acyclic Graph) 動態規劃演算法更新當前組字器的 assembledSentence。
  ///
  /// 此演算法使用動態規劃在有向無環圖中尋找具有最優評分的路徑，從而確定最合適的詞彙組合。
  /// DAG 演算法相對於 Dijkstra 演算法更簡潔，記憶體使用量更少。
  ///
  /// - Returns: 組句結果（已選字詞陣列）。
  @discardableResult
  public func assemble() -> [Homa.GramInPath] {
    if let overlay = rerankOverlay,
       overlayGeneration == editGeneration,
       overlayCursor == cursor,
       overlay.steps.count == overlay.grams.count {
      assembledSentence = overlay.grams
      displayedPathScore = overlay.score
      return assembledSentence
    }
    if rerankOverlay != nil || overlayGeneration != 0 || overlayCursor != 0 {
      // 先前 overlay 已不敷現況而遭丟棄：這是可見組句狀態的變更，須推進世代。
      editGeneration &+= 1
    }
    rerankOverlay = nil
    overlayGeneration = 0
    overlayCursor = 0
    var finalScore = Double(Int32.min)
    let result = Homa.PathFinder.run(
      config: &config,
      cache: &pathFinderPlanCache,
      finalScore: &finalScore
    )
    mostRecentPathScore = finalScore
    displayedPathScore = finalScore
    assembledSentence = result
    return assembledSentence
  }

  /// 把一條 eligible 的完整候選路徑套成目前的組字結果，並保留可回滾的交易邊界。
  ///
  /// 路徑可以含多字詞、替代切段與 n-gram 路徑；任何一步不合格或分數對不上即整次拒絕，
  /// 不留下半套狀態。成功時只改顯示分數，不改 `mostRecentPathScore`。
  /// - Parameters:
  ///   - path: `eligibleRerankCandidates` 回傳的候選路徑之一。
  ///   - generation: 呼叫端在建立 request 時取得的 `rerankGeneration`。
  ///   - precommit: 交易驗證閉包；在節點與 overlay 暫存已就位、交易尚未定案時呼叫。
  ///     若拋出錯誤，整段交易（句、分數、節點選擇與 overlay）一起回滾。此閉包不得再改動 generation。
  /// - Returns: 套用後的組句結果。
  @discardableResult
  public func apply(
    path: Homa.CandidatePath,
    generation: Int,
    precommit: ((Homa.CandidatePath, Int) throws -> ())? = nil
  ) throws
    -> [Homa.GramInPath] {
    guard generation == editGeneration else {
      throw Homa.RerankApplyError.staleGeneration(
        expected: editGeneration,
        actual: generation
      )
    }
    guard let baseline = nBest(limit: 1).first,
          let range = activeRerankSegmentRange(baseline: baseline),
          isEligibleForRerank(path, baseline: baseline, range: range)
    else {
      throw Homa.RerankApplyError.ineligiblePath
    }
    return try commitRerankPath(path, generation: generation, precommit: precommit)
  }

  /// 把多個語言段各自的選定路徑合併成一條完整路徑，並以單次交易套用。
  ///
  /// 每個選定路徑只能在對應語言段內變動；段外、literal、explicit 與 protected span
  /// 全部釘住 baseline。合併後重新驗證完整分數；任何一步失敗即整批不套用。
  @discardableResult
  public func apply(
    segments: [Homa.RerankSegment],
    paths: [Homa.CandidatePath],
    generation: Int,
    precommit: ((Homa.CandidatePath, Int) throws -> ())? = nil
  ) throws
    -> [Homa.GramInPath] {
    guard generation == editGeneration else {
      throw Homa.RerankApplyError.staleGeneration(
        expected: editGeneration,
        actual: generation
      )
    }
    guard let baseline = nBest(limit: 1).first,
          !segments.isEmpty,
          segments.count == paths.count
    else {
      throw Homa.RerankApplyError.ineligiblePath
    }
    let allowedRanges = Set(
      rerankSegments(baseline: baseline, minimumLanguageKeys: 1).map(\.keyRange)
    )
    var chosenByRange = [Range<Int>: Homa.CandidatePath]()
    for (segment, path) in zip(segments, paths) {
      guard allowedRanges.contains(segment.keyRange),
            chosenByRange[segment.keyRange] == nil,
            isEligibleForRerank(path, baseline: baseline, range: segment.keyRange)
      else {
        throw Homa.RerankApplyError.ineligiblePath
      }
      chosenByRange[segment.keyRange] = path
    }
    let ordered = chosenByRange.sorted { $0.key.lowerBound < $1.key.lowerBound }
    var newSteps = [Homa.PathStep]()
    var newGrams = [Homa.GramInPath]()
    var selectionIndex = 0
    for (step, gram) in zip(baseline.steps, baseline.grams) {
      while selectionIndex < ordered.count,
            step.position >= ordered[selectionIndex].key.upperBound {
        selectionIndex += 1
      }
      if selectionIndex < ordered.count,
         ordered[selectionIndex].key.contains(step.position) {
        let range = ordered[selectionIndex].key
        if step.position == range.lowerBound {
          let chosen = ordered[selectionIndex].value
          for (chosenStep, chosenGram) in zip(chosen.steps, chosen.grams) {
            let end = chosenStep.position + chosenStep.segLength
            guard chosenStep.position >= range.lowerBound, end <= range.upperBound else { continue }
            newSteps.append(chosenStep)
            newGrams.append(chosenGram)
          }
        }
        continue
      }
      newSteps.append(step)
      newGrams.append(gram)
    }
    guard let combined = validatedCandidatePath(steps: newSteps, grams: newGrams),
          rerankLiteralKeySignatures(combined) == rerankLiteralKeySignatures(baseline)
    else {
      throw Homa.RerankApplyError.ineligiblePath
    }
    return try commitRerankPath(combined, generation: generation, precommit: precommit)
  }

  private func commitRerankPath(
    _ path: Homa.CandidatePath,
    generation: Int,
    precommit: ((Homa.CandidatePath, Int) throws -> ())? = nil
  ) throws
    -> [Homa.GramInPath] {
    let oldSentence = assembledSentence
    let oldMostRecentScore = mostRecentPathScore
    let oldDisplayedScore = displayedPathScore
    let oldOverlay = rerankOverlay
    let oldOverlayGeneration = overlayGeneration
    let oldOverlayCursor = overlayCursor
    let oldEditGeneration = editGeneration
    var oldSelections: [(position: Int, segLength: Int, gramIndex: Int)] = []
    for (position, segment) in segments.enumerated() {
      for (segLength, node) in segment {
        oldSelections.append((position, segLength, node.currentGramIndex))
      }
    }

    do {
      for step in path.steps {
        guard var node = segments[step.position][step.segLength] else {
          throw Homa.RerankApplyError.ineligiblePath
        }
        node.adopt(gramIndex: Int(step.gramOrder))
        segments[step.position][step.segLength] = node
      }
      rerankOverlay = path
      overlayGeneration = generation
      overlayCursor = cursor
      assembledSentence = path.grams
      displayedPathScore = path.score
      try precommit?(path, generation)
      return assembledSentence
    } catch {
      for item in oldSelections {
        guard var node = segments[item.position][item.segLength] else { continue }
        node.adopt(gramIndex: item.gramIndex)
        segments[item.position][item.segLength] = node
      }
      assembledSentence = oldSentence
      mostRecentPathScore = oldMostRecentScore
      displayedPathScore = oldDisplayedScore
      rerankOverlay = oldOverlay
      overlayGeneration = oldOverlayGeneration
      overlayCursor = oldOverlayCursor
      editGeneration = oldEditGeneration
      throw error
    }
  }

  /// 單鍵追加後沿用舊 overlay 的路徑；只為新鍵挑選統計最佳元圖。
  ///
  /// 此方法繞過 rerank 的游標段 eligibility（舊 overlay 可能改動更早的段），
  /// 但仍重新核對完整分數、座標連續性、保護 span 與既有節點選取。失敗時完整回滾到
  /// 追加後的統計結果，不留下半套狀態。
  /// - Parameter oldOverlay: 追加前已套用的路徑。
  /// - Returns: 是否成功恢復 overlay。
  @discardableResult
  func restoreRerankOverlayAfterAppend(_ oldOverlay: Homa.CandidatePath) -> Bool {
    guard oldOverlay.steps.count == oldOverlay.grams.count,
          let lastStep = oldOverlay.steps.last,
          config.cursor == config.keys.count,
          lastStep.position + lastStep.segLength == config.keys.count - 1,
          config.segments.indices.contains(lastStep.position + lastStep.segLength),
          let appendedNode = config.segments[lastStep.position + lastStep.segLength][1],
          !appendedNode.grams.isEmpty
    else { return false }

    let oldSentence = assembledSentence
    let oldMostRecentScore = mostRecentPathScore
    let oldDisplayedScore = displayedPathScore
    let oldOverlayState = rerankOverlay
    let oldOverlayGeneration = overlayGeneration
    let oldOverlayCursor = overlayCursor
    var oldSelections: [(position: Int, segLength: Int, gramIndex: Int)] = []
    for (position, segment) in config.segments.enumerated() {
      for (segLength, node) in segment {
        oldSelections.append((position, segLength, node.currentGramIndex))
      }
    }

    var succeeded = false
    defer {
      if !succeeded {
        for item in oldSelections {
          guard var node = config.segments[item.position][item.segLength] else { continue }
          node.adopt(gramIndex: item.gramIndex)
          config.segments[item.position][item.segLength] = node
        }
        assembledSentence = oldSentence
        mostRecentPathScore = oldMostRecentScore
        displayedPathScore = oldDisplayedScore
        rerankOverlay = oldOverlayState
        overlayGeneration = oldOverlayGeneration
        overlayCursor = oldOverlayCursor
      }
    }

    for step in oldOverlay.steps {
      guard var node = config.segments[step.position][step.segLength],
            node.grams.indices.contains(Int(step.gramOrder))
      else { return false }
      node.adopt(gramIndex: Int(step.gramOrder))
      config.segments[step.position][step.segLength] = node
    }

    let previousValue = oldOverlay.grams.last?.value
    let anteriorValue = oldOverlay.grams.dropLast().last?.value
    var bestOrder: Int?
    var bestScore = -Double.infinity
    for order in appendedNode.grams.indices {
      guard let score = rerankScore(
        for: appendedNode,
        order: order,
        previous: previousValue,
        anterior: anteriorValue
      ), score.isFinite
      else { continue }
      if score > bestScore {
        bestScore = score
        bestOrder = order
      }
    }
    guard let bestOrder else { return false }

    let newPosition = lastStep.position + lastStep.segLength
    var node = appendedNode
    node.adopt(gramIndex: bestOrder)
    config.segments[newPosition][1] = node
    let newStep = Homa.PathStep(
      position: newPosition,
      segLength: 1,
      gramOrder: Int32(bestOrder)
    )
    let newGram = Homa.GramInPath(
      gram: node.grams[bestOrder],
      isExplicit: node.isExplicitlyOverridden
    )
    guard let extended = validatedCandidatePath(
      steps: oldOverlay.steps + [newStep],
      grams: oldOverlay.grams + [newGram]
    ) else { return false }

    // overlay 路徑內容已變（新鍵的延續選字）：推進世代，令既有快照失效。
    editGeneration &+= 1
    rerankOverlay = extended
    overlayGeneration = editGeneration
    overlayCursor = cursor
    assembledSentence = extended.grams
    displayedPathScore = extended.score
    succeeded = true
    return true
  }

  /// 供狂打 copilot 試算的末端追加；沿用舊 overlay 的既有主段選字，
  /// 但除了單純追加新鍵外，也允許新鍵與尾端既有步驟合併成跨邊界詞。
  ///
  /// 只在副本上使用；以整條路徑重算分數驗證，仍受保護 span 與 explicit 檢核。
  /// 無合法延續時回 `false`，維持追加後的統計結果。
  @discardableResult
  func restoreRerankOverlayAfterAppendAllowingTailMerge(
    _ oldOverlay: Homa.CandidatePath,
    previousBaseline: Homa.CandidatePath? = nil,
    currentBaseline: Homa.CandidatePath? = nil
  )
    -> Bool {
    guard oldOverlay.steps.count == oldOverlay.grams.count,
          let lastStep = oldOverlay.steps.last,
          config.cursor == config.keys.count,
          lastStep.position + lastStep.segLength == config.keys.count - 1,
          config.segments.indices.contains(lastStep.position + lastStep.segLength),
          let appendedNode = config.segments[lastStep.position + lastStep.segLength][1],
          !appendedNode.grams.isEmpty
    else { return false }

    let oldSentence = assembledSentence
    let oldMostRecentScore = mostRecentPathScore
    let oldDisplayedScore = displayedPathScore
    let oldOverlayState = rerankOverlay
    let oldOverlayGeneration = overlayGeneration
    let oldOverlayCursor = overlayCursor
    var oldSelections: [(position: Int, segLength: Int, gramIndex: Int)] = []
    for (position, segment) in config.segments.enumerated() {
      for (segLength, node) in segment {
        oldSelections.append((position, segLength, node.currentGramIndex))
      }
    }

    var succeeded = false
    defer {
      if !succeeded {
        for item in oldSelections {
          guard var node = config.segments[item.position][item.segLength] else { continue }
          node.adopt(gramIndex: item.gramIndex)
          config.segments[item.position][item.segLength] = node
        }
        assembledSentence = oldSentence
        mostRecentPathScore = oldMostRecentScore
        displayedPathScore = oldDisplayedScore
        rerankOverlay = oldOverlayState
        overlayGeneration = oldOverlayGeneration
        overlayCursor = oldOverlayCursor
      }
    }

    let oldLength = lastStep.position + lastStep.segLength
    let newPosition = oldLength
    var best: Homa.CandidatePath?
    func consider(_ steps: [Homa.PathStep], _ grams: [Homa.GramInPath]) {
      guard let candidate = validatedCandidatePath(steps: steps, grams: grams) else { return }
      if best == nil || candidate.score > (best?.score ?? -.infinity) {
        best = candidate
      }
    }

    let previousValue = oldOverlay.grams.last?.value
    let anteriorValue = oldOverlay.grams.dropLast().last?.value
    for order in appendedNode.grams.indices
      where appendedNode.grams[order].keyArray.count == 1 {
      guard let score = rerankScore(
        for: appendedNode,
        order: order,
        previous: previousValue,
        anterior: anteriorValue
      ), score.isFinite else { continue }
      let newStep = Homa.PathStep(
        position: newPosition,
        segLength: 1,
        gramOrder: Int32(order)
      )
      let newGram = Homa.GramInPath(
        gram: appendedNode.grams[order],
        isExplicit: appendedNode.isExplicitlyOverridden
      )
      consider(oldOverlay.steps + [newStep], oldOverlay.grams + [newGram])
    }

    for suffixStartIndex in oldOverlay.steps.indices.reversed() {
      let start = oldOverlay.steps[suffixStartIndex].position
      let crossLength = oldLength - start + 1
      guard crossLength > 1,
            crossLength <= config.maxSegLength,
            config.segments.indices.contains(start),
            let node = config.segments[start][crossLength],
            !node.grams.isEmpty
      else { continue }
      let prefixSteps = Array(oldOverlay.steps[..<suffixStartIndex])
      let prefixGrams = Array(oldOverlay.grams[..<suffixStartIndex])
      let previous = prefixGrams.last?.value
      let anterior = prefixGrams.dropLast().last?.value
      for order in node.grams.indices where node.grams[order].keyArray.count == crossLength {
        guard let score = rerankScore(
          for: node,
          order: order,
          previous: previous,
          anterior: anterior
        ), score.isFinite else { continue }
        let step = Homa.PathStep(
          position: start,
          segLength: crossLength,
          gramOrder: Int32(order)
        )
        let gram = Homa.GramInPath(
          gram: node.grams[order],
          isExplicit: node.isExplicitlyOverridden
        )
        consider(prefixSteps + [step], prefixGrams + [gram])
      }
    }

    guard let best else { return false }
    // 新鍵可能令統計組句在舊鍵尾端重切（例如舊 overlay 的「會陰」被拆成「會」＋
    // 「因為」）：此類拆分不在舊步驟邊界內，尾端合併構不到。僅當新鍵確實改變了舊鍵
    // 區的統計切段，且新統計路徑的切段不同於舊 overlay 延伸時，才改用新統計路徑；
    // 若切段未變（僅同音字不同），仍保留 overlay 的既定選字。
    let selectedPath: Homa.CandidatePath = {
      func hasConsistentKeyArrays(_ path: Homa.CandidatePath) -> Bool {
        path.steps.count == path.grams.count
          && zip(path.steps, path.grams).allSatisfy { $0.segLength == $1.keyArray.count }
      }
      guard let currentBaseline,
            hasConsistentKeyArrays(currentBaseline),
            let validatedCurrent = validatedCandidatePath(
              steps: currentBaseline.steps,
              grams: currentBaseline.grams
            )
      else { return best }
      func boundaries(_ path: Homa.CandidatePath) -> Set<Int> {
        Set(path.steps.map { $0.position + $0.segLength })
      }
      guard boundaries(best) != boundaries(validatedCurrent) else { return best }
      let oldKeyCount = max(0, config.keys.count - 1)
      func oldRegionBoundaries(_ path: Homa.CandidatePath) -> Set<Int> {
        Set(path.steps.compactMap { step in
          let end = step.position + step.segLength
          return end <= oldKeyCount ? end : nil
        })
      }
      guard let previousBaseline,
            hasConsistentKeyArrays(previousBaseline)
      else { return best }
      guard oldRegionBoundaries(previousBaseline)
        != oldRegionBoundaries(validatedCurrent)
      else { return best }
      return validatedCurrent
    }()
    for step in selectedPath.steps {
      guard var node = config.segments[step.position][step.segLength],
            node.grams.indices.contains(Int(step.gramOrder))
      else { return false }
      node.adopt(gramIndex: Int(step.gramOrder))
      config.segments[step.position][step.segLength] = node
    }
    // 尾端合併或重切改動了 overlay 路徑內容：推進世代，令既有快照失效。
    editGeneration &+= 1
    rerankOverlay = selectedPath
    overlayGeneration = editGeneration
    overlayCursor = cursor
    assembledSentence = selectedPath.grams
    displayedPathScore = selectedPath.score
    succeeded = true
    return true
  }

  /// 狂打 copilot 就地選字後，把舊 overlay 的主段前綴接到目前組句之前。
  ///
  /// 只在兩側步界共同的邊界前保留舊 overlay；若舊 overlay 覆蓋到被這次選字改動的
  /// 區域，則退到較早的共同邊界。驗證失敗時維持目前組句不變。
  @discardableResult
  public func restoreRerankOverlayPreservingPrefix(
    _ oldOverlay: Homa.CandidatePath
  )
    -> Bool {
    guard oldOverlay.steps.count == oldOverlay.grams.count,
          let current = nBest(limit: 1).first,
          current.steps.count == current.grams.count
    else { return false }
    var oldBoundary = [0: 0]
    var currentBoundary = [0: 0]
    var boundary = 0
    for (index, step) in oldOverlay.steps.enumerated() {
      boundary = step.position + step.segLength
      oldBoundary[boundary] = index + 1
    }
    let oldTotal = boundary
    boundary = 0
    for (index, step) in current.steps.enumerated() {
      boundary = step.position + step.segLength
      currentBoundary[boundary] = index + 1
    }
    let currentTotal = boundary
    let limit = min(oldTotal, currentTotal)
    guard let pivot = oldBoundary.keys
      .filter({ $0 <= limit && currentBoundary[$0] != nil })
      .max(),
      pivot > 0,
      let oldPrefixCount = oldBoundary[pivot],
      let currentPrefixCount = currentBoundary[pivot]
    else { return false }
    let steps = Array(oldOverlay.steps.prefix(oldPrefixCount))
      + Array(current.steps.dropFirst(currentPrefixCount))
    let grams = Array(oldOverlay.grams.prefix(oldPrefixCount))
      + Array(current.grams.dropFirst(currentPrefixCount))
    guard let combined = validatedCandidatePath(steps: steps, grams: grams) else {
      return false
    }
    for step in combined.steps {
      guard var node = segments[step.position][step.segLength],
            node.grams.indices.contains(Int(step.gramOrder))
      else { return false }
      node.adopt(gramIndex: Int(step.gramOrder))
      segments[step.position][step.segLength] = node
    }
    // 局部選字後前綴接回改變了 overlay 路徑內容：推進世代，令既有快照失效。
    editGeneration &+= 1
    rerankOverlay = combined
    overlayGeneration = editGeneration
    overlayCursor = cursor
    assembledSentence = combined.grams
    displayedPathScore = combined.score
    return true
  }

  /// 求出至多 `limit` 條互異的完整組句候選，不寫回任何節點狀態。
  ///
  /// 第一條必與 `assemble()` 的結果逐字相同。`limit <= 1` 時只回第一條。
  /// - Parameter limit: 候選上限；預設 8。
  /// - Returns: 依分數由高至低排列的候選路徑。
  public func nBest(limit: Int = 8) -> [Homa.CandidatePath] {
    guard limit > 0 else { return [] }
    let paths = Homa.PathFinder.findPaths(
      config: config,
      cache: &pathFinderPlanCache,
      limit: limit
    )
    guard limit > 1,
          let baseline = Homa.PathFinder.findPaths(
            config: config,
            cache: &pathFinderPlanCache,
            limit: 1
          ).first
    else { return paths }
    var result = [baseline]
    result.reserveCapacity(limit)
    for path in paths where path.text != baseline.text {
      result.append(path)
      if result.count == limit { break }
    }
    return result
  }

  /// A4：回傳可供模型重排的完整候選集合；候選不再限於窗內 unigram。
  ///
  /// 第一條恆為統計首選（`nBest` 第一條）；其後依分數排序，包含統計候選與
  /// 由 Homa 鄰近候選／局部重組產生的候選（同幅節其他單元圖、跨幅節整併、多字詞拆分）。
  /// baseline 本身不合格（座標、來源、未受保護的 explicit 或分數完整性）時回 `nil`，代表整次跳過。
  /// - Parameter limit: 回傳上限；預設 8。
  /// - Returns: 第一條為 baseline 的候選陣列。
  public func eligibleRerankCandidates(limit: Int = 8) -> [Homa.CandidatePath]? {
    guard limit > 0 else { return nil }
    let paths = nBest(limit: max(limit, 8))
    guard let baseline = paths.first,
          let range = activeRerankSegmentRange(baseline: baseline)
    else { return nil }
    return eligibleRerankCandidates(
      in: range,
      baseline: baseline,
      preloaded: paths,
      limit: limit
    )
  }

  /// 對指定語言段產生候選；段外切段、字值與讀音皆釘住 baseline，literal 位置不變。
  public func eligibleRerankCandidates(
    for segment: Homa.RerankSegment,
    limit: Int = 8
  )
    -> [Homa.CandidatePath]? {
    guard limit > 0 else { return nil }
    let paths = nBest(limit: max(limit, 8))
    guard let baseline = paths.first else { return nil }
    return eligibleRerankCandidates(
      in: segment.keyRange,
      baseline: baseline,
      preloaded: paths,
      limit: limit
    )
  }

  /// 回傳目前有效 overlay 在指定語言段內的完整候選路徑（段外釘住 baseline）。
  /// 無有效 overlay、或 overlay 在該段內無法通過 eligibility 驗證時回 `nil`。
  public func retainedRerankOverlayCandidate(
    for segment: Homa.RerankSegment
  )
    -> Homa.CandidatePath? {
    guard let baseline = nBest(limit: 1).first else { return nil }
    return activeRerankOverlayCandidate(baseline: baseline, range: segment.keyRange)
  }

  /// 將目前有效 overlay 裁剪到指定語言段並補回 baseline 的段外內容；同時保留
  /// 分段候選（只改本段）與多段 overlay 的語意。
  private func activeRerankOverlayCandidate(
    baseline: Homa.CandidatePath,
    range: Range<Int>
  )
    -> Homa.CandidatePath? {
    guard !range.isEmpty,
          isEligibleForRerank(baseline, baseline: baseline, range: range),
          isRerankOverlayActive,
          let overlay = rerankOverlay,
          overlay.steps.count == overlay.grams.count
    else { return nil }
    if isEligibleForRerank(overlay, baseline: baseline, range: range) {
      return overlay
    }
    guard let slice = rerankSegmentSlice(of: overlay, in: range) else { return nil }
    var steps = [Homa.PathStep]()
    var grams = [Homa.GramInPath]()
    for (step, gram) in zip(baseline.steps, baseline.grams)
      where step.position + step.segLength <= range.lowerBound {
      steps.append(step)
      grams.append(gram)
    }
    steps.append(contentsOf: slice.steps)
    grams.append(contentsOf: slice.grams)
    for (step, gram) in zip(baseline.steps, baseline.grams)
      where step.position >= range.upperBound {
      steps.append(step)
      grams.append(gram)
    }
    guard let combined = validatedCandidatePath(steps: steps, grams: grams),
          isEligibleForRerank(combined, baseline: baseline, range: range)
    else { return nil }
    return combined
  }

  private func eligibleRerankCandidates(
    in range: Range<Int>,
    baseline: Homa.CandidatePath,
    preloaded paths: [Homa.CandidatePath],
    limit: Int
  )
    -> [Homa.CandidatePath]? {
    guard !range.isEmpty,
          isEligibleForRerank(baseline, baseline: baseline, range: range)
    else { return nil }

    let overlayCandidate = activeRerankOverlayCandidate(baseline: baseline, range: range)
    var collected = [Homa.CandidatePath]()
    var seen = Set<String>()
    let baselineKey = rerankCandidateKey(baseline)
    func append(_ path: Homa.CandidatePath) {
      guard collected.count < max(limit * 16, 128),
            isEligibleForRerank(path, baseline: baseline, range: range)
      else { return }
      guard seen.insert(rerankCandidateKey(path)).inserted else { return }
      collected.append(path)
    }

    append(baseline)
    for path in paths { append(path) }
    var neighborCount = 0
    let neighborBudget = max(limit * 8, 64)
    let bases = [baseline] + Array(paths.dropFirst().prefix(3))
    for (index, base) in bases.enumerated() {
      guard neighborCount < neighborBudget else { break }
      let basesLeft = bases.count - index
      let baseBudget = max(1, (neighborBudget - neighborCount) / basesLeft)
      for neighbor in localRerankNeighbors(around: base, budget: baseBudget) {
        neighborCount += 1
        append(neighbor)
        if neighborCount >= neighborBudget { break }
      }
    }

    var indexed = collected.enumerated().map { ($0.offset, $0.element) }
    indexed.sort {
      if $0.1.score != $1.1.score { return $0.1.score > $1.1.score }
      let lhsDistance = rerankTextDistance(from: $0.1, to: baseline)
      let rhsDistance = rerankTextDistance(from: $1.1, to: baseline)
      if lhsDistance != rhsDistance { return lhsDistance < rhsDistance }
      return $0.0 < $1.0
    }
    let sorted = indexed.map(\.1)
    if limit > 8 {
      // 保留統計候選，並讓非結構與結構候選各自按「改動位置／切段策略」配額取用，
      // 避免單一位置或單一罕用字群吃光 top16。
      let baselineSegmentation = rerankSegmentationKey(baseline)
      let nonStructural = sorted.filter {
        rerankSegmentationKey($0) == baselineSegmentation
      }
      let structural = sorted.filter {
        rerankSegmentationKey($0) != baselineSegmentation
      }
      var result = selectDiverseRerankCandidates(
        from: nonStructural,
        baseline: baseline,
        limit: min(limit, 8),
        key: { self.rerankChangedStepSignature($0, baseline: baseline) }
      )
      let structuralQuota = min(limit - 8, 8)
      if structuralQuota > 0 {
        let structuralSelection = selectDiverseRerankCandidates(
          from: structural,
          baseline: baseline,
          limit: structuralQuota,
          key: { self.rerankSegmentationKey($0) }
        )
        var seenKeys = Set(result.map(rerankCandidateKey))
        for candidate in structuralSelection where result.count < limit {
          guard seenKeys.insert(rerankCandidateKey(candidate)).inserted else { continue }
          result.append(candidate)
        }
      }
      if result.count < limit {
        var seenKeys = Set(result.map(rerankCandidateKey))
        for candidate in sorted where result.count < limit {
          guard seenKeys.insert(rerankCandidateKey(candidate)).inserted else { continue }
          result.append(candidate)
        }
      }
      if result.count > limit { result.removeLast(result.count - limit) }
      let sortedResult = sortRerankCandidates(result, baseline: baseline, baselineKey: baselineKey)
      return includingOverlayCandidate(
        sortedResult,
        overlay: overlayCandidate,
        baseline: baseline,
        baselineKey: baselineKey,
        limit: limit
      )
    }
    // 預設 8 個候選維持既有同分延遲行為；跨位置／切段配額僅用於放寬的 top16。
    let result = selectRerankCandidates(from: sorted, baseline: baseline, limit: limit)
    guard !result.isEmpty else { return nil }
    return includingOverlayCandidate(
      result,
      overlay: overlayCandidate,
      baseline: baseline,
      baselineKey: baselineKey,
      limit: limit
    )
  }

  /// 在不逾上限的前提下保留目前有效 overlay 候選；名額已滿時淘汰最低序候選。
  private func includingOverlayCandidate(
    _ candidates: [Homa.CandidatePath],
    overlay: Homa.CandidatePath?,
    baseline: Homa.CandidatePath,
    baselineKey: String,
    limit: Int
  )
    -> [Homa.CandidatePath] {
    guard limit > 1, let overlay else { return candidates }
    let overlayKey = rerankCandidateKey(overlay)
    guard !candidates.contains(where: { rerankCandidateKey($0) == overlayKey }) else {
      return candidates
    }
    var result = candidates
    if result.count >= limit,
       let dropIndex = result.lastIndex(where: { rerankCandidateKey($0) != baselineKey }) {
      result.remove(at: dropIndex)
    }
    guard result.count < limit else { return candidates }
    result.append(overlay)
    return sortRerankCandidates(result, baseline: baseline, baselineKey: baselineKey)
  }

  /// 同一候選集合按 `key` 分群：先輪流取每群第一條，再取每群第二條，確保
  /// 不同改動位置／不同切段策略皆有代表。
  private func selectDiverseRerankCandidates(
    from candidates: [Homa.CandidatePath],
    baseline: Homa.CandidatePath,
    limit: Int,
    key: (Homa.CandidatePath) -> String
  )
    -> [Homa.CandidatePath] {
    guard limit > 0 else { return [] }
    let baselineKey = rerankCandidateKey(baseline)
    var primary = [Homa.CandidatePath]()
    var deferred = [Homa.CandidatePath]()
    var lastGroupScore = baseline.score
    for candidate in candidates {
      guard rerankCandidateKey(candidate) != baselineKey else { continue }
      if abs(candidate.score - lastGroupScore) <= 1e-12 {
        deferred.append(candidate)
      } else {
        lastGroupScore = candidate.score
        primary.append(candidate)
      }
    }
    var groups = [String: [Homa.CandidatePath]]()
    var groupOrder = [String]()
    for candidate in primary + deferred {
      let groupKey = key(candidate)
      if groups[groupKey] == nil { groupOrder.append(groupKey) }
      groups[groupKey, default: []].append(candidate)
    }
    var result = [baseline]
    var round = 0
    var progressed = true
    while result.count < limit, progressed {
      progressed = false
      for groupKey in groupOrder {
        guard result.count < limit else { break }
        guard let group = groups[groupKey], round < group.count else { continue }
        result.append(group[round])
        progressed = true
      }
      round += 1
    }
    if result.count > limit { result.removeLast(result.count - limit) }
    return result
  }

  /// 候選相對 baseline 的改動特徵：同切段時取被改動的 step 起點，異切段時取切段鍵。
  private func rerankChangedStepSignature(
    _ path: Homa.CandidatePath,
    baseline: Homa.CandidatePath
  )
    -> String {
    let sameSegmentation = path.steps.count == baseline.steps.count
      && zip(path.steps, baseline.steps).allSatisfy {
        $0.position == $1.position && $0.segLength == $1.segLength
      }
    guard sameSegmentation else { return "seg:\(rerankSegmentationKey(path))" }
    var changed = [String]()
    for index in path.grams.indices {
      let pathGram = path.grams[index]
      let baselineGram = baseline.grams[index]
      guard pathGram.value != baselineGram.value
        || pathGram.keyArray != baselineGram.keyArray
      else { continue }
      changed.append("\(path.steps[index].position):\(path.steps[index].segLength)")
    }
    if changed.isEmpty { return "same" }
    return "pos:" + changed.joined(separator: "|")
  }

  private func selectRerankCandidates(
    from candidates: [Homa.CandidatePath],
    baseline: Homa.CandidatePath,
    limit: Int
  )
    -> [Homa.CandidatePath] {
    let baselineKey = rerankCandidateKey(baseline)
    var result = [baseline]
    var deferred = [Homa.CandidatePath]()
    var lastGroupScore = baseline.score
    for candidate in candidates {
      guard result.count < limit else { break }
      guard rerankCandidateKey(candidate) != baselineKey else { continue }
      if abs(candidate.score - lastGroupScore) <= 1e-12 {
        deferred.append(candidate)
        continue
      }
      lastGroupScore = candidate.score
      result.append(candidate)
    }
    for candidate in deferred where result.count < limit {
      result.append(candidate)
    }
    if result.count > limit { result.removeLast(result.count - limit) }
    return result
  }

  private func sortRerankCandidates(
    _ candidates: [Homa.CandidatePath],
    baseline: Homa.CandidatePath,
    baselineKey: String
  )
    -> [Homa.CandidatePath] {
    candidates.sorted { lhs, rhs in
      let lhsIsBaseline = rerankCandidateKey(lhs) == baselineKey
      let rhsIsBaseline = rerankCandidateKey(rhs) == baselineKey
      if lhsIsBaseline != rhsIsBaseline { return lhsIsBaseline }
      if lhs.score != rhs.score { return lhs.score > rhs.score }
      let lhsDistance = rerankTextDistance(from: lhs, to: baseline)
      let rhsDistance = rerankTextDistance(from: rhs, to: baseline)
      if lhsDistance != rhsDistance { return lhsDistance < rhsDistance }
      return rerankCandidateKey(lhs) < rerankCandidateKey(rhs)
    }
  }

  private func rerankSegmentationKey(_ path: Homa.CandidatePath) -> String {
    path.steps.map { "\($0.position):\($0.segLength)" }.joined(separator: ",")
  }

  /// 逐格核對：座標連續鋪滿、節點與元圖來源正確、保護 span 完整保留、explicit 僅在受保護範圍內、分數與路徑一致。
  /// 對外供量測與測試直接檢查單一路徑；正常接線仍經 `eligibleRerankCandidates`。
  public func isEligibleForRerank(_ path: Homa.CandidatePath) -> Bool {
    guard let baseline = nBest(limit: 1).first,
          let range = activeRerankSegmentRange(baseline: baseline) else { return false }
    return isEligibleForRerank(path, baseline: baseline, range: range)
  }

  /// 檢查路徑是否只在指定語言段內變動。
  public func isEligibleForRerank(
    _ path: Homa.CandidatePath,
    for segment: Homa.RerankSegment
  )
    -> Bool {
    guard let baseline = nBest(limit: 1).first else { return false }
    return isEligibleForRerank(path, baseline: baseline, range: segment.keyRange)
  }

  /// 列出整條組字中所有可重排的語言段（依路徑順序）。
  /// 段與段由 literal、explicit 與 protected span 隔開；少於 `minimumLanguageKeys` 的段不回傳。
  public func rerankSegments() -> [Homa.RerankSegment] {
    guard let baseline = nBest(limit: 1).first else { return [] }
    return rerankSegments(baseline: baseline, minimumLanguageKeys: 2)
  }

  /// 擷取候選路徑在指定語言段內的文字與讀音；步界未對齊段界時回 `nil`。
  public func rerankSegmentContent(
    of path: Homa.CandidatePath,
    in segment: Homa.RerankSegment
  )
    -> (text: String, readingKeys: [[String]])? {
    guard let slice = rerankSegmentSlice(of: path, in: segment.keyRange) else { return nil }
    return (slice.grams.map(\.value).joined(), slice.grams.map(\.keyArray))
  }

  /// 產生只含指定語言段內容的候選路徑（供送往模型之請求使用；套用仍在完整路徑上）。
  public func rerankSegmentPath(
    of path: Homa.CandidatePath,
    in segment: Homa.RerankSegment
  )
    -> Homa.CandidatePath? {
    guard let slice = rerankSegmentSlice(of: path, in: segment.keyRange) else { return nil }
    let steps = slice.steps.map { step in
      Homa.PathStep(
        position: step.position - segment.keyRange.lowerBound,
        segLength: step.segLength,
        gramOrder: step.gramOrder
      )
    }
    return Homa.CandidatePath(steps: steps, grams: slice.grams, score: path.score)
  }

  private func rerankSegmentSlice(
    of path: Homa.CandidatePath,
    in range: Range<Int>
  )
    -> (steps: [Homa.PathStep], grams: [Homa.GramInPath])? {
    guard path.steps.count == path.grams.count else { return nil }
    var steps = [Homa.PathStep]()
    var grams = [Homa.GramInPath]()
    var covered = 0
    for (step, gram) in zip(path.steps, path.grams) {
      let stepEnd = step.position + step.segLength
      if stepEnd <= range.lowerBound || step.position >= range.upperBound {
        continue
      }
      guard step.position >= range.lowerBound,
            stepEnd <= range.upperBound
      else { return nil }
      steps.append(step)
      grams.append(gram)
      covered += step.segLength
    }
    guard covered == range.count else { return nil }
    return (steps, grams)
  }

  /// 以目前統計首選為基準，檢查候選只在指定段內變動；段外必須與 baseline 逐段一致。
  private func isEligibleForRerank(
    _ path: Homa.CandidatePath,
    baseline: Homa.CandidatePath,
    range: Range<Int>
  )
    -> Bool {
    validatedRerankScore(for: path) != nil
      && rerankSegmentAllows(path, baseline: baseline, range: range)
  }

  /// 以 Homa 正式計分規則重算整條路徑分數；任何座標／來源／保護 span／explicit 不合格即回 `nil`。
  private func computedRerankScore(steps: [Homa.PathStep], grams: [Homa.GramInPath]) -> Double? {
    guard !steps.isEmpty, steps.count == grams.count, !config.keys.isEmpty else { return nil }
    var expectedStart = 0
    var total = 0.0
    var previousValue: String?
    var anteriorValue: String?
    for (step, gram) in zip(steps, grams) {
      guard step.position == expectedStart,
            step.segLength > 0,
            step.position + step.segLength <= config.keys.count,
            let node = config.segments[step.position][step.segLength],
            node.grams.indices.contains(Int(step.gramOrder))
      else { return nil }
      let addressed = node.grams[Int(step.gramOrder)]
      guard addressed.keyArray == gram.keyArray,
            addressed.current == gram.value,
            let score = rerankScore(
              for: node,
              order: Int(step.gramOrder),
              previous: previousValue,
              anterior: anteriorValue
            ),
            score.isFinite
      else { return nil }
      total += score
      expectedStart += step.segLength
      anteriorValue = previousValue
      previousValue = gram.value
    }
    guard expectedStart == config.keys.count, total.isFinite else { return nil }
    guard protectedSpansPreserved(steps: steps, grams: grams) else { return nil }
    guard explicitStepsAreCovered(steps: steps, grams: grams) else { return nil }
    return total
  }

  /// 檢查路徑是否在相同索引鍵位置、以相同的字值與讀音完整保留所有手選保護 span。
  private func protectedSpansPreserved(
    steps: [Homa.PathStep],
    grams: [Homa.GramInPath]
  )
    -> Bool {
    let spans = config.protectedSpans.sorted { $0.position < $1.position }
    guard !spans.isEmpty else { return true }
    var lastEnd = 0
    var searchIndex = 0
    for span in spans {
      guard span.position >= lastEnd,
            span.length > 0,
            span.position >= 0,
            span.endPosition <= config.keys.count
      else { return false }
      lastEnd = span.endPosition
      while searchIndex < steps.count, steps[searchIndex].position < span.position {
        searchIndex += 1
      }
      guard searchIndex < steps.count,
            steps[searchIndex].position == span.position
      else { return false }
      var accumulated = 0
      var endIndex = searchIndex
      while accumulated < span.length {
        guard endIndex < steps.count else { return false }
        let step = steps[endIndex]
        guard step.position == span.position + accumulated else { return false }
        accumulated += step.segLength
        guard accumulated <= span.length else { return false }
        endIndex += 1
      }
      let matchedGrams = Array(grams[searchIndex ..< endIndex])
      guard matchedGrams.count == span.grams.count else { return false }
      for (pathGram, spanGram) in zip(matchedGrams, span.grams) {
        guard pathGram.value == spanGram.value,
              pathGram.keyArray == spanGram.keyArray
        else { return false }
      }
      searchIndex = endIndex
    }
    return true
  }

  /// 檢查 explicit 節點或元圖是否全數落在已保留的保護 span 內。
  private func explicitStepsAreCovered(
    steps: [Homa.PathStep],
    grams: [Homa.GramInPath]
  )
    -> Bool {
    let spans = config.protectedSpans
    guard !spans.isEmpty else {
      return !zip(steps, grams).contains { step, gram in
        guard let node = config.segments[step.position][step.segLength] else { return false }
        return node.isExplicitlyOverridden || gram.isExplicit
      }
    }
    for (step, gram) in zip(steps, grams) {
      guard let node = config.segments[step.position][step.segLength] else { return false }
      guard node.isExplicitlyOverridden || gram.isExplicit else { continue }
      let stepStart = step.position
      let stepEnd = step.position + step.segLength
      let covered = spans.contains { span in
        span.position <= stepStart && stepEnd <= span.endPosition
      }
      guard covered else { return false }
    }
    return true
  }

  /// 該段內以 `_` 開頭之字面讀音所佔的鍵座標。
  private func rerankLiteralKeyPositions(
    in range: Range<Int>,
    baseline: Homa.CandidatePath
  )
    -> Set<Int> {
    guard !range.isEmpty else { return [] }
    var literalPositions = Set<Int>()
    for (step, gram) in zip(baseline.steps, baseline.grams) {
      let stepStart = step.position
      let stepEnd = step.position + step.segLength
      guard stepStart < range.upperBound, stepEnd > range.lowerBound else { continue }
      guard gram.keyArray.contains(where: { $0.hasPrefix("_") }) else { continue }
      for position in max(stepStart, range.lowerBound) ..< min(stepEnd, range.upperBound) {
        literalPositions.insert(position)
      }
    }
    return literalPositions
  }

  /// 該段是否整段皆為以 `_` 開頭之字面讀音（標點、空白等）。
  private func rerankRangeIsLiteralOnly(
    _ range: Range<Int>,
    baseline: Homa.CandidatePath
  )
    -> Bool {
    guard !range.isEmpty else { return false }
    return rerankLiteralKeyPositions(in: range, baseline: baseline).count == range.count
  }

  /// baseline 路徑中不可重排的鍵座標：literal、explicit 與 protected span 覆蓋處。
  private func rerankPinnedKeyPositions(baseline: Homa.CandidatePath) -> Set<Int> {
    guard baseline.steps.count == baseline.grams.count else { return [] }
    var pinned = Set<Int>()
    for (step, gram) in zip(baseline.steps, baseline.grams) {
      let isLiteral = gram.keyArray.contains(where: { $0.hasPrefix("_") })
      let node = config.segments[step.position][step.segLength]
      let isExplicit = gram.isExplicit || (node?.isExplicitlyOverridden ?? false)
      let isHostProtected = rerankGramIsHostProtected(gram)
      let overlapsProtected = config.protectedSpans.contains { span in
        span.position < step.position + step.segLength && span.endPosition > step.position
      }
      guard isLiteral || isExplicit || isHostProtected || overlapsProtected else { continue }
      for position in step.position ..< step.position + step.segLength {
        pinned.insert(position)
      }
    }
    return pinned
  }

  /// 依 pinned 鍵切出所有連續語言段。
  private func rerankSegments(
    baseline: Homa.CandidatePath,
    minimumLanguageKeys: Int
  )
    -> [Homa.RerankSegment] {
    let keyCount = config.keys.count
    guard keyCount > 0,
          baseline.steps.count == baseline.grams.count,
          validatedRerankScore(for: baseline) != nil
    else { return [] }
    let pinned = rerankPinnedKeyPositions(baseline: baseline)
    var result = [Homa.RerankSegment]()
    var start: Int?
    for position in 0 ..< keyCount {
      if pinned.contains(position) {
        if let segmentStart = start {
          if position - segmentStart >= minimumLanguageKeys {
            result.append(Homa.RerankSegment(keyRange: segmentStart ..< position))
          }
          start = nil
        }
      } else if start == nil {
        start = position
      }
    }
    if let segmentStart = start, keyCount - segmentStart >= minimumLanguageKeys {
      result.append(Homa.RerankSegment(keyRange: segmentStart ..< keyCount))
    }
    return result
  }

  /// 游標所在段：優先取「以游標為終點」的段；游標在最左側時取第一段。
  /// 若游標段為純 literal（例如句末標點），改取左側最近的非 literal 語言段，
  /// 讓 DOTF 仍可重排句身、同時由 literal 簽名與段界釘住標點。
  private func activeRerankSegmentRange(baseline: Homa.CandidatePath) -> Range<Int>? {
    guard !config.keys.isEmpty else { return nil }
    let boundary = Homa.SegmentBoundary.resolve(config: config)
    let ranges = boundary.ranges
    guard !ranges.isEmpty else { return nil }
    let currentIndex = ranges.firstIndex(where: { $0.upperBound == config.cursor })
      ?? ranges.firstIndex(where: { $0.contains(config.cursor) })
    guard let currentIndex else { return nil }
    var index = currentIndex
    while index >= ranges.startIndex {
      let candidate = ranges[index]
      if !rerankRangeIsLiteralOnly(candidate, baseline: baseline) {
        return candidate
      }
      index -= 1
    }
    return nil
  }

  private func rerankStepsDoNotCross(
    _ range: Range<Int>,
    steps: [Homa.PathStep]
  )
    -> Bool {
    for step in steps {
      let start = step.position
      let end = step.position + step.segLength
      if start < range.lowerBound, end > range.lowerBound { return false }
      if start < range.upperBound, end > range.upperBound { return false }
    }
    return true
  }

  /// 使用者自訂詞、英數與網址內容：這些字詞不得由 DOTF 改寫。
  private func rerankGramIsHostProtected(_ gram: Homa.GramInPath) -> Bool {
    if gram.gram.isFromUserDictionary { return true }
    for scalar in gram.value.unicodeScalars {
      let value = scalar.value
      if (0x30 ... 0x39).contains(value)
        || (0x41 ... 0x5A).contains(value)
        || (0x61 ... 0x7A).contains(value)
        || (0xFF10 ... 0xFF19).contains(value)
        || (0xFF21 ... 0xFF3A).contains(value)
        || (0xFF41 ... 0xFF5A).contains(value) { return true }
    }
    return false
  }

  /// 收集路徑上受宿主保護（使用者自訂詞、英數、網址）之步驟簽名。
  private func rerankHostProtectedKeySignatures(_ path: Homa.CandidatePath) -> [String] {
    var signatures = [String]()
    for (step, gram) in zip(path.steps, path.grams) where rerankGramIsHostProtected(gram) {
      signatures.append(
        "\(step.position):\(step.segLength):\(gram.keyArray.joined(separator: "\u{1f}")):\(gram.value)"
      )
    }
    return signatures.sorted()
  }

  /// 收集路徑上所有以 `_` 開頭之虛擬讀音位置（座標、讀音、對應字值）。
  /// DOTF 建議可改動其他位置，但不得覆寫標點、空白、數字鍵盤等字面內容。
  private func rerankLiteralKeySignatures(_ path: Homa.CandidatePath) -> [String] {
    var signatures = [String]()
    for (step, gram) in zip(path.steps, path.grams) {
      guard gram.keyArray.contains(where: { $0.hasPrefix("_") }) else { continue }
      let scalars = Array(gram.value.unicodeScalars)
      if scalars.count == gram.keyArray.count {
        for (offset, key) in gram.keyArray.enumerated() where key.hasPrefix("_") {
          signatures.append("\(step.position + offset):\(key):\(scalars[offset])")
        }
      } else {
        let keys = gram.keyArray.joined(separator: "\u{1f}")
        signatures.append("\(step.position):\(step.segLength):\(keys):\(gram.value)")
      }
    }
    return signatures.sorted()
  }

  /// 候選只能改動指定段；段外切段、字值與讀音都必須釘住 baseline。
  private func rerankSegmentAllows(
    _ path: Homa.CandidatePath,
    baseline: Homa.CandidatePath,
    range: Range<Int>
  )
    -> Bool {
    guard rerankLiteralKeySignatures(path) == rerankLiteralKeySignatures(baseline),
          rerankHostProtectedKeySignatures(path)
          == rerankHostProtectedKeySignatures(baseline),
          rerankStepsDoNotCross(range, steps: baseline.steps),
          rerankStepsDoNotCross(range, steps: path.steps)
    else { return false }
    let baselinePrefix = zip(baseline.steps, baseline.grams).filter {
      $0.0.position + $0.0.segLength <= range.lowerBound
    }
    let candidatePrefix = zip(path.steps, path.grams).filter {
      $0.0.position + $0.0.segLength <= range.lowerBound
    }
    guard baselinePrefix.count == candidatePrefix.count else { return false }
    for (lhs, rhs) in zip(baselinePrefix, candidatePrefix) {
      guard lhs.0.position == rhs.0.position,
            lhs.0.segLength == rhs.0.segLength,
            lhs.0.gramOrder == rhs.0.gramOrder,
            lhs.1.value == rhs.1.value,
            lhs.1.keyArray == rhs.1.keyArray
      else { return false }
    }
    let baselineSuffix = zip(baseline.steps, baseline.grams).filter {
      $0.0.position >= range.upperBound
    }
    let candidateSuffix = zip(path.steps, path.grams).filter {
      $0.0.position >= range.upperBound
    }
    guard baselineSuffix.count == candidateSuffix.count else { return false }
    for (lhs, rhs) in zip(baselineSuffix, candidateSuffix) {
      guard lhs.0.position == rhs.0.position,
            lhs.0.segLength == rhs.0.segLength,
            lhs.0.gramOrder == rhs.0.gramOrder,
            lhs.1.value == rhs.1.value,
            lhs.1.keyArray == rhs.1.keyArray
      else { return false }
    }
    return true
  }

  private func validatedRerankScore(for path: Homa.CandidatePath) -> Double? {
    guard let total = computedRerankScore(steps: path.steps, grams: path.grams),
          Swift.abs(total - path.score) <= 1e-9
    else { return nil }
    return total
  }

  private func validatedCandidatePath(
    steps: [Homa.PathStep],
    grams: [Homa.GramInPath]
  )
    -> Homa.CandidatePath? {
    guard let score = computedRerankScore(steps: steps, grams: grams) else { return nil }
    return Homa.CandidatePath(steps: steps, grams: grams, score: score)
  }

  private func rerankCandidateKey(_ path: Homa.CandidatePath) -> String {
    let readings = path.readingKeys.map { $0.joined(separator: "-") }.joined(separator: "|")
    return path.text + "\u{0}" + readings
  }

  /// 候選與 baseline 的最終文字差異字數；同文字、不同切段視為 0。
  private func rerankTextDistance(
    from path: Homa.CandidatePath,
    to baseline: Homa.CandidatePath
  )
    -> Int {
    let lhs = Array(path.text)
    let rhs = Array(baseline.text)
    guard lhs.count == rhs.count else { return max(lhs.count, rhs.count) }
    return zip(lhs, rhs).reduce(0) { $0 + ($1.0 == $1.1 ? 0 : 1) }
  }

  /// 與 `PathFinder.findPaths` 相同的單格計分規則；context 不符即回 `nil`。
  private func rerankScore(
    for node: Homa.Node,
    order: Int,
    previous: String?,
    anterior: String?
  )
    -> Double? {
    guard node.grams.indices.contains(order) else { return nil }
    let gram = node.grams[order]
    switch node.currentOverrideType {
    case .withSpecified:
      guard order == node.currentGramIndex else { return nil }
      return node.overridingScore
    case .withTopGramScore:
      let currentOrder = node.grams.indices.contains(node.currentGramIndex)
        ? node.currentGramIndex : 0
      guard order == currentOrder else { return nil }
      return node.grams.first(where: \.isUnigram)?.probability ?? gram.probability
    case nil:
      break
    }
    if gram.isUnigram { return gram.probability }
    guard let baseline = node.grams.first(where: \.isUnigram)?.probability,
          gram.probability > baseline,
          rerankContextMatches(gram, previous: previous, anterior: anterior)
    else { return nil }
    return gram.weightedScore(against: baseline)
  }

  private func rerankContextMatches(
    _ gram: Homa.Gram,
    previous: String?,
    anterior: String?
  )
    -> Bool {
    if gram.hasWildcardPrevious {
      guard let requiredAnterior = gram.anterior, !requiredAnterior.isEmpty else { return true }
      return anterior == requiredAnterior
    }
    guard let previous, !previous.isEmpty, gram.previous == previous else { return false }
    if let requiredAnterior = gram.anterior, !requiredAnterior.isEmpty {
      return anterior == requiredAnterior
    }
    return true
  }

  /// 由 base 路徑產生局部鄰近候選：同節點其他單元圖／語境元圖、兩位置組合、
  /// 對齊基準切段邊界的整併、多字詞拆分。
  ///
  /// 各類候選各自分配預算並在各位置之間輪流取用，避免句首的眾多同音字吃光配額、
  /// 讓句尾的替代字、語境詞或整併切段永遠進不了候選池。
  private func localRerankNeighbors(
    around base: Homa.CandidatePath,
    budget: Int
  )
    -> [Homa.CandidatePath] {
    guard budget > 0, base.steps.count == base.grams.count, !base.steps.isEmpty
    else { return [] }
    var neighbors = [Homa.CandidatePath]()
    var seen = Set<String>()
    let baseKey = rerankCandidateKey(base)

    @discardableResult
    func consider(_ steps: [Homa.PathStep], _ grams: [Homa.GramInPath]) -> Bool {
      guard neighbors.count < budget else { return false }
      guard steps != base.steps || grams != base.grams else { return false }
      guard let candidate = validatedCandidatePath(steps: steps, grams: grams) else { return false }
      let key = rerankCandidateKey(candidate)
      guard key != baseKey, seen.insert(key).inserted else { return false }
      neighbors.append(candidate)
      return true
    }

    let splitBudget = max(1, budget / 4)
    let substitutionBudget = max(1, budget / 4)
    let comboBudget = max(1, budget / 4)
    let mergeBudget = max(1, budget - splitBudget - substitutionBudget - comboBudget)

    // 多字詞 step 的拆分：每格保留多條 unigram 選項；各 step 輪流取用。
    var splitQueues = [[([Homa.PathStep], [Homa.GramInPath])]]()
    for (index, step) in base.steps.enumerated() where step.segLength > 1 {
      var options = [[(order: Int, gram: Homa.Gram)]]()
      var possible = true
      for position in step.position ..< (step.position + step.segLength) {
        guard let node = config.segments[position][1] else {
          possible = false
          break
        }
        let unigramOrders = node.grams.indices
          .filter { node.grams[$0].isUnigram }
          .sorted {
            let lhs = node.grams[$0].probability
            let rhs = node.grams[$1].probability
            if lhs != rhs { return lhs > rhs }
            return $0 < $1
          }
        guard !unigramOrders.isEmpty else {
          possible = false
          break
        }
        options.append(unigramOrders.prefix(6).map { (order: $0, gram: node.grams[$0]) })
      }
      guard possible else { continue }
      let best = options.map { $0[0] }
      func replacement(_ choices: [(order: Int, gram: Homa.Gram)]) -> (
        [Homa.PathStep], [Homa.GramInPath]
      ) {
        let replacementSteps = choices.enumerated().map { offset, choice in
          Homa.PathStep(
            position: step.position + offset,
            segLength: 1,
            gramOrder: Int32(choice.order)
          )
        }
        let replacementGrams = choices.map { choice in
          Homa.GramInPath(gram: choice.gram, isExplicit: false)
        }
        let steps = Array(base.steps[..<index]) + replacementSteps + Array(base.steps[(index + 1)...])
        let grams = Array(base.grams[..<index]) + replacementGrams + Array(base.grams[(index + 1)...])
        return (steps, grams)
      }
      var queue = [(steps: [Homa.PathStep], grams: [Homa.GramInPath])]()
      queue.append(replacement(best))
      for offset in options.indices {
        for alternative in options[offset].dropFirst() {
          var choices = best
          choices[offset] = alternative
          queue.append(replacement(choices))
        }
      }
      splitQueues.append(queue)
    }
    if !splitQueues.isEmpty {
      var cursors = [Int](repeating: 0, count: splitQueues.count)
      var accepted = 0
      var progressed = true
      while progressed, accepted < splitBudget, neighbors.count < budget {
        progressed = false
        for queueIndex in splitQueues.indices where accepted < splitBudget {
          guard cursors[queueIndex] < splitQueues[queueIndex].count else { continue }
          let item = splitQueues[queueIndex][cursors[queueIndex]]
          cursors[queueIndex] += 1
          progressed = true
          if consider(item.0, item.1) { accepted += 1 }
        }
      }
    }

    // 同一幅節內的其他單元圖（含被 DP 剪掉的 irrelevant unigram）、語境／POM 元圖；
    // 各位置輪流取用。使用者自訂詞與語境元圖優先於一般單元圖。
    var substitutionQueues = [[([Homa.PathStep], [Homa.GramInPath])]]()
    var comboSeeds = [(index: Int, order: Int, gram: Homa.Gram)]()
    var previousValue: String?
    var anteriorValue: String?
    for (index, step) in base.steps.enumerated() {
      defer {
        anteriorValue = previousValue
        previousValue = base.grams[index].value
      }
      guard let node = config.segments[step.position][step.segLength] else { continue }
      var choices = [(order: Int, gram: Homa.Gram)]()
      for order in node.grams.indices where !node.grams[order].isUnigram {
        guard order != Int(step.gramOrder) else { continue }
        let gram = node.grams[order]
        guard let baseline = node.grams.first(where: \.isUnigram)?.probability,
              gram.probability > baseline,
              rerankContextMatches(gram, previous: previousValue, anterior: anteriorValue)
        else { continue }
        choices.append((order, gram))
      }
      let unigramOrders = node.grams.indices
        .filter { node.grams[$0].isUnigram }
        .filter { $0 != Int(step.gramOrder) }
        .sorted {
          let lhsUser = node.grams[$0].isFromUserDictionary
          let rhsUser = node.grams[$1].isFromUserDictionary
          if lhsUser != rhsUser { return lhsUser }
          return $0 < $1
        }
      choices.append(contentsOf: unigramOrders.map { ($0, node.grams[$0]) })
      var queue = [([Homa.PathStep], [Homa.GramInPath])]()
      for choice in choices {
        var steps = base.steps
        var grams = base.grams
        steps[index] = .init(
          position: step.position, segLength: step.segLength, gramOrder: Int32(choice.order)
        )
        grams[index] = .init(gram: choice.gram, isExplicit: false)
        queue.append((steps, grams))
      }
      if !queue.isEmpty {
        substitutionQueues.append(queue)
        if let first = choices.first {
          comboSeeds.append((index: index, order: first.order, gram: first.gram))
        }
      }
    }
    if !substitutionQueues.isEmpty {
      var cursors = [Int](repeating: 0, count: substitutionQueues.count)
      var accepted = 0
      var progressed = true
      while progressed, accepted < substitutionBudget, neighbors.count < budget {
        progressed = false
        for queueIndex in substitutionQueues.indices where accepted < substitutionBudget {
          guard cursors[queueIndex] < substitutionQueues[queueIndex].count else { continue }
          let item = substitutionQueues[queueIndex][cursors[queueIndex]]
          cursors[queueIndex] += 1
          progressed = true
          if consider(item.0, item.1) { accepted += 1 }
        }
      }
    }

    // 兩位置同時替換：取各位置首選替代（語境詞優先）兩兩配對，補足單步鄰近的盲區。
    if comboSeeds.count >= 2 {
      let seeds = comboSeeds
        .sorted {
          if $0.gram.probability != $1.gram.probability {
            return $0.gram.probability > $1.gram.probability
          }
          return $0.index < $1.index
        }
        .prefix(8)
      let seedArray = Array(seeds)
      var accepted = 0
      outer: for i in seedArray.indices {
        for j in seedArray.indices where j > i {
          var steps = base.steps
          var grams = base.grams
          for seed in [seedArray[i], seedArray[j]] {
            guard steps.indices.contains(seed.index) else { continue }
            let step = base.steps[seed.index]
            steps[seed.index] = .init(
              position: step.position, segLength: step.segLength, gramOrder: Int32(seed.order)
            )
            grams[seed.index] = .init(gram: seed.gram, isExplicit: false)
          }
          if consider(steps, grams) {
            accepted += 1
            if accepted >= comboBudget || neighbors.count >= budget { break outer }
          }
        }
      }
    }

    // 以基準路徑的 step 邊界為界，將連續若干 step 換成同一座標上的一個節點（整併／替代切段）。
    var mergeQueues = [[([Homa.PathStep], [Homa.GramInPath])]]()
    for startIndex in base.steps.indices {
      let startPosition = base.steps[startIndex].position
      let segment = config.segments[startPosition].sorted { $0.key < $1.key }
      var queue = [([Homa.PathStep], [Homa.GramInPath])]()
      for (segLength, node) in segment {
        let endPosition = startPosition + segLength
        guard endPosition <= config.keys.count else { continue }
        let endIndex: Int
        if let found = base.steps.firstIndex(where: { $0.position == endPosition }) {
          endIndex = found
        } else if endPosition == config.keys.count {
          endIndex = base.steps.count
        } else {
          continue
        }
        guard endIndex > startIndex else { continue }
        let prefixSteps = Array(base.steps[..<startIndex])
        let suffixSteps = Array(base.steps[endIndex...])
        let prefixGrams = Array(base.grams[..<startIndex])
        let suffixGrams = Array(base.grams[endIndex...])
        for order in node.grams.indices where node.grams[order].isUnigram {
          if endIndex == startIndex + 1, order == Int(base.steps[startIndex].gramOrder),
             segLength == base.steps[startIndex].segLength { continue }
          let steps = prefixSteps + [
            Homa.PathStep(position: startPosition, segLength: segLength, gramOrder: Int32(order)),
          ] + suffixSteps
          let grams = prefixGrams + [
            Homa.GramInPath(gram: node.grams[order], isExplicit: false),
          ] + suffixGrams
          queue.append((steps, grams))
        }
      }
      if !queue.isEmpty { mergeQueues.append(queue) }
    }
    if !mergeQueues.isEmpty {
      var cursors = [Int](repeating: 0, count: mergeQueues.count)
      var accepted = 0
      var progressed = true
      while progressed, accepted < mergeBudget, neighbors.count < budget {
        progressed = false
        for queueIndex in mergeQueues.indices where accepted < mergeBudget {
          guard cursors[queueIndex] < mergeQueues[queueIndex].count else { continue }
          let item = mergeQueues[queueIndex][cursors[queueIndex]]
          cursors[queueIndex] += 1
          progressed = true
          if consider(item.0, item.1) { accepted += 1 }
        }
      }
    }

    return neighbors
  }
}

// MARK: - Homa.PathFinder

extension Homa {
  /// 動態規劃求最佳路徑。與 `Yukuaki.PathFinder` 邏輯相同（兩個引擎的組句結果必須一致）。
  ///
  /// 這裡的狀態不是單純的「位置」，而是「位置＋前文」：到達某一格時，除了「走到哪裡」
  /// 之外還得記住「前面兩個詞分別是什麼」，因為同一個節點在不同前文下的分數不同
  /// （n-gram 加成只在命中前文時才生效）。
  ///
  /// 本引擎稱已讀入的前驗詞鏈為「負向文脈（rear context）」、稱尚未讀入而將用以定案的
  /// 後續詞為「正向文脈（front context）」。
  ///
  /// 若只用「位置」當狀態（P324 之前的做法），就會在「負向文脈還不足以定案」的格子提早
  /// 丟掉之後可能翻盤的候選：例如「要 ㄗㄞˋ ㄓㄜˋㄧㄤˋ」在走到「再」時只看得到
  /// 「要」，「再這樣」的加成要等到「這樣」被加入時才知道，於是「在」那條路早已被砍，
  /// 正向文脈的 n-gram 永遠沒有機會生效。把「前文」納入狀態之後，「在」與「再」兩條
  /// 假設都會活到「這樣」被評分的那一刻，再一起比較。
  ///
  /// ## 為何要「先編索引、再推導」
  ///
  /// 每個節點底下可能掛著為數可觀的帶前文元圖（同一讀音之下，每個前驗詞各一條）。
  /// 若每一筆 DP 狀態都把整個節點的元圖陣列掃一遍、逐條比對字串，成本即
  /// 「狀態數 × 節點元圖數」；且字串雜湊在推導期間會反覆發生。故：
  ///
  /// 1. 推導期間的狀態鍵只碰 `ContextToken`（字串＋預先算好的 UTF-8 FNV-1a 雜湊），
  ///    不觸發標準字串雜湊的正規化檢查——那是本路徑上最貴的單一操作。
  /// 2. 每個節點只編一次候選索引（`NodePlan`）：帶前文元圖分四類桶（雙元圖、三元圖、
  ///    兩類缺口列）、單元圖只記索引。任一狀態只要幾次查表即可取出**同一批、同次序**的
  ///    候選。
  /// 3. 候選索引與「哪些詞值會被當成前文」都只取決於節點的元圖內容，故按元圖陣列之
  ///    首筆識別碼（每次重新收治都會換新）放進組字器的 `pathFinderPlanCache`。組字器
  ///    副本（copilot）繼承同一個索引，故同一批節點在副本之間不重編；只有新收治的
  ///    節點（連同其新識別碼）需要補編。
  enum PathFinder {
    /// 一筆 DP 狀態：到達 `position` 時，前兩詞分別是 `previous` 與 `anterior`。
    struct State {
      let position: Int
      let previous: ContextToken?
      let anterior: ContextToken?
      let score: Double
      let parentID: Int
      let gram: Homa.Gram?
      let gramOrder: Int32
      let isExplicit: Bool
      let segLength: Int
    }

    /// DP 狀態鍵當中的前文部分；`nil` 代表「無」。
    struct Ctxt: Hashable {
      let previous: ContextToken?
      let anterior: ContextToken?
    }

    /// 文脈詞值。自家雜湊只讀 UTF-8 bytes，不觸發字串正規化檢查。
    struct ContextToken: Hashable {
      // MARK: Lifecycle

      init(_ raw: String) {
        self.raw = raw
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in raw.utf8 {
          hash ^= UInt64(byte)
          hash = hash &* 0x0000_0100_0000_01B3
        }
        self.precomputedHash = hash
      }

      // MARK: Internal

      let raw: String
      let precomputedHash: UInt64

      static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.precomputedHash == rhs.precomputedHash && lhs.raw == rhs.raw
      }

      func hash(into hasher: inout Hasher) {
        hasher.combine(precomputedHash)
      }
    }

    /// 一筆候選：節點元圖陣列內的位置與其計分。
    struct ContextEntry {
      let order: Int32
      let score: Double
    }

    /// 一筆單元圖之暫存資料：供按文脈表取捨。
    struct UnigramRef {
      let order: Int32
      let current: String
      let probability: Double
    }

    /// 節點層級的候選索引。只取決於節點的元圖內容，故可跨組字器副本重用。
    ///
    /// 以參考型別存放：快取內的同一份索引會先後交給多個組字器副本使用，
    /// 若用值型別，每次取用都得逐欄複製（三份字典、兩份陣列、一份集合）。
    final class NodePlan {
      // MARK: Lifecycle

      init(
        fallbackOrder: Int32?,
        unigramBaseline: Double?,
        unigramRefs: [UnigramRef],
        hasUnigram: Bool
      ) {
        self.fallbackOrder = fallbackOrder
        self.unigramBaseline = unigramBaseline
        self.unigramRefs = unigramRefs
        self.hasUnigram = hasUnigram
      }

      // MARK: Internal

      /// 節點連一條單元圖都沒有時，各狀態共用的退路（元圖陣列之首條）。
      let fallbackOrder: Int32?
      /// 陣列順序上的第一條單元圖之機率；nil 即「本節點無單元圖」。
      let unigramBaseline: Double?
      var unigramRefs: [UnigramRef]
      let hasUnigram: Bool
      /// 雙元圖（anterior 為空）：只管 previous。anterior 為空者對任何 anterior 都成立，
      /// 故不可與三元圖同桶——否則前前驗詞在場時雙元圖會整批失配。
      var bigrams: [ContextToken: [ContextEntry]] = [:]
      /// 三元圖：previous 與 anterior 皆指定。
      var trigrams: [Ctxt: [ContextEntry]] = [:]
      /// 缺口列且 anterior 為空：previous 與 anterior 皆不拘。
      var wildcardAny: [ContextEntry] = []
      /// 缺口列且 anterior 指定：previous 不拘、anterior 須相符。
      var wildcardByAnterior: [ContextToken: [ContextEntry]] = [:]
      /// 本節點所有被當作前驗詞／前前驗詞使用過的詞值。
      var contextTokens: Set<ContextToken> = []
    }

    /// 快取條目：索引本體＋其對應的元圖筆數。
    ///
    /// 元圖陣列只會整批換新（`syncingGrams` 逐筆重發識別碼），故首筆識別碼即足以辨識
    /// 內容；筆數是額外的絆線，用來擋住「首筆未換、長度卻變了」一類未來的改動。
    struct CachedPlan {
      let gramCount: Int
      let plan: NodePlan
    }

    /// 求解 1-best，並把勝出路徑寫回節點。
    ///
    /// 這是 `assemble()` 的實作；N-best 請走 `findPaths`，它不寫回任何節點。
    @discardableResult
    static func run(
      config: inout Homa.Config,
      cache: inout [FIUUID: CachedPlan],
      finalScore: inout Double
    )
      -> [Homa.GramInPath] {
      let paths = findPaths(config: config, cache: &cache, limit: 1)
      guard let best = paths.first else {
        finalScore = Double(Int32.min)
        return []
      }
      finalScore = best.score
      for step in best.steps {
        config.segments[step.position][step.segLength]?.adopt(gramIndex: Int(step.gramOrder))
      }
      return best.grams
    }

    /// 求解至多 `limit` 條互異的完整路徑，不寫回任何節點狀態。
    ///
    /// 與 `run` 共用同一套候選索引與展開規則；差別只在每個
    /// `(nextStart, Ctxt(previous:anterior:))` 保留 K 條，而不是只留一條。
    /// K=1 時與舊行為逐字相同：同分首見者勝，且既有狀態會被就地替換，
    /// 不改變它在 `layers` 內的展開次序。
    static func findPaths(
      config: Homa.Config,
      cache: inout [FIUUID: CachedPlan],
      limit: Int
    )
      -> [Homa.CandidatePath] {
      guard limit > 0, !config.segments.isEmpty, !config.keys.isEmpty else { return [] }
      let keyCount = config.keys.count
      let width = max(1, limit)

      // 先替每個節點取得（或補編）候選索引，同時收集「會被當作前文引用」的詞值。
      // 只有這些詞值才可能影響之後的估值；其餘詞值即使被記進狀態，也永遠命不中任何
      // n-gram，對未來等價於「沒有前文」。這讓「沒有 n-gram 資料」的普通句子永遠
      // 只有一個狀態（與 P324 之前的 1D DP 完全等價），真的有 n-gram 資料時才會分裂。
      var relevantTokens = Set<ContextToken>()
      var plans = [[Int: NodePlan]](repeating: [:], count: keyCount + 1)
      var unigramPlans = [[Int: [ContextEntry]]](repeating: [:], count: keyCount + 1)
      for (position, segment) in config.segments.enumerated() where position <= keyCount {
        for (segLength, node) in segment {
          guard let firstGram = node.grams.first else { continue }
          let plan: NodePlan
          if let cached = cache[firstGram.id], cached.gramCount == node.grams.count {
            plan = cached.plan
          } else {
            let built = buildPlan(for: node)
            cache[firstGram.id] = CachedPlan(gramCount: node.grams.count, plan: built)
            plan = built
          }
          plans[position][segLength] = plan
          if !plan.contextTokens.isEmpty { relevantTokens.formUnion(plan.contextTokens) }
        }
      }
      // 節點來來去去；快取不參與語義，超過上限即整批丟棄（下次推導再補編）。
      if cache.count > 1_024 { cache.removeAll(keepingCapacity: true) }

      // 第二遍只走單元圖：文脈表至此已齊，故可以按「該詞值是否會被之後的 n-gram 引用」
      // 取捨。對 K-best 來說，互不相關的單元圖仍是不同的輸出路徑，不能只留最高分那條；
      // 每個 (位置, 切段長度) 保留至多 width 條無關單元圖，K=1 時與舊行為逐字相同。
      for position in plans.indices {
        for segLength in plans[position].keys {
          guard let plan = plans[position][segLength], plan.hasUnigram else { continue }
          var bestRelevant = [String: (order: Int32, current: String, score: Double)]()
          var bestIrrelevantSingle: (order: Int32, current: String, score: Double)?
          var bestIrrelevant = [String: UnigramRef]()
          for ref in plan.unigramRefs {
            if relevantTokens.contains(ContextToken(ref.current)) {
              if let existing = bestRelevant[ref.current], existing.score >= ref.probability {
                continue
              }
              bestRelevant[ref.current] = (ref.order, ref.current, ref.probability)
            } else if width == 1 {
              if ref.probability > (bestIrrelevantSingle?.score ?? -.infinity) {
                bestIrrelevantSingle = (ref.order, ref.current, ref.probability)
              }
            } else {
              if let existing = bestIrrelevant[ref.current],
                 existing.probability >= ref.probability { continue }
              bestIrrelevant[ref.current] = ref
            }
          }
          var unigrams = bestRelevant.values
            .sorted { $0.current < $1.current }
            .map { ContextEntry(order: $0.order, score: $0.score) }
          if width == 1 {
            if let bestIrrelevantSingle {
              unigrams.append(
                ContextEntry(order: bestIrrelevantSingle.order, score: bestIrrelevantSingle.score)
              )
            }
          } else {
            let irrelevant = bestIrrelevant.values.sorted {
              if $0.probability != $1.probability { return $0.probability > $1.probability }
              return $0.order < $1.order
            }
            for ref in irrelevant.prefix(width) {
              unigrams.append(ContextEntry(order: ref.order, score: ref.probability))
            }
          }
          unigramPlans[position][segLength] = unigrams
        }
      }

      var states = [State]()
      var layers = [[Int]](repeating: [], count: keyCount + 1)
      var buckets = [[Ctxt: [Int]]](repeating: [:], count: keyCount + 1)

      states.append(
        .init(
          position: 0,
          previous: nil,
          anterior: nil,
          score: 0,
          parentID: -1,
          gram: nil,
          gramOrder: 0,
          isExplicit: false,
          segLength: 0
        )
      )
      layers[0].append(0)
      buckets[0][Ctxt(previous: nil, anterior: nil)] = [0]

      /// 分數高者先；同分按狀態 ID（即插入序）先者先。
      func ordered(_ lhs: Int, _ rhs: Int) -> Bool {
        if states[lhs].score != states[rhs].score { return states[lhs].score > states[rhs].score }
        return lhs < rhs
      }

      /// 把一筆候選接到 `parentID` 之後；同一 (位置, 前文) 保留至多 `width` 條。
      /// 桶未滿時追加；桶已滿時只有嚴格更高分才就地替換最差的一條，
      /// 同分首見者勝。就地替換保留原狀態 ID，故 K=1 的展開次序與舊制一致。
      func expand(
        order: Int32,
        score: Double,
        parentID: Int,
        segLength: Int,
        nextStart: Int,
        isExplicit: Bool,
        node: Homa.Node
      ) {
        let parent = states[parentID]
        let gram = node.grams[Int(order)]
        let candidateScore = parent.score + score
        let currentToken = ContextToken(gram.current)
        let ctxt = Ctxt(
          previous: relevantTokens.contains(currentToken) ? currentToken : nil,
          anterior: parent.previous
        )
        let candidate = State(
          position: nextStart - segLength,
          previous: ctxt.previous,
          anterior: ctxt.anterior,
          score: candidateScore,
          parentID: parentID,
          gram: gram,
          gramOrder: order,
          isExplicit: isExplicit,
          segLength: segLength
        )
        var bucket = buckets[nextStart][ctxt] ?? []
        if bucket.count < width {
          let newID = states.count
          states.append(candidate)
          layers[nextStart].append(newID)
          bucket.append(newID)
          bucket.sort(by: ordered)
          buckets[nextStart][ctxt] = bucket
          return
        }
        guard let worstID = bucket.last, candidateScore > states[worstID].score else { return }
        states[worstID] = candidate
        bucket.sort(by: ordered)
        buckets[nextStart][ctxt] = bucket
      }

      for currentStart in 0 ..< keyCount {
        guard !layers[currentStart].isEmpty else { continue }
        let segment = config.segments[currentStart]
        guard !segment.isEmpty else { continue }
        // 段字典的迭代序不穩定；排序後再走，否則同分時的結果不可重現。
        let lengths = segment.keys.sorted()
        for stateID in layers[currentStart] {
          let state = states[stateID]
          for segLength in lengths {
            let nextStart = currentStart + segLength
            guard segLength > 0, nextStart <= keyCount,
                  let plan = plans[currentStart][segLength],
                  let node = segment[segLength]
            else { continue }
            let isExplicit = node.isExplicitlyOverridden
            // `currentGramIndex` 於正常路徑恆在界內；此處仍先驗一次，免得任何未來的
            // 狀態改動把它弄成越界索引（`grams[order]` 會直接崩潰）。
            let currentOrder: Int32? =
              node.grams.indices.contains(node.currentGramIndex)
                ? Int32(node.currentGramIndex) : nil
            switch node.currentOverrideType {
            case .withSpecified:
              // 舊制：取不到 `currentGram` 即無候選。
              guard let order = currentOrder else { continue }
              expand(
                order: order,
                score: node.overridingScore,
                parentID: stateID,
                segLength: segLength,
                nextStart: nextStart,
                isExplicit: isExplicit,
                node: node
              )
              continue
            case .withTopGramScore:
              // 舊制：取不到 `currentGram` 時退回元圖陣列之首條，分數取單元圖基線。
              let order = currentOrder ?? 0
              let fallback = plan.unigramBaseline ?? node.grams[Int(order)].probability
              expand(
                order: order,
                score: fallback,
                parentID: stateID,
                segLength: segLength,
                nextStart: nextStart,
                isExplicit: isExplicit,
                node: node
              )
              continue
            case nil:
              break
            }
            let matched = Self.contextualCandidates(
              of: plan,
              ctxt: Ctxt(previous: state.previous, anterior: state.anterior)
            )
            if matched.isEmpty, !plan.hasUnigram {
              if let fallbackOrder = plan.fallbackOrder {
                expand(
                  order: fallbackOrder,
                  score: node.grams[Int(fallbackOrder)].probability,
                  parentID: stateID,
                  segLength: segLength,
                  nextStart: nextStart,
                  isExplicit: isExplicit,
                  node: node
                )
              }
              continue
            }
            for entry in matched {
              expand(
                order: entry.order,
                score: entry.score,
                parentID: stateID,
                segLength: segLength,
                nextStart: nextStart,
                isExplicit: isExplicit,
                node: node
              )
            }
            for entry in unigramPlans[currentStart][segLength] ?? [] {
              expand(
                order: entry.order,
                score: entry.score,
                parentID: stateID,
                segLength: segLength,
                nextStart: nextStart,
                isExplicit: isExplicit,
                node: node
              )
            }
          }
        }
      }

      // 終點可能有多條；按分數與插入序排序，再按 text 去重，取前 limit 條。
      let terminalIDs = layers[keyCount].sorted(by: ordered)
      var result = [Homa.CandidatePath]()
      var seenTexts = Set<String>()
      for stateID in terminalIDs {
        var steps = [Homa.PathStep]()
        var grams = [Homa.GramInPath]()
        var cursor = stateID
        while cursor >= 0 {
          let state = states[cursor]
          if let gram = state.gram {
            steps.append(
              .init(
                position: state.position, segLength: state.segLength, gramOrder: state.gramOrder
              )
            )
            grams.append(.init(gram: gram, isExplicit: state.isExplicit))
          }
          cursor = state.parentID
        }
        let candidate = Homa.CandidatePath(
          steps: Array(steps.reversed()),
          grams: Array(grams.reversed()),
          score: states[stateID].score
        )
        guard seenTexts.insert(candidate.text).inserted else { continue }
        result.append(candidate)
        if result.count == width { break }
      }
      return result
    }

    /// 替節點編一份候選索引。只掃一遍元圖陣列。
    ///
    /// 候選的取捨（皆為精確規則，不是 beam）：
    /// - 每個「會被之後的 n-gram 引用到的詞值」各留一條假設（同詞值取機率最高的那條）。
    /// - 其餘單元圖對未來而言彼此等價（都不會命中任何 n-gram），只留機率最高者。
    /// - 命中前文的雙元／三元圖只要原始分數高過該節點的單元圖基底，就是候選
    ///   （沿用 P324 既有的「加成須高於基底」門檻，避免低分的 junk n-gram 反客為主）；
    ///   其計分則按鏈長計次（`Gram.weightedScore(against:)`，P326 計分模型）：
    ///   雙元圖的增益算一次（與舊行為相同）、三元圖算兩次。
    /// - 整個節點連一條單元圖都沒有時，退回排序後的第一條元圖，與
    ///   `Homa.Node.evaluate` 的無前文分支一致。
    static func buildPlan(for node: Homa.Node) -> NodePlan {
      guard !node.grams.isEmpty else {
        return NodePlan(
          fallbackOrder: nil,
          unigramBaseline: nil,
          unigramRefs: [],
          hasUnigram: false
        )
      }
      let baseline = node.grams.first(where: \.isUnigram)?.probability
      let baselineScore = baseline ?? -.infinity
      var unigramRefs = [UnigramRef]()
      var hasUnigram = false
      var bigrams = [ContextToken: [ContextEntry]]()
      var trigrams = [Ctxt: [ContextEntry]]()
      var wildcardAny = [ContextEntry]()
      var wildcardByAnterior = [ContextToken: [ContextEntry]]()
      var contextTokens = Set<ContextToken>()
      for (order, gram) in node.grams.enumerated() {
        guard gram.isUnigram else {
          // 前文兩格都得先進文脈表——即使這條元圖最後因分數過低而不成為候選：
          // 「某詞值是否被當成前文引用過」是節點層級的性質，與該條之分數無關。
          // 空字串一律視同 nil：`Gram` 之 `Decodable` 路徑不會正規化空字串，而舊制之
          // `contextValues` 與候選比對都把空字串當成「沒有這一格」。
          let anteriorToken = gram.anterior.flatMap { $0.isEmpty ? nil : ContextToken($0) }
          if let anteriorToken { contextTokens.insert(anteriorToken) }
          let previousToken: ContextToken?
          if gram.hasWildcardPrevious {
            // 缺口列：`previous` 是萬用符，不進文脈表。
            previousToken = nil
          } else if let previous = gram.previous, !previous.isEmpty {
            let token = ContextToken(previous)
            contextTokens.insert(token)
            previousToken = token
          } else {
            // 沒有前驗詞可匹配者，在任何狀態下都不會入選。
            continue
          }
          guard gram.probability > baselineScore else { continue }
          let entry = ContextEntry(
            order: Int32(order),
            score: gram.weightedScore(against: baselineScore)
          )
          switch (previousToken, anteriorToken) {
          case (nil, nil):
            wildcardAny.append(entry)
          case (nil, let anteriorToken?):
            wildcardByAnterior[anteriorToken, default: []].append(entry)
          case (let previousToken?, nil):
            bigrams[previousToken, default: []].append(entry)
          case let (previousToken?, anteriorToken?):
            trigrams[Ctxt(previous: previousToken, anterior: anteriorToken), default: []].append(
              entry
            )
          }
          continue
        }
        hasUnigram = true
        unigramRefs.append(
          UnigramRef(order: Int32(order), current: gram.current, probability: gram.probability)
        )
      }
      let plan = NodePlan(
        fallbackOrder: hasUnigram ? nil : 0,
        unigramBaseline: baseline,
        unigramRefs: unigramRefs,
        hasUnigram: hasUnigram
      )
      plan.bigrams = bigrams
      plan.trigrams = trigrams
      plan.wildcardAny = wildcardAny
      plan.wildcardByAnterior = wildcardByAnterior
      plan.contextTokens = contextTokens
      return plan
    }

    /// 取出某一狀態在此節點下命中的帶前文候選，並按元圖在節點陣列內的次序合流。
    ///
    /// 四路來源（皆已按原陣列次序排列）：雙元圖、三元圖、兩類缺口列。
    /// 之所以把雙元圖獨立於三元圖之外：`anterior == nil` 在原始判準裡是「不限前前驗詞」，
    /// 不是「前前驗詞必須為空」——兩者混用會讓雙元圖在更長的前文鏈下整批失配。
    @inline(__always)
    static func contextualCandidates(of plan: NodePlan, ctxt: Ctxt) -> [ContextEntry] {
      var sources = [[ContextEntry]]()
      if let previous = ctxt.previous, let entries = plan.bigrams[previous] {
        sources.append(entries)
      }
      if let entries = plan.trigrams[ctxt] { sources.append(entries) }
      if !plan.wildcardAny.isEmpty { sources.append(plan.wildcardAny) }
      if let anterior = ctxt.anterior, let entries = plan.wildcardByAnterior[anterior] {
        sources.append(entries)
      }
      switch sources.count {
      case 0:
        return []
      case 1:
        return sources[0]
      default:
        var merged = sources[0]
        for index in 1 ..< sources.count {
          merged.append(contentsOf: sources[index])
        }
        merged.sort { $0.order < $1.order }
        return merged
      }
    }
  }
}
