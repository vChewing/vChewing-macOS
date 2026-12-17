// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import HomaSharedTestComponents
import Testing

@testable import Homa

// MARK: - FixedScoreReranker

/// 測試用評分器：固定回傳分數陣列，並記下最後收到的請求。
private final class FixedScoreReranker: Homa.Reranker {
  // MARK: Lifecycle

  init(_ scores: [Double]) {
    self.scores = scores
  }

  // MARK: Internal

  private(set) var lastRequest: Homa.RerankRequest?

  func score(_ request: Homa.RerankRequest) throws -> [Double] {
    lastRequest = request
    return scores
  }

  // MARK: Private

  private let scores: [Double]
}

// MARK: - HomaTestsRoot.HomaTests_RerankPipeline

extension HomaTestsRoot {
  /// P408 前置：以 mocked reranker 驅動 request → validatedScores → 宿主選取 → apply 接縫。
  struct HomaTests_RerankPipeline: HomaTestSuite {
    // MARK: Internal

    @Test("Mock reranker lifts 是 over 市 and apply commits it")
    func testMockRerankerLiftsFunctionWord() throws {
      let assembler = try makeCityAssembler()
      #expect(assembler.assemble().values.joined() == "甲安市城")

      let generation = assembler.rerankGeneration
      let candidates = try #require(assembler.eligibleRerankCandidates(limit: 8))
      #expect(candidates.count == 2)
      let expectedIndex = try #require(candidates.firstIndex(where: { $0.text == "甲安是城" }))
      let baselineIndex = try #require(candidates.firstIndex(where: { $0.text == "甲安市城" }))
      #expect(baselineIndex == 0)

      let request = Homa.RerankRequest(
        context: "",
        readingChain: ["ㄐㄧㄚˇ", "ㄢ", "ㄕˋ", "ㄔㄥˊ"],
        candidates: candidates
      )
      var scores = Array(repeating: -1.0, count: candidates.count)
      scores[expectedIndex] = 1.0
      let reranker = FixedScoreReranker(scores)
      let validated = try request.validatedScores(reranker.score(request))
      #expect(validated == scores)
      #expect(reranker.lastRequest?.candidates.map(\.text) == candidates.map(\.text))
      let selected = try #require(validated.indices.max(by: { validated[$0] < validated[$1] }))
      #expect(selected == expectedIndex)

      let applied = try assembler.apply(path: candidates[selected], generation: generation)
      #expect(applied.values.joined() == "甲安是城")
      #expect(assembler.assembledSentence.values.joined() == "甲安是城")
      #expect(assembler.displayedPathScore == candidates[expectedIndex].score)
      #expect(assembler.mostRecentPathScore == -4.0)
      #expect(assembler.assemble().values.joined() == "甲安是城")
    }

    @Test("Malformed mock scores are rejected without mutating state")
    func testMalformedMockScoresAreRejected() throws {
      let assembler = try makeCityAssembler()
      assembler.assemble()
      let candidates = try #require(assembler.eligibleRerankCandidates(limit: 8))
      let request = Homa.RerankRequest(
        context: "",
        readingChain: ["ㄐㄧㄚˇ", "ㄢ", "ㄕˋ", "ㄔㄥˊ"],
        candidates: candidates
      )
      let reranker = FixedScoreReranker([1.0])

      #expect(throws: Homa.RerankValidationError.scoreCountMismatch(
        expected: candidates.count,
        actual: 1
      )) {
        _ = try request.validatedScores(reranker.score(request))
      }
      #expect(assembler.assembledSentence.values.joined() == "甲安市城")
      #expect(assembler.rerankOverlay == nil)
    }

    // MARK: Private

    /// 「甲安市城」為統計首選；「甲安是城」排在第二。
    ///
    /// `城` 的雙元圖以 `是` 為 previous，僅是為了讓 `是` 進入 `relevantTokens`，
    /// 好讓兩個同讀音的單元圖都留在 N-best 內；該雙元圖本身不過門檻，不參與計分。
    private func makeCityAssembler() throws -> Homa.Assembler {
      let mockLX = TestLX(rawData: """
      ㄐㄧㄚˇ 甲 -1
      ㄢ 安 -1
      ㄕˋ 市 -1
      ㄕˋ 是 -2
      ㄔㄥˊ 城 -1
      ㄔㄥˊ 城 -1 是
      """)
      let assembler = Homa.Assembler(gramQuerier: { mockLX.queryGrams($0) })
      try ["ㄐㄧㄚˇ", "ㄢ", "ㄕˋ", "ㄔㄥˊ"].forEach { try assembler.insertKey($0) }
      return assembler
    }
  }
}
