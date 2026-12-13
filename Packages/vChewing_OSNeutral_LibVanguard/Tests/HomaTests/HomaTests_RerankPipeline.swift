// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import HomaSharedTestComponents
import Testing

@testable import Homa

// MARK: - FixedOrderReranker

/// 測試用擇優器：固定回傳一個排列，並記下最後收到的請求。
private final class FixedOrderReranker: Homa.Reranker {
  // MARK: Lifecycle

  init(_ order: [Int]) {
    self.order = order
  }

  // MARK: Internal

  private(set) var lastRequest: Homa.RerankRequest?

  func rank(_ request: Homa.RerankRequest) throws -> [Int] {
    lastRequest = request
    return order
  }

  // MARK: Private

  private let order: [Int]
}

// MARK: - HomaTestsRoot.HomaTests_RerankPipeline

extension HomaTestsRoot {
  /// P408 前置：以 mocked reranker 驅動 request → validatedOrder → apply 接縫。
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
      let reranker = FixedOrderReranker([expectedIndex, baselineIndex])
      let order = try request.validatedOrder(reranker.rank(request))
      #expect(order == [expectedIndex, baselineIndex])
      #expect(reranker.lastRequest?.candidates.map(\.text) == candidates.map(\.text))

      let applied = try assembler.apply(path: candidates[order[0]], generation: generation)
      #expect(applied.values.joined() == "甲安是城")
      #expect(assembler.assembledSentence.values.joined() == "甲安是城")
      #expect(assembler.mostRecentPathScore == candidates[expectedIndex].score)
      #expect(assembler.assemble().values.joined() == "甲安是城")
    }

    @Test("Malformed mock order is rejected without mutating state")
    func testMalformedMockOrderIsRejected() throws {
      let assembler = try makeCityAssembler()
      assembler.assemble()
      let candidates = try #require(assembler.eligibleRerankCandidates(limit: 8))
      let request = Homa.RerankRequest(
        context: "",
        readingChain: ["ㄐㄧㄚˇ", "ㄢ", "ㄕˋ", "ㄔㄥˊ"],
        candidates: candidates
      )
      let reranker = FixedOrderReranker([0, 0])

      #expect(throws: Homa.RerankValidationError.duplicateIndex(0)) {
        _ = try request.validatedOrder(reranker.rank(request))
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
