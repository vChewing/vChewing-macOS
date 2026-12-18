// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import HomaSharedTestComponents
import Testing

@testable import Homa

// MARK: - HomaTestsRoot.HomaTests_NBest

extension HomaTestsRoot {
  /// P401：Homa per-state top-K 的 N-best 契約。
  struct HomaTests_NBest: HomaTestSuite {
    // MARK: Internal

    /// 第一條必須與 `assemble()` 逐字、逐分相同。
    @Test("N-best first path equals assemble")
    func testFirstPathEqualsAssemble() throws {
      let assembler = try makeAmbiguousAssembler()
      let assembled = assembler.assemble()
      let first = try #require(assembler.nBest(limit: 1).first)
      #expect(first.text == assembled.values.joined())
      #expect(first.score == assembler.mostRecentPathScore)
    }

    /// 增加候選展開不迫使統計首選改變；K 再大，第一條仍必須是 `assemble()`。
    @Test("N-best first path equals assemble at every limit")
    func testFirstPathEqualsAssembleAtWiderLimits() throws {
      let assembler = try makeAmbiguousAssembler()
      let assembled = assembler.assemble()
      let expectedText = assembled.values.joined()
      let expectedScore = assembler.mostRecentPathScore
      for limit in [1, 2, 3, 4, 8, 16] {
        let first = try #require(assembler.nBest(limit: limit).first)
        #expect(first.text == expectedText)
        #expect(first.score == expectedScore)
      }
    }

    /// K=8 時應能取出多條互異路徑，且順序由高分至低分。
    @Test("N-best returns distinct paths in descending order")
    func testDistinctPaths() throws {
      let assembler = try makeAmbiguousAssembler()
      assembler.assemble()
      let paths = assembler.nBest(limit: 8)
      #expect(paths.count >= 2)
      #expect(Set(paths.map(\.text)).count == paths.count)
      for index in 1 ..< paths.count {
        #expect(paths[index - 1].score >= paths[index].score)
      }
    }

    /// `nBest` 不得改動 `assembledSentence`、`mostRecentPathScore` 或節點選字。
    @Test("N-best is observationally pure")
    func testPurity() throws {
      let assembler = try makeAmbiguousAssembler()
      let assembled = assembler.assemble()
      let score = assembler.mostRecentPathScore
      let selected = selectedOrders(of: assembler)
      _ = assembler.nBest(limit: 8)
      #expect(assembler.assembledSentence == assembled)
      #expect(assembler.mostRecentPathScore == score)
      #expect(selectedOrders(of: assembler) == selected)
    }

    /// 每個 `PathStep` 必須能重新尋址到對應的元圖，不可用 `gram.segLength` 反推。
    @Test("Path steps address the exact grams")
    func testPathSteps() throws {
      let assembler = try makeAmbiguousAssembler()
      assembler.assemble()
      for path in assembler.nBest(limit: 8) {
        #expect(path.steps.count == path.grams.count)
        for (step, gram) in zip(path.steps, path.grams) {
          let node = try #require(assembler.config.segments[step.position][step.segLength])
          let addressed = try #require(
            node.grams.indices.contains(Int(step.gramOrder))
              ? node.grams[Int(step.gramOrder)] : nil
          )
          #expect(addressed.current == gram.value)
        }
      }
    }

    /// step 的 segLength 總和必須覆蓋整條讀音鏈；k=1 必須等於 `assemble()`。
    @Test("Path lengths cover the key chain and k=1 is the assembled path")
    func testPathLengthsAndSingle() throws {
      let assembler = try makeAmbiguousAssembler()
      let assembled = assembler.assemble()
      for path in assembler.nBest(limit: 8) {
        #expect(path.steps.map(\.segLength).reduce(0, +) == assembler.config.keys.count)
      }
      let one = assembler.nBest(limit: 1)
      #expect(one.count == 1)
      #expect(one.first?.text == assembled.values.joined())
      #expect(one.first?.score == assembler.mostRecentPathScore)
    }

    /// 連續 100 次 `nBest` 都不得漂移。
    @Test("N-best is stable across one hundred observations")
    func testStableAcrossRepeatedCalls() throws {
      let assembler = try makeAmbiguousAssembler()
      let assembled = assembler.assemble()
      let score = assembler.mostRecentPathScore
      let selected = selectedOrders(of: assembler)
      let first = assembler.nBest(limit: 8).map(\.text)
      for _ in 0 ..< 100 {
        #expect(assembler.nBest(limit: 8).map(\.text) == first)
        #expect(assembler.assembledSentence == assembled)
        #expect(assembler.mostRecentPathScore == score)
        #expect(selectedOrders(of: assembler) == selected)
      }
    }

    /// 沒有 n-gram 文脈的單元圖也必須保留到足以填滿 K-best；否則 N-best 只有首選。
    @Test("N-best keeps enough irrelevant unigrams to fill its limit")
    func testIrrelevantUnigramsFillLimit() throws {
      let mockLX = TestLX(rawData: """
      ㄅㄧㄥˇ 丙 -1
      ㄅㄧㄥˇ 丁 -2
      ㄅㄧㄥˇ 戊 -3
      """)
      let assembler = Homa.Assembler(gramQuerier: { mockLX.queryGrams($0) })
      try assembler.insertKey("ㄅㄧㄥˇ")

      #expect(assembler.assemble().map(\.value).joined() == "丙")
      #expect(assembler.nBest(limit: 3).map(\.text) == ["丙", "丁", "戊"])
      #expect(assembler.nBest(limit: 1).map(\.text) == ["丙"])
    }

    // MARK: Private

    private func makeAmbiguousAssembler() throws -> Homa.Assembler {
      let mockLX = TestLX(rawData: """
      ㄐㄧㄚˇ 甲 -1
      ㄧˇ 乙 -1
      ㄅㄧㄥˇ 餅 -1
      ㄅㄧㄥˇ 丙 -3
      ㄅㄧㄥˇ 丙 -0.5 乙 甲
      """)
      let assembler = Homa.Assembler(gramQuerier: { mockLX.queryGrams($0) })
      try ["ㄐㄧㄚˇ", "ㄧˇ", "ㄅㄧㄥˇ"].forEach { try assembler.insertKey($0) }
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
