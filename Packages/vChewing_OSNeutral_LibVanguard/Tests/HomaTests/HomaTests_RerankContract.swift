// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import HomaSharedTestComponents
import Testing

@testable import Homa

// MARK: - HomaTestsRoot.HomaTests_RerankContract

extension HomaTestsRoot {
  /// P402：eligible 候選與模型分數驗證；P412 A4 放寬為含多字詞／n-gram。
  struct HomaTests_RerankContract: HomaTestSuite {
    // MARK: Internal

    @Test("eligible filter returns structural candidates")
    func testEligibleFilter() throws {
      let assembler = try makeAssembler(rawData: """
      ㄐㄧㄚˇ 甲 -1
      ㄧˇ 乙 -1
      ㄅㄧㄥˇ 丙 -1
      """)
      assembler.assemble()
      let paths = try #require(assembler.eligibleRerankCandidates(limit: 8))
      #expect(!paths.isEmpty)
      #expect(paths.allSatisfy(assembler.isEligibleForRerank))
      #expect(paths.first?.text == assembler.assembledSentence.map(\.value).joined())
    }

    @Test("eligible filter keeps n-gram and multi-key paths")
    func testEligibleFilterKeepsNgramPath() throws {
      let assembler = try makeAssembler(rawData: """
      ㄐㄧㄚˇ 甲 -1
      ㄧˇ 乙 -1
      ㄅㄧㄥˇ 丙 -1
      ㄧˇ-ㄅㄧㄥˇ 乙丁 -10
      ㄧˇ-ㄅㄧㄥˇ 乙丁 -5 甲
      """)
      assembler.assemble()
      let paths = try #require(assembler.eligibleRerankCandidates(limit: 8))
      #expect(paths.first?.text == "甲乙丙")
      let multi = try #require(paths.first(where: { $0.text == "甲乙丁" }))
      #expect(multi.steps.contains(where: { $0.segLength == 2 }))
      #expect(paths.allSatisfy(assembler.isEligibleForRerank))
    }

    @Test("n-gram baseline is eligible under A4")
    func testNgramBaselineIsEligible() throws {
      let assembler = try makeAssembler(rawData: """
      ㄐㄧㄚˇ 甲 -1
      ㄧˇ 乙 -1
      ㄅㄧㄥˇ 丙 -3
      ㄅㄧㄥˇ 丙 -0.5 乙 甲
      """)
      assembler.assemble()
      let baseline = try #require(assembler.nBest(limit: 1).first)
      #expect(assembler.isEligibleForRerank(baseline))
      let paths = try #require(assembler.eligibleRerankCandidates(limit: 8))
      #expect(paths.first?.steps == baseline.steps)
      #expect(paths.first?.grams == baseline.grams)
    }

