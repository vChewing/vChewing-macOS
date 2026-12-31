// (c) 2026 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation

// MARK: - PKSMConfig

/// Parsed PKSM0001 / PKSM0002 / PKSM0003 header fields in host byte order.
public struct PKSMConfig: Equatable, Sendable {
  // MARK: Lifecycle

  public init(
    version: Int,
    vocabSize: Int,
    layers: Int,
    heads: Int,
    embd: Int,
    context: Int,
    flags: Int,
    selfNormLogZ: Float
  ) {
    self.version = version
    self.vocabSize = vocabSize
    self.layers = layers
    self.heads = heads
    self.embd = embd
    self.context = context
    self.flags = flags
    self.selfNormLogZ = selfNormLogZ
  }

  // MARK: Public

  public let version: Int
  public let vocabSize: Int
  public let layers: Int
  public let heads: Int
  public let embd: Int
  public let context: Int
  public let flags: Int
  public let selfNormLogZ: Float

  public var dim: Int { embd }
  public var ctx: Int { context }
  public var isSelfNormalized: Bool { (flags & (1 << 1)) != 0 }
}

private let pksmMagicV1 = Array("PKSM0001".utf8)
private let pksmMagicV2 = Array("PKSM0002".utf8)
private let pksmMagicV3 = Array("PKSM0003".utf8)
private let pksmClsID = 2
private let pksmSepID = 3
private let pksmUnkID = 1
private let pksmFlagSelfNormalized = 1 << 1
private let pksmLnEps = 1e-5
private let pksmLn10 = log(10.0)
private let pksmMaxFile = 256 << 20
private let pksmMaxVocab = 1 << 20
private let pksmMaxLayers = 64
private let pksmMaxEmbd = 4_096
private let pksmMaxContext = 4_096
private let pksmContextPrefixLength = 112
private let pksmQ4BlockBytes = 18
private let pksmQ4BlockCols = 32
private let pksmContextStep = 16
private let pksmSoftScalars: Set<UInt32> = Set(
  "，、：「」『』（）〈〉《》“”‘’—…·－ 　".unicodeScalars.map(\.value)
)

private let pksmGeluSqrt2OverPi = 0.7978845608028654
private let pksmGeluCoeff = 0.044715

private func pksmReadU32(_ b: [UInt8], _ off: Int) -> UInt32 {
  UInt32(b[off])
    | (UInt32(b[off + 1]) << 8)
    | (UInt32(b[off + 2]) << 16)
    | (UInt32(b[off + 3]) << 24)
}

private func pksmReadF32(_ b: [UInt8], _ off: Int) -> Float {
  Float(bitPattern: pksmReadU32(b, off))
}

private func pksmHalfToFloat(_ h: UInt16) -> Float {
  let sign = UInt32(h & 0x8000) << 16
  var exponent = Int((h >> 10) & 0x1F)
  var mantissa = UInt32(h & 0x3FF)
  var bits: UInt32
  if exponent == 0 {
    if mantissa == 0 {
      bits = sign
    } else {
      exponent = 127 - 15 + 1
      while (mantissa & 0x400) == 0 {
        mantissa <<= 1
        exponent -= 1
      }
      bits = sign | (UInt32(exponent) << 23) | ((mantissa & 0x3FF) << 13)
    }
  } else if exponent == 31 {
    bits = sign | 0x7F80_0000 | (mantissa << 13)
  } else {
    bits = sign | (UInt32(exponent + 127 - 15) << 23) | (mantissa << 13)
  }
  return Float(bitPattern: bits)
}

private func pksmIsHan(_ value: UInt32) -> Bool {
  (value >= 0x3400 && value <= 0x9FFF)
    || (value >= 0xF900 && value <= 0xFAFF)
    || (value >= 0x20000 && value <= 0x2FFFF)
}

private func pksmValidateDimensions(
  vocab: Int, layers: Int, heads: Int, embd: Int, context: Int
) throws {
  guard vocab > 4, layers > 0, heads > 0, embd > 0, embd % heads == 0, context > 1 else {
    throw makeError("pksm: invalid model dimensions")
  }
  guard vocab <= pksmMaxVocab, layers <= pksmMaxLayers, embd <= pksmMaxEmbd,
        context <= pksmMaxContext
  else {
    throw makeError("pksm: model dimensions exceed limits")
  }
}

// MARK: - PKSMWeightKind

private enum PKSMWeightKind {
  case fp16
  case f32
  case int8
  case q4
}

// MARK: - PKSMCursor

private struct PKSMCursor {
  // MARK: Internal

  let bytes: [UInt8]
  var offset: Int
  let floatFields: Bool

  mutating func vector(_ count: Int) throws -> [Float] {
    guard count >= 0 else { throw makeError("pksm: negative tensor size") }
    var out = [Float](repeating: 0, count: count)
    for i in 0 ..< count {
      let value: Float
      if floatFields {
        value = try readF32()
      } else {
        value = pksmHalfToFloat(try readHalf())
      }
      guard value.isFinite else { throw makeError("pksm: non-finite weight") }
      out[i] = value
    }
    return out
  }

  mutating func matrix(rows: Int, cols: Int, kind: PKSMWeightKind) throws -> [Float] {
    guard rows >= 0, cols >= 0 else { throw makeError("pksm: negative tensor shape") }
    switch kind {
    case .f32, .fp16:
      return try vector(rows * cols)
    case .int8:
      return try int8Matrix(rows: rows, cols: cols)
    case .q4:
      return try q4Matrix(rows: rows, cols: cols)
    }
  }

  mutating func readHalf() throws -> UInt16 {
    guard offset + 2 <= bytes.count else { throw makeError("pksm: truncated tensor data") }
    let value = UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    offset += 2
    return value
  }

  mutating func readInt8() throws -> Int8 {
    guard offset < bytes.count else { throw makeError("pksm: truncated tensor data") }
    let value = Int8(bitPattern: bytes[offset])
    offset += 1
    return value
  }

  mutating func readF32() throws -> Float {
    guard offset + 4 <= bytes.count else { throw makeError("pksm: truncated tensor data") }
    let value = pksmReadF32(bytes, offset)
    offset += 4
    return value
  }

  // MARK: Private

  private mutating func int8Matrix(rows: Int, cols: Int) throws -> [Float] {
    let count = rows * cols
    var scales = [Float](repeating: 0, count: rows)
    for i in 0 ..< rows {
      let scale = try readF32()
      guard scale.isFinite else { throw makeError("pksm: non-finite int8 scale") }
      scales[i] = scale
    }
    var out = [Float](repeating: 0, count: count)
    for row in 0 ..< rows {
      let scale = scales[row]
      for col in 0 ..< cols {
        let value = Float(try readInt8()) * scale
        guard value.isFinite else { throw makeError("pksm: non-finite dequantized weight") }
        out[row * cols + col] = value
      }
    }
    return out
  }

  private mutating func q4Matrix(rows: Int, cols: Int) throws -> [Float] {
    guard cols % pksmQ4BlockCols == 0 else {
      throw makeError("pksm: q4 matrix width \(cols) is not a multiple of 32")
    }
    let groups = cols / pksmQ4BlockCols
    var out = [Float](repeating: 0, count: rows * cols)
    for row in 0 ..< rows {
      for group in 0 ..< groups {
        let scale = pksmHalfToFloat(try readHalf())
        guard scale.isFinite else { throw makeError("pksm: non-finite q4 scale") }
        guard offset + 16 <= bytes.count else { throw makeError("pksm: truncated tensor data") }
        let base = row * cols + group * pksmQ4BlockCols
        for i in 0 ..< 16 {
          let packed = bytes[offset + i]
          out[base + i] = Float(Int(packed & 0x0F) - 8) * scale
          out[base + 16 + i] = Float(Int(packed >> 4) - 8) * scale
        }
        offset += 16
      }
    }
    return out
  }
}

// MARK: - PKSMLayer

