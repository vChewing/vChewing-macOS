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
      mostRecentPathScore = overlay.score
      return assembledSentence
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
    assembledSentence = result
    return assembledSentence
  }

  /// P404：把一條 eligible 路徑套成目前的組字結果，並保留可回滾的交易邊界。
  ///
  /// 只接受窗口內的 unigram 路徑；任何一步不合格即整次拒絕，不留下半套狀態。
  /// - Parameters:
  ///   - path: `eligibleRerankCandidates` 回傳的候選路徑之一。
  ///   - generation: 呼叫端在建立 request 時取得的 `rerankGeneration`。
  /// - Returns: 套用後的組句結果。
  @discardableResult
  public func apply(path: Homa.CandidatePath, generation: Int) throws -> [Homa.GramInPath] {
    guard generation == editGeneration else {
      throw Homa.RerankApplyError.staleGeneration(
        expected: editGeneration,
        actual: generation
      )
    }
    guard isEligibleForRerank(path), path.steps.count == path.grams.count else {
      throw Homa.RerankApplyError.ineligiblePath
    }
    var expectedStart = 0
    for (step, gram) in zip(path.steps, path.grams) {
      guard step.position == expectedStart,
            step.segLength > 0,
            let node = segments[step.position][step.segLength],
            node.grams.indices.contains(Int(step.gramOrder))
      else { throw Homa.RerankApplyError.ineligiblePath }
      let addressed = node.grams[Int(step.gramOrder)]
      guard addressed.isUnigram,
            addressed.keyArray == gram.keyArray,
            addressed.current == gram.value
      else { throw Homa.RerankApplyError.ineligiblePath }
      guard node.grams.contains(where: {
        $0.isUnigram && $0.keyArray == gram.keyArray && $0.current == gram.value
      }) else { throw Homa.RerankApplyError.candidateNotInWindow(position: step.position) }
      expectedStart += step.segLength
    }
    guard expectedStart == keys.count else { throw Homa.RerankApplyError.ineligiblePath }

    let oldSentence = assembledSentence
    let oldScore = mostRecentPathScore
    let oldOverlay = rerankOverlay
    let oldOverlayGeneration = overlayGeneration
    let oldOverlayCursor = overlayCursor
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
      mostRecentPathScore = path.score
      return assembledSentence
    } catch {
      for item in oldSelections {
        guard var node = segments[item.position][item.segLength] else { continue }
        node.adopt(gramIndex: item.gramIndex)
        segments[item.position][item.segLength] = node
      }
      assembledSentence = oldSentence
      mostRecentPathScore = oldScore
      rerankOverlay = oldOverlay
      overlayGeneration = oldOverlayGeneration
      overlayCursor = oldOverlayCursor
      throw error
    }
  }

  /// 求出至多 `limit` 條互異的完整組句候選，不寫回任何節點狀態。
  ///
  /// 第一條必與 `assemble()` 的結果逐字相同。`limit <= 1` 時只回第一條。
  /// - Parameter limit: 候選上限；預設 8。
  /// - Returns: 依分數由高至低排列的候選路徑。
  public func nBest(limit: Int = 8) -> [Homa.CandidatePath] {
    guard limit > 0 else { return [] }
    return Homa.PathFinder.findPaths(
      config: config,
      cache: &pathFinderPlanCache,
      limit: limit
    )
  }

  /// 只保留「整條路徑皆為窗內 unigram」的候選；baseline 不合格時回 `nil`。
  ///
  /// 這是 P402 的 eligibility filter：不擴窗、不注入、不補候選。`nil` 代表整次跳過
  /// rerank，呼叫端應保留 `assemble()` 的統計首選。
  /// - Parameter limit: 先向 `nBest` 取幾條；預設 8。
  /// - Returns: 第一條必為 baseline；若 baseline 不全 eligible 則回 `nil`。
  public func eligibleRerankCandidates(limit: Int = 8) -> [Homa.CandidatePath]? {
    let paths = nBest(limit: limit)
    guard let baseline = paths.first, isEligibleForRerank(baseline) else { return nil }
    let eligible = paths.filter(isEligibleForRerank)
    return eligible.isEmpty ? nil : eligible
  }

  /// 逐格核對：座標可尋址、元圖確為該節點之 unigram、文字與路徑一致。
  /// 對外供量測與測試直接檢查單一路徑；正常接線仍經 `eligibleRerankCandidates`。
  public func isEligibleForRerank(_ path: Homa.CandidatePath) -> Bool {
    guard path.steps.count == path.grams.count else { return false }
    for (step, gram) in zip(path.steps, path.grams) {
      guard step.position >= 0, step.segLength > 0,
            step.position + step.segLength <= config.keys.count,
            let node = config.segments[step.position][step.segLength],
            node.grams.indices.contains(Int(step.gramOrder))
      else { return false }
      let addressed = node.grams[Int(step.gramOrder)]
      guard addressed.isUnigram, addressed.current == gram.value else { return false }
      let unigramValues = Set(
        node.grams.lazy.filter { $0.previous == nil && $0.anterior == nil }.map(\.current)
      )
      guard unigramValues.contains(gram.value) else { return false }
    }
    return true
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
      // 取捨。單元圖為數不多，這一步與節點元圖總量脫鉤。
      for position in plans.indices {
        for segLength in plans[position].keys {
          guard let plan = plans[position][segLength], plan.hasUnigram else { continue }
          var bestRelevant = [String: (order: Int32, current: String, score: Double)]()
          var bestIrrelevant: (order: Int32, current: String, score: Double)?
          for ref in plan.unigramRefs {
            if relevantTokens.contains(ContextToken(ref.current)) {
              if let existing = bestRelevant[ref.current], existing.score >= ref.probability {
                continue
              }
              bestRelevant[ref.current] = (ref.order, ref.current, ref.probability)
            } else if ref.probability > (bestIrrelevant?.score ?? -.infinity) {
              bestIrrelevant = (ref.order, ref.current, ref.probability)
            }
          }
          var unigrams = bestRelevant.values
            .sorted { $0.current < $1.current }
            .map { ContextEntry(order: $0.order, score: $0.score) }
          if let bestIrrelevant {
            unigrams.append(ContextEntry(order: bestIrrelevant.order, score: bestIrrelevant.score))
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
