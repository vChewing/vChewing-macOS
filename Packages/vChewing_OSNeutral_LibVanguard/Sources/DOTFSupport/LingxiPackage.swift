// (c) 2026 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation

// MARK: - LingxiPackageInfo

/// The subset of a Lingxi select package's manifest needed when drafting an
/// outer vchewing-rerank-v1 manifest, plus the package scoring policy values.
public struct LingxiPackageInfo: Sendable {
  // MARK: Lifecycle

  public init(
    weight: Double,
    margin: Double,
    contextRunes: Int,
    maxCandidates: Int,
    maxSyllables: Int
  ) {
    self.weight = weight
    self.margin = margin
    self.contextRunes = contextRunes
    self.maxCandidates = maxCandidates
    self.maxSyllables = maxSyllables
  }

  // MARK: Public

  public let weight: Double
  public let margin: Double
  public let contextRunes: Int
  public let maxCandidates: Int
  public let maxSyllables: Int
}

// MARK: - Pure Swift SHA-256

private let lingxiSHA256K: [UInt32] = [
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5,
  0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
  0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
  0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
  0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc,
  0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7,
  0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
  0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
  0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
  0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3,
  0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5,
  0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
  0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
  0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
]

@inline(__always)
private func lingxiRotR(_ value: UInt32, _ count: UInt32) -> UInt32 {
  (value >> count) | (value << (32 - count))
}

private func lingxiSHA256Compress(_ w: inout [UInt32], _ state: inout [UInt32]) {
  for i in 16 ..< 64 {
    let s0 = lingxiRotR(w[i - 15], 7) ^ lingxiRotR(w[i - 15], 18) ^ (w[i - 15] >> 3)
    let s1 = lingxiRotR(w[i - 2], 17) ^ lingxiRotR(w[i - 2], 19) ^ (w[i - 2] >> 10)
    w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
  }
  var a = state[0]
  var b = state[1]
  var c = state[2]
  var d = state[3]
  var e = state[4]
  var f = state[5]
  var g = state[6]
  var h = state[7]
  for i in 0 ..< 64 {
    let s1 = lingxiRotR(e, 6) ^ lingxiRotR(e, 11) ^ lingxiRotR(e, 25)
    let ch = (e & f) ^ (~e & g)
    let temp1 = h &+ s1 &+ ch &+ lingxiSHA256K[i] &+ w[i]
    let s0 = lingxiRotR(a, 2) ^ lingxiRotR(a, 13) ^ lingxiRotR(a, 22)
    let maj = (a & b) ^ (a & c) ^ (b & c)
    let temp2 = s0 &+ maj
    h = g
    g = f
    f = e
    e = d &+ temp1
    d = c
    c = b
    b = a
    a = temp1 &+ temp2
  }
  state[0] = state[0] &+ a
  state[1] = state[1] &+ b
  state[2] = state[2] &+ c
  state[3] = state[3] &+ d
  state[4] = state[4] &+ e
  state[5] = state[5] &+ f
  state[6] = state[6] &+ g
  state[7] = state[7] &+ h
}

func lingxiSHA256Hex(_ data: Data) -> String {
  var state: [UInt32] = [
    0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
    0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
  ]
  var w = [UInt32](repeating: 0, count: 64)
  let total = data.count
  data.withUnsafeBytes { raw in
    let bytes = raw.bindMemory(to: UInt8.self)
    var offset = 0
    while offset + 64 <= total {
      for i in 0 ..< 16 {
        let o = offset + i * 4
        w[i] = (UInt32(bytes[o]) << 24)
          | (UInt32(bytes[o + 1]) << 16)
          | (UInt32(bytes[o + 2]) << 8)
          | UInt32(bytes[o + 3])
      }
      lingxiSHA256Compress(&w, &state)
      offset += 64
    }
    var tail = [UInt8](repeating: 0, count: 128)
    let remaining = total - offset
    if remaining > 0 {
      for i in 0 ..< remaining {
        tail[i] = bytes[offset + i]
      }
    }
    tail[remaining] = 0x80
    let paddedLength = remaining < 56 ? 64 : 128
    let bitLength = UInt64(total) &* 8
    for i in 0 ..< 8 {
      tail[paddedLength - 8 + i] = UInt8(truncatingIfNeeded: bitLength >> UInt64((7 - i) * 8))
    }
    var start = 0
    while start < paddedLength {
      for i in 0 ..< 16 {
        let o = start + i * 4
        w[i] = (UInt32(tail[o]) << 24)
          | (UInt32(tail[o + 1]) << 16)
          | (UInt32(tail[o + 2]) << 8)
          | UInt32(tail[o + 3])
      }
      lingxiSHA256Compress(&w, &state)
      start += 64
    }
  }
  var hex = ""
  hex.reserveCapacity(64)
  for value in state {
    let text = String(value, radix: 16)
    if text.count < 8 {
      hex += String(repeating: "0", count: 8 - text.count)
    }
    hex += text
  }
  return hex
}

