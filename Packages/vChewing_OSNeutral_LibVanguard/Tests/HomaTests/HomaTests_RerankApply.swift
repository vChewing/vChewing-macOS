// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import HomaSharedTestComponents
import Testing

@testable import Homa

// MARK: - HomaTestsRoot.HomaTests_RerankApply

extension HomaTestsRoot {
  /// P404：apply 交易、overlay 生命週期與候選窗 invariant。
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
      #expect(assembler.mostRecentPathScore == target.score)
      #expect(assembler.rerankOverlay == target)
      #expect(assembler.assemble().values.joined() == "丁甲乙丁")
      #expect(assembler.fetchCandidates(at: 3, filter: .beginAt).contains {
        $0.pair.value == "丁"
      })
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
      assembler.cursor = 2

      #expect(throws: Homa.RerankApplyError.self) {
        try assembler.apply(path: target, generation: generation)
      }
      #expect(assembler.assembledSentence == sentence)
      #expect(assembler.mostRecentPathScore == score)
      #expect(assembler.rerankOverlay == nil)
      #expect(assembler.assemble().values.joined() == "丁甲乙丙")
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

    // MARK: Private

    private func makeAssembler() throws -> Homa.Assembler {
      let mockLX = TestLX(rawData: """
      ㄉㄧㄥ 丁 -1
      ㄐㄧㄚˇ 甲 -1
      ㄐㄧㄚˇ 甲 -1 丁
      ㄧˇ 乙 -1
      ㄅㄧㄥˇ 丙 -1
      ㄅㄧㄥˇ 丁 -2
      ㄅㄧㄥˇ 戊 -3
      """)
      let assembler = Homa.Assembler(gramQuerier: { mockLX.queryGrams($0) })
      try ["ㄉㄧㄥ", "ㄐㄧㄚˇ", "ㄧˇ", "ㄅㄧㄥˇ"].forEach { try assembler.insertKey($0) }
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
