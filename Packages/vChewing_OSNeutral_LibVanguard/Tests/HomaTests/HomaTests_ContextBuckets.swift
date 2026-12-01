// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import HomaSharedTestComponents
import Testing

@testable import Homa

// MARK: - HomaTestsRoot.HomaTests_ContextBuckets

extension HomaTestsRoot {
  /// 帶前文元圖的分桶索引與其快取。
  struct HomaTests_ContextBuckets: HomaTestSuite {
    /// 雙元圖在「前前驗詞在場」時仍須命中。
    ///
    /// `anterior == nil` 的語義是「不限前前驗詞」，不是「前前驗詞必須為空」。若把雙元圖
    /// 與三元圖併成同一個 (previous, anterior) 桶，則走到第三個詞時狀態的前前驗詞非空，
    /// 雙元圖即整批失配、加分永遠不生效（丙只能以單元圖 -9 參賽，輸給餅的 -1）。
    @Test("[Homa] Bigram Survives A Non-Empty Anterior")
    func testBigramSurvivesNonEmptyAnterior() throws {
      let mockLX = TestLX(rawData: """
      ㄐㄧㄚˇ 甲 -1
      ㄧˇ 乙 -1
      ㄅㄧㄥˇ 丙 -9
      ㄅㄧㄥˇ 餅 -1
      ㄅㄧㄥˇ 丙 -0.5 乙
      """)
      let assembler = Homa.Assembler(gramQuerier: { mockLX.queryGrams($0) })
      try ["ㄐㄧㄚˇ", "ㄧˇ", "ㄅㄧㄥˇ"].forEach { try assembler.insertKey($0) }
      let assembled = assembler.assemble()
      #expect(assembled.values == ["甲", "乙", "丙"])
      #expect(assembled.last?.gram.previous == "乙")
    }

    /// 同一組鍵重複組句時，候選索引快取不得改變結果。
    @Test("[Homa] Repeated Assembly Is Idempotent With Plan Cache")
    func testRepeatedAssemblyIsIdempotentWithPlanCache() throws {
      let mockLX = TestLX(rawData: """
      ㄐㄧㄚˇ 甲 -1
      ㄧˇ 乙 -1
      ㄅㄧㄥˇ 丙 -9
      ㄅㄧㄥˇ 丙 -0.5 乙
      """)
      let assembler = Homa.Assembler(gramQuerier: { mockLX.queryGrams($0) })
      try ["ㄐㄧㄚˇ", "ㄧˇ", "ㄅㄧㄥˇ"].forEach { try assembler.insertKey($0) }
      let first = assembler.assemble().values
      let firstScore = assembler.mostRecentPathScore
      #expect(assembler.assemble().values == first)
      #expect(assembler.mostRecentPathScore == firstScore)
    }

    /// 非尾端刪鍵不必令前文過濾失效：刪鍵只會縮小「可被選為前驗詞」的集合，
    /// 既有節點當初以更大的超集過濾，故不會漏掉刪鍵後才可達的詞。
    @Test("[Homa] Non-Tail Deletion Keeps Contextual Grams")
    func testNonTailDeletionKeepsContextualGrams() throws {
      let mockLX = TestLX(rawData: """
      ㄐㄧㄚˇ 甲 -1
      ㄒㄧˇ 喜 -1
      ㄧˇ 乙 -1
      ㄅㄧㄥˇ 丙 -9
      ㄅㄧㄥˇ 餅 -1
      ㄅㄧㄥˇ 丙 -0.5 喜
      """)
      let assembler = Homa.Assembler(gramQuerier: { mockLX.queryGrams($0) })
      try ["ㄐㄧㄚˇ", "ㄒㄧˇ", "ㄧˇ", "ㄅㄧㄥˇ"].forEach { try assembler.insertKey($0) }
      #expect(assembler.assemble().values == ["甲", "喜", "乙", "餅"])
      // 游標移到乙之後、刪掉乙，令喜與丙相鄰；喜→丙 之雙元圖應重新生效。
      try assembler.moveCursorStepwise(to: .rear)
      try assembler.dropKey(direction: .rear)
      let assembled = assembler.assemble()
      #expect(assembled.values == ["甲", "喜", "丙"])
      #expect(assembled.last?.gram.previous == "喜")
    }

