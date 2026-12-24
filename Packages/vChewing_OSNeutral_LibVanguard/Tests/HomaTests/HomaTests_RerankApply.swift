// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import HomaSharedTestComponents
import Testing

@testable import Homa

// MARK: - HomaTestsRoot.HomaTests_RerankApply

extension HomaTestsRoot {
  /// apply 交易、overlay 生命週期與候選窗 invariant。
  struct HomaTests_RerankApply: HomaTestSuite {
    // MARK: Internal

    /// apply 必須同步句、分數、節點選字，且下一次 assemble 不得覆蓋。
    @Test("Apply updates sentence, score and node selection")
    func testApplyUpdatesState() throws {
      let assembler = try makeAssembler()
      assembler.assemble()
      let generation = assembler.rerankGeneration
      let paths = try #require(assembler.eligibleRerankCandidates(limit: 8))
      let target = try #require(paths.first(where: { $0.text == "丁甲乙丁" }))

      try assembler.apply(path: target, generation: generation)

      #expect(assembler.assembledSentence.values.joined() == "丁甲乙丁")
      #expect(assembler.displayedPathScore == target.score)
      #expect(assembler.mostRecentPathScore == -4.0)
      #expect(assembler.rerankOverlay == target)
      #expect(assembler.assemble().values.joined() == "丁甲乙丁")
      #expect(assembler.fetchCandidates(at: 3, filter: .beginAt).contains {
        $0.pair.value == "丁"
      })
    }

    /// 末端追加單鍵時保留已套用的 rerank overlay，並只為新鍵選字。
    @Test("Appending a key preserves the applied rerank overlay")
    func testAppendingKeyPreservesOverlay() throws {
      let assembler = try makeAssembler(rawData: """
      ㄉㄧㄥ 丁 -1
      ㄐㄧㄚˇ 甲 -1
      ㄧˇ 乙 -1
      ㄅㄧㄥˇ 丙 -1
      ㄅㄧㄥˇ 丁 -2
      ㄋㄧˇ 你 -1
      """, keys: ["ㄉㄧㄥ", "ㄐㄧㄚˇ", "ㄧˇ", "ㄅㄧㄥˇ"])
      assembler.assemble()
      let generation = assembler.rerankGeneration
      let paths = try #require(assembler.eligibleRerankCandidates(limit: 8))
      let target = try #require(paths.first(where: { $0.text == "丁甲乙丁" }))
      try assembler.apply(path: target, generation: generation)

      try assembler.insertKeyPreservingRerankOverlay("ㄋㄧˇ")

      #expect(assembler.isRerankOverlayActive)
      #expect(assembler.assembledSentence.values.joined() == "丁甲乙丁你")
      #expect(assembler.rerankOverlay?.text == "丁甲乙丁你")
      #expect(assembler.rerankOverlay?.steps.last?.position == 4)
      #expect(assembler.assemble().values.joined() == "丁甲乙丁你")
    }

    /// 保留式追加不得把新音節鎖成逐字單字；新音節仍須能與尾端合併成多字詞。
    @Test("Preserved append still forms multi-key words after an active overlay")
    func testPreservedAppendFormsMultiKeyWords() throws {
      let assembler = try makeAssembler(rawData: """
      ㄒㄧㄠˇ 小 -5
      ㄕˊ 時 -5
      ㄏㄡˋ 後 -5
      ㄎㄢˋ 看 -5
      ㄉㄜ˙ 的 -5
      ㄒㄧㄠˇ-ㄕˊ-ㄏㄡˋ 小時候 -1
      ㄎㄢˋ-ㄉㄜ˙ 看的 -1
      ㄆㄧ 批 -1
      ㄌㄧˋ 例 -1
      ㄆㄧ-ㄌㄧˋ 霹靂 -0.1
      ㄧㄡˊ 由 -1
      ㄒㄧㄚˊ 轄 -1
      ㄧㄡˊ-ㄒㄧㄚˊ 遊俠 -0.1
      """, keys: ["ㄒㄧㄠˇ", "ㄕˊ", "ㄏㄡˋ", "ㄎㄢˋ", "ㄉㄜ˙"])
      assembler.assemble()
      #expect(assembler.assembledSentence.values.joined() == "小時候看的")
      let baseline = try #require(assembler.nBest(limit: 1).first)
      try assembler.apply(path: baseline, generation: assembler.rerankGeneration)
      #expect(assembler.isRerankOverlayActive)

      for key in ["ㄆㄧ", "ㄌㄧˋ", "ㄧㄡˊ", "ㄒㄧㄚˊ"] {
        try assembler.insertKeyPreservingRerankOverlay(key)
      }

      #expect(assembler.isRerankOverlayActive)
      #expect(assembler.assembledSentence.values.joined() == "小時候看的霹靂遊俠")
      #expect(assembler.rerankOverlay?.text == "小時候看的霹靂遊俠")
    }

    /// 新鍵令統計組句在舊鍵尾端重切時，保留式追加不得把舊 overlay 的舊切段鎖成錯字。
    @Test("Preserved append re-segments a stale word boundary when the new key changes DP")
    func testPreservedAppendResegmentsStaleWordBoundary() throws {
      let assembler = try makeAssembler(rawData: """
      ㄕˋ 是 -1
      ㄈㄡˇ 否 -1
      ㄏㄨㄟˋ 會 -0.9
      ㄏㄨㄟˋ 惠 -1.1
      ㄧㄣ 因 -1
      ㄧㄣ 陰 -1
      ㄏㄨㄟˋ-ㄧㄣ 惠音 -1.5
      ㄨㄟˋ 未 -0.9
      ㄨㄟˋ 為 -1
      ㄧㄣ-ㄨㄟˋ 因為 -0.1
      """, keys: ["ㄕˋ", "ㄈㄡˇ", "ㄏㄨㄟˋ", "ㄧㄣ"])
      assembler.assemble()
      #expect(assembler.assembledSentence.values.joined() == "是否惠音")
      let baseline = try #require(assembler.nBest(limit: 1).first)
      try assembler.apply(path: baseline, generation: assembler.rerankGeneration)

      try assembler.insertKeyPreservingRerankOverlay("ㄨㄟˋ")

      #expect(assembler.isRerankOverlayActive)
      #expect(assembler.assembledSentence.values.joined() == "是否會因為")
      #expect(assembler.rerankOverlay?.text == "是否會因為")
      #expect(assembler.rerankOverlay?.steps.last?.segLength == 2)
      #expect(assembler.assemble().values.joined() == "是否會因為")
    }

    /// 舊 overlay 尾端為多字詞時，新鍵造成的重切同樣不得被鎖在舊詞界。
    @Test("Preserved append re-segments a stale multi-key tail word")
    func testPreservedAppendResegmentsStaleTailWord() throws {
      let assembler = try makeAssembler(rawData: """
      ㄕˋ 是 -1
      ㄈㄡˇ 否 -1
      ㄏㄨㄟˋ 會 -0.9
      ㄏㄨㄟˋ 惠 -1.1
      ㄧㄣ 因 -1
      ㄧㄣ 陰 -0.8
      ㄏㄨㄟˋ-ㄧㄣ 會陰 -1.5
      ㄨㄟˋ 未 -0.9
      ㄨㄟˋ 為 -1
      ㄧㄣ-ㄨㄟˋ 因為 -0.1
      """, keys: ["ㄕˋ", "ㄈㄡˇ", "ㄏㄨㄟˋ", "ㄧㄣ"])
      assembler.assemble()
      #expect(assembler.assembledSentence.values.joined() == "是否會陰")
      let baseline = try #require(assembler.nBest(limit: 1).first)
      try assembler.apply(path: baseline, generation: assembler.rerankGeneration)

      try assembler.insertKeyPreservingRerankOverlay("ㄨㄟˋ")

      #expect(assembler.isRerankOverlayActive)
      #expect(assembler.assembledSentence.values.joined() == "是否會因為")
      #expect(assembler.rerankOverlay?.text == "是否會因為")
      #expect(assembler.rerankOverlay?.steps.last?.segLength == 2)
      #expect(assembler.assemble().values.joined() == "是否會因為")
    }

    /// 狂打 copilot 的聲調桶末端追加亦保留既有主段 overlay。
    @Test("Appending a possible-key bucket preserves the applied rerank overlay")
    func testAppendingBucketPreservesOverlay() throws {
      let assembler = try makeAssembler(rawData: """
      ㄉㄧㄥ 丁 -1
      ㄐㄧㄚˇ 甲 -1
      ㄧˇ 乙 -1
      ㄅㄧㄥˇ 丙 -1
      ㄅㄧㄥˇ 丁 -2
      ㄋㄧˇ 你 -1
      ㄋㄧˊ 泥 -2
      """, keys: ["ㄉㄧㄥ", "ㄐㄧㄚˇ", "ㄧˇ", "ㄅㄧㄥˇ"])
      assembler.assemble()
      let generation = assembler.rerankGeneration
      let paths = try #require(assembler.eligibleRerankCandidates(limit: 8))
      let target = try #require(paths.first(where: { $0.text == "丁甲乙丁" }))
      try assembler.apply(path: target, generation: generation)

      try assembler.insertKeyPreservingRerankOverlay(["ㄋㄧˇ", "ㄋㄧˊ"])

      #expect(assembler.isRerankOverlayActive)
      #expect(assembler.assembledSentence.values.joined().hasPrefix("丁甲乙丁"))
      #expect(assembler.rerankOverlay != nil)
      #expect(assembler.rerankOverlay?.steps.count == target.steps.count + 1)
      #expect(assembler.assemble().values.joined() == assembler.assembledSentence.values.joined())
    }

    /// 末端追加（含聲調桶）預設允許尾端跨邊界合併，且前段仍沿用舊 overlay。
    @Test("Tail-merge append preserves earlier overlay prefix")
    func testAppendingBucketTailMergePreservesPrefix() throws {
      let assembler = try makeAssembler(rawData: """
      ㄉㄧㄥ 丁 -1
      ㄐㄧㄚˇ 甲 -1
      ㄧˇ 乙 -1
      ㄅㄧㄥˇ 丙 -1
      ㄅㄧㄥˇ 丁 -2
      ㄋㄧˇ 你 -1
      ㄅㄧㄥˇ-ㄋㄧˇ 叮你 -0.1
      """, keys: ["ㄉㄧㄥ", "ㄐㄧㄚˇ", "ㄧˇ", "ㄅㄧㄥˇ"])
      assembler.assemble()
      let paths = try #require(assembler.eligibleRerankCandidates(limit: 8))
      let target = try #require(paths.first(where: { $0.text == "丁甲乙丁" }))
      try assembler.apply(path: target, generation: assembler.rerankGeneration)

      try assembler.insertKeyPreservingRerankOverlay(["ㄋㄧˇ"])

      #expect(assembler.isRerankOverlayActive)
      #expect(assembler.assembledSentence.values.joined() == "丁甲乙叮你")
      #expect(assembler.rerankOverlay?.steps.last?.segLength == 2)
      #expect(assembler.assemble().values.joined() == "丁甲乙叮你")
    }

    /// 非保留式插入仍須作廢 overlay，避免舊路徑跨過新鍵。
    @Test("Ordinary key insertion invalidates the applied rerank overlay")
    func testOrdinaryInsertInvalidatesOverlay() throws {
      let assembler = try makeAssembler(rawData: """
      ㄉㄧㄥ 丁 -1
      ㄐㄧㄚˇ 甲 -1
      ㄧˇ 乙 -1
      ㄅㄧㄥˇ 丙 -1
      ㄅㄧㄥˇ 丁 -2
      ㄋㄧˇ 你 -1
      """, keys: ["ㄉㄧㄥ", "ㄐㄧㄚˇ", "ㄧˇ", "ㄅㄧㄥˇ"])
      assembler.assemble()
      let generation = assembler.rerankGeneration
      let paths = try #require(assembler.eligibleRerankCandidates(limit: 8))
      let target = try #require(paths.first(where: { $0.text == "丁甲乙丁" }))
      try assembler.apply(path: target, generation: generation)

      try assembler.insertKey("ㄋㄧˇ")

      #expect(!assembler.isRerankOverlayActive)
      #expect(assembler.rerankOverlay == nil)
    }

    /// 套用前掛點看到新狀態；掛點拋錯時必須回滾到 baseline，不得洩漏半套結果。
    @Test("Precommit failure rolls back the whole apply")
    func testPrecommitFailureRollsBack() throws {
      let assembler = try makeAssembler()
      assembler.assemble()
      let generation = assembler.rerankGeneration
      let paths = try #require(assembler.eligibleRerankCandidates(limit: 8))
      let target = try #require(paths.first(where: { $0.text == "丁甲乙丁" }))
      let beforeSentence = assembler.assembledSentence
      let beforeDisplayed = assembler.displayedPathScore
      let beforeRecent = assembler.mostRecentPathScore
      let beforeOrders = selectedOrders(of: assembler)
      var sawAppliedState = false

      #expect(throws: Homa.RerankApplyError.self) {
        try assembler.apply(path: target, generation: generation) { _, _ in
          sawAppliedState = assembler.assembledSentence.values.joined() == "丁甲乙丁"
          throw Homa.RerankApplyError.ineligiblePath
        }
      }
      #expect(sawAppliedState)
      #expect(assembler.assembledSentence == beforeSentence)
      #expect(assembler.displayedPathScore == beforeDisplayed)
      #expect(assembler.mostRecentPathScore == beforeRecent)
      #expect(assembler.rerankOverlay == nil)
      #expect(selectedOrders(of: assembler) == beforeOrders)
      #expect(assembler.assemble().values.joined() == "丁甲乙丙")
    }

    /// stale generation 必須整次拒絕，且不得改動任何組字狀態。
    @Test("Stale generation is rejected without mutation")
    func testStaleGeneration() throws {
      let assembler = try makeAssembler()
      assembler.assemble()
      let generation = assembler.rerankGeneration
      let paths = try #require(assembler.eligibleRerankCandidates(limit: 8))
      let target = try #require(paths.first(where: { $0.text == "丁甲乙丁" }))
      try assembler.apply(path: target, generation: generation)

      let sentence = assembler.assembledSentence
      let score = assembler.mostRecentPathScore
      let displayedScore = assembler.displayedPathScore
      assembler.cursor = 2

      #expect(throws: Homa.RerankApplyError.self) {
        try assembler.apply(path: target, generation: generation)
      }
      #expect(assembler.assembledSentence == sentence)
      #expect(assembler.mostRecentPathScore == score)
      #expect(assembler.displayedPathScore == displayedScore)
      #expect(assembler.rerankOverlay == nil)
      #expect(assembler.assemble().values.joined() == "丁甲乙丙")
      #expect(assembler.displayedPathScore == score)
    }

    /// 不合法的 step 必須 rollback；不得留下半套節點狀態。
    @Test("Invalid path rolls back")
    func testInvalidPathRollsBack() throws {
      let assembler = try makeAssembler()
      assembler.assemble()
      let generation = assembler.rerankGeneration
      let paths = try #require(assembler.eligibleRerankCandidates(limit: 8))
      let target = try #require(paths.first(where: { $0.text == "丁甲乙丁" }))
      let before = selectedOrders(of: assembler)
      let bad = Homa.CandidatePath(
        steps: [Homa.PathStep(position: 99, segLength: 1, gramOrder: 0)],
        grams: target.grams,
        score: target.score
      )

      #expect(throws: Homa.RerankApplyError.self) {
        try assembler.apply(path: bad, generation: generation)
      }
      #expect(assembler.assembledSentence.values.joined() == "丁甲乙丙")
      #expect(selectedOrders(of: assembler) == before)
    }

    /// 套用 overlay 不得污染統計分數；override 成功後舊 overlay 必須失效。
    @Test("Override invalidates the applied overlay")
    func testOverrideInvalidatesOverlay() throws {
      let assembler = try makeAssembler()
      assembler.assemble()
      let generation = assembler.rerankGeneration
      let paths = try #require(assembler.eligibleRerankCandidates(limit: 8))
      let target = try #require(paths.first(where: { $0.text == "丁甲乙丁" }))
      try assembler.apply(path: target, generation: generation)

      try assembler.overrideCandidate(
        Homa.CandidatePair(keyArray: ["ㄅㄧㄥˇ"], value: "戊"),
        at: 3
      )
      #expect(assembler.rerankOverlay == nil)
      #expect(assembler.assemble().values.joined().hasSuffix("戊"))
    }

    /// 乾操控（鞏固範圍試算）必須完整還原 overlay、分數與世代。
    @Test("Dry-run consolidation restores the overlay state")
    func testDryRunRestoresOverlayState() throws {
      let assembler = try makeAssembler(rawData: """
      ㄉㄧㄥ 丁 -1
      ㄉㄧㄥ 定 -2
      ㄐㄧㄚˇ 甲 -1
      ㄧˇ 乙 -1
      ㄅㄧㄥˇ 丙 -1
      ㄅㄧㄥˇ 丁 -2
      ㄅㄧㄥˇ 戊 -3
      """, keys: ["ㄉㄧㄥ", "ㄐㄧㄚˇ", "ㄧˇ", "ㄅㄧㄥˇ"])
      assembler.cursor = 1
      assembler.assemble()
      let generation = assembler.rerankGeneration
      let paths = try #require(assembler.eligibleRerankCandidates(limit: 8))
      let target = try #require(paths.first(where: { $0.text == "定甲乙丙" }))
      try assembler.apply(path: target, generation: generation)

      let sentence = assembler.assembledSentence
      let mostRecent = assembler.mostRecentPathScore
      let displayed = assembler.displayedPathScore
      let rerankGeneration = assembler.rerankGeneration
      let cursor = assembler.cursor
      let marker = assembler.marker

      _ = assembler.calculateConsolidationBoundaries(
        for: Homa.CandidatePair(keyArray: ["ㄐㄧㄚˇ"], value: "甲"),
        candidateRange: 1 ..< 2,
        cursorPosition: 1
      )

      #expect(assembler.assembledSentence == sentence)
      #expect(assembler.mostRecentPathScore == mostRecent)
      #expect(assembler.displayedPathScore == displayed)
      #expect(assembler.rerankGeneration == rerankGeneration)
      #expect(assembler.rerankOverlay == target)
      #expect(assembler.cursor == cursor)
      #expect(assembler.marker == marker)
    }

    /// 分數遭竄改的路徑不得套用，且不得留下半套狀態。
    @Test("Tampered candidate score is rejected")
    func testTamperedScoreIsRejected() throws {
      let assembler = try makeAssembler()
      assembler.assemble()
      let generation = assembler.rerankGeneration
      let paths = try #require(assembler.eligibleRerankCandidates(limit: 8))
      let target = try #require(paths.first(where: { $0.text == "丁甲乙丁" }))
      let bad = Homa.CandidatePath(
        steps: target.steps,
        grams: target.grams,
        score: target.score + 1
      )
      let before = selectedOrders(of: assembler)

      #expect(throws: Homa.RerankApplyError.self) {
        try assembler.apply(path: bad, generation: generation)
      }
      #expect(assembler.assembledSentence.values.joined() == "丁甲乙丙")
      #expect(assembler.rerankOverlay == nil)
      #expect(selectedOrders(of: assembler) == before)
    }

    /// 多鍵節點路徑在 A4 下必須可通過 eligibility 並整段套用。
    @Test("Multi-key candidate applies transactionally")
    func testMultiKeyCandidateApplies() throws {
      let assembler = try makeAssembler(rawData: """
      ㄐㄧㄚˇ 甲 -1
      ㄧˇ 乙 -1
      ㄐㄧㄚˇ-ㄧˇ 甲乙 -0.5
      """, keys: ["ㄐㄧㄚˇ", "ㄧˇ"])
      assembler.assemble()
      let generation = assembler.rerankGeneration
      let paths = try #require(assembler.eligibleRerankCandidates(limit: 8))
      #expect(paths.contains(where: {
        $0.steps.count == 2 && $0.steps.allSatisfy { $0.segLength == 1 }
      }))
      let multi = try #require(paths.first(where: {
        $0.steps.contains(where: { $0.segLength == 2 })
      }))
      try assembler.apply(path: multi, generation: generation)

      #expect(assembler.rerankOverlay == multi)
      #expect(assembler.assembledSentence.values.joined() == multi.text)
      #expect(assembler.displayedPathScore == multi.score)
    }

    /// A4 候選須包含統計 N-best 之外的局域 unigram 替代。
    @Test("Local candidates include pruned unigrams")
    func testLocalCandidatesIncludePrunedUnigram() throws {
      let assembler = try makeAssembler()
      assembler.assemble()
      let paths = try #require(assembler.eligibleRerankCandidates(limit: 8))
      #expect(paths.contains(where: { $0.text == "丁甲乙戊" }))
      #expect(paths.allSatisfy(assembler.isEligibleForRerank))
    }

    /// 同分組合變體不得擠掉分數較低但文字不同的候選。
    @Test("Tied variants do not crowd out distinct candidates")
    func testTieVariantsDoNotCrowdOutDistinctCandidates() throws {
      let assembler = try makeAssembler(rawData: """
      ㄓ 知 -1
      ㄓ 支 -1
      ㄓ 之 -2
      """, keys: ["ㄓ"])
      assembler.assemble()
      let baseline = try #require(assembler.nBest(limit: 1).first?.text)
      let paths = try #require(assembler.eligibleRerankCandidates(limit: 2))
      #expect(paths.count == 2)
      #expect(paths.first?.text == baseline)
      #expect(paths.contains(where: { $0.text == "之" }))
    }

    /// 多字詞拆分須提供逐鍵替代 unigram，不可只留最高分。
    @Test("Split neighbors expose per-key unigram alternatives")
    func testSplitNeighborsExposePerKeyUnigramAlternatives() throws {
      let assembler = try makeAssembler(rawData: """
      ㄓ 知 -1
      ㄓ 之 -2
      ㄒㄧㄣ 心 -1
      ㄓ-ㄒㄧㄣ 知心 -0.5
      """, keys: ["ㄓ", "ㄒㄧㄣ"])
      assembler.assemble()
      let paths = try #require(assembler.eligibleRerankCandidates(limit: 8))
      #expect(paths.first?.text == "知心")
      let alternative = try #require(paths.first(where: { $0.text == "之心" }))
      #expect(alternative.steps.allSatisfy { $0.segLength == 1 })
    }

    /// manifest 放寬到 16 個候選時，須保留低分的分割擴充。
    @Test("Expanded pool includes segmentation alternatives")
    func testExpandedPoolIncludesSegmentationAlternatives() throws {
      let assembler = try makeAssembler(rawData: """
      ㄓ 知 -1
      ㄓ 支 -2
      ㄓ 之 -3
      ㄒㄧㄣ 心 -1
      ㄒㄧㄣ 新 -2
      ㄓ-ㄒㄧㄣ 知心 -0.5
      ㄓ-ㄒㄧㄣ 支心 -0.6
      ㄓ-ㄒㄧㄣ 之心 -0.7
      ㄓ-ㄒㄧㄣ 知新 -0.8
      ㄓ-ㄒㄧㄣ 支新 -0.9
      ㄓ-ㄒㄧㄣ 之新 -1.0
      ㄓ-ㄒㄧㄣ 知情 -1.1
      ㄓ-ㄒㄧㄣ 支情 -1.2
      ㄓ-ㄒㄧㄣ 之情 -1.3
      ㄓ-ㄒㄧㄣ 知薪 -1.4
      """, keys: ["ㄓ", "ㄒㄧㄣ"])
      assembler.assemble()
      let narrow = try #require(assembler.eligibleRerankCandidates(limit: 8))
      #expect(!narrow.contains {
        $0.text == "之心" && $0.steps.allSatisfy { $0.segLength == 1 }
      })
      let expanded = try #require(assembler.eligibleRerankCandidates(limit: 16))
      #expect(expanded.count > 8)
      #expect(expanded.contains {
        $0.text == "之心" && $0.steps.allSatisfy { $0.segLength == 1 }
      })
    }

    /// 目前有效的 overlay 必須留在候選集內，且不得因名額已滿被擠掉。
    @Test("Active overlay candidate stays in the candidate set within the limit")
    func testActiveOverlayCandidateIncluded() throws {
      let assembler = try makeAssembler()
      assembler.assemble()
      let baseline = try #require(assembler.nBest(limit: 1).first)
      let paths = try #require(assembler.eligibleRerankCandidates(limit: 8))
      let target = try #require(paths.first(where: { $0.text == "丁甲乙戊" }))
      try assembler.apply(path: target, generation: assembler.rerankGeneration)

      let narrow = try #require(assembler.eligibleRerankCandidates(limit: 2))
      #expect(narrow.count == 2)
      #expect(narrow.first?.text == baseline.text)
      #expect(narrow.contains { $0.text == target.text })
      #expect(narrow.allSatisfy(assembler.isEligibleForRerank))

      let single = try #require(assembler.eligibleRerankCandidates(limit: 1))
      #expect(single.count == 1)
      #expect(single.first?.text == baseline.text)
    }

    /// 保留式追加後的新 overlay 路徑同樣須進候選集。
    @Test("Preserved append overlay candidate stays in the candidate set")
    func testPreservedAppendOverlayCandidateIncluded() throws {
      let assembler = try makeAssembler(rawData: """
      ㄉㄧㄥ 丁 -1
      ㄐㄧㄚˇ 甲 -1
      ㄧˇ 乙 -1
      ㄅㄧㄥˇ 丙 -1
      ㄅㄧㄥˇ 丁 -2
      ㄅㄧㄥˇ 戊 -3
      ㄋㄧˇ 你 -1
      """, keys: ["ㄉㄧㄥ", "ㄐㄧㄚˇ", "ㄧˇ", "ㄅㄧㄥˇ"])
      assembler.assemble()
      let paths = try #require(assembler.eligibleRerankCandidates(limit: 8))
      let target = try #require(paths.first(where: { $0.text == "丁甲乙丁" }))
      try assembler.apply(path: target, generation: assembler.rerankGeneration)
      try assembler.insertKeyPreservingRerankOverlay("ㄋㄧˇ")
      let overlay = try #require(assembler.rerankOverlay)

      let candidates = try #require(assembler.eligibleRerankCandidates(limit: 2))
      #expect(candidates.count == 2)
      #expect(candidates.first?.text != overlay.text)
      #expect(candidates.contains { $0.text == overlay.text })
      #expect(candidates.allSatisfy(assembler.isEligibleForRerank))
    }

    /// 游標移動即清 overlay；下一次 assemble 回 DP 首選。
    @Test("Cursor edit clears the overlay")
    func testCursorClearsOverlay() throws {
      let assembler = try makeAssembler()
      assembler.assemble()
      let generation = assembler.rerankGeneration
      let paths = try #require(assembler.eligibleRerankCandidates(limit: 8))
      let target = try #require(paths.first(where: { $0.text == "丁甲乙丁" }))
      try assembler.apply(path: target, generation: generation)

      assembler.cursor = 1
      #expect(assembler.rerankOverlay == nil)
      #expect(assembler.assemble().values.joined() == "丁甲乙丙")
    }

    /// copy 繼承 overlay，但兩邊的後續編輯互不干擾。
    @Test("Copy keeps an independent overlay")
    func testCopyIsIndependent() throws {
      let assembler = try makeAssembler()
      assembler.assemble()
      let generation = assembler.rerankGeneration
      let paths = try #require(assembler.eligibleRerankCandidates(limit: 8))
      let target = try #require(paths.first(where: { $0.text == "丁甲乙丁" }))
      try assembler.apply(path: target, generation: generation)

      let copy = assembler.copy
      copy.cursor = 0
      #expect(assembler.assemble().values.joined() == "丁甲乙丁")
      #expect(copy.assemble().values.joined() == "丁甲乙丙")
    }

    /// 套用非首位候選後，候選鍵必須從該候選繼續輪替，不得重設回第一條。
    @Test("Candidate key rotates from the applied path")
    func testCandidateRotation() throws {
      let assembler = try makeAssembler()
      assembler.assemble()
      let generation = assembler.rerankGeneration
      let paths = try #require(assembler.eligibleRerankCandidates(limit: 8))
      let target = try #require(paths.first(where: { $0.text == "丁甲乙丁" }))
      try assembler.apply(path: target, generation: generation)

      let result = try assembler.revolveCandidate(
        cursorType: .placedRear,
        counterClockwise: false,
        skipInitialConsolidation: true
      )
      #expect(result.0.pair.value == "戊")
    }

    /// 保護詞範圍內的任何字值／讀音變更都不得成為 eligible 候選。
    @Test("Protected span rejects candidates that alter the chosen word")
    func testProtectedSpanRejectsAlteredCandidates() throws {
      let assembler = try makeAssembler()
      assembler.assemble()
      let generation = assembler.rerankGeneration
      let paths = try #require(assembler.eligibleRerankCandidates(limit: 8))
      let target = try #require(paths.first(where: { $0.text == "丁甲乙丁" }))

      #expect(assembler.protectSpan(at: 3, length: 1, matching: "丙"))
      #expect(assembler.protectedSpans.map(\.text) == ["丙"])
      // 保護範圍改變了候選資格與分段：既有世代之快照必須過期。
      #expect(assembler.rerankGeneration != generation)
      #expect(!assembler.isEligibleForRerank(target))
      #expect(assembler.eligibleRerankCandidates(limit: 8)?.allSatisfy {
        $0.grams.last?.value == "丙"
      } == true)

      do {
        try assembler.apply(path: target, generation: generation)
        Issue.record("Candidate from a pre-protection generation should be stale")
      } catch let error as Homa.RerankApplyError {
        guard case .staleGeneration = error else {
          Issue.record("Expected staleGeneration, got \(error)")
          return
        }
      }
      do {
        try assembler.apply(path: target, generation: assembler.rerankGeneration)
        Issue.record("Candidate altering a protected span should be rejected")
      } catch let error as Homa.RerankApplyError {
        #expect(error == .ineligiblePath)
      }
      #expect(assembler.assembledSentence.values.joined() == "丁甲乙丙")
      #expect(assembler.rerankOverlay == nil)
    }

    /// 還原節點覆寫鏡照、改動 overlay 內容皆屬可見狀態變更，必須推進世代。
    @Test("Overlay and override mirror mutations advance the rerank generation")
    func testOverlayAndMirrorMutationsAdvanceGeneration() throws {
      let assembler = try makeAssembler(rawData: """
      ㄉㄧㄥ 丁 -1
      ㄐㄧㄚˇ 甲 -1
      ㄧˇ 乙 -1
      ㄅㄧㄥˇ 丙 -1
      ㄅㄧㄥˇ 丁 -2
      ㄋㄧˇ 你 -1
      """, keys: ["ㄉㄧㄥ", "ㄐㄧㄚˇ", "ㄧˇ", "ㄅㄧㄥˇ"])
      assembler.assemble()
      let paths = try #require(assembler.eligibleRerankCandidates(limit: 8))
      let target = try #require(paths.first(where: { $0.text == "丁甲乙丁" }))
      try assembler.apply(path: target, generation: assembler.rerankGeneration)

      let mirror = assembler.createNodeOverrideStatusMirror()
      let beforeMirror = assembler.rerankGeneration
      assembler.restoreFromNodeOverrideStatusMirror(mirror)
      #expect(assembler.rerankGeneration != beforeMirror)
      #expect(assembler.rerankOverlay == nil)

      let overlay = try #require(assembler.eligibleRerankCandidates(limit: 8)?.first {
        $0.text == "丁甲乙丁"
      })
      try assembler.apply(path: overlay, generation: assembler.rerankGeneration)
      let beforePreserve = assembler.rerankGeneration
      #expect(assembler.restoreRerankOverlayPreservingPrefix(target))
      #expect(assembler.rerankGeneration != beforePreserve)
      #expect(assembler.isRerankOverlayActive)

      let beforeAppend = assembler.rerankGeneration
      try assembler.insertKeyPreservingRerankOverlay("ㄋㄧˇ")
      #expect(assembler.rerankGeneration > beforeAppend)
      #expect(assembler.isRerankOverlayActive)
    }

    /// 保護範圍必須隨索引鍵插入／刪除平移；清空與 copy 也要符合生命週期。
    @Test("Protected spans survive edits and follow lifetime rules")
    func testProtectedSpanEditingLifecycle() throws {
      let assembler = try makeAssembler()
      assembler.assemble()
      #expect(assembler.protectSpan(matching: "丙", near: 3))
      #expect(assembler.protectedSpans.count == 1)
      #expect(assembler.protectedSpans.first?.text == "丙")

      assembler.cursor = 1
      try assembler.insertKey("ㄉㄧㄥ")
      #expect(assembler.protectedSpans.first?.position == 4)
      try assembler.dropKey(direction: .rear)
      #expect(assembler.protectedSpans.first?.position == 3)

      let copy = assembler.copy
      #expect(copy.protectedSpans == assembler.protectedSpans)

      assembler.clear()
      #expect(assembler.protectedSpans.isEmpty)
      #expect(!copy.protectedSpans.isEmpty)
    }

    /// 候選只能改動游標所在段，段外切段／字值與跨段 step 都必須被拒。
    @Test("Rerank candidates stay inside the cursor segment")
    func testCursorSegmentScope() throws {
      let assembler = try makeAssembler(rawData: """
      ㄉㄧㄥ 丁 -1
      ㄉㄧㄥ 定 -2
      ㄐㄧㄚˇ 甲 -1
      ㄧˇ 乙 -1
      ㄅㄧㄥˇ 丙 -1
      ㄅㄧㄥˇ 丁 -2
      ㄅㄧㄥˇ 戊 -3
      ㄐㄧㄚˇ-ㄧˇ 甲丁 -10
      """, keys: ["ㄉㄧㄥ", "ㄐㄧㄚˇ", "ㄧˇ", "ㄅㄧㄥˇ"])
      assembler.assemble()
      let globalPaths = try #require(assembler.eligibleRerankCandidates(limit: 16))
      let inside = try #require(globalPaths.first(where: { $0.text == "定甲乙丙" }))
      let outside = try #require(globalPaths.first(where: { $0.text == "丁甲乙丁" }))
      let crossing = try #require(globalPaths.first {
        $0.steps.contains { $0.position == 1 && $0.segLength == 2 }
      })

      assembler.cursor = 2
      let scoped = try #require(assembler.eligibleRerankCandidates(limit: 16))
      #expect(scoped.contains { $0.text == "定甲乙丙" })
      #expect(!scoped.contains { $0.text == "丁甲乙丁" })
      #expect(!scoped.contains { $0.steps.contains { $0.position == 1 && $0.segLength == 2 } })
      #expect(assembler.isEligibleForRerank(inside))
      #expect(!assembler.isEligibleForRerank(outside))
      #expect(!assembler.isEligibleForRerank(crossing))
      #expect(assembler.assemble().values.joined() == "丁甲乙丙")
    }

    // MARK: Private

    private func makeAssembler() throws -> Homa.Assembler {
      try makeAssembler(rawData: """
      ㄉㄧㄥ 丁 -1
      ㄐㄧㄚˇ 甲 -1
      ㄐㄧㄚˇ 甲 -1 丁
      ㄧˇ 乙 -1
      ㄅㄧㄥˇ 丙 -1
      ㄅㄧㄥˇ 丁 -2
      ㄅㄧㄥˇ 戊 -3
      """, keys: ["ㄉㄧㄥ", "ㄐㄧㄚˇ", "ㄧˇ", "ㄅㄧㄥˇ"])
    }

    private func makeAssembler(rawData: String, keys: [String]) throws -> Homa.Assembler {
      let mockLX = TestLX(rawData: rawData)
      let assembler = Homa.Assembler(gramQuerier: { mockLX.queryGrams($0) })
      try keys.forEach { try assembler.insertKey($0) }
      return assembler
    }

    private func selectedOrders(of assembler: Homa.Assembler) -> [String: Int] {
      var result = [String: Int]()
      for (position, segment) in assembler.config.segments.enumerated() {
        for (segLength, node) in segment {
          result["\(position)-\(segLength)"] = node.currentGramIndex
        }
      }
      return result
    }
  }
}