    @Test("literal cursor segment keeps the baseline literal unchanged")
    func testLiteralCursorSegmentKeepsBaseline() throws {
      for literalKey in ["_punct_[", "_punct_list", "_SPACE_"] {
        let assembler = try makeAssembler(rawData: """
        ㄋㄧˇ 你 -1
        ㄏㄠˇ 好 -1
        \(literalKey) [ -1
        \(literalKey) 【 -1
        \(literalKey) 「 -1
        """, keys: ["ㄋㄧˇ", "ㄏㄠˇ", literalKey])
        assembler.assemble()
        let baseline = try #require(assembler.nBest(limit: 1).first)
        let baselineLiteral = try #require(baseline.grams.first {
          $0.keyArray.contains(literalKey)
        })
        #expect(assembler.isEligibleForRerank(baseline))
        let paths = try #require(assembler.eligibleRerankCandidates(limit: 16))
        #expect(paths.count == 1)
        for path in paths {
          let literalGrams = path.grams.filter { $0.keyArray.contains(literalKey) }
          #expect(literalGrams.count == 1)
          #expect(literalGrams.first?.value == baselineLiteral.value)
          #expect(literalGrams.first?.keyArray == baselineLiteral.keyArray)
        }
      }
    }

    @Test("literal outside the cursor segment stays pinned while reranking the segment")
    func testLiteralOutsideCursorSegment() throws {
      let assembler = try makeAssembler(rawData: """
      ㄋㄧˇ 你 -1
      _punct_[ [ -1
      _punct_[ 【 -1
      ㄏㄠˇ 好 -1
      ㄏㄠˇ 郝 -2
      """, keys: ["ㄋㄧˇ", "_punct_[", "ㄏㄠˇ"])
      assembler.assemble()
      let baseline = try #require(assembler.nBest(limit: 1).first)
      let literalValue = try #require(baseline.grams.first {
        $0.keyArray.contains("_punct_[")
      }?.value)
      #expect(assembler.isEligibleForRerank(baseline))
      let paths = try #require(assembler.eligibleRerankCandidates(limit: 16))
      #expect(paths.contains { $0.text == "你\(literalValue)郝" })
      for path in paths {
        let literalGrams = path.grams.filter { $0.keyArray.contains("_punct_[") }
        #expect(literalGrams.count == 1)
        #expect(literalGrams.first?.value == literalValue)
      }
    }

    @Test("explicit baseline skips the whole rerank")
    func testExplicitBaselineSkips() throws {
      let assembler = try makeAssembler(rawData: """
      ㄐㄧㄚˇ 甲 -1
      ㄧˇ 乙 -1
      ㄅㄧㄥˇ 丙 -1
      """)
      assembler.assemble()
      try assembler.overrideCandidate(
        Homa.CandidatePair(keyArray: ["ㄐㄧㄚˇ"], value: "甲"),
        at: 0,
        isExplicitlyOverridden: true
      )
      assembler.assemble()
      let baseline = try #require(assembler.nBest(limit: 1).first)
      #expect(baseline.grams.contains(where: { $0.isExplicit }))
      #expect(!assembler.isEligibleForRerank(baseline))
      #expect(assembler.eligibleRerankCandidates() == nil)
    }

    @Test("explicit baseline with a protected span stays eligible")
    func testExplicitBaselineWithProtectedSpan() throws {
      let assembler = try makeAssembler(rawData: """
      ㄐㄧㄚˇ 甲 -1
      ㄧˇ 乙 -1
      ㄅㄧㄥˇ 丙 -1
      """)
      assembler.assemble()
      try assembler.overrideCandidate(
        Homa.CandidatePair(keyArray: ["ㄐㄧㄚˇ"], value: "甲"),
        at: 0,
        isExplicitlyOverridden: true
      )
      assembler.assemble()
      let baseline = try #require(assembler.nBest(limit: 1).first)
      #expect(baseline.grams.contains(where: { $0.isExplicit }))
      #expect(!assembler.isEligibleForRerank(baseline))
      #expect(assembler.protectSpan(at: 0, length: 1, matching: "甲"))
      #expect(assembler.isEligibleForRerank(baseline))
      let paths = try #require(assembler.eligibleRerankCandidates(limit: 8))
      #expect(paths.first?.steps == baseline.steps)
      #expect(paths.first?.grams == baseline.grams)
    }

    @Test("eligible filter is observationally pure")
    func testFilterPurity() throws {
      let assembler = try makeAssembler(rawData: """
      ㄐㄧㄚˇ 甲 -1
      ㄧˇ 乙 -1
      ㄅㄧㄥˇ 丙 -1
      """)
      let sentence = assembler.assemble()
      let score = assembler.mostRecentPathScore
      let displayedScore = assembler.displayedPathScore
      let selected = selectedOrders(of: assembler)
      _ = assembler.eligibleRerankCandidates(limit: 8)
      #expect(assembler.assembledSentence == sentence)
      #expect(assembler.mostRecentPathScore == score)
      #expect(assembler.displayedPathScore == displayedScore)
      #expect(selectedOrders(of: assembler) == selected)
    }

    @Test("validated scores accept equal-length finite scores and reject malformed arrays")
    func testValidatedScores() throws {
      let request = makeRequest(candidateCount: 3)
      #expect(try request.validatedScores([1, -2, 3]) == [1, -2, 3])

      do {
        _ = try request.validatedScores([1, 2])
        Issue.record("score count mismatch should throw")
      } catch let error as Homa.RerankValidationError {
        #expect(error == .scoreCountMismatch(expected: 3, actual: 2))
      }
      do {
        _ = try request.validatedScores([1, .infinity, 3])
        Issue.record("non-finite score should throw")
      } catch let error as Homa.RerankValidationError {
        #expect(error == .nonFiniteScore(1))
      }
    }

    // MARK: Private

    private func makeRequest(candidateCount: Int) -> Homa.RerankRequest {
      let candidates = (0 ..< candidateCount).map { _ in
        Homa.CandidatePath(steps: [], grams: [], score: 0)
      }
      return Homa.RerankRequest(context: "", readingChain: [], candidates: candidates)
    }

    private func makeAssembler(rawData: String, keys: [String]? = nil) throws -> Homa.Assembler {
      let mockLX = TestLX(rawData: rawData)
      let assembler = Homa.Assembler(gramQuerier: { mockLX.queryGrams($0) })
      let insertedKeys = keys ?? rawData.split(separator: "\n").flatMap { line in
        line.split(separator: " ").first?.split(separator: "-").map(String.init) ?? []
      }
      var inserted = Set<String>()
      for key in insertedKeys where inserted.insert(key).inserted {
        try assembler.insertKey(key)
      }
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
