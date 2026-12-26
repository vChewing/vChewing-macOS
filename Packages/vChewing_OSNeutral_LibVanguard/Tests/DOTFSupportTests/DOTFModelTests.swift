// (c) 2026 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

@testable import DOTFSupport
import DOTFSupportMaterials4Tests
import Foundation
import Testing

private func loadDOTFTestModel() throws -> DOTFModel {
  try DOTFModel(data: Data(contentsOf: DOTFSupportTestsData.dotfModelURL))
}

// MARK: - DOTFModelTests

@Suite
struct DOTFModelTests {
  @Test
  func testScoreCandidateFiniteAndDeterministic() throws {
    let m = try loadDOTFTestModel()
    let ctx = "在提瓦特的官修歷史裡，安娜絲塔夏只死過一次。"
    let cands = ["事情", "事物", "事件", "歷史"]
    var scores = [Double]()
    for c in cands {
      let s = m.scoreCandidate(context: ctx, candidate: c)
      #expect(s.isFinite)
      scores.append(s)
      let again = m.scoreCandidate(context: ctx, candidate: c)
      #expect(again == s)
    }
    // The adapter forwards through the protocol using the same scores.
    let viaProtocol = try m.score(context: ctx, readingChain: ["ignored"], candidates: cands)
    #expect(viaProtocol == scores)
    // Sample candidate ordering and values from the reference model.
    let best = scores.enumerated().max { $0.element < $1.element }!
    #expect(cands[best.offset] == "歷史")
    #expect(scores[3] > scores[0])
    #expect(scores[0] > scores[2])
    #expect(scores[2] > scores[1])
    #expect(abs(scores[0] - -6.855071262626721) <= 1e-5)
    #expect(abs(scores[1] - -9.521818954734542) <= 1e-5)
    #expect(abs(scores[2] - -7.743279849344695) <= 1e-5)
    #expect(abs(scores[3] - -5.814661487518534) <= 1e-5)
  }

  @Test
  func testSlidingWindowHandlesLongInput() throws {
    let m = try loadDOTFTestModel()
    let long = "這是一段用來測試視窗截斷的長前文，重複的字符不應該讓分數變成非有限值。"
      + "我們仍然要能夠正確地對候選字串評分，即使長度超過模型視窗也要如此。"
      + "這是第二句重複的內容，用來確保字串長度大於設定的上下文上限。"
    for c in ["事情", "測試", "模型視窗", "不存在的詞"] {
      let s = m.scoreCandidate(context: long, candidate: c)
      #expect(s.isFinite)
    }
    #expect((m.scoreCandidate(context: long, candidate: "")) == 0)
  }

  @Test
  func testLoadRejectsInvalidMagic() throws {
    #expect(throws: (any Error).self) { try DOTFModel(data: Data("not a DOTF model".utf8)) }
    #expect(throws: (any Error).self) { try DOTFModel(data: Data()) }
  }

  @Test
  func testAcceleratedMatchesScalar() throws {
    #if canImport(Accelerate)
      let model = try loadDOTFTestModel()
      let contexts = [
        "",
        "在提瓦特的官修歷史裡，安娜絲塔夏只死過一次。",
        String(repeating: "在提瓦特的官修歷史裡，安娜絲塔夏只死過一次。", count: 4),
      ]
      let candidates = ["事情", "事物", "事件", "歷史", "", "很長的候選字串測試視窗", "在提瓦特的官修歷史裡"]
      var maxDiff = 0.0
      for context in contexts {
        for candidate in candidates {
          let fast = model.scoreCandidate(context: context, candidate: candidate)
          let slow = model.scoreCandidateScalar(context: context, candidate: candidate)
          #expect(fast.isFinite)
          maxDiff = max(maxDiff, abs(fast - slow))
        }
      }
      #expect(maxDiff <= 1e-4)
    #endif
  }
}