    /// 前文過濾：首個節點（尚無任何前驗詞）不得收治帶前文元圖。
    @Test("[Homa] Context Filter Drops Root Bigrams")
    func testContextFilterDropsRootBigrams() throws {
      let mockLX = TestLX(rawData: """
      ㄅㄧㄥˇ 丙 -9
      ㄅㄧㄥˇ 餅 -1
      ㄅㄧㄥˇ 丙 -0.5 乙
      """)
      let assembler = Homa.Assembler(gramQuerier: { mockLX.queryGrams($0) })
      try assembler.insertKey("ㄅㄧㄥˇ")
      #expect(assembler.assemble().values == ["餅"])
      #expect(assembler.segments[0][1]?.grams.contains { $0.previous == "乙" } == false)
    }

    /// 中途插入：先前被前文過濾剔除的雙元圖，重建後必須重新生效。
    ///
    /// 第一輪只有甲、乙、丙三鍵；「喜 → 丙」雙元圖在丙之節點收治時，因「喜」尚不是任何
    /// 節點的候選詞而被剔除。接著把游標移到丙之前插入「喜」——此為非尾端插入，組字器
    /// 須走無過濾之全量重建，令該雙元圖回到節點內，丙才能以 -0.5 勝過餅（-1）。
    @Test("[Homa] Mid-Insert Rebuild Restores Filtered Contextual Grams")
    func testMidInsertRebuildsContextFilter() throws {
      let mockLX = TestLX(rawData: """
      ㄐㄧㄚˇ 甲 -1
      ㄧˇ 乙 -1
      ㄒㄧˇ 喜 -1
      ㄅㄧㄥˇ 丙 -9
      ㄅㄧㄥˇ 餅 -1
      ㄅㄧㄥˇ 丙 -0.5 喜
      """)
      let assembler = Homa.Assembler(gramQuerier: { mockLX.queryGrams($0) })
      try ["ㄐㄧㄚˇ", "ㄧˇ", "ㄅㄧㄥˇ"].forEach { try assembler.insertKey($0) }
      #expect(assembler.assemble().values == ["甲", "乙", "餅"])
      try assembler.moveCursorStepwise(to: .rear)
      try assembler.insertKey("ㄒㄧˇ")
      let assembled = assembler.assemble()
      #expect(assembled.values == ["甲", "乙", "喜", "丙"])
      #expect(assembled.last?.gram.previous == "喜")
    }

    /// `refreshExisting` 換掉辭典內容之後，候選索引快取須失效、重編。
    @Test("[Homa] RefreshExisting Invalidates Plan Cache")
    func testRefreshExistingInvalidatesPlanCache() throws {
      // 第一版辭典：丙只有單元圖，故餅（-1）勝丙（-9）。
      let withoutBigram = TestLX(rawData: """
      ㄐㄧㄚˇ 甲 -1
      ㄧˇ 乙 -1
      ㄅㄧㄥˇ 丙 -9
      ㄅㄧㄥˇ 餅 -1
      """)
      // 第二版辭典：補上「乙 → 丙」雙元圖，丙（-0.5）應勝出。
      let withBigram = TestLX(rawData: """
      ㄐㄧㄚˇ 甲 -1
      ㄧˇ 乙 -1
      ㄅㄧㄥˇ 丙 -9
      ㄅㄧㄥˇ 餅 -1
      ㄅㄧㄥˇ 丙 -0.5 乙
      """)
      let assembler = Homa.Assembler(gramQuerier: { withoutBigram.queryGrams($0) })
      try ["ㄐㄧㄚˇ", "ㄧˇ", "ㄅㄧㄥˇ"].forEach { try assembler.insertKey($0) }
      #expect(assembler.assemble().values == ["甲", "乙", "餅"])
      assembler.gramQuerier = { withBigram.queryGrams($0) }
      try assembler.assignNodes(updateBehavior: .refreshExisting)
      #expect(assembler.assemble().values == ["甲", "乙", "丙"])
    }
  }
}