private struct PKSMLayer {
  let ln1W: [Float]
  let ln1B: [Float]
  let attnW: [Float]
  let attnB: [Float]
  let projW: [Float]
  let projB: [Float]
  let ln2W: [Float]
  let ln2B: [Float]
  let fcW: [Float]
  let fcB: [Float]
  let fcProjW: [Float]
  let fcProjB: [Float]
}

// MARK: - PKSMModel

/// Reader and forward pass for Project Key's sentence model files
/// (PKSM0001 FP16, PKSM0002 per-row symmetric INT8, and PKSM0003
/// Group-32 symmetric INT4 with per-row INT8 token embeddings).
/// Scores are returned in log10 probability units.
public final class PKSMModel: ModelScorer {
  // MARK: Lifecycle

  public init(data: Data) throws {
    let parsed = try Self.parse(data)
    self.config = parsed.config
    self.ids = parsed.ids
    self.tokenEmbedding = parsed.tokenEmbedding
    self.positionEmbedding = parsed.positionEmbedding
    self.layers = parsed.layers
    self.lnfW = parsed.lnfW
    self.lnfB = parsed.lnfB
  }

  // MARK: Public

  public let config: PKSMConfig

  /// Reads the header fields needed for a draft manifest without expanding tensors.
  public static func inspect(data: Data) throws -> PKSMConfig {
    let blob = [UInt8](data)
    guard blob.count >= 8 else { throw makeError("pksm: file is too short") }
    let magic = Array(blob[0 ..< 8])
    let isV1 = magic == pksmMagicV1
    let isV2 = magic == pksmMagicV2
    let isV3 = magic == pksmMagicV3
    guard isV1 || isV2 || isV3 else { throw makeError("pksm: bad magic") }
    let headerSize = isV1 ? 28 : 32
    guard blob.count >= headerSize else { throw makeError("pksm: truncated header") }
    let vocab = Int(pksmReadU32(blob, 8))
    let layers = Int(pksmReadU32(blob, 12))
    let heads = Int(pksmReadU32(blob, 16))
    let embd = Int(pksmReadU32(blob, 20))
    let context = Int(pksmReadU32(blob, 24))
    try pksmValidateDimensions(
      vocab: vocab, layers: layers, heads: heads, embd: embd, context: context
    )
    if isV3, embd % pksmQ4BlockCols != 0 {
      throw makeError("pksm: PKSM0003 requires embd divisible by 32")
    }
    let flags = (isV2 || isV3) ? Int(pksmReadU32(blob, 28)) : 0
    guard flags & ~pksmFlagSelfNormalized == 0 else {
      throw makeError("pksm: unsupported flags \(flags)")
    }
    guard headerSize + vocab * 4 <= blob.count else {
      throw makeError("pksm: truncated vocabulary")
    }
    var selfNormLogZ = Float(0)
    if (flags & pksmFlagSelfNormalized) != 0 {
      guard blob.count >= 4 else { throw makeError("pksm: truncated self-normalized logZ") }
      selfNormLogZ = pksmReadF32(blob, blob.count - 4)
      guard selfNormLogZ.isFinite else {
        throw makeError("pksm: non-finite self-normalized logZ")
      }
    }
    return PKSMConfig(
      version: isV3 ? 3 : (isV2 ? 2 : 1),
      vocabSize: vocab, layers: layers, heads: heads, embd: embd,
      context: context, flags: flags, selfNormLogZ: selfNormLogZ
    )
  }

  /// Tokenizes the context the way Project Key's LatticeDecoder does:
  /// last 112 Han characters, soft punctuation dropped, other non-Han runs as
  /// one boundary pair `[SEP][CLS]`, then trimmed to fit the longest candidate.
  public func contextTokens(for context: String, longestCandidateLength: Int) -> [Int] {
    let maxTokens = max(0, config.context - 1 - longestCandidateLength)
    let scalars = Array(context.unicodeScalars)
    var backward: [UInt32] = []
    backward.reserveCapacity(min(scalars.count, pksmContextPrefixLength * 2))
    var hanCount = 0
    for scalar in scalars.reversed() {
      if hanCount >= pksmContextPrefixLength { break }
      let value = scalar.value
      if pksmIsHan(value) {
        backward.append(value)
        hanCount += 1
      } else if !pksmSoftScalars.contains(value), (backward.last ?? 1) != 0 {
        backward.append(0)
      }
    }
    guard hanCount > 0 else { return [] }
    var prefix = [Int]()
    prefix.reserveCapacity(backward.count * 2)
    for value in backward {
      if value == 0 {
        // Built nearest-first then reversed below, matching Project Key's LatticeDecoder.
        prefix.append(pksmClsID)
        prefix.append(pksmSepID)
      } else {
        guard let scalar = Unicode.Scalar(value), let token = ids[scalar] else { break }
        prefix.append(token)
      }
    }
    prefix.reverse()
    if prefix.count > maxTokens {
      let rawStart = prefix.count - maxTokens
      let start = min(
        prefix.count,
        ((rawStart + pksmContextStep - 1) / pksmContextStep) * pksmContextStep
      )
      prefix = Array(prefix[start...])
    }
    return prefix
  }

  public func score(
    context: String, readingChain _: [String], candidates: [String]
  ) throws
    -> [Double] {
    #if canImport(Accelerate)
      return try scoreAccelerated(context: context, candidates: candidates)
    #else
      return try scoreScalar(context: context, candidates: candidates)
    #endif
  }

  // MARK: Internal

  /// Scalar reference path; also the fallback when Accelerate is unavailable.
  func scoreScalar(context: String, candidates: [String]) throws -> [Double] {
    if candidates.isEmpty { return [] }
    let longest = candidates.map(\.unicodeScalars.count).max() ?? 0
    if longest > config.context - 1 {
      throw makeError("pksm: candidate too long: \(longest) exceeds context \(config.context)")
    }
    let prefix = contextTokens(for: context, longestCandidateLength: longest)
    if prefix.count > max(0, config.context - 1 - longest) {
      throw makeError("pksm: context prefix overflow")
    }
    var out = [Double](repeating: 0, count: candidates.count)
    for (index, candidate) in candidates.enumerated() {
      if candidate.isEmpty {
        out[index] = 0
        continue
      }
      let candidateTokens = candidate.unicodeScalars.map { scalar in
        ids[scalar] ?? pksmUnkID
      }
      let targets = prefix + candidateTokens
      if targets.count > config.context - 1 {
        throw makeError("pksm: sequence too long for context \(config.context)")
      }
      let input = [pksmClsID] + targets
      let hidden = forwardHidden(input)
      var total = 0.0
      for position in 0 ... targets.count {
        let target = position < targets.count ? targets[position] : pksmSepID
        let dot = dotHiddenTarget(hidden, position: position, target: target)
        let logZ: Double
        if config.isSelfNormalized {
          logZ = Double(config.selfNormLogZ)
        } else {
          logZ = logSumExpLogits(hidden, position: position)
        }
        total += (dot - logZ) / pksmLn10
      }
      guard total.isFinite else { throw makeError("pksm: non-finite score") }
      out[index] = total
    }
    return out
  }

  // MARK: Private

  private struct Parsed {
    let config: PKSMConfig
    let ids: [Unicode.Scalar: Int]
    let tokenEmbedding: [Float]
    let positionEmbedding: [Float]
    let layers: [PKSMLayer]
    let lnfW: [Float]
    let lnfB: [Float]
  }

  private let ids: [Unicode.Scalar: Int]
  private let tokenEmbedding: [Float]
  private let positionEmbedding: [Float]
  private let layers: [PKSMLayer]
  private let lnfW: [Float]
  private let lnfB: [Float]