// MARK: - LingxiSequenceManifest

struct LingxiSequenceManifest: Decodable {
  // MARK: Lifecycle

  init() {}

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.schema = try c.decodeIfPresent(String.self, forKey: .schema) ?? ""
    self.contextPolicy = try c.decodeIfPresent(String.self, forKey: .contextPolicy) ?? ""
    self.tonePolicy = try c.decodeIfPresent(TonePolicy.self, forKey: .tonePolicy) ?? TonePolicy()
    self.allowPartial = try c.decodeIfPresent(Bool.self, forKey: .allowPartial) ?? false
    self.dictionarySHA256 = try c.decodeIfPresent(String.self, forKey: .dictionarySHA256) ?? ""
    self.weight = try c.decodeIfPresent(Double.self, forKey: .weight) ?? 0
    self.margin = try c.decodeIfPresent(Double.self, forKey: .margin) ?? 0
    self.files = try c.decodeIfPresent([String: String].self, forKey: .files) ?? [:]
    self.spec = try c.decodeIfPresent(Spec.self, forKey: .spec) ?? Spec()
    self.limits = try c.decodeIfPresent(Limits.self, forKey: .limits) ?? Limits()
    self.hintGap = try c.decodeIfPresent(Double.self, forKey: .hintGap) ?? 0
    self.textWeight = try c.decodeIfPresent(Double.self, forKey: .textWeight) ?? 0
    self.textMargin = try c.decodeIfPresent(Double.self, forKey: .textMargin) ?? 0
    self.neutralTolerantLast = try c.decodeIfPresent([String].self, forKey: .neutralTolerantLast) ?? []
    self.neutralExpandPenalty = try c.decodeIfPresent(Double.self, forKey: .neutralExpandPenalty) ?? 0
  }

  // MARK: Internal

  struct TonePolicy: Decodable {
    // MARK: Lifecycle

    init() {}

    init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      self.schema = try c.decodeIfPresent(String.self, forKey: .schema) ?? ""
      self.unknownToneID = try c.decodeIfPresent(Int.self, forKey: .unknownToneID) ?? 0
    }

    // MARK: Internal

    enum CodingKeys: String, CodingKey {
      case schema
      case unknownToneID = "unknown_tone_id"
    }

    var schema: String = ""
    var unknownToneID: Int = 0
  }

  struct Spec: Decodable {
    // MARK: Lifecycle

    init() {}

    init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      self.kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? ""
      self.hidden = try c.decodeIfPresent(Int.self, forKey: .hidden) ?? 0
      self.layers = try c.decodeIfPresent(Int.self, forKey: .layers) ?? 0
      self.heads = try c.decodeIfPresent(Int.self, forKey: .heads) ?? 0
      self.intermediate = try c.decodeIfPresent(Int.self, forKey: .intermediate) ?? 0
    }

    // MARK: Internal

    enum CodingKeys: String, CodingKey {
      case kind, hidden, layers, heads, intermediate
    }

    var kind: String = ""
    var hidden: Int = 0
    var layers: Int = 0
    var heads: Int = 0
    var intermediate: Int = 0
  }

  struct Limits: Decodable {
    // MARK: Lifecycle

    init() {}

    init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      self.minSyllables = try c.decodeIfPresent(Int.self, forKey: .minSyllables) ?? 0
      self.maxSyllables = try c.decodeIfPresent(Int.self, forKey: .maxSyllables) ?? 0
      self.maxCandidates = try c.decodeIfPresent(Int.self, forKey: .maxCandidates) ?? 0
      self.contextRunes = try c.decodeIfPresent(Int.self, forKey: .contextRunes) ?? 0
      self.correction = try c.decodeIfPresent(String.self, forKey: .correction) ?? ""
      self.unknownCandidateCharacter = try c.decodeIfPresent(String.self, forKey: .unknownCandidateCharacter) ?? ""
      self.textMode = try c.decodeIfPresent(String.self, forKey: .textMode) ?? ""
    }

    // MARK: Internal

    enum CodingKeys: String, CodingKey {
      case minSyllables = "min_syllables"
      case maxSyllables = "max_syllables"
      case maxCandidates = "max_candidates"
      case contextRunes = "context_runes"
      case correction
      case unknownCandidateCharacter = "unknown_candidate_character"
      case textMode = "text_mode"
    }

    var minSyllables: Int = 0
    var maxSyllables: Int = 0
    var maxCandidates: Int = 0
    var contextRunes: Int = 0
    var correction: String = ""
    var unknownCandidateCharacter: String = ""
    var textMode: String = ""
  }

  enum CodingKeys: String, CodingKey {
    case schema
    case contextPolicy = "context_policy"
    case tonePolicy = "tone_policy"
    case allowPartial = "allow_partial"
    case dictionarySHA256 = "dictionary_sha256"
    case weight, margin, files, spec, limits
    case hintGap = "hint_gap"
    case textWeight = "text_weight"
    case textMargin = "text_margin"
    case neutralTolerantLast = "neutral_tolerant_last"
    case neutralExpandPenalty = "neutral_expand_penalty"
  }

  var schema: String = ""
  var contextPolicy: String = ""
  var tonePolicy: TonePolicy = .init()
  var allowPartial: Bool = false
  var dictionarySHA256: String = ""
  var weight: Double = 0
  var margin: Double = 0
  var files: [String: String] = [:]
  var spec: Spec = .init()
  var limits: Limits = .init()
  var hintGap: Double = 0
  var textWeight: Double = 0
  var textMargin: Double = 0
  var neutralTolerantLast: [String] = []
  var neutralExpandPenalty: Double = 0
}

