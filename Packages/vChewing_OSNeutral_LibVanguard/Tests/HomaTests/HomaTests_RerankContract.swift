// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import HomaSharedTestComponents
import Testing

@testable import Homa

// MARK: - HomaTestsRoot.HomaTests_RerankContract

extension HomaTestsRoot {
  /// eligible 候選與模型分數驗證；A4 放寬為含多字詞／n-gram。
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

    @Test("rerank segments split the whole composition at literals")
    func testRerankSegmentsClauseScope() throws {
      let assembler = try makeTwoSentenceAssembler()
      let segments = assembler.rerankSegments()
      #expect(segments.map(\.keyRange) == [0 ..< 2, 3 ..< 5])
      #expect(segments.allSatisfy { $0.languageKeyCount == 2 })
      let second = try #require(segments.last)
      let candidates = try #require(assembler.eligibleRerankCandidates(for: second, limit: 16))
      #expect(candidates.allSatisfy { $0.text.hasPrefix("你好。") })
      let target = try #require(candidates.first { $0.text == "你好。你郝。" })
      let content = try #require(assembler.rerankSegmentContent(of: target, in: second))
      #expect(content.text == "你郝")
      #expect(content.readingKeys == [["ㄋㄧˇ"], ["ㄏㄠˇ"]])
      let local = try #require(assembler.rerankSegmentPath(of: target, in: second))
      #expect(local.text == "你郝")
      #expect(local.steps.map(\.position) == [0, 1])
    }

    @Test("segments ignore single-language-key runs and trailing literals")
    func testSegmentsRequireTwoLanguageKeys() throws {
      let mockLX = TestLX(rawData: """
      ㄅㄚ˙ 吧 -1
      ㄅㄚ˙ 八 -5
      _punct_。 。 -1
      _punct_。 、 -1
      """)
      let assembler = Homa.Assembler(gramQuerier: { mockLX.queryGrams($0) })
      try ["ㄅㄚ˙", "_punct_。"].forEach { try assembler.insertKey($0) }
      assembler.assemble()
      #expect(assembler.assembledSentence.values.joined() == "吧。")
      #expect(assembler.rerankSegments().isEmpty)
    }