  private static func parse(_ data: Data) throws -> Parsed {
    let blob = [UInt8](data)
    guard !blob.isEmpty, blob.count <= pksmMaxFile else {
      throw makeError("pksm: file is empty or too large")
    }
    guard blob.count >= 8 else { throw makeError("pksm: file is too short") }
    let magic = Array(blob[0 ..< 8])
    let isV1 = magic == pksmMagicV1
    let isV2 = magic == pksmMagicV2
    let isV3 = magic == pksmMagicV3
    guard isV1 || isV2 || isV3 else { throw makeError("pksm: bad magic") }
    let headerSize = isV1 ? 28 : 32
    guard blob.count >= headerSize else { throw makeError("pksm: truncated header") }
    let vocab = Int(pksmReadU32(blob, 8))
    let layerCount = Int(pksmReadU32(blob, 12))
    let heads = Int(pksmReadU32(blob, 16))
    let embd = Int(pksmReadU32(blob, 20))
    let context = Int(pksmReadU32(blob, 24))
    try pksmValidateDimensions(
      vocab: vocab, layers: layerCount, heads: heads, embd: embd, context: context
    )
    if isV3, embd % pksmQ4BlockCols != 0 {
      throw makeError("pksm: PKSM0003 requires embd divisible by 32")
    }
    var flags = 0
    if isV2 || isV3 {
      flags = Int(pksmReadU32(blob, 28))
      guard flags & ~pksmFlagSelfNormalized == 0 else {
        throw makeError("pksm: unsupported flags \(flags)")
      }
    }
    let quantized = isV2 || isV3
    let selfNormalized = (flags & pksmFlagSelfNormalized) != 0

    var offset = headerSize
    let codePointBytes = vocab * 4
    guard offset + codePointBytes <= blob.count else {
      throw makeError("pksm: truncated vocabulary")
    }
    var ids = [Unicode.Scalar: Int]()
    ids.reserveCapacity(vocab)
    for index in 0 ..< vocab {
      let value = pksmReadU32(blob, offset + index * 4)
      if value == 0 { continue }
      guard let scalar = Unicode.Scalar(value) else {
        throw makeError("pksm: invalid code point")
      }
      guard ids[scalar] == nil else {
        throw makeError("pksm: duplicate vocabulary entry")
      }
      ids[scalar] = index
    }
    offset += codePointBytes

    func elementBytes(_ rows: Int, _ cols: Int, kind: PKSMWeightKind) throws -> UInt64 {
      switch kind {
      case .fp16:
        let count = cols == 0 ? rows : rows * cols
        return UInt64(count) * 2
      case .f32:
        let count = cols == 0 ? rows : rows * cols
        return UInt64(count) * 4
      case .int8:
        return UInt64(rows) * 4 + UInt64(rows) * UInt64(cols)
      case .q4:
        guard cols % pksmQ4BlockCols == 0 else {
          throw makeError("pksm: q4 matrix width \(cols) is not a multiple of 32")
        }
        return UInt64(rows) * UInt64(cols / pksmQ4BlockCols) * UInt64(pksmQ4BlockBytes)
      }
    }

    let vectorKind: PKSMWeightKind = isV1 ? .fp16 : .f32
    let matrixKind: PKSMWeightKind = isV3 ? .q4 : (isV2 ? .int8 : .fp16)
    let embeddingKind: PKSMWeightKind = isV1 ? .fp16 : .int8
    var expected = UInt64(offset)
    func add(_ rows: Int, _ cols: Int, kind: PKSMWeightKind) throws {
      let (size, overflow) = expected.addingReportingOverflow(
        try elementBytes(rows, cols, kind: kind)
      )
      guard !overflow, size <= UInt64(pksmMaxFile) else {
        throw makeError("pksm: file length overflow")
      }
      expected = size
    }
    try add(vocab, embd, kind: embeddingKind)
    try add(context, embd, kind: vectorKind)
    for _ in 0 ..< layerCount {
      try add(embd, 0, kind: vectorKind)
      try add(embd, 0, kind: vectorKind)
      try add(embd, 3 * embd, kind: matrixKind)
      try add(3 * embd, 0, kind: vectorKind)
      try add(embd, embd, kind: matrixKind)
      try add(embd, 0, kind: vectorKind)
      try add(embd, 0, kind: vectorKind)
      try add(embd, 0, kind: vectorKind)
      try add(embd, 4 * embd, kind: matrixKind)
      try add(4 * embd, 0, kind: vectorKind)
      try add(4 * embd, embd, kind: matrixKind)
      try add(embd, 0, kind: vectorKind)
    }
    try add(embd, 0, kind: vectorKind)
    try add(embd, 0, kind: vectorKind)
    if selfNormalized {
      let (withTail, overflow) = expected.addingReportingOverflow(4)
      guard !overflow, withTail <= UInt64(pksmMaxFile) else {
        throw makeError("pksm: file length overflow")
      }
      expected = withTail
    }
    guard UInt64(blob.count) == expected else {
      throw makeError("pksm: file length mismatch: got \(blob.count), want \(expected)")
    }

    var selfNormLogZ = Float(0)
    var cursor = PKSMCursor(bytes: blob, offset: offset, floatFields: quantized)
    let tokenEmbedding = try cursor.matrix(rows: vocab, cols: embd, kind: embeddingKind)
    let positionEmbedding = try cursor.vector(context * embd)
    var layers = [PKSMLayer]()
    layers.reserveCapacity(layerCount)
    for _ in 0 ..< layerCount {
      let ln1W = try cursor.vector(embd)
      let ln1B = try cursor.vector(embd)
      let attnW = try cursor.matrix(rows: embd, cols: 3 * embd, kind: matrixKind)
      let attnB = try cursor.vector(3 * embd)
      let projW = try cursor.matrix(rows: embd, cols: embd, kind: matrixKind)
      let projB = try cursor.vector(embd)
      let ln2W = try cursor.vector(embd)
      let ln2B = try cursor.vector(embd)
      let fcW = try cursor.matrix(rows: embd, cols: 4 * embd, kind: matrixKind)
      let fcB = try cursor.vector(4 * embd)
      let fcProjW = try cursor.matrix(rows: 4 * embd, cols: embd, kind: matrixKind)
      let fcProjB = try cursor.vector(embd)
      layers.append(PKSMLayer(
        ln1W: ln1W, ln1B: ln1B, attnW: attnW, attnB: attnB,
        projW: projW, projB: projB, ln2W: ln2W, ln2B: ln2B,
        fcW: fcW, fcB: fcB, fcProjW: fcProjW, fcProjB: fcProjB
      ))
    }
    let lnfW = try cursor.vector(embd)
    let lnfB = try cursor.vector(embd)
    if selfNormalized {
      let value = try cursor.readF32()
      guard value.isFinite else { throw makeError("pksm: non-finite self-normalized logZ") }
      selfNormLogZ = value
    }
    guard cursor.offset == blob.count else {
      throw makeError("pksm: trailing bytes after tensors")
    }
    let config = PKSMConfig(
      version: isV3 ? 3 : (isV2 ? 2 : 1),
      vocabSize: vocab, layers: layerCount, heads: heads, embd: embd,
      context: context, flags: flags, selfNormLogZ: selfNormLogZ
    )
    return Parsed(
      config: config, ids: ids,
      tokenEmbedding: tokenEmbedding, positionEmbedding: positionEmbedding,
      layers: layers, lnfW: lnfW, lnfB: lnfB
    )
  }

  #if canImport(Accelerate)

    // MARK: - Accelerated scoring

    private func layerNormRowsAccelerated(
      _ x: UnsafePointer<Float>,
      _ out: UnsafeMutablePointer<Float>,
      rows: Int,
      dim: Int,
      weight: [Float],
      bias: [Float]
    ) {
      let invD = 1.0 / Double(dim)
      weight.withUnsafeBufferPointer { wb in
        bias.withUnsafeBufferPointer { bb in
          guard let wBase = wb.baseAddress, let bBase = bb.baseAddress else { return }
          for row in 0 ..< rows {
            let off = row * dim
            var mean = 0.0
            for i in 0 ..< dim {
              mean += Double(x[off + i])
            }
            mean *= invD
            var variance = 0.0
            for i in 0 ..< dim {
              let delta = Double(x[off + i]) - mean
              variance += delta * delta
            }
            variance *= invD
            let inv = 1.0 / sqrt(variance + pksmLnEps)
            for i in 0 ..< dim {
              out[off + i] = Float((Double(x[off + i]) - mean) * inv) * wBase[i] + bBase[i]
            }
          }
        }
      }
    }