// MARK: - LingxiVocabFile

struct LingxiVocabFile: Decodable {
  // MARK: Lifecycle

  init() {}

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.schema = try c.decodeIfPresent(String.self, forKey: .schema) ?? ""
    self.specials = try c.decodeIfPresent([String].self, forKey: .specials) ?? []
    self.characters = try c.decodeIfPresent([String].self, forKey: .characters) ?? []
    self.bases = try c.decodeIfPresent([String].self, forKey: .bases) ?? []
    self.dictionarySHA256 = try c.decodeIfPresent(String.self, forKey: .dictionarySHA256) ?? ""
  }

  // MARK: Internal

  enum CodingKeys: String, CodingKey {
    case schema, specials, characters, bases
    case dictionarySHA256 = "dictionary_sha256"
  }

  var schema: String = ""
  var specials: [String] = []
  var characters: [String] = []
  var bases: [String] = []
  var dictionarySHA256: String = ""
}

// MARK: - LingxiSound

struct LingxiSound {
  var base: Int64
  var tone: Int64
}

let lingxiTokenPad: Int64 = 0
let lingxiTokenBOS: Int64 = 1
let lingxiTokenSEP: Int64 = 2
let lingxiTokenOUT: Int64 = 3
let lingxiTokenUNK: Int64 = 4
let lingxiTokenTask: Int64 = 7
let lingxiBaseOffset: Int64 = 2
let lingxiCharOffset: Int64 = 8
let lingxiTargetOffset: Int64 = 6
let lingxiMaxSyllables = 32

private let lingxiToneMarks: [Unicode.Scalar: Int64] = [
  Unicode.Scalar(0x02CA)!: 2, // ˊ
  Unicode.Scalar(0x02C7)!: 3, // ˇ
  Unicode.Scalar(0x02CB)!: 4, // ˋ
  Unicode.Scalar(0x02D9)!: 5, // ˙
]

let lingxiLeadingDot = Unicode.Scalar(0x02D9)!
private let lingxiMacron = Unicode.Scalar(0x02C9)! // ˉ

