// (c) 2026 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

@testable import DOTFSupport
import Foundation
import Testing

@Suite
struct LingxiModelTests {
  // MARK: Internal

  @Test
  func testSHA256Vectors() {
    #expect(lingxiSHA256Hex(Data()) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
    #expect(lingxiSHA256Hex(Data("abc".utf8)) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    #expect(
      lingxiSHA256Hex(Data("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq".utf8)) ==
        "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"
    )
  }

  @Test
  func testSyllableParsing() throws {
    let v = testVocab()
    let cases: [(String, Int64, Int64)] = [
      ("ㄅㄚ", 2, 1),
      ("ㄅㄚˊ", 2, 2),
      ("ㄅㄚˇ", 2, 3),
      ("ㄅㄚˋ", 2, 4),
      ("ㄅㄚ˙", 2, 5),
      ("˙ㄅㄚ", 2, 5),
      ("ㄅㄚˉ", 2, 1),
    ]
    for (input, base, tone) in cases {
      let sound = try v.syllable(input)
      #expect((sound.base) == base)
      #expect((sound.tone) == tone)
    }
    for bad in ["", "ˊ", "ㄅ", "ㄅㄚˊˋ"] {
      #expect(throws: (any Error).self) { try v.syllable(bad) }
    }
  }

  @Test
  func testFold() throws {
    let out = try lingxiFold([-1, -5, -2, -3], candidates: 2, rows: 4)
    #expect(out == [-1, -3])
    #expect(throws: (any Error).self) { try lingxiFold([Double.nan, 0], candidates: 2, rows: 2) }
    let ordered = try lingxiFold([-3, -4, -1, -2], candidates: 2, rows: 4)
    #expect(ordered == [-1, -2])
  }

  @Test
  func testPrepareSeqNormalTextAndErrors() throws {
    let v = testVocab()
    let m = testManifest()
    let p = lingxiNewSeqPolicy(m)
    let seq = try lingxiPrepareSeq(
      vocab: v, manifest: m, policy: p, context: "上",
      reading: ["ㄅㄚ", "ㄕˋ"], candidates: ["甲乙", "甲丙"]
    )
    #expect((seq.branches) == 1)
    #expect((seq.R) == 2)
    #expect((seq.N) == 2)
    #expect((seq.L) == 7)
    #expect((seq.P) == 2)
    #expect((seq.ids[0]) == lingxiTokenBOS)
    #expect((seq.ids[seq.L - 2]) == lingxiTokenOUT)
    for q in 0 ..< seq.L {
      for k in (q + 1) ..< seq.L {
        #expect(!(seq.mask[q * seq.L + k]))
      }
    }

    // Text mode is used only for a single syllable with context.
    #expect(throws: (any Error).self) { try lingxiPrepareSeq(
      vocab: v, manifest: m, policy: p, context: "",
      reading: ["ㄅㄚ"], candidates: ["甲", "乙"]
    )
    }
    let textSeq = try lingxiPrepareSeq(
      vocab: v, manifest: m, policy: p, context: "上",
      reading: ["ㄅㄚ"], candidates: ["甲", "乙"]
    )
    #expect((textSeq.branches) == 1)
    #expect((textSeq.R) == 2)
    #expect((textSeq.N) == 1)
    #expect((textSeq.P) == 1)

    #expect(throws: (any Error).self) { try lingxiPrepareSeq(
      vocab: v, manifest: m, policy: p, context: "上",
      reading: ["ㄅㄚ", "ㄕˋ"], candidates: ["甲", "甲"]
    )
    }
    #expect(throws: (any Error).self) { try lingxiPrepareSeq(
      vocab: v, manifest: m, policy: p, context: "上",
      reading: ["ㄅㄚ", "ㄕˋ"], candidates: ["甲"]
    )
    }
    #expect(throws: (any Error).self) { try lingxiPrepareSeq(
      vocab: v, manifest: m, policy: p, context: "上",
      reading: ["ㄅㄚ", "ㄕˋ"], candidates: ["甲丁", "甲丙"]
    )
    }
    #expect(throws: (any Error).self) { try lingxiPrepareSeq(
      vocab: v, manifest: m, policy: p, context: "上",
      reading: ["ㄅㄚ", "ㄗ"], candidates: ["甲乙", "甲丙"]
    )
    }
    #expect(throws: (any Error).self) { try lingxiPrepareSeq(
      vocab: v, manifest: m, policy: p, context: "上",
      reading: [], candidates: ["甲乙", "甲丙"]
    )
    }
    #expect(throws: (any Error).self) { try lingxiPrepareSeq(
      vocab: v, manifest: m, policy: p, context: "上",
      reading: ["ㄅㄚ", "ㄕˋ"], candidates: []
    )
    }
  }

  @Test
  func testPrepareSeqNeutralExpansion() throws {
    let v = testVocab()
    let m = testManifest()
    let p = lingxiNewSeqPolicy(m)
    let expanded = try lingxiPrepareSeq(
      vocab: v, manifest: m, policy: p, context: "上",
      reading: ["ㄕˋ", "ㄅㄚ"], candidates: ["甲乙", "甲丙"]
    )
    #expect((expanded.branches) == 2)
    #expect((expanded.R) == 4)
    let marked = try lingxiPrepareSeq(
      vocab: v, manifest: m, policy: p, context: "上",
      reading: ["ㄕˋ", "ㄅㄚ˙"], candidates: ["甲乙", "甲丙"]
    )
    #expect((marked.branches) == 1)
    #expect((marked.R) == 2)
  }

  @Test
  func testPackageInspectAndHashes() throws {
    let fileManager = FileManager.default
    let dir = fileManager.temporaryDirectory
      .appendingPathComponent("lingxi-test-\(UUID().uuidString)")
    try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? fileManager.removeItem(at: dir) }

    let vocabText = """
    {"schema":"zuin-phonetic-v1","specials":["PAD","BOS","SEP","OUT","UNK","MASK","RESERVED6","RESERVED7"],"characters":["甲","乙","丙"],"bases":["ㄅㄚ","ㄕˋ"],"dictionary_sha256":"deadbeef"}
    """
    let vocabData = Data(vocabText.utf8)
    let modelData = Data("not an onnx file for hash validation".utf8)
    let modelHash = lingxiSHA256Hex(modelData)
    let vocabHash = lingxiSHA256Hex(vocabData)
    let manifestText = """
    {"schema":"zuin-sequence-runtime-v2","context_policy":"confirmed_left_64","tone_policy":{"schema":"zuin-tone-mask-v1","unknown_tone_id":0},"allow_partial":true,"dictionary_sha256":"deadbeef","weight":2.0,"margin":0.0,"files":{"model.onnx":"\(
      modelHash
    )","vocab.json":"\(
      vocabHash
    )"},"spec":{"kind":"decoder","hidden":8,"layers":1,"heads":2,"intermediate":4},"limits":{"min_syllables":1,"max_syllables":4,"max_candidates":4,"context_runes":8,"correction":"whole_case_fallback","unknown_candidate_character":"whole_case_fallback","text_mode":"single_syllable_with_confirmed_context"},"hint_gap":2.0,"text_weight":2.0,"text_margin":1.0,"neutral_tolerant_last":["ㄅㄚ"],"neutral_expand_penalty":4.0}
    """
    try vocabData.write(to: dir.appendingPathComponent("vocab.json"))
    try Data(manifestText.utf8).write(to: dir.appendingPathComponent("manifest.json"))
    try modelData.write(to: dir.appendingPathComponent("model.onnx"))
    let modelPath = dir.appendingPathComponent("model.onnx").path

    let info = try LingxiModel.inspect(modelPath: modelPath, data: modelData)
    #expect((info.weight) == 2)
    #expect((info.margin) == 0)
    #expect((info.contextRunes) == 8)
    #expect((info.maxCandidates) == 4)
    #expect((info.maxSyllables) == 4)

    // Corrupt model bytes: the package hash check must reject it.
    #expect(throws: (any Error).self) { try LingxiModel.inspect(
      modelPath: modelPath, data: Data("corrupt".utf8)
    )
    }

    // Wrong dictionary hash must reject the vocab.
    let badManifest = manifestText.replacingOccurrences(
      of: "\"dictionary_sha256\":\"deadbeef\"",
      with: "\"dictionary_sha256\":\"other\""
    )
    try Data(badManifest.utf8).write(to: dir.appendingPathComponent("manifest.json"))
    #expect(throws: (any Error).self) { try LingxiModel.inspect(
      modelPath: modelPath, data: modelData
    )
    }
  }

  @Test
  func testParseONNXInputValidation() {
    #expect(throws: (any Error).self) { try lingxiParseONNX(Data()) }
    #expect(throws: (any Error).self) { try lingxiParseONNX(Data("garbage".utf8)) }
  }

  /// Exercises the real 0c-sequence-d512 package when one is provided
  /// locally. Skipped unless LINGXI_PACKAGE_DIR points at a directory with
  /// model.onnx, manifest.json, and vocab.json.
  @Test(.enabled(if: !(ProcessInfo.processInfo.environment["LINGXI_PACKAGE_DIR"] ?? "").isEmpty))
  func testRealPackageIfAvailable() throws {
    let dir = try #require(ProcessInfo.processInfo.environment["LINGXI_PACKAGE_DIR"])
    let modelPath = (dir as NSString).appendingPathComponent("model.onnx")
    let data = try Data(contentsOf: URL(fileURLWithPath: modelPath))
    let info = try LingxiModel.inspect(modelPath: modelPath, data: data)
    #expect((info.weight) > 0)
    #expect((info.contextRunes) > 0)
    #expect((info.maxCandidates) > 0)
    #expect((info.maxSyllables) > 0)
    let model = try LingxiModel(modelPath: modelPath, data: data)
    // Expected values come from the Go implementation; tolerate Float32
    // accumulation-order differences (~2e-6 observed).
    let cases: [(String, [String], [String], [Double])] = [
      (
        "",
        [
          "ㄕㄣˊ", "ㄓ", "ㄒㄧㄣ", "ㄩˇ", "ㄅㄟˋ", "ㄍㄞˇ", "ㄒㄧㄝˇ",
          "ㄉㄜ˙", "ㄌㄧˋ", "ㄕˇ", "ㄉㄜ˙", "ㄅㄧㄢ", "ㄋㄧㄢˊ", "ㄕˇ",
        ],
        ["神知心與被改寫的歷史的編年史", "神之心與被改寫的歷史的編年史"],
        [-2.17713580161187, -0.16952343767453562]
      ),
      (
        "",
        ["ㄓㄜˋ", "ㄓ", "ㄐㄧㄢˋ", "ㄧㄝˇ", "ㄐㄧˊ", "ㄙㄨㄟˋ", "ㄌㄜ˙"],
        ["這支見也擊碎了", "這支箭也擊碎了"],
        [-2.7572403234610929, -0.45127246788478242]
      ),
    ]
    for (context, reading, candidates, expected) in cases {
      let scores = try model.score(
        context: context, readingChain: reading, candidates: candidates
      )
      #expect((scores.count) == (candidates.count))
      for (i, score) in scores.enumerated() {
        #expect(score.isFinite)
        #expect(abs(score - expected[i]) <= 1e-4)
      }
      #expect(scores[1] > scores[0])
    }
  }

  // MARK: Private

  private func testManifest() -> LingxiSequenceManifest {
    var m = LingxiSequenceManifest()
    m.schema = "zuin-sequence-runtime-v2"
    m.contextPolicy = "confirmed_left_64"
    m.tonePolicy.schema = "zuin-tone-mask-v1"
    m.tonePolicy.unknownToneID = 0
    m.allowPartial = true
    m.weight = 2
    m.margin = 0
    m.hintGap = 2
    m.textWeight = 2
    m.textMargin = 1
    m.neutralExpandPenalty = 4
    m.neutralTolerantLast = ["ㄅㄚ"]
    m.files = [:]
    m.dictionarySHA256 = "deadbeef"
    m.spec.kind = "decoder"
    m.spec.hidden = 8
    m.spec.layers = 1
    m.spec.heads = 2
    m.spec.intermediate = 4
    m.limits.minSyllables = 1
    m.limits.maxSyllables = 4
    m.limits.maxCandidates = 4
    m.limits.contextRunes = 8
    m.limits.correction = "whole_case_fallback"
    m.limits.unknownCandidateCharacter = "whole_case_fallback"
    m.limits.textMode = "single_syllable_with_confirmed_context"
    return m
  }

  private func testVocab() -> LingxiVocab {
    LingxiVocab(
      bases: ["ㄅㄚ": 2, "ㄕ": 3],
      chars: [
        Unicode.Scalar("甲"): 8,
        Unicode.Scalar("乙"): 9,
        Unicode.Scalar("丙"): 10,
      ],
      charCount: 3,
      baseCount: 2,
      specials: ["PAD", "BOS", "SEP", "OUT", "UNK", "MASK", "RESERVED6", "RESERVED7"],
      dictionarySHA: "deadbeef"
    )
  }
}