    @Test("multi-segment selection applies in one transaction")
    func testMultiSegmentApply() throws {
      let assembler = try makeTwoSentenceAssembler()
      let segments = assembler.rerankSegments()
      #expect(segments.count == 2)
      let firstCandidates = try #require(
        assembler.eligibleRerankCandidates(for: segments[0], limit: 16)
      )
      let secondCandidates = try #require(
        assembler.eligibleRerankCandidates(for: segments[1], limit: 16)
      )
      let changedFirst = try #require(firstCandidates.first { $0.text == "你郝。你好。" })
      let changedSecond = try #require(secondCandidates.first { $0.text == "你好。你郝。" })
      let generation = assembler.rerankGeneration
      let applied = try assembler.apply(
        segments: segments,
        paths: [changedFirst, changedSecond],
        generation: generation
      )
      #expect(applied.values.joined() == "你郝。你郝。")
      #expect(assembler.assembledSentence.values.joined() == "你郝。你郝。")
      #expect(assembler.rerankOverlay != nil)
      #expect(assembler.assembledSentence.count { $0.keyArray.contains("_punct_。") } == 2)
    }

    @Test("multi-segment selection rejects crossed paths and rolls back")
    func testMultiSegmentApplyRejectsCrossedPaths() throws {
      let assembler = try makeTwoSentenceAssembler()
      let segments = assembler.rerankSegments()
      let firstCandidates = try #require(
        assembler.eligibleRerankCandidates(for: segments[0], limit: 16)
      )
      let secondCandidates = try #require(
        assembler.eligibleRerankCandidates(for: segments[1], limit: 16)
      )
      let changedFirst = try #require(firstCandidates.first { $0.text == "你郝。你好。" })
      let changedSecond = try #require(secondCandidates.first { $0.text == "你好。你郝。" })
      let generation = assembler.rerankGeneration
      #expect(throws: Homa.RerankApplyError.ineligiblePath) {
        try assembler.apply(
          segments: segments,
          paths: [changedFirst, changedFirst],
          generation: generation
        )
      }
      #expect(throws: Homa.RerankApplyError.ineligiblePath) {
        try assembler.apply(
          segments: segments,
          paths: [changedFirst, changedSecond],
          generation: generation,
          precommit: { _, _ in throw Homa.RerankApplyError.ineligiblePath }
        )
      }
      #expect(assembler.assembledSentence.values.joined() == "你好。你好。")
      #expect(assembler.rerankOverlay == nil)
    }

    @Test("protected spans keep their keys pinned out of rerank segments")
    func testProtectedSpanSplitsSegments() throws {
      let assembler = try makeTwoSentenceAssembler()
      #expect(assembler.protectSpan(at: 0, length: 1, matching: "你"))
      let segments = assembler.rerankSegments()
      #expect(segments.map(\.keyRange) == [3 ..< 5])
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
      #expect(assembler.rerankSegments().isEmpty)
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

    @Test("user-dictionary and alphanumeric grams stay pinned out of rerank segments")
    func testHostProtectedGramsPinned() throws {
      let mockLX = TestLX(rawData: """
      ㄋㄧˇ 你 -1
      ㄋㄧˇ 倪 -2
      ㄏㄠˇ 好 -1
      ㄏㄠˇ 郝 -2
      """)
      let userAssembler = Homa.Assembler(gramQuerier: { keys in
        mockLX.queryGrams(keys).map { gram in
          gram.current == "你" ? gram.markedAsUserDictionary() : gram
        }
      })
      try ["ㄋㄧˇ", "ㄏㄠˇ", "ㄏㄠˇ"].forEach { try userAssembler.insertKey($0) }
      userAssembler.assemble()
      #expect(userAssembler.rerankSegments().map(\.keyRange) == [1 ..< 3])
      let userPaths = try #require(userAssembler.eligibleRerankCandidates(limit: 8))
      #expect(userPaths.allSatisfy { $0.grams.first?.value == "你" })

      let asciiLX = TestLX(rawData: """
      ㄙㄢ 3C -1
      ㄙㄢ 三 -2
      ㄏㄠˇ 好 -1
      ㄏㄠˇ 郝 -2
      """)
      let asciiAssembler = Homa.Assembler(gramQuerier: { asciiLX.queryGrams($0) })
      try ["ㄙㄢ", "ㄏㄠˇ", "ㄏㄠˇ"].forEach { try asciiAssembler.insertKey($0) }
      asciiAssembler.assemble()
      #expect(asciiAssembler.rerankSegments().map(\.keyRange) == [1 ..< 3])
      let asciiPaths = try #require(asciiAssembler.eligibleRerankCandidates(limit: 8))
      #expect(asciiPaths.allSatisfy { $0.grams.first?.value == "3C" })

      let urlLX = TestLX(rawData: """
      ㄨㄤˇ www.example.com -1
      ㄨㄤˇ 網 -2
      ㄏㄠˇ 好 -1
      ㄏㄠˇ 郝 -2
      """)
      let urlAssembler = Homa.Assembler(gramQuerier: { urlLX.queryGrams($0) })
      try ["ㄨㄤˇ", "ㄏㄠˇ", "ㄏㄠˇ"].forEach { try urlAssembler.insertKey($0) }
      urlAssembler.assemble()
      #expect(urlAssembler.rerankSegments().map(\.keyRange) == [1 ..< 3])
    }

    @Test("late merge alternatives survive early homophone flooding")
    func testLateMergeAlternativeCoverage() throws {
      let keys = [
        "ㄅㄚ", "ㄆㄚ", "ㄇㄚ", "ㄈㄚ", "ㄉㄚ", "ㄊㄚ", "ㄋㄚ", "ㄌㄚ", "ㄍㄚ", "ㄎㄚ",
        "ㄏㄚ", "ㄐㄧ", "ㄑㄧ", "ㄒㄧ", "ㄓ", "ㄔ", "ㄕ", "ㄖ", "ㄗ", "ㄘ",
      ]
      var lines = [String]()
      var baselineChars = [String]()
      for (index, key) in keys.enumerated() {
        for order in 0 ..< 10 {
          let scalar = Unicode.Scalar(0x4E00 + index * 20 + order)!
          let char = String(Character(scalar))
          if order == 0 { baselineChars.append(char) }
          lines.append("\(key) \(char) \(-(order + 1))")
        }
      }
      let mergeChar = String(Character(Unicode.Scalar(0x5FFF)!))
      lines.append("\(keys[18])-\(keys[19]) \(mergeChar) -2.5")
      let assembler = try makeAssembler(rawData: lines.joined(separator: "\n"))
      assembler.assemble()
      let candidates = try #require(assembler.eligibleRerankCandidates(limit: 16))
      let expectedMerge = baselineChars.dropLast(2).joined() + mergeChar
      #expect(candidates.first?.text == baselineChars.joined())
      #expect(candidates.contains { $0.text == expectedMerge })
    }

    @Test("diversity quota keeps candidates from distinct positions and segmentations")
    func testCrossPositionAndSegmentationDiversity() throws {
      let keys = ["ㄓ", "ㄒㄧㄣ", "ㄏㄠˇ", "ㄉㄜ˙"]
      var lines = [String]()
      var baselineChars = [String]()
      for (index, key) in keys.enumerated() {
        let scalar = Unicode.Scalar(0x4E00 + index * 40)!
        let char = String(Character(scalar))
        baselineChars.append(char)
        lines.append("\(key) \(char) -1")
      }
      for order in 0 ..< 20 {
        let scalar = Unicode.Scalar(0x5000 + order)!
        lines.append("\(keys[0]) \(String(Character(scalar))) \(-1.05 - Double(order) * 0.01)")
      }
      let lastAlt = String(Character(Unicode.Scalar(0x5F00)!))
      lines.append("\(keys[3]) \(lastAlt) -5.0")
      let assembler = try makeAssembler(rawData: lines.joined(separator: "\n"))
      assembler.assemble()
      let paths = try #require(assembler.eligibleRerankCandidates(limit: 16))
      let expectedLast = baselineChars.dropLast().joined() + lastAlt
      #expect(paths.contains { $0.text == expectedLast })

      var mergeLines = [String]()
      for (index, key) in keys.prefix(3).enumerated() {
        let scalar = Unicode.Scalar(0x6000 + index)!
        mergeLines.append("\(key) \(String(Character(scalar))) -1")
      }
      for order in 0 ..< 10 {
        let scalar = Unicode.Scalar(0x6100 + order)!
        mergeLines.append(
          "\(keys[0])-\(keys[1]) \(String(Character(scalar))) \(-2.1 - Double(order) * 0.05)"
        )
      }
      let fullWord = String(Character(Unicode.Scalar(0x6200)!))
      mergeLines.append("\(keys[0])-\(keys[1])-\(keys[2]) \(fullWord) -10")
      let mergeAssembler = try makeAssembler(
        rawData: mergeLines.joined(separator: "\n"),
        keys: Array(keys.prefix(3))
      )
      mergeAssembler.assemble()
      let mergePaths = try #require(mergeAssembler.eligibleRerankCandidates(limit: 16))
      #expect(mergePaths.contains { $0.text == fullWord && $0.grams.count == 1 })
    }

    @Test("neighbors include two-position combinations and contextual grams")
    func testTwoPositionAndContextualNeighbors() throws {
      let comboAssembler = try makeAssembler(rawData: """
      ㄐㄧㄚˇ 甲 -1
      ㄧˇ 乙 -1
      ㄅㄧㄥˇ 丙 -1
      ㄐㄧㄚˇ 加 -2
      ㄧˇ 以 -2
      ㄅㄧㄥˇ 秉 -2
      """)
      comboAssembler.assemble()
      let combos = try #require(comboAssembler.eligibleRerankCandidates(limit: 16))
      let baseline = try #require(combos.first)
      let comboTexts = combos.map(\.text)
      #expect(comboTexts.contains("加乙丙") || comboTexts.contains("甲以丙"))
      let doubleChanged = combos.contains { path in
        let diff = zip(path.text, baseline.text).filter { $0 != $1 }.count
        return diff == 2
      }
      #expect(doubleChanged)

      let contextualAssembler = try makeAssembler(rawData: """
      ㄐㄧㄚˇ 甲 -1
      ㄧˇ 乙 -1
      ㄧˇ 丙 -2
      ㄧˇ 乙 -0.5 甲
      ㄧˇ 丙 -0.6 甲
      """, keys: ["ㄐㄧㄚˇ", "ㄧˇ"])
      contextualAssembler.assemble()
      let contextual = try #require(contextualAssembler.eligibleRerankCandidates(limit: 8))
      #expect(contextual.contains { $0.text == "甲丙" })
    }

    @Test("marked user-dictionary grams survive node identity copies")
    func testUserDictionaryMarkerSurvivesCopy() throws {
      let gram = Homa.Gram(
        keyArray: ["ㄋㄧˇ"],
        current: "你",
        probability: -1,
        isFromUserDictionary: true
      )
      #expect(gram.withNewIdentity().isFromUserDictionary)
      #expect(gram.markedAsUserDictionary().isFromUserDictionary)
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

    private func makeTwoSentenceAssembler() throws -> Homa.Assembler {
      let mockLX = TestLX(rawData: """
      ㄋㄧˇ 你 -1
      ㄏㄠˇ 好 -1
      ㄏㄠˇ 郝 -2
      _punct_。 。 -1
      _punct_。 、 -1
      """)
      let assembler = Homa.Assembler(gramQuerier: { mockLX.queryGrams($0) })
      try ["ㄋㄧˇ", "ㄏㄠˇ", "_punct_。", "ㄋㄧˇ", "ㄏㄠˇ", "_punct_。"].forEach {
        try assembler.insertKey($0)
      }
      assembler.assemble()
      return assembler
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