func lingxiStringFromScalars(_ scalars: [Unicode.Scalar]) -> String {
  var view = String.UnicodeScalarView()
  view.append(contentsOf: scalars)
  return String(view)
}

// MARK: - LingxiVocab

struct LingxiVocab {
  var bases: [String: Int64]
  var chars: [Unicode.Scalar: Int64]
  var charCount: Int
  var baseCount: Int
  var specials: [String]
  var dictionarySHA: String

  func char(_ scalar: Unicode.Scalar) -> Int64 {
    chars[scalar] ?? lingxiTokenUNK
  }

  func syllable(_ input: String) throws -> LingxiSound {
    if input.isEmpty {
      throw makeError("invalid_reading")
    }
    var y = input
    var scalars = Array(y.unicodeScalars)
    // vChewing may spell the neutral tone as a leading dot; Lingxi's
    // package uses a trailing tone mark. Normalise only that form.
    if scalars.count > 1, scalars[0] == lingxiLeadingDot {
      let last = scalars[scalars.count - 1]
      if lingxiToneMarks[last] == nil {
        y = lingxiStringFromScalars(Array(scalars[1...]) + [lingxiLeadingDot])
        scalars = Array(y.unicodeScalars)
      }
    }
    let last = scalars[scalars.count - 1]
    var tone: Int64 = 1
    var base = y
    if let mark = lingxiToneMarks[last] {
      tone = mark
      base = lingxiStringFromScalars(Array(scalars[0 ..< (scalars.count - 1)]))
    } else if last == lingxiMacron {
      base = lingxiStringFromScalars(Array(scalars[0 ..< (scalars.count - 1)]))
    }
    guard let id = bases[base] else {
      throw makeError("unknown_base: \(base)")
    }
    return LingxiSound(base: id, tone: tone)
  }
}

func lingxiStripTone(_ input: String) -> String {
  let scalars = Array(input.unicodeScalars)
  if let last = scalars.last, lingxiToneMarks[last] != nil {
    return lingxiStringFromScalars(Array(scalars[0 ..< (scalars.count - 1)]))
  }
  return input
}

private func lingxiParseVocab(_ data: Data) throws -> LingxiVocab {
  let file = try JSONDecoder().decode(LingxiVocabFile.self, from: data)
  guard file.schema == "zuin-phonetic-v1" else {
    throw makeError("unsupported vocab schema \"\(file.schema)\"")
  }
  guard !file.characters.isEmpty, !file.bases.isEmpty else {
    throw makeError("vocab has no characters or bases")
  }
  var bases: [String: Int64] = [:]
  for (index, base) in file.bases.enumerated() {
    if bases[base] == nil {
      bases[base] = Int64(index) + lingxiBaseOffset
    }
  }
  var chars: [Unicode.Scalar: Int64] = [:]
  for (index, character) in file.characters.enumerated() {
    let scalars = Array(character.unicodeScalars)
    if scalars.count == 1, chars[scalars[0]] == nil {
      chars[scalars[0]] = Int64(index) + lingxiCharOffset
    }
  }
  return LingxiVocab(
    bases: bases,
    chars: chars,
    charCount: file.characters.count,
    baseCount: file.bases.count,
    specials: file.specials,
    dictionarySHA: file.dictionarySHA256
  )
}

