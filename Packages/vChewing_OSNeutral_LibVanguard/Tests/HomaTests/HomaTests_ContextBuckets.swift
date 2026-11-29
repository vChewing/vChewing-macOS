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
