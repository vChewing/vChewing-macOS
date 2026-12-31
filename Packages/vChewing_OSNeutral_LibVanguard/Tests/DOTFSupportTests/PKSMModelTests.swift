// (c) 2026 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

@testable import DOTFSupport
import DOTFSupportMaterials4Tests
import Foundation
import Testing

private let pksmTestdata = DOTFSupportTestsData.pksmTestdataURL

private func pksmFixtureData(_ name: String) throws -> Data {
  try Data(contentsOf: pksmTestdata.appendingPathComponent(name))
}

private func pksmFixtureBytes(_ name: String) throws -> [UInt8] {
  Array(try pksmFixtureData(name))
}

private func pksmFixtureModel(_ name: String) throws -> PKSMModel {
  try PKSMModel(data: try pksmFixtureData(name))
}

private func pksmTSVRows(_ name: String, fields: Int) throws -> [[String]] {
  let raw = String(decoding: try pksmFixtureData(name), as: UTF8.self)
  var rows = [[String]]()
  for rawLine in raw.split(omittingEmptySubsequences: true, whereSeparator: { $0.isNewline }) {
    let line = String(rawLine)
    if line.isEmpty { continue }
    let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
    #expect((parts.count) == fields)
    rows.append(parts)
  }
  return rows
}

private func pksmPatch(_ base: [UInt8], _ off: Int, _ v: [UInt8]) -> [UInt8] {
  var b = base
  b.replaceSubrange(off ..< (off + v.count), with: v)
  return b
}

private func pksmLE32(_ v: UInt32) -> [UInt8] {
  [
    UInt8(truncatingIfNeeded: v),
    UInt8(truncatingIfNeeded: v >> 8),
    UInt8(truncatingIfNeeded: v >> 16),
    UInt8(truncatingIfNeeded: v >> 24),
  ]
}

private func pksmReadU32(_ b: [UInt8], _ off: Int) -> UInt32 {
  UInt32(b[off])
    | (UInt32(b[off + 1]) << 8)
    | (UInt32(b[off + 2]) << 16)
    | (UInt32(b[off + 3]) << 24)
}

// MARK: - PKSMModelTests