private func lingxiValidateManifest(_ m: LingxiSequenceManifest) throws {
  guard m.schema == "zuin-sequence-runtime-v2" else {
    throw makeError("lingxi: unsupported package schema \"\(m.schema)\"")
  }
  guard m.contextPolicy == "confirmed_left_64" else {
    throw makeError("lingxi: unsupported context_policy \"\(m.contextPolicy)\"")
  }
  guard m.tonePolicy.schema == "zuin-tone-mask-v1", m.tonePolicy.unknownToneID == 0 else {
    throw makeError("lingxi: unsupported tone_policy")
  }
  guard m.spec.kind == "decoder",
        m.spec.hidden > 0,
        m.spec.layers > 0,
        m.spec.heads > 0,
        m.spec.intermediate > 0,
        m.spec.hidden % m.spec.heads == 0
  else {
    throw makeError("lingxi: unsupported decoder spec")
  }
  let l = m.limits
  guard l.minSyllables >= 1,
        l.maxSyllables >= l.minSyllables,
        l.maxSyllables <= lingxiMaxSyllables,
        l.maxCandidates >= 1,
        l.maxCandidates <= 16,
        l.contextRunes >= 1,
        l.contextRunes <= 256
  else {
    throw makeError("lingxi: invalid package limits")
  }
  guard l.correction == "whole_case_fallback",
        l.unknownCandidateCharacter == "whole_case_fallback",
        l.textMode == "single_syllable_with_confirmed_context"
  else {
    throw makeError("lingxi: unsupported correction or text mode policy")
  }
  let finite = { (value: Double) -> Bool in value.isFinite }
  guard finite(m.weight), m.weight > 0,
        finite(m.margin), m.margin >= 0,
        finite(m.hintGap), m.hintGap >= 0,
        finite(m.textWeight), m.textWeight >= 0,
        finite(m.textMargin), m.textMargin >= 0,
        finite(m.neutralExpandPenalty), m.neutralExpandPenalty >= 0
  else {
    throw makeError("lingxi: invalid package scoring parameters")
  }
  if m.dictionarySHA256.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
    m.files.isEmpty {
    throw makeError("lingxi: package manifest is missing hashes")
  }
}

private func lingxiCheckSHA(_ data: Data, want: String) throws {
  let got = lingxiSHA256Hex(data)
  let trimmed = want.trimmingCharacters(in: .whitespacesAndNewlines)
  if got.lowercased() != trimmed.lowercased() {
    throw makeError("SHA-256 mismatch: want \(want), got \(got)")
  }
}

func lingxiLoadPackage(
  modelPath: String, raw: Data
) throws
  -> (LingxiSequenceManifest, LingxiVocab) {
  let modelURL = URL(fileURLWithPath: modelPath)
  let directory = modelURL.deletingLastPathComponent()
  let baseName = modelURL.lastPathComponent

  let manifestURL = directory.appendingPathComponent("manifest.json")
  let manifestBytes: Data
  do {
    manifestBytes = try Data(contentsOf: manifestURL)
  } catch {
    throw makeError("lingxi package manifest: \(error.localizedDescription)")
  }
  let manifest: LingxiSequenceManifest
  do {
    manifest = try JSONDecoder().decode(LingxiSequenceManifest.self, from: manifestBytes)
  } catch {
    throw makeError("lingxi package manifest JSON: \(error.localizedDescription)")
  }
  try lingxiValidateManifest(manifest)

  guard let wantModelSHA = manifest.files[baseName], !wantModelSHA.isEmpty else {
    throw makeError("lingxi package manifest has no hash for \(baseName)")
  }
  do {
    try lingxiCheckSHA(raw, want: wantModelSHA)
  } catch {
    throw makeError("lingxi model: \(error.localizedDescription)")
  }

  let vocabURL = directory.appendingPathComponent("vocab.json")
  let vocabBytes: Data
  do {
    vocabBytes = try Data(contentsOf: vocabURL)
  } catch {
    throw makeError("lingxi package vocab: \(error.localizedDescription)")
  }
  guard let wantVocabSHA = manifest.files["vocab.json"], !wantVocabSHA.isEmpty else {
    throw makeError("lingxi package manifest has no hash for vocab.json")
  }
  do {
    try lingxiCheckSHA(vocabBytes, want: wantVocabSHA)
  } catch {
    throw makeError("lingxi vocab: \(error.localizedDescription)")
  }
  let vocab: LingxiVocab
  do {
    vocab = try lingxiParseVocab(vocabBytes)
  } catch {
    throw makeError("lingxi vocab: \(error.localizedDescription)")
  }
  if vocab.dictionarySHA.lowercased() != manifest.dictionarySHA256.lowercased() {
    throw makeError("lingxi vocab dictionary_sha256 does not match package manifest")
  }
  return (manifest, vocab)
}

func lingxiInspectPackage(modelPath: String, data: Data) throws -> LingxiPackageInfo {
  let (manifest, _) = try lingxiLoadPackage(modelPath: modelPath, raw: data)
  return LingxiPackageInfo(
    weight: manifest.weight,
    margin: manifest.margin,
    contextRunes: manifest.limits.contextRunes,
    maxCandidates: manifest.limits.maxCandidates,
    maxSyllables: manifest.limits.maxSyllables
  )
}
