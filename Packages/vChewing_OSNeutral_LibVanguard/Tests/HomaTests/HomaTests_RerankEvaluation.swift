// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import HomaSharedTestComponents
import Testing

@testable import Homa

// MARK: - HomaTestsRoot.HomaTests_RerankEvaluation

extension HomaTestsRoot {
  /// N-best 量測結果與彙總之純資料契約。
  struct HomaTests_RerankEvaluation: HomaTestSuite {
    // MARK: Internal

    @Test("Result records expected rank, gain and score gap")
    func testResultFields() throws {
      let assembler = try makeAssembler()
      let paths = assembler.nBest(limit: 8)
      try #require(paths.count >= 2)
      let expected = paths[1].text
      let gap = paths[0].score - paths[1].score

      let result = Homa.RerankEvalResult(
        caseID: "case-1",
        expectedText: expected,
        candidates: paths,
        chosenIndex: 1,
        tau: gap,
        nBestMilliseconds: 1.5
      )

      #expect(result.baselineText == paths[0].text)
      #expect(result.baselineScore == paths[0].score)
      #expect(result.expectedRank == 2)
      #expect(result.expectedIsCovered)
      #expect(result.chosenRank == 2)
      #expect(result.chosenText == expected)
      #expect(result.top1Gain == paths[1].score - paths[0].score)
      #expect(result.scoreGapToSecond == gap)
      #expect(result.wouldSkip)
      #expect(result.nBestMilliseconds == 1.5)
      #expect(result.distinctCandidateCount == paths.map(\.text).count)
      #expect(result.eligible)
    }

    @Test("Missing expected text is not covered")
    func testMissingExpected() throws {
      let assembler = try makeAssembler()
      let paths = assembler.nBest(limit: 8)
      let result = Homa.RerankEvalResult(caseID: "case-2", expectedText: "不存在的句子", candidates: paths)

      #expect(result.expectedRank == nil)
      #expect(!result.expectedIsCovered)
      #expect(result.chosenIndex == nil)
      #expect(result.top1Gain == nil)
    }

    @Test("Summary computes recall at k and latency percentiles")
    func testSummary() {
      let empty = [Homa.CandidatePath]()
      let results = [
        Homa.RerankEvalResult(caseID: "a", expectedText: "甲", candidates: empty, nBestMilliseconds: 1),
        Homa.RerankEvalResult(caseID: "b", expectedText: "乙", candidates: empty, nBestMilliseconds: 2),
        Homa.RerankEvalResult(caseID: "c", expectedText: "丙", candidates: empty, nBestMilliseconds: 3),
        Homa.RerankEvalResult(caseID: "d", expectedText: "丁", candidates: empty, nBestMilliseconds: 4),
      ]
      let summary = Homa.RerankEvalSummary(results: results, ks: [1, 2, 4])

      // 空候選時 expectedRank 必為 nil，recall 全為 0；這裡只驗分母與百分位。
      #expect(summary.caseCount == 4)
      #expect(summary.expectedCaseCount == 4)
      #expect(summary.expectedPresentCount == 0)
      #expect(summary.coverageRate == 0)
      #expect(summary.recallAtK == ["1": 0, "2": 0, "4": 0])
      #expect(summary.rankingAtK == ["1": 0, "2": 0, "4": 0])
      #expect(summary.p50Milliseconds == 2)
      #expect(summary.p95Milliseconds == 4)
      #expect(summary.meanCandidateCount == 0)
      #expect(summary.meanTop1Gain == nil)
      #expect(summary.skipCount == 0)
      #expect(summary.eligibleRate == 1)
      #expect(summary.candidateCountHistogram == ["0": 4])
    }

    @Test("Summary separates coverage from ranking")
    func testCoverageVersusRanking() throws {
      let assembler = try makeAssembler()
      let paths = assembler.nBest(limit: 8)
      try #require(paths.count >= 2)
      let results = [
        Homa.RerankEvalResult(caseID: "covered", expectedText: paths[0].text, candidates: paths),
        Homa.RerankEvalResult(caseID: "missing", expectedText: "不存在的句子", candidates: paths),
      ]
      let summary = Homa.RerankEvalSummary(results: results, ks: [1])

      #expect(summary.coverageRate == 0.5)
      #expect(summary.recallAtK["1"] == 0.5)
      #expect(summary.rankingAtK["1"] == 1)
    }

    @Test("Summary computes conditional ranking separately from recall")
    func testConditionalRanking() throws {
      let assembler = try makeAssembler()
      let paths = assembler.nBest(limit: 8)
      try #require(paths.count >= 2)
      let results = [
        Homa.RerankEvalResult(caseID: "covered-rank-2", expectedText: paths[1].text, candidates: paths),
        Homa.RerankEvalResult(caseID: "missing", expectedText: "不存在的句子", candidates: paths),
      ]
      let summary = Homa.RerankEvalSummary(results: results, ks: [1, 2])

      #expect(summary.coverageRate == 0.5)
      #expect(summary.recallAtK["1"] == 0)
      #expect(summary.recallAtK["2"] == 0.5)
      #expect(summary.rankingAtK["1"] == 0)
      #expect(summary.rankingAtK["2"] == 1)
    }

    @Test("Summary reports eligibility rate and candidate-count histogram")
    func testSummaryEligibility() {
      let empty = [Homa.CandidatePath]()
      let results = [
        Homa.RerankEvalResult(caseID: "e1", candidates: empty, eligible: true),
        Homa.RerankEvalResult(caseID: "e2", candidates: empty, eligible: false),
        Homa.RerankEvalResult(caseID: "e3", candidates: empty, eligible: false),
      ]
      let summary = Homa.RerankEvalSummary(results: results)

      #expect(summary.eligibleRate == 1.0 / 3.0)
      #expect(summary.candidateCountHistogram == ["0": 3])
    }

    @Test("Empty candidates never crash")
    func testEmptyCandidates() {
      let result = Homa.RerankEvalResult(caseID: "empty", candidates: [])
      #expect(result.baselineText.isEmpty)
      #expect(result.candidateCount == 0)
      #expect(result.distinctCandidateCount == 0)
      #expect(result.expectedRank == nil)
      #expect(result.chosenRank == nil)
      #expect(result.scoreGapToSecond == nil)
      #expect(result.eligible)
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
  }
}