@Suite
struct PKSMModelTests {
  @Test
  func testGoldenScores() throws {
    let rows = try pksmTSVRows("items-pksm.tsv", fields: 5)
    var groups = [(String, [[String]])]()
    for row in rows {
      if let last = groups.last, last.0 == row[0] {
        groups[groups.count - 1].1.append(row)
      } else {
        groups.append((row[0], [row]))
      }
    }
    let models = [
      ("synthetic-v1-fp16.pksm", 2),
      ("synthetic-v2-int8.pksm", 3),
      ("synthetic-v2-int8-selfnorm.pksm", 4),
    ]
    for (name, column) in models {
      let model = try pksmFixtureModel(name)
      for (context, group) in groups {
        let candidates = group.map { $0[1] }
        let got = try model.score(context: context, readingChain: ["ignored"], candidates: candidates)
        #expect(got.count == candidates.count)
        for (index, row) in group.enumerated() {
          let want = try #require(Double(row[column]))
          #expect(
            abs(got[index] - want) <= 1e-4,
            "\(name) context=\(context) candidate=\(row[1]) got=\(got[index]) want=\(want)"
          )
        }
      }
    }
  }

  @Test
  func testGoldenScoresV3() throws {
    let rows = try pksmTSVRows("items-pksm-v3.tsv", fields: 4)
    var groups = [(String, [[String]])]()
    for row in rows {
      if let last = groups.last, last.0 == row[0] {
        groups[groups.count - 1].1.append(row)
      } else {
        groups.append((row[0], [row]))
      }
    }
    let models = [
      ("synthetic-v3-q4.pksm", 2),
      ("synthetic-v3-q4-selfnorm.pksm", 3),
    ]
    for (name, column) in models {
      let model = try pksmFixtureModel(name)
      for (context, group) in groups {
        let candidates = group.map { $0[1] }
        let got = try model.score(context: context, readingChain: ["ignored"], candidates: candidates)
        #expect(got.count == candidates.count)
        for (index, row) in group.enumerated() {
          let want = try #require(Double(row[column]))
          #expect(
            abs(got[index] - want) <= 1e-4,
            "\(name) context=\(context) candidate=\(row[1]) got=\(got[index]) want=\(want)"
          )
        }
      }
    }
  }

  @Test
  func testConfigAndHeaders() throws {
    let v1 = try pksmFixtureModel("synthetic-v1-fp16.pksm")
    #expect(v1.config.version == 1)
    #expect(v1.config.vocabSize == 5 + 79)
    #expect(v1.config.layers == 2)
    #expect(v1.config.heads == 2)
    #expect(v1.config.embd == 8)
    #expect(v1.config.context == 64)
    #expect(v1.config.flags == 0)
    #expect(!v1.config.isSelfNormalized)

    let v2 = try pksmFixtureModel("synthetic-v2-int8.pksm")
    #expect(v2.config.version == 2)
    #expect(v2.config.flags == 0)
    #expect(!v2.config.isSelfNormalized)

    let selfNorm = try pksmFixtureModel("synthetic-v2-int8-selfnorm.pksm")
    #expect(selfNorm.config.version == 2)
    #expect(selfNorm.config.flags == 2)
    #expect(selfNorm.config.isSelfNormalized)
    #expect(selfNorm.config.selfNormLogZ.isFinite)

    let v3 = try pksmFixtureModel("synthetic-v3-q4.pksm")
    #expect(v3.config.version == 3)
    #expect(v3.config.layers == 2)
    #expect(v3.config.heads == 2)
    #expect(v3.config.embd == 32)
    #expect(v3.config.context == 128)
    #expect(v3.config.flags == 0)
    #expect(!v3.config.isSelfNormalized)

    let v3SelfNorm = try pksmFixtureModel("synthetic-v3-q4-selfnorm.pksm")
    #expect(v3SelfNorm.config.version == 3)
    #expect(v3SelfNorm.config.flags == 2)
    #expect(v3SelfNorm.config.isSelfNormalized)
    #expect(v3SelfNorm.config.selfNormLogZ.isFinite)

    let favored = try pksmFixtureModel("synthetic-v1-favored.pksm")
    #expect(favored.config.vocabSize == 9)
    #expect(favored.config.layers == 1)
    #expect(favored.config.embd == 2)
    #expect(favored.config.context == 16)
  }

  @Test
  func testHeaderInspection() throws {
    for name in [
      "synthetic-v1-fp16.pksm", "synthetic-v2-int8.pksm",
      "synthetic-v2-int8-selfnorm.pksm", "synthetic-v3-q4.pksm",
      "synthetic-v3-q4-selfnorm.pksm", "synthetic-v1-favored.pksm",
    ] {
      let data = try pksmFixtureData(name)
      let model = try PKSMModel(data: data)
      #expect(try PKSMModel.inspect(data: data) == model.config, "model = \(name)")
    }
    #expect(throws: (any Error).self) {
      try PKSMModel.inspect(data: Data("bad".utf8))
    }
    let bad = pksmPatch(try pksmFixtureBytes("synthetic-v2-int8.pksm"), 28, pksmLE32(1))
    #expect(throws: (any Error).self) {
      try PKSMModel.inspect(data: Data(bad))
    }
  }

  @Test
  func testContextEncodingRules() throws {
    let model = try pksmFixtureModel("synthetic-v1-fp16.pksm")
    #expect(model.contextTokens(for: "", longestCandidateLength: 2).isEmpty)
    let punctuationOnly = "。，："
    #expect(model.contextTokens(for: punctuationOnly, longestCandidateLength: 2).isEmpty)

    let soft = model.contextTokens(for: "非常的新鮮，非常的", longestCandidateLength: 2)
    let withoutSoft = model.contextTokens(for: "非常的新鮮非常的", longestCandidateLength: 2)
    #expect(soft == withoutSoft)

    let hard = model.contextTokens(for: "非常的新鮮。非常的", longestCandidateLength: 2)
    let withoutHard = model.contextTokens(for: "非常的新鮮非常的", longestCandidateLength: 2)
    #expect(hard != withoutHard)
    #expect(hard.contains { pair in pair == 2 || pair == 3 })
    #expect(hard.count >= 2)
    if hard.count >= 2 {
      let boundaryPairs = zip(hard, hard.dropFirst()).filter { $0.0 == 3 && $0.1 == 2 }.count
      #expect(boundaryPairs == 1)
    }

    let v3 = try pksmFixtureModel("synthetic-v3-q4.pksm")
    let long = String(repeating: "非常的新鮮", count: 25)
    let tail = String(long.suffix(112))
    #expect(
      v3.contextTokens(for: long, longestCandidateLength: 0)
        == v3.contextTokens(for: tail, longestCandidateLength: 0)
    )
    let longerTail = String(long.suffix(111))
    #expect(
      v3.contextTokens(for: long, longestCandidateLength: 0)
        != v3.contextTokens(for: longerTail, longestCandidateLength: 0)
    )
    let tight = v3.contextTokens(for: tail, longestCandidateLength: 8)
    #expect(tight.count <= v3.config.context - 1 - 8)
    let oldTight = model.contextTokens(for: String(long.suffix(62)), longestCandidateLength: 8)
    #expect(oldTight.count <= model.config.context - 1 - 8)

    let withUnknown = model.contextTokens(for: "非常\u{1F600}新鮮", longestCandidateLength: 2)
    let plain = model.contextTokens(for: "非常新鮮", longestCandidateLength: 2)
    #expect(withUnknown != plain)

    let tooLong = model.contextTokens(for: tail, longestCandidateLength: 63)
    #expect(tooLong.isEmpty)
  }

  @Test
  func testUniformAndFavoredModels() throws {
    let uniform = try pksmFixtureModel("synthetic-v1-uniform.pksm")
    let candidate = "候選字"
    let uniformScores = try uniform.score(
      context: "", readingChain: [], candidates: [candidate, "自", "候選自"]
    )
    let perToken = log10(1.0 / 9.0)
    #expect(abs(uniformScores[0] - Double(candidate.unicodeScalars.count + 1) * perToken) <= 1e-4)
    #expect(abs(uniformScores[1] - 2 * perToken) <= 1e-4)
    #expect(abs(uniformScores[2] - 4 * perToken) <= 1e-4)

    let favored = try pksmFixtureModel("synthetic-v1-favored.pksm")
    let scores = try favored.score(
      context: "候選", readingChain: ["ㄏㄡˋ", "ㄒㄩㄢˇ"],
      candidates: ["候選字", "候選自"]
    )
    #expect(scores[1] > scores[0])
    let ignored = try favored.score(
      context: "候選", readingChain: ["different"],
      candidates: ["候選字", "候選自"]
    )
    #expect(scores == ignored)
  }

  @Test
  func testContextTruncationForLongestCandidate() throws {
    let model = try pksmFixtureModel("synthetic-v1-fp16.pksm")
    let context = "已經等不及了，快端上來"
    let scores = try model.score(
      context: context, readingChain: [],
      candidates: ["罷", "快端上來"]
    )
    #expect(scores.count == 2)
    #expect(scores.allSatisfy { $0.isFinite })
    let rows = try pksmTSVRows("items-pksm.tsv", fields: 5)
    let row = try #require(rows.first { $0[0] == context && $0[1] == "快端上來" })
    #expect(abs(scores[1] - (try #require(Double(row[2])))) <= 1e-4)
  }

  @Test
  func testLoaderDetectsPKSM() throws {
    let v1Data = try pksmFixtureData("synthetic-v1-fp16.pksm")
    let v2Data = try pksmFixtureData("synthetic-v2-int8.pksm")
    let v3Data = try pksmFixtureData("synthetic-v3-q4.pksm")
    #expect(try loadModel(modelPath: "model.bin", data: v1Data) is PKSMModel)
    #expect(try loadModel(modelPath: "model.bin", data: v2Data) is PKSMModel)
    #expect(try loadModel(modelPath: "model.bin", data: v3Data) is PKSMModel)
    #expect(throws: (any Error).self) {
      try loadModel(modelPath: "model.bin", data: Data("not pk".utf8))
    }
  }

  @Test
  func testCandidateTooLongAndEmpty() throws {
    let model = try pksmFixtureModel("synthetic-v1-favored.pksm")
    let empty = try model.score(context: "候選", readingChain: [], candidates: [""])
    #expect(empty == [0])
    #expect(throws: (any Error).self) {
      try model.score(
        context: "候選", readingChain: [],
        candidates: [String(repeating: "自", count: model.config.context)]
      )
    }
  }

  @Test
  func testPrefixKVSharingMatchesScalar() throws {
    #if canImport(Accelerate)
      let context = String(repeating: "非常的新鮮", count: 8)
      let candidates = [
        "事情", "事件", "候選字", "快端上來", "", String(repeating: "我", count: 12),
      ]
      for name in [
        "synthetic-v1-fp16.pksm", "synthetic-v2-int8.pksm", "synthetic-v2-int8-selfnorm.pksm",
        "synthetic-v3-q4.pksm", "synthetic-v3-q4-selfnorm.pksm",
      ] {
        let model = try pksmFixtureModel(name)
        let fast = try model.score(context: context, readingChain: [], candidates: candidates)
        let slow = try model.scoreScalar(context: context, candidates: candidates)
        #expect(fast.count == slow.count)
        for (a, b) in zip(fast, slow) {
          #expect(a.isFinite)
          #expect(abs(a - b) <= 1e-4)
        }
      }
    #endif
  }

  @Test
  func testAcceleratedMatchesScalar() throws {
    #if canImport(Accelerate)
      let models = [
        "synthetic-v1-fp16.pksm", "synthetic-v2-int8.pksm", "synthetic-v2-int8-selfnorm.pksm",
        "synthetic-v3-q4.pksm", "synthetic-v3-q4-selfnorm.pksm",
      ]
      let contexts = [
        "",
        "在提瓦特的官修歷史裡，安娜絲塔夏只死過一次。",
        String(repeating: "非常的新鮮", count: 5),
      ]
      let candidates = ["事情", "事件", "候選字", "快端上來", ""]
      for name in models {
        let model = try pksmFixtureModel(name)
        for context in contexts {
          let fast = try model.score(context: context, readingChain: [], candidates: candidates)
          let slow = try model.scoreScalar(context: context, candidates: candidates)
          #expect(fast.count == slow.count)
          var maxDiff = 0.0
          for (a, b) in zip(fast, slow) {
            #expect(a.isFinite)
            maxDiff = max(maxDiff, abs(a - b))
          }
          #expect(maxDiff <= 1e-4)
        }
      }
    #endif
  }

  @Test(.enabled(if: !(ProcessInfo.processInfo.environment["PKSM_MODEL_PATH"] ?? "").isEmpty))
  func testRealPKSMWhenEnvSet() throws {
    let path = try #require(ProcessInfo.processInfo.environment["PKSM_MODEL_PATH"])
    let data = try Data(contentsOf: URL(fileURLWithPath: path))
    let config = try PKSMModel.inspect(data: data)
    #expect(config.version == 2 || config.version == 3)
    #expect(config.context > 1)
    let model = try PKSMModel(data: data)
    let scores = try model.score(
      context: "在提瓦特的官修歷史裡，安娜絲塔夏只死過一次。",
      readingChain: [],
      candidates: ["事情", "事件"]
    )
    #expect(scores.count == 2)
    #expect(scores.allSatisfy { $0.isFinite })
  }

  @Test
  func testBadFiles() throws {
    let good = try pksmFixtureBytes("synthetic-v1-fp16.pksm")
    let goodV2 = try pksmFixtureBytes("synthetic-v2-int8.pksm")
    let goodV3 = try pksmFixtureBytes("synthetic-v3-q4.pksm")
    let vocab = Int(pksmReadU32(good, 8))
    let firstWeight = 28 + 4 * vocab
    let v3Vocab = Int(pksmReadU32(goodV3, 8))
    let v3Embd = Int(pksmReadU32(goodV3, 20))
    let v3Ctx = Int(pksmReadU32(goodV3, 24))
    let v3FirstQ4 = 32 + 4 * v3Vocab + v3Vocab * 4 + v3Vocab * v3Embd
      + v3Ctx * v3Embd * 4 + v3Embd * 4 * 2
    let nanHalf: [UInt8] = [0x00, 0x7E]
    let nanFloat = pksmLE32(Float.nan.bitPattern)
    let cases: [(String, [UInt8])] = [
      ("empty", []),
      ("short", Array(good.prefix(12))),
      ("bad magic", pksmPatch(good, 7, Array("2".utf8))),
      ("truncated", Array(good.dropLast(4))),
      ("trailing byte", good + [0]),
      ("layers 0", pksmPatch(good, 12, pksmLE32(0))),
      ("heads not dividing", pksmPatch(good, 16, pksmLE32(3))),
      ("embd 0", pksmPatch(good, 20, pksmLE32(0))),
      ("ctx 1", pksmPatch(good, 24, pksmLE32(1))),
      ("vocab 2", pksmPatch(good, 8, pksmLE32(2))),
      ("duplicate char", pksmPatch(good, 28 + 4 * 6, Array(good[(28 + 4 * 5) ..< (28 + 4 * 6)]))),
      ("invalid code point", pksmPatch(good, 28, pksmLE32(0x1100_0000))),
      ("NaN weight", pksmPatch(good, firstWeight, nanHalf)),
      ("v2 flags", pksmPatch(goodV2, 28, pksmLE32(1))),
      ("v2 truncated tail", Array(goodV2.dropLast(1))),
      ("v3 flags", pksmPatch(goodV3, 28, pksmLE32(1))),
      ("v3 embd not multiple of 32", pksmPatch(goodV3, 20, pksmLE32(16))),
      ("v3 truncated tail", Array(goodV3.dropLast(1))),
      ("v3 trailing byte", goodV3 + [0]),
      ("v3 NaN q4 scale", pksmPatch(goodV3, v3FirstQ4, nanHalf)),
    ]
    for (name, bytes) in cases {
      #expect(throws: (any Error).self, "case = \(name)") {
        _ = try PKSMModel(data: Data(bytes))
      }
    }

    let selfNorm = try pksmFixtureBytes("synthetic-v2-int8-selfnorm.pksm")
    #expect(throws: (any Error).self, "selfNorm NaN") {
      _ = try PKSMModel(data: Data(pksmPatch(selfNorm, selfNorm.count - 4, nanFloat)))
    }
    #expect(throws: (any Error).self, "selfNorm missing tail") {
      _ = try PKSMModel(data: Data(selfNorm.dropLast(4)))
    }
    let v3SelfNorm = try pksmFixtureBytes("synthetic-v3-q4-selfnorm.pksm")
    #expect(throws: (any Error).self, "v3 selfNorm NaN") {
      _ = try PKSMModel(data: Data(pksmPatch(v3SelfNorm, v3SelfNorm.count - 4, nanFloat)))
    }
    #expect(throws: (any Error).self, "v3 selfNorm missing tail") {
      _ = try PKSMModel(data: Data(v3SelfNorm.dropLast(4)))
    }
  }
}
