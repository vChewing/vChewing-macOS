// (c) 2026 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

@testable import DOTFSupport
import DOTFSupportMaterials4Tests
import Foundation
import Testing

private let sjtlTestdata = DOTFSupportTestsData.sjtlTestdataURL

private func sjtlFixtureData(_ name: String) throws -> Data {
  try Data(contentsOf: sjtlTestdata.appendingPathComponent(name))
}

private func sjtlFixtureBytes(_ name: String) throws -> [UInt8] {
  Array(try sjtlFixtureData(name))
}

private func sjtlTestModel(_ name: String) throws -> SJTLModel {
  try SJTLModel(data: try sjtlFixtureData(name))
}

private func sjtlTSVRows(_ name: String, fields: Int) throws -> [[String]] {
  let data = try sjtlFixtureData(name)
  return sjtlTSVRows(data: data, fields: fields)
}

private func sjtlTSVRows(data: Data, fields: Int) -> [[String]] {
  let raw = String(decoding: data, as: UTF8.self)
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

private func sjtlPatch(_ base: [UInt8], _ off: Int, _ v: [UInt8]) -> [UInt8] {
  var b = base
  b.replaceSubrange(off ..< (off + v.count), with: v)
  return b
}

private func sjtlLE32(_ v: UInt32) -> [UInt8] {
  [
    UInt8(truncatingIfNeeded: v),
    UInt8(truncatingIfNeeded: v >> 8),
    UInt8(truncatingIfNeeded: v >> 16),
    UInt8(truncatingIfNeeded: v >> 24),
  ]
}

private func sjtlLE64(_ v: UInt64) -> [UInt8] {
  var out = [UInt8](repeating: 0, count: 8)
  for i in 0 ..< 8 {
    out[i] = UInt8(truncatingIfNeeded: v >> UInt64(8 * i))
  }
  return out
}

private func sjtlReadU32(_ b: [UInt8], _ off: Int) -> UInt32 {
  UInt32(b[off])
    | (UInt32(b[off + 1]) << 8)
    | (UInt32(b[off + 2]) << 16)
    | (UInt32(b[off + 3]) << 24)
}

// MARK: - SJTLModelTests

@Suite
struct SJTLModelTests {
  @Test
  func testTSVParsingAcceptsCRLF() throws {
    let rows = sjtlTSVRows(data: Data("a\tb\r\nc\td\r\n".utf8), fields: 2)
    #expect(rows == [["a", "b"], ["c", "d"]])
  }

  @Test
  func testGoldenLL() throws {
    let items = try sjtlTSVRows("items.tsv", fields: 4)
    #expect((items.count) > 8)
    for tc in [("synthetic-v1-f32.sjtl", 2), ("synthetic-v1-int8.sjtl", 3)] {
      let m = try sjtlTestModel(tc.0)
      for row in items {
        let want = try #require(Double(row[tc.1]))
        let got = try m.ll(key: row[0], candidate: row[1])
        #expect(abs(got - want) <= 1e-4)
      }
    }
  }

  @Test
  func testV6GoldenBoundaryFormat() throws {
    let m = try sjtlTestModel("synthetic-v6-int8.sjtl")
    #expect((m.config.leftLen) == 62)
    #expect((m.config.boundaryK) == 4)
    #expect(m.config.hasBoundary)
    let rows = try sjtlTSVRows("items-v6.tsv", fields: 5)
    for row in rows {
      let n = try #require(Int(row[1]))
      let key = row[3].replacingOccurrences(of: "|", with: "\0")
      let gotKey = m.keyForLen(row[0], length: n)
      #expect(gotKey == key)
      let want = try #require(Double(row[4]))
      let got = try m.ll(key: key, candidate: row[2])
      #expect(abs(got - want) <= 1e-4)
    }
  }

  @Test
  func testHeaderFieldsAndVersions() throws {
    let f32 = try sjtlTestModel("synthetic-v1-f32.sjtl")
    #expect((f32.config.version) == 1)
    #expect((f32.config.weightType) == 0)
    #expect((f32.config.layers) == 2)
    #expect((f32.config.heads) == 2)
    #expect((f32.config.dim) == 16)
    #expect((f32.config.ctx) == 64)
    #expect((f32.config.vocabSize) == 82)
    #expect((f32.config.chatAlpha) == 0.7)
    #expect((f32.config.chatTau) == 2.0)
    #expect((f32.config.formalAlpha) == 0.5)
    #expect((f32.config.formalTau) == 1.0)
    #expect((f32.config.chatDelta) == 0)
    #expect((f32.config.formalDelta) == 0)

    let vi = try sjtlTestModel("synthetic-v1-int8.sjtl")
    #expect((vi.config.weightType) == 1)
    let v2 = try sjtlTestModel("synthetic-v2-int8.sjtl")
    #expect((v2.config.version) == 2)
    #expect((v2.config.chatDelta) == 0.25)
    #expect((v2.config.formalDelta) == 2.0)
    let v3 = try sjtlTestModel("synthetic-v3-int8.sjtl")
    #expect((v3.config.version) == 3)
    #expect(v3.config.hasLevels)
    let v4 = try sjtlTestModel("synthetic-v4-int8.sjtl")
    #expect((v4.config.version) == 4)
    #expect(v4.config.hasKnSHA)
    let v6 = try sjtlTestModel("synthetic-v6-int8.sjtl")
    #expect((v6.config.version) == 6)
    #expect((v6.config.leftLen) == 62)
    #expect((v6.config.boundaryK) == 4)
    #expect(v6.config.hasBoundary)
    #expect((v6.config.vocabSize) == 83)

    #expect((vi.keyFor("我們說了一些話Joe的表演，")) == "^")
    #expect((vi.keyFor("你好嗎")) == "好嗎")
    #expect((vi.keyForLen("你好嗎", length: 9)) == (vi.keyFor("你好嗎")))
    let long = String(repeating: "好", count: 70)
    #expect((v6.keyFor(long).unicodeScalars.count) == 62)
  }

  @Test
  func testContextLengthRules() throws {
    let m = try sjtlTestModel("synthetic-v1-f32.sjtl")
    _ = try m.ll(key: "你好", candidate: String(repeating: "我", count: 63))
    #expect(throws: (any Error).self) { try m.ll(key: "", candidate: String(repeating: "我", count: 64)) }
    let k = String(repeating: "我你他好嗎的是不了在", count: 8)
    let tailScalars = Array(k.unicodeScalars)
    let tail = String(String.UnicodeScalarView(Array(tailScalars[(tailScalars.count - 60)...])))
    let a = try m.ll(key: k, candidate: "你好嗎")
    let b = try m.ll(key: tail, candidate: "你好嗎")
    #expect(a == b)
    let c = try m.ll(key: "", candidate: "你好嗎")
    #expect(a != c)
    #expect((try m.ll(key: "你", candidate: "")) == 0)
  }

  @Test
  func testBadFiles() throws {
    let good = try sjtlFixtureBytes("synthetic-v1-f32.sjtl")
    let vocab = Int(sjtlReadU32(good, 32))
    let firstTensor = 100 + 4 * (vocab - 3)
    let nan32 = sjtlLE32(Float.nan.bitPattern)
    let infDouble = sjtlLE64(Double.infinity.bitPattern)
    let nanDouble = sjtlLE64(Double.nan.bitPattern)
    let cases: [(String, [UInt8])] = [
      ("empty", []),
      ("short", Array(good.prefix(12))),
      ("bad magic", sjtlPatch(good, 7, Array("2".utf8))),
      ("bad version", sjtlPatch(good, 8, sjtlLE32(2))),
      ("weight type", sjtlPatch(good, 12, sjtlLE32(2))),
      ("layers 0", sjtlPatch(good, 16, sjtlLE32(0))),
      ("heads not dividing", sjtlPatch(good, 20, sjtlLE32(3))),
      ("dim 0", sjtlPatch(good, 24, sjtlLE32(0))),
      ("ctx 1", sjtlPatch(good, 28, sjtlLE32(1))),
      ("vocab 2", sjtlPatch(good, 32, sjtlLE32(2))),
      ("alpha NaN", sjtlPatch(good, 36, nanDouble)),
      ("alpha Inf", sjtlPatch(good, 52, infDouble)),
      ("tau NaN", sjtlPatch(good, 44, nanDouble)),
      ("duplicate char", sjtlPatch(good, 104, Array(good[100 ..< 104]))),
      ("invalid code point", sjtlPatch(good, 100, sjtlLE32(0x110000))),
      ("surrogate", sjtlPatch(good, 100, sjtlLE32(0xD800))),
      ("NaN tensor", sjtlPatch(good, firstTensor, nan32)),
      ("truncated", Array(good.dropLast(4))),
      ("trailing byte", good + [0]),
    ]
    for (_, blob) in cases {
      #expect(throws: (any Error).self) { try SJTLModel(data: Data(blob)) }
    }
    // tau may be infinite (no confidence threshold).
    let infiniteTauData = Data(sjtlPatch(good, 44, infDouble))
    _ = try SJTLModel(data: infiniteTauData)

    // A finite int8 scale whose 128x product overflows f32 is rejected.
    let int8Good = try sjtlFixtureBytes("synthetic-v1-int8.sjtl")
    let embEnd = 100 + 4 * (vocab - 3) + vocab * 16
    let scaleBlob = sjtlPatch(int8Good, embEnd, sjtlLE32(Float.greatestFiniteMagnitude.bitPattern))
    #expect(throws: (any Error).self) { try SJTLModel(data: Data(scaleBlob)) }

    // Version 6's flags and K are checked together.
    let v6 = try sjtlFixtureBytes("synthetic-v6-int8.sjtl")
    let flagCases: [(String, UInt32, UInt32)] = [
      ("flags 2", 2, 0),
      ("flag 1 without K", 1, 0),
      ("flag 0 with K", 0, 4),
      ("K too large", 1, 63),
    ]
    for (_, flags, k) in flagCases {
      var b = v6
      b = sjtlPatch(b, 248, sjtlLE32(flags))
      b = sjtlPatch(b, 252, sjtlLE32(k))
      #expect(throws: (any Error).self) { try SJTLModel(data: Data(b)) }
    }
  }

  @Test
  func testBadVersionHeaders() throws {
    let good = try sjtlFixtureBytes("synthetic-v1-f32.sjtl")
    for version in [UInt32(0), 2, 3, 4, 5, 6, 7] {
      let b = sjtlPatch(good, 8, sjtlLE32(version))
      #expect(throws: (any Error).self) { try SJTLModel(data: Data(b)) }
    }
    _ = try SJTLModel(data: Data(good))
  }

  @Test
  func testLLManyBatchesCandidates() throws {
    let items = try sjtlTSVRows("items.tsv", fields: 4)
    let first = items[0]
    let second = items[7]
    #expect(first[0] == "")
    #expect(second[0] == "")
    for tc in [("synthetic-v1-f32.sjtl", 2), ("synthetic-v1-int8.sjtl", 3)] {
      let m = try sjtlTestModel(tc.0)
      let candidates = [first[1], second[1], ""]
      let got = try m.llMany(key: "", candidates: candidates)
      #expect((got.count) == (candidates.count))
      let expected: [String] = tc.1 == 2 ? [first[2], second[2]] : [first[3], second[3]]
      for i in 0 ..< 2 {
        let want = try #require(Double(expected[i]))
        #expect(abs(got[i] - want) <= 1e-4)
      }
      #expect(got[2] == 0)
      let rev = try m.llMany(key: "", candidates: [second[1], first[1]])
      #expect(rev[0] == got[1])
      #expect(rev[1] == got[0])
      #expect(throws: (any Error).self) { try m.llMany(
        key: "",
        candidates: [String(repeating: "我", count: m.config.ctx)]
      )
      }
    }
  }

  @Test
  func testScoreUsesBoundaryKeyForLongestCandidate() throws {
    let m = try sjtlTestModel("synthetic-v6-int8.sjtl")
    let context = "非常的新鮮，非常的美味"
    let candidates = ["美味", "已經等不及了"]
    let maxLen = candidates.map { $0.unicodeScalars.count }.max()!
    let key = m.keyForLen(context, length: maxLen)
    let expected = try m.llMany(key: key, candidates: candidates)
    let got = try m.score(context: context, readingChain: ["ignored"], candidates: candidates)
    #expect((got.count) == (expected.count))
    for i in 0 ..< got.count {
      #expect(abs(got[i] - expected[i]) <= 1e-12)
    }

    let v1 = try sjtlTestModel("synthetic-v1-f32.sjtl")
    let candidates1 = ["你好嗎", "非常"]
    let key1 = v1.keyForLen(context, length: 3)
    let expected1 = try v1.llMany(key: key1, candidates: candidates1)
    let got1 = try v1.score(context: context, readingChain: [], candidates: candidates1)
    for i in 0 ..< got1.count {
      #expect(abs(got1[i] - expected1[i]) <= 1e-12)
    }
  }

  @Test(.enabled(if: !(ProcessInfo.processInfo.environment["SJTL_MODEL_PATH"] ?? "").isEmpty))
  func testSJTLModelPrefersCorrectCandidateWhenEnvSet() throws {
    let path = try #require(ProcessInfo.processInfo.environment["SJTL_MODEL_PATH"])
    let m = try SJTLModel(data: Data(contentsOf: URL(fileURLWithPath: path)))
    let cases: [(String, [String])] = [
      ("神之心", ["神知心與被改寫的歷史的編年史", "神之心與被改寫的歷史的編年史"]),
      ("箭", ["這支見也擊碎了", "這支箭也擊碎了"]),
    ]
    for (_, candidates) in cases {
      let scores = try m.llMany(key: "", candidates: candidates)
      for s in scores {
        #expect(s.isFinite)
      }
      #expect(scores[1] > scores[0])
    }
  }
}