    private func forwardHiddenAccelerated(_ tokens: [Int]) -> [Float] {
      let dim = config.embd
      let heads = config.heads
      let headDim = dim / heads
      let tokenCount = tokens.count
      let ffDim = 4 * dim
      let headScale = Float(sqrt(Double(headDim)))

      var h = [Float](repeating: 0, count: tokenCount * dim)
      for token in 0 ..< tokenCount {
        let id = tokens[token]
        let tokenBase = id * dim
        let posBase = token * dim
        let row = token * dim
        for j in 0 ..< dim {
          h[row + j] = tokenEmbedding[tokenBase + j] + positionEmbedding[posBase + j]
        }
      }
      var norm = [Float](repeating: 0, count: tokenCount * dim)
      var qkv = [Float](repeating: 0, count: tokenCount * 3 * dim)
      var attended = [Float](repeating: 0, count: tokenCount * dim)
      var h2 = [Float](repeating: 0, count: tokenCount * dim)
      var expanded = [Float](repeating: 0, count: tokenCount * ffDim)
      var ffScratch = [Float](repeating: 0, count: tokenCount * ffDim)
      var reduced = [Float](repeating: 0, count: tokenCount * dim)
      var next = [Float](repeating: 0, count: tokenCount * dim)
      var scores = [Float](repeating: 0, count: tokenCount)
      var result = [Float](repeating: 0, count: tokenCount * dim)

      for layer in layers {
        h.withUnsafeBufferPointer { hb in
          norm.withUnsafeMutableBufferPointer { nb in
            guard let hBase = hb.baseAddress, let nBase = nb.baseAddress else { return }
            layerNormRowsAccelerated(
              hBase, nBase, rows: tokenCount, dim: dim,
              weight: layer.ln1W, bias: layer.ln1B
            )
          }
        }
        ModelAccel.fillBias(tokenCount, 3 * dim, bias: layer.attnB, into: &qkv)
        norm.withUnsafeBufferPointer { aBuf in
          layer.attnW.withUnsafeBufferPointer { bBuf in
            qkv.withUnsafeMutableBufferPointer { cBuf in
              guard let aBase = aBuf.baseAddress, let bBase = bBuf.baseAddress,
                    let cBase = cBuf.baseAddress
              else { return }
              ModelAccel.sgemm(
                rows: tokenCount, cols: 3 * dim, inner: dim,
                a: aBase, lda: dim, b: bBase, ldb: 3 * dim,
                beta: 1, c: cBase, ldc: 3 * dim
              )
            }
          }
        }
        qkv.withUnsafeBufferPointer { qb in
          attended.withUnsafeMutableBufferPointer { ab in
            scores.withUnsafeMutableBufferPointer { sb in
              guard let qBase = qb.baseAddress, let aBase = ab.baseAddress,
                    let sBase = sb.baseAddress
              else { return }
              for token in 0 ..< tokenCount {
                let qkvRow = token * 3 * dim
                let outOff = token * dim
                for head in 0 ..< heads {
                  let off = head * headDim
                  let qOff = qkvRow + off
                  var best = -Float.infinity
                  for j in 0 ... token {
                    let keyBase = j * 3 * dim + dim + off
                    var dot: Float = 0
                    for z in 0 ..< headDim {
                      dot += qBase[qOff + z] * qBase[keyBase + z]
                    }
                    let score = dot / headScale
                    sBase[j] = score
                    if score > best { best = score }
                  }
                  var sum: Float = 0
                  for j in 0 ... token {
                    let value = expf(sBase[j] - best)
                    sBase[j] = value
                    sum += value
                  }
                  let invSum = 1 / sum
                  for z in 0 ..< headDim {
                    var acc: Float = 0
                    for j in 0 ... token {
                      acc += sBase[j] * invSum * qBase[j * 3 * dim + 2 * dim + off + z]
                    }
                    aBase[outOff + off + z] = acc
                  }
                }
              }
            }
          }
        }
        ModelAccel.fillBias(tokenCount, dim, bias: layer.projB, into: &h2)
        attended.withUnsafeBufferPointer { aBuf in
          layer.projW.withUnsafeBufferPointer { bBuf in
            h2.withUnsafeMutableBufferPointer { cBuf in
              guard let aBase = aBuf.baseAddress, let bBase = bBuf.baseAddress,
                    let cBase = cBuf.baseAddress
              else { return }
              ModelAccel.sgemm(
                rows: tokenCount, cols: dim, inner: dim,
                a: aBase, lda: dim, b: bBase, ldb: dim,
                beta: 1, c: cBase, ldc: dim
              )
            }
          }
        }
        for i in 0 ..< tokenCount * dim {
          h2[i] += h[i]
        }
        h2.withUnsafeBufferPointer { hb in
          norm.withUnsafeMutableBufferPointer { nb in
            guard let hBase = hb.baseAddress, let nBase = nb.baseAddress else { return }
            layerNormRowsAccelerated(
              hBase, nBase, rows: tokenCount, dim: dim,
              weight: layer.ln2W, bias: layer.ln2B
            )
          }
        }
        ModelAccel.fillBias(tokenCount, ffDim, bias: layer.fcB, into: &expanded)
        norm.withUnsafeBufferPointer { aBuf in
          layer.fcW.withUnsafeBufferPointer { bBuf in
            expanded.withUnsafeMutableBufferPointer { cBuf in
              guard let aBase = aBuf.baseAddress, let bBase = bBuf.baseAddress,
                    let cBase = cBuf.baseAddress
              else { return }
              ModelAccel.sgemm(
                rows: tokenCount, cols: ffDim, inner: dim,
                a: aBase, lda: dim, b: bBase, ldb: ffDim,
                beta: 1, c: cBase, ldc: ffDim
              )
            }
          }
        }
        expanded.withUnsafeMutableBufferPointer { ffBuf in
          ffScratch.withUnsafeMutableBufferPointer { scratchBuf in
            guard let ffBase = ffBuf.baseAddress, let sBase = scratchBuf.baseAddress else { return }
            ModelAccel.geluInPlace(ffBase, scratch: sBase, count: tokenCount * ffDim)
          }
        }
        ModelAccel.fillBias(tokenCount, dim, bias: layer.fcProjB, into: &reduced)
        expanded.withUnsafeBufferPointer { aBuf in
          layer.fcProjW.withUnsafeBufferPointer { bBuf in
            reduced.withUnsafeMutableBufferPointer { cBuf in
              guard let aBase = aBuf.baseAddress, let bBase = bBuf.baseAddress,
                    let cBase = cBuf.baseAddress
              else { return }
              ModelAccel.sgemm(
                rows: tokenCount, cols: dim, inner: ffDim,
                a: aBase, lda: ffDim, b: bBase, ldb: dim,
                beta: 1, c: cBase, ldc: dim
              )
            }
          }
        }
        for i in 0 ..< tokenCount * dim {
          next[i] = h2[i] + reduced[i]
        }
        swap(&h, &next)
      }

      h.withUnsafeBufferPointer { hb in
        result.withUnsafeMutableBufferPointer { rb in
          guard let hBase = hb.baseAddress, let rBase = rb.baseAddress else { return }
          layerNormRowsAccelerated(
            hBase, rBase, rows: tokenCount, dim: dim,
            weight: lnfW, bias: lnfB
          )
        }
      }
      return result
    }

    private static let prefixShareMinimumTokens = 32

    private struct PrefixCache {
      let tokenCount: Int
      let layerQKV: [[Float]]
      let finalHidden: [Float]
    }

    private func forwardPrefixCache(_ prefixInputTokens: [Int]) -> PrefixCache {
      let dim = config.embd
      let heads = config.heads
      let headDim = dim / heads
      let p = prefixInputTokens.count
      let ffDim = 4 * dim
      let headScale = Float(sqrt(Double(headDim)))

      var h = [Float](repeating: 0, count: p * dim)
      for token in 0 ..< p {
        let id = prefixInputTokens[token]
        let tokenBase = id * dim
        let posBase = token * dim
        let row = token * dim
        for j in 0 ..< dim {
          h[row + j] = tokenEmbedding[tokenBase + j] + positionEmbedding[posBase + j]
        }
      }
      var norm = [Float](repeating: 0, count: p * dim)
      var qkv = [Float](repeating: 0, count: p * 3 * dim)
      var attended = [Float](repeating: 0, count: p * dim)
      var h2 = [Float](repeating: 0, count: p * dim)
      var expanded = [Float](repeating: 0, count: p * ffDim)
      var ffScratch = [Float](repeating: 0, count: p * ffDim)
      var reduced = [Float](repeating: 0, count: p * dim)
      var next = [Float](repeating: 0, count: p * dim)
      var scores = [Float](repeating: 0, count: p)
      var layerQKV = [[Float]]()
      layerQKV.reserveCapacity(layers.count)

      for layer in layers {
        h.withUnsafeBufferPointer { hb in
          norm.withUnsafeMutableBufferPointer { nb in
            guard let hBase = hb.baseAddress, let nBase = nb.baseAddress else { return }
            layerNormRowsAccelerated(
              hBase, nBase, rows: p, dim: dim,
              weight: layer.ln1W, bias: layer.ln1B
            )
          }
        }
        ModelAccel.fillBias(p, 3 * dim, bias: layer.attnB, into: &qkv)
        norm.withUnsafeBufferPointer { aBuf in
          layer.attnW.withUnsafeBufferPointer { bBuf in
            qkv.withUnsafeMutableBufferPointer { cBuf in
              guard let aBase = aBuf.baseAddress, let bBase = bBuf.baseAddress,
                    let cBase = cBuf.baseAddress
              else { return }
              ModelAccel.sgemm(
                rows: p, cols: 3 * dim, inner: dim,
                a: aBase, lda: dim, b: bBase, ldb: 3 * dim,
                beta: 1, c: cBase, ldc: 3 * dim
              )
            }
          }
        }
        qkv.withUnsafeBufferPointer { qb in
          attended.withUnsafeMutableBufferPointer { ab in
            scores.withUnsafeMutableBufferPointer { sb in
              guard let qBase = qb.baseAddress, let aBase = ab.baseAddress,
                    let sBase = sb.baseAddress
              else { return }
              for token in 0 ..< p {
                let qkvRow = token * 3 * dim
                let outOff = token * dim
                for head in 0 ..< heads {
                  let off = head * headDim
                  let qOff = qkvRow + off
                  var best = -Float.infinity
                  for j in 0 ... token {
                    let keyBase = j * 3 * dim + dim + off
                    var dot: Float = 0
                    for z in 0 ..< headDim {
                      dot += qBase[qOff + z] * qBase[keyBase + z]
                    }
                    let score = dot / headScale
                    sBase[j] = score
                    if score > best { best = score }
                  }
                  var sum: Float = 0
                  for j in 0 ... token {
                    let value = expf(sBase[j] - best)
                    sBase[j] = value
                    sum += value
                  }
                  let invSum = 1 / sum
                  for z in 0 ..< headDim {
                    var acc: Float = 0
                    for j in 0 ... token {
                      acc += sBase[j] * invSum * qBase[j * 3 * dim + 2 * dim + off + z]
                    }
                    aBase[outOff + off + z] = acc
                  }
                }
              }
            }
          }
        }
        layerQKV.append(qkv)
        ModelAccel.fillBias(p, dim, bias: layer.projB, into: &h2)
        attended.withUnsafeBufferPointer { aBuf in
          layer.projW.withUnsafeBufferPointer { bBuf in
            h2.withUnsafeMutableBufferPointer { cBuf in
              guard let aBase = aBuf.baseAddress, let bBase = bBuf.baseAddress,
                    let cBase = cBuf.baseAddress
              else { return }
              ModelAccel.sgemm(
                rows: p, cols: dim, inner: dim,
                a: aBase, lda: dim, b: bBase, ldb: dim,
                beta: 1, c: cBase, ldc: dim
              )
            }
          }
        }
        for i in 0 ..< p * dim {
          h2[i] += h[i]
        }
        h2.withUnsafeBufferPointer { hb in
          norm.withUnsafeMutableBufferPointer { nb in
            guard let hBase = hb.baseAddress, let nBase = nb.baseAddress else { return }
            layerNormRowsAccelerated(
              hBase, nBase, rows: p, dim: dim,
              weight: layer.ln2W, bias: layer.ln2B
            )
          }
        }
        ModelAccel.fillBias(p, ffDim, bias: layer.fcB, into: &expanded)
        norm.withUnsafeBufferPointer { aBuf in
          layer.fcW.withUnsafeBufferPointer { bBuf in
            expanded.withUnsafeMutableBufferPointer { cBuf in
              guard let aBase = aBuf.baseAddress, let bBase = bBuf.baseAddress,
                    let cBase = cBuf.baseAddress
              else { return }
              ModelAccel.sgemm(
                rows: p, cols: ffDim, inner: dim,
                a: aBase, lda: dim, b: bBase, ldb: ffDim,
                beta: 1, c: cBase, ldc: ffDim
              )
            }
          }
        }
        expanded.withUnsafeMutableBufferPointer { ffBuf in
          ffScratch.withUnsafeMutableBufferPointer { scratchBuf in
            guard let ffBase = ffBuf.baseAddress, let sBase = scratchBuf.baseAddress else { return }
            ModelAccel.geluInPlace(ffBase, scratch: sBase, count: p * ffDim)
          }
        }
        ModelAccel.fillBias(p, dim, bias: layer.fcProjB, into: &reduced)
        expanded.withUnsafeBufferPointer { aBuf in
          layer.fcProjW.withUnsafeBufferPointer { bBuf in
            reduced.withUnsafeMutableBufferPointer { cBuf in
              guard let aBase = aBuf.baseAddress, let bBase = bBuf.baseAddress,
                    let cBase = cBuf.baseAddress
              else { return }
              ModelAccel.sgemm(
                rows: p, cols: dim, inner: ffDim,
                a: aBase, lda: ffDim, b: bBase, ldb: dim,
                beta: 1, c: cBase, ldc: dim
              )
            }
          }
        }
        for i in 0 ..< p * dim {
          next[i] = h2[i] + reduced[i]
        }
        swap(&h, &next)
      }

      var result = [Float](repeating: 0, count: p * dim)
      h.withUnsafeBufferPointer { hb in
        result.withUnsafeMutableBufferPointer { rb in
          guard let hBase = hb.baseAddress, let rBase = rb.baseAddress else { return }
          layerNormRowsAccelerated(
            hBase, rBase, rows: p, dim: dim,
            weight: lnfW, bias: lnfB
          )
        }
      }
      return PrefixCache(tokenCount: p, layerQKV: layerQKV, finalHidden: result)
    }

    private func forwardSuffixHidden(
      _ tokenIDs: [Int],
      absoluteStart: Int,
      prefix: PrefixCache
    )
      -> [Float] {
      let dim = config.embd
      let heads = config.heads
      let headDim = dim / heads
      let sCount = tokenIDs.count
      guard sCount > 0 else { return [] }
      let prefixCount = prefix.tokenCount
      let ffDim = 4 * dim
      let headScale = Float(sqrt(Double(headDim)))
      let maxScores = prefixCount + sCount

      var h = [Float](repeating: 0, count: sCount * dim)
      for token in 0 ..< sCount {
        let id = tokenIDs[token]
        let tokenBase = id * dim
        let posBase = (absoluteStart + token) * dim
        let row = token * dim
        for j in 0 ..< dim {
          h[row + j] = tokenEmbedding[tokenBase + j] + positionEmbedding[posBase + j]
        }
      }
      var norm = [Float](repeating: 0, count: sCount * dim)
      var qkv = [Float](repeating: 0, count: sCount * 3 * dim)
      var attended = [Float](repeating: 0, count: sCount * dim)
      var h2 = [Float](repeating: 0, count: sCount * dim)
      var expanded = [Float](repeating: 0, count: sCount * ffDim)
      var ffScratch = [Float](repeating: 0, count: sCount * ffDim)
      var reduced = [Float](repeating: 0, count: sCount * dim)
      var next = [Float](repeating: 0, count: sCount * dim)
      var scores = [Float](repeating: 0, count: maxScores)
      var result = [Float](repeating: 0, count: sCount * dim)

      for (layerIndex, layer) in layers.enumerated() {
        h.withUnsafeBufferPointer { hb in
          norm.withUnsafeMutableBufferPointer { nb in
            guard let hBase = hb.baseAddress, let nBase = nb.baseAddress else { return }
            layerNormRowsAccelerated(
              hBase, nBase, rows: sCount, dim: dim,
              weight: layer.ln1W, bias: layer.ln1B
            )
          }
        }
        ModelAccel.fillBias(sCount, 3 * dim, bias: layer.attnB, into: &qkv)
        norm.withUnsafeBufferPointer { aBuf in
          layer.attnW.withUnsafeBufferPointer { bBuf in
            qkv.withUnsafeMutableBufferPointer { cBuf in
              guard let aBase = aBuf.baseAddress, let bBase = bBuf.baseAddress,
                    let cBase = cBuf.baseAddress
              else { return }
              ModelAccel.sgemm(
                rows: sCount, cols: 3 * dim, inner: dim,
                a: aBase, lda: dim, b: bBase, ldb: 3 * dim,
                beta: 1, c: cBase, ldc: 3 * dim
              )
            }
          }
        }
        prefix.layerQKV[layerIndex].withUnsafeBufferPointer { pb in
          qkv.withUnsafeBufferPointer { qb in
            attended.withUnsafeMutableBufferPointer { ab in
              scores.withUnsafeMutableBufferPointer { sb in
                guard let pBase = pb.baseAddress, let qBase = qb.baseAddress,
                      let aBase = ab.baseAddress, let sBase = sb.baseAddress
                else { return }
                for token in 0 ..< sCount {
                  let qkvRow = token * 3 * dim
                  let outOff = token * dim
                  for head in 0 ..< heads {
                    let off = head * headDim
                    let qOff = qkvRow + off
                    var best = -Float.infinity
                    for j in 0 ..< prefixCount {
                      let keyBase = j * 3 * dim + dim + off
                      var dot: Float = 0
                      for z in 0 ..< headDim {
                        dot += qBase[qOff + z] * pBase[keyBase + z]
                      }
                      let score = dot / headScale
                      sBase[j] = score
                      if score > best { best = score }
                    }
                    for j in 0 ... token {
                      let keyBase = j * 3 * dim + dim + off
                      var dot: Float = 0
                      for z in 0 ..< headDim {
                        dot += qBase[qOff + z] * qBase[keyBase + z]
                      }
                      let score = dot / headScale
                      sBase[prefixCount + j] = score
                      if score > best { best = score }
                    }
                    var sum: Float = 0
                    for j in 0 ..< prefixCount {
                      let value = expf(sBase[j] - best)
                      sBase[j] = value
                      sum += value
                    }
                    for j in 0 ... token {
                      let value = expf(sBase[prefixCount + j] - best)
                      sBase[prefixCount + j] = value
                      sum += value
                    }
                    let invSum = 1 / sum
                    for z in 0 ..< headDim {
                      var acc: Float = 0
                      for j in 0 ..< prefixCount {
                        acc += sBase[j] * invSum * pBase[j * 3 * dim + 2 * dim + off + z]
                      }
                      for j in 0 ... token {
                        acc += sBase[prefixCount + j] * invSum * qBase[j * 3 * dim + 2 * dim + off + z]
                      }
                      aBase[outOff + off + z] = acc
                    }
                  }
                }
              }
            }
          }
        }
        ModelAccel.fillBias(sCount, dim, bias: layer.projB, into: &h2)
        attended.withUnsafeBufferPointer { aBuf in
          layer.projW.withUnsafeBufferPointer { bBuf in
            h2.withUnsafeMutableBufferPointer { cBuf in
              guard let aBase = aBuf.baseAddress, let bBase = bBuf.baseAddress,
                    let cBase = cBuf.baseAddress
              else { return }
              ModelAccel.sgemm(
                rows: sCount, cols: dim, inner: dim,
                a: aBase, lda: dim, b: bBase, ldb: dim,
                beta: 1, c: cBase, ldc: dim
              )
            }
          }
        }
        for i in 0 ..< sCount * dim {
          h2[i] += h[i]
        }
        h2.withUnsafeBufferPointer { hb in
          norm.withUnsafeMutableBufferPointer { nb in
            guard let hBase = hb.baseAddress, let nBase = nb.baseAddress else { return }
            layerNormRowsAccelerated(
              hBase, nBase, rows: sCount, dim: dim,
              weight: layer.ln2W, bias: layer.ln2B
            )
          }
        }
        ModelAccel.fillBias(sCount, ffDim, bias: layer.fcB, into: &expanded)
        norm.withUnsafeBufferPointer { aBuf in
          layer.fcW.withUnsafeBufferPointer { bBuf in
            expanded.withUnsafeMutableBufferPointer { cBuf in
              guard let aBase = aBuf.baseAddress, let bBase = bBuf.baseAddress,
                    let cBase = cBuf.baseAddress
              else { return }
              ModelAccel.sgemm(
                rows: sCount, cols: ffDim, inner: dim,
                a: aBase, lda: dim, b: bBase, ldb: ffDim,
                beta: 1, c: cBase, ldc: ffDim
              )
            }
          }
        }
        expanded.withUnsafeMutableBufferPointer { ffBuf in
          ffScratch.withUnsafeMutableBufferPointer { scratchBuf in
            guard let ffBase = ffBuf.baseAddress, let sBase = scratchBuf.baseAddress else { return }
            ModelAccel.geluInPlace(ffBase, scratch: sBase, count: sCount * ffDim)
          }
        }
        ModelAccel.fillBias(sCount, dim, bias: layer.fcProjB, into: &reduced)
        expanded.withUnsafeBufferPointer { aBuf in
          layer.fcProjW.withUnsafeBufferPointer { bBuf in
            reduced.withUnsafeMutableBufferPointer { cBuf in
              guard let aBase = aBuf.baseAddress, let bBase = bBuf.baseAddress,
                    let cBase = cBuf.baseAddress
              else { return }
              ModelAccel.sgemm(
                rows: sCount, cols: dim, inner: ffDim,
                a: aBase, lda: ffDim, b: bBase, ldb: dim,
                beta: 1, c: cBase, ldc: dim
              )
            }
          }
        }
        for i in 0 ..< sCount * dim {
          next[i] = h2[i] + reduced[i]
        }
        swap(&h, &next)
      }

      h.withUnsafeBufferPointer { hb in
        result.withUnsafeMutableBufferPointer { rb in
          guard let hBase = hb.baseAddress, let rBase = rb.baseAddress else { return }
          layerNormRowsAccelerated(
            hBase, rBase, rows: sCount, dim: dim,
            weight: lnfW, bias: lnfB
          )
        }
      }
      return result
    }

    private func scoreAccelerated(context: String, candidates: [String]) throws -> [Double] {
      if candidates.isEmpty { return [] }
      let longest = candidates.map(\.unicodeScalars.count).max() ?? 0
      if longest > config.context - 1 {
        throw makeError("pksm: candidate too long: \(longest) exceeds context \(config.context)")
      }
      let prefix = contextTokens(for: context, longestCandidateLength: longest)
      if prefix.count > max(0, config.context - 1 - longest) {
        throw makeError("pksm: context prefix overflow")
      }
      let dim = config.embd
      let vocab = config.vocabSize
      let selfNorm = config.isSelfNormalized
      var candidateTokensList = [[Int]]()
      candidateTokensList.reserveCapacity(candidates.count)
      var nonEmptyCount = 0
      for candidate in candidates {
        if candidate.isEmpty {
          candidateTokensList.append([])
          continue
        }
        let candidateTokens = candidate.unicodeScalars.map { scalar in
          ids[scalar] ?? pksmUnkID
        }
        if prefix.count + candidateTokens.count > config.context - 1 {
          throw makeError("pksm: sequence too long for context \(config.context)")
        }
        candidateTokensList.append(candidateTokens)
        nonEmptyCount += 1
      }
      var out = [Double](repeating: 0, count: candidates.count)
      var scratch = [Float](repeating: 0, count: vocab)

      if prefix.count >= Self.prefixShareMinimumTokens, nonEmptyCount >= 2 {
        let prefixInputTokens = [pksmClsID] + prefix
        let cache = forwardPrefixCache(prefixInputTokens)
        let pin = cache.tokenCount
        let boundaryRowIndex = pin - 1
        if selfNorm {
          let normLogZ = Double(config.selfNormLogZ)
          let prefixConstant: Double
          let prefixHidden = cache.finalHidden
          let prefixTokenCount = prefix.count
          prefixConstant = tokenEmbedding.withUnsafeBufferPointer { eb -> Double in
            prefixHidden.withUnsafeBufferPointer { hb -> Double in
              guard let eBase = eb.baseAddress, let hBase = hb.baseAddress else { return 0 }
              var sum = 0.0
              for position in 0 ..< prefixTokenCount {
                let target = prefix[position]
                let hiddenBase = position * dim
                let weightBase = target * dim
                var dot = 0.0
                for j in 0 ..< dim {
                  dot += Double(hBase[hiddenBase + j]) * Double(eBase[weightBase + j])
                }
                sum += (dot - normLogZ) / pksmLn10
              }
              return sum
            }
          }
          for (index, candidateTokens) in candidateTokensList.enumerated() {
            if candidateTokens.isEmpty { continue }
            let boundaryTarget = candidateTokens[0]
            let boundaryDot = tokenEmbedding.withUnsafeBufferPointer { eb -> Double in
              prefixHidden.withUnsafeBufferPointer { hb -> Double in
                guard let eBase = eb.baseAddress, let hBase = hb.baseAddress else { return 0 }
                let hiddenBase = boundaryRowIndex * dim
                let weightBase = boundaryTarget * dim
                var dot = 0.0
                for j in 0 ..< dim {
                  dot += Double(hBase[hiddenBase + j]) * Double(eBase[weightBase + j])
                }
                return dot
              }
            }
            var total = prefixConstant + (boundaryDot - normLogZ) / pksmLn10
            let suffixHidden = forwardSuffixHidden(
              candidateTokens, absoluteStart: pin, prefix: cache
            )
            let suffixCount = candidateTokens.count
            tokenEmbedding.withUnsafeBufferPointer { eb in
              suffixHidden.withUnsafeBufferPointer { hb in
                guard let eBase = eb.baseAddress, let hBase = hb.baseAddress else { return }
                for position in 0 ..< suffixCount {
                  let target = position < suffixCount - 1
                    ? candidateTokens[position + 1]
                    : pksmSepID
                  let hiddenBase = position * dim
                  let weightBase = target * dim
                  var dot = 0.0
                  for j in 0 ..< dim {
                    dot += Double(hBase[hiddenBase + j]) * Double(eBase[weightBase + j])
                  }
                  total += (dot - normLogZ) / pksmLn10
                }
              }
            }
            guard total.isFinite else { throw makeError("pksm: non-finite score") }
            out[index] = total
          }
        } else {
          var prefixLogits = [Float](repeating: 0, count: pin * vocab)
          do {
            prefixLogits.withUnsafeMutableBufferPointer { lb in
              cache.finalHidden.withUnsafeBufferPointer { hb in
                tokenEmbedding.withUnsafeBufferPointer { eb in
                  guard let lBase = lb.baseAddress, let hBase = hb.baseAddress,
                        let eBase = eb.baseAddress
                  else { return }
                  ModelAccel.sgemm(
                    rows: pin, cols: vocab, inner: dim,
                    a: hBase, lda: dim, b: eBase, ldb: dim,
                    beta: 0, c: lBase, ldc: vocab,
                    transB: true
                  )
                }
              }
            }
          }
          let prefixTokenCount = prefix.count
          var prefixConstant = 0.0
          prefixLogits.withUnsafeBufferPointer { lb in
            scratch.withUnsafeMutableBufferPointer { sb in
              guard let lBase = lb.baseAddress, let sBase = sb.baseAddress else { return }
              for position in 0 ..< prefixTokenCount {
                let row = lBase.advanced(by: position * vocab)
                let target = prefix[position]
                let logZ = ModelAccel.logSumExp(row: row, count: vocab, scratch: sBase)
                prefixConstant += (Double(row[target]) - logZ) / pksmLn10
              }
            }
          }
          let boundaryRow = Array(
            prefixLogits[(boundaryRowIndex * vocab) ..< (boundaryRowIndex * vocab + vocab)]
          )
          let boundaryLogZ = boundaryRow.withUnsafeBufferPointer { rb in
            scratch.withUnsafeMutableBufferPointer { sb -> Double in
              guard let rBase = rb.baseAddress, let sBase = sb.baseAddress else { return 0 }
              return ModelAccel.logSumExp(row: rBase, count: vocab, scratch: sBase)
            }
          }
          for (index, candidateTokens) in candidateTokensList.enumerated() {
            if candidateTokens.isEmpty { continue }
            let boundaryDot = Double(boundaryRow[candidateTokens[0]])
            var total = prefixConstant + (boundaryDot - boundaryLogZ) / pksmLn10
            let suffixCount = candidateTokens.count
            let suffixHidden = forwardSuffixHidden(
              candidateTokens, absoluteStart: pin, prefix: cache
            )
            var suffixLogits = [Float](repeating: 0, count: suffixCount * vocab)
            suffixLogits.withUnsafeMutableBufferPointer { lb in
              suffixHidden.withUnsafeBufferPointer { hb in
                tokenEmbedding.withUnsafeBufferPointer { eb in
                  guard let lBase = lb.baseAddress, let hBase = hb.baseAddress,
                        let eBase = eb.baseAddress
                  else { return }
                  ModelAccel.sgemm(
                    rows: suffixCount, cols: vocab, inner: dim,
                    a: hBase, lda: dim, b: eBase, ldb: dim,
                    beta: 0, c: lBase, ldc: vocab,
                    transB: true
                  )
                }
              }
            }
            suffixLogits.withUnsafeBufferPointer { lb in
              scratch.withUnsafeMutableBufferPointer { sb in
                guard let lBase = lb.baseAddress, let sBase = sb.baseAddress else { return }
                for position in 0 ..< suffixCount {
                  let target = position < suffixCount - 1
                    ? candidateTokens[position + 1]
                    : pksmSepID
                  let row = lBase.advanced(by: position * vocab)
                  let logZ = ModelAccel.logSumExp(row: row, count: vocab, scratch: sBase)
                  total += (Double(row[target]) - logZ) / pksmLn10
                }
              }
            }
            guard total.isFinite else { throw makeError("pksm: non-finite score") }
            out[index] = total
          }
        }
        return out
      }

      for (index, candidateTokens) in candidateTokensList.enumerated() {
        if candidateTokens.isEmpty {
          out[index] = 0
          continue
        }
        let targets = prefix + candidateTokens
        let input = [pksmClsID] + targets
        let hidden = forwardHiddenAccelerated(input)
        var total = 0.0
        let positions = targets.count + 1
        if selfNorm {
          let normLogZ = Double(config.selfNormLogZ)
          tokenEmbedding.withUnsafeBufferPointer { eb in
            hidden.withUnsafeBufferPointer { hb in
              guard let eBase = eb.baseAddress, let hBase = hb.baseAddress else { return }
              for position in 0 ..< positions {
                let target = position < targets.count ? targets[position] : pksmSepID
                let hiddenBase = position * dim
                let weightBase = target * dim
                var dot = 0.0
                for j in 0 ..< dim {
                  dot += Double(hBase[hiddenBase + j]) * Double(eBase[weightBase + j])
                }
                total += (dot - normLogZ) / pksmLn10
              }
            }
          }
        } else {
          var logits = [Float](repeating: 0, count: positions * vocab)
          hidden.withUnsafeBufferPointer { hb in
            tokenEmbedding.withUnsafeBufferPointer { eb in
              logits.withUnsafeMutableBufferPointer { lb in
                guard let hBase = hb.baseAddress, let eBase = eb.baseAddress,
                      let lBase = lb.baseAddress
                else { return }
                ModelAccel.sgemm(
                  rows: positions, cols: vocab, inner: dim,
                  a: hBase, lda: dim, b: eBase, ldb: dim,
                  beta: 0, c: lBase, ldc: vocab,
                  transB: true
                )
              }
            }
          }
          logits.withUnsafeBufferPointer { lb in
            scratch.withUnsafeMutableBufferPointer { sb in
              guard let lBase = lb.baseAddress, let sBase = sb.baseAddress else { return }
              for position in 0 ..< positions {
                let target = position < targets.count ? targets[position] : pksmSepID
                let row = lBase.advanced(by: position * vocab)
                let dot = Double(row[target])
                let logZ = ModelAccel.logSumExp(row: row, count: vocab, scratch: sBase)
                total += (dot - logZ) / pksmLn10
              }
            }
          }
        }
        guard total.isFinite else { throw makeError("pksm: non-finite score") }
        out[index] = total
      }
      return out
    }
  #endif

  private func layerNorm(
    _ x: [Double], offset: Int, weight: [Float], bias: [Float], dim: Int
  )
    -> [Double] {
    var mean = 0.0
    for i in 0 ..< dim {
      mean += x[offset + i]
    }
    mean /= Double(dim)
    var variance = 0.0
    for i in 0 ..< dim {
      let delta = x[offset + i] - mean
      variance += delta * delta
    }
    variance /= Double(dim)
    let inv = 1.0 / sqrt(variance + pksmLnEps)
    var out = [Double](repeating: 0, count: dim)
    for i in 0 ..< dim {
      out[i] = (x[offset + i] - mean) * inv * Double(weight[i]) + Double(bias[i])
    }
    return out
  }

  private func affine(
    _ x: [Double], offset: Int, weight: [Float], bias: [Float], inDim: Int, outDim: Int
  )
    -> [Double] {
    var out = [Double](repeating: 0, count: outDim)
    for j in 0 ..< outDim {
      out[j] = Double(bias[j])
    }
    for i in 0 ..< inDim {
      let xi = x[offset + i]
      if xi == 0 { continue }
      let row = i * outDim
      for j in 0 ..< outDim {
        out[j] += xi * Double(weight[row + j])
      }
    }
    return out
  }

  private func gelu(_ value: Double) -> Double {
    0.5 * value * (1.0 + tanh(pksmGeluSqrt2OverPi * (value + pksmGeluCoeff * value * value * value)))
  }

  private func forwardHidden(_ tokens: [Int]) -> [Double] {
    let dim = config.embd
    let heads = config.heads
    let headDim = dim / heads
    let tokenCount = tokens.count
    let ffDim = 4 * dim
    let headScale = sqrt(Double(headDim))

    var h = [Double](repeating: 0, count: tokenCount * dim)
    for token in 0 ..< tokenCount {
      let id = tokens[token]
      let tokenBase = id * dim
      let posBase = token * dim
      let row = token * dim
      for j in 0 ..< dim {
        h[row + j] = Double(tokenEmbedding[tokenBase + j])
          + Double(positionEmbedding[posBase + j])
      }
    }

    for layer in layers {
      var qkv = [Double](repeating: 0, count: tokenCount * 3 * dim)
      for token in 0 ..< tokenCount {
        let normalized = layerNorm(
          h, offset: token * dim, weight: layer.ln1W, bias: layer.ln1B, dim: dim
        )
        let values = affine(
          normalized, offset: 0, weight: layer.attnW, bias: layer.attnB,
          inDim: dim, outDim: 3 * dim
        )
        let base = token * 3 * dim
        for j in 0 ..< (3 * dim) {
          qkv[base + j] = values[j]
        }
      }
      var attended = [Double](repeating: 0, count: tokenCount * dim)
      for token in 0 ..< tokenCount {
        let qkvRow = token * 3 * dim
        for head in 0 ..< heads {
          let off = head * headDim
          var scores = [Double](repeating: 0, count: token + 1)
          var best = -Double.infinity
          for j in 0 ... token {
            let keyBase = j * 3 * dim + dim + off
            var dot = 0.0
            for z in 0 ..< headDim {
              dot += qkv[qkvRow + off + z] * qkv[keyBase + z]
            }
            let score = dot / headScale
            scores[j] = score
            if score > best { best = score }
          }
          var sum = 0.0
          for j in 0 ... token {
            let value = exp(scores[j] - best)
            scores[j] = value
            sum += value
          }
          for z in 0 ..< headDim {
            var acc = 0.0
            for j in 0 ... token {
              let valueBase = j * 3 * dim + 2 * dim + off + z
              acc += (scores[j] / sum) * qkv[valueBase]
            }
            attended[token * dim + off + z] = acc
          }
        }
      }
      var next = [Double](repeating: 0, count: tokenCount * dim)
      for token in 0 ..< tokenCount {
        let projected = affine(
          attended, offset: token * dim, weight: layer.projW, bias: layer.projB,
          inDim: dim, outDim: dim
        )
        var h2 = [Double](repeating: 0, count: dim)
        for j in 0 ..< dim {
          h2[j] = h[token * dim + j] + projected[j]
        }
        let normalized = layerNorm(h2, offset: 0, weight: layer.ln2W, bias: layer.ln2B, dim: dim)
        var expanded = affine(
          normalized, offset: 0, weight: layer.fcW, bias: layer.fcB,
          inDim: dim, outDim: ffDim
        )
        for j in 0 ..< ffDim {
          expanded[j] = gelu(expanded[j])
        }
        let reduced = affine(
          expanded, offset: 0, weight: layer.fcProjW, bias: layer.fcProjB,
          inDim: ffDim, outDim: dim
        )
        for j in 0 ..< dim {
          next[token * dim + j] = h2[j] + reduced[j]
        }
      }
      h = next
    }

    var result = [Double](repeating: 0, count: tokenCount * dim)
    for token in 0 ..< tokenCount {
      let normalized = layerNorm(
        h, offset: token * dim, weight: lnfW, bias: lnfB, dim: dim
      )
      for j in 0 ..< dim {
        result[token * dim + j] = normalized[j]
      }
    }
    return result
  }

  private func dotHiddenTarget(_ hidden: [Double], position: Int, target: Int) -> Double {
    let dim = config.embd
    let base = position * dim
    let weightBase = target * dim
    var total = 0.0
    for j in 0 ..< dim {
      total += hidden[base + j] * Double(tokenEmbedding[weightBase + j])
    }
    return total
  }

  private func logSumExpLogits(_ hidden: [Double], position: Int) -> Double {
    let dim = config.embd
    let vocab = config.vocabSize
    let base = position * dim
    var maximum = -Double.infinity
    var logits = [Double](repeating: 0, count: vocab)
    for token in 0 ..< vocab {
      let weightBase = token * dim
      var sum = 0.0
      for j in 0 ..< dim {
        sum += hidden[base + j] * Double(tokenEmbedding[weightBase + j])
      }
      logits[token] = sum
      if sum > maximum { maximum = sum }
    }
    var scale = 0.0
    for value in logits {
      scale += exp(value - maximum)
    }
    return maximum + log(scale)
  }
}
