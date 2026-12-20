// (c) 2026 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Dispatch
import Foundation

// MARK: - SJTLConfig

/// Parsed SJTL header fields in host byte order.
public struct SJTLConfig: Equatable, Sendable {
  public var version: Int
  public var weightType: Int // 0 = f32, 1 = int8
  public var layers: Int
  public var heads: Int
  public var dim: Int
  public var ctx: Int
  public var vocabSize: Int
  public var flags: Int
  public var hasBoundary: Bool
  public var boundaryK: Int
  public var leftLen: Int // 0 when the version does not declare one

  public var chatAlpha: Double
  public var chatTau: Double
  public var chatDelta: Double
  public var formalAlpha: Double
  public var formalTau: Double
  public var formalDelta: Double
  public var hasLevels: Bool
  public var levels: [Double]

  public var ngramSHA: [UInt8]
  public var knSHA: [UInt8]
  public var hasKnSHA: Bool
}

private let sjtlUnkID = 1
private let sjtlBosID = 2
private let sjtlSepScalar = Unicode.Scalar(0)!
private let sjtlSentinel = "^"
private let sjtlLnEps = 1e-5
private let sjtlMaxFile = 64 << 20
private let sjtlMaxLayers = 64
private let sjtlMaxD = 2_048
private let sjtlMaxCtx = 1_024
private let sjtlMaxVocab = 65_536
private let sjtlLn10 = log(10.0)

@inline(__always)
private func sjtlReadU32(_ b: [UInt8], _ off: Int) -> UInt32 {
  UInt32(b[off])
    | (UInt32(b[off + 1]) << 8)
    | (UInt32(b[off + 2]) << 16)
    | (UInt32(b[off + 3]) << 24)
}

@inline(__always)
private func sjtlReadU64(_ b: [UInt8], _ off: Int) -> UInt64 {
  UInt64(sjtlReadU32(b, off)) | (UInt64(sjtlReadU32(b, off + 4)) << 32)
}

@inline(__always)
private func sjtlReadF64(_ b: [UInt8], _ off: Int) -> Double {
  Double(bitPattern: sjtlReadU64(b, off))
}

private func sjtlValidParams(_ alpha: Double, _ tau: Double, _ delta: Double) -> Bool {
  alpha.isFinite && !tau.isNaN && delta >= 0 && delta <= 1_000
}

private func sjtlHeaderSize(_ version: Int) -> Int {
  switch version {
  case 1: return 100
  case 2: return 116
  case 3: return 212
  case 4: return 244
  case 5: return 248
  case 6: return 256
  default: return 0
  }
}

private func sjtlMagicBytes(_ version: Int) -> [UInt8] {
  var out = Array("SJTL".utf8)
  let digits = Array(String(version).utf8)
  let padding = max(0, 4 - digits.count)
  out.append(contentsOf: [UInt8](repeating: UInt8(ascii: "0"), count: padding))
  out.append(contentsOf: digits)
  return out
}

private func sjtlIsHan(_ scalar: Unicode.Scalar) -> Bool {
  let v = scalar.value
  return (v >= 0x3400 && v <= 0x4DBF)
    || (v >= 0x4E00 && v <= 0x9FFF)
    || (v >= 0xF900 && v <= 0xFAFF)
    || (v >= 0x20000 && v <= 0x2A6DF)
    || (v >= 0x2A700 && v <= 0x2EBEF)
    || (v >= 0x30000 && v <= 0x3134F)
    || (v >= 0x2F800 && v <= 0x2FA1F)
    || v == 0x3007
}

private func sjtlGelu(_ x: Double) -> Double {
  0.5 * x * (1.0 + tanh(0.7978845608028654 * (x + 0.044715 * x * x * x)))
}

private func sjtlLayerNormInto(
  _ out: inout [Double], _ outOff: Int,
  _ x: [Double], _ xOff: Int,
  _ g: [Float], _ b: [Float], _ d: Int
) {
  var mean = 0.0
  for i in 0 ..< d {
    mean += x[xOff + i]
  }
  mean /= Double(d)
  var vr = 0.0
  for i in 0 ..< d {
    let dv = x[xOff + i] - mean
    vr += dv * dv
  }
  vr /= Double(d)
  let inv = 1.0 / sqrt(vr + sjtlLnEps)
  for i in 0 ..< d {
    out[outOff + i] = (x[xOff + i] - mean) * inv * Double(g[i]) + Double(b[i])
  }
}

private func sjtlAffineInto(
  _ out: inout [Double], _ outOff: Int,
  _ x: [Double], _ xOff: Int,
  _ w: [Float], _ b: [Float],
  _ inDim: Int, _ outDim: Int
) {
  for j in 0 ..< outDim {
    out[outOff + j] = Double(b[j])
  }
  for i in 0 ..< inDim {
    let xi = x[xOff + i]
    if xi == 0 {
      continue
    }
    let row = i * outDim
    for j in 0 ..< outDim {
      out[outOff + j] += xi * Double(w[row + j])
    }
  }
}

private func sjtlLayerNormPtr(
  _ out: UnsafeMutablePointer<Double>, _ outOff: Int,
  _ x: UnsafePointer<Double>, _ xOff: Int,
  _ g: [Float], _ b: [Float], _ d: Int
) {
  var mean = 0.0
  for i in 0 ..< d {
    mean += x[xOff + i]
  }
  mean /= Double(d)
  var vr = 0.0
  for i in 0 ..< d {
    let dv = x[xOff + i] - mean
    vr += dv * dv
  }
  vr /= Double(d)
  let inv = 1.0 / sqrt(vr + sjtlLnEps)
  for i in 0 ..< d {
    out[outOff + i] = (x[xOff + i] - mean) * inv * Double(g[i]) + Double(b[i])
  }
}

private func sjtlAffinePtr(
  _ out: UnsafeMutablePointer<Double>, _ outOff: Int,
  _ x: UnsafePointer<Double>, _ xOff: Int,
  _ w: [Float], _ b: [Float],
  _ inDim: Int, _ outDim: Int
) {
  for j in 0 ..< outDim {
    out[outOff + j] = Double(b[j])
  }
  for i in 0 ..< inDim {
    let xi = x[xOff + i]
    if xi == 0 {
      continue
    }
    let row = i * outDim
    for j in 0 ..< outDim {
      out[outOff + j] += xi * Double(w[row + j])
    }
  }
}

// MARK: - SJTLCursor

private struct SJTLCursor {
  let b: [UInt8]
  var at: Int
  let isInt8: Bool

  mutating func f32s(_ n: Int) throws -> [Float] {
    if n < 0 || at < 0 || at > b.count || n > (b.count - at) / 4 {
      throw makeError("sjtl: tensor data out of range")
    }
    var out = [Float](repeating: 0, count: n)
    for i in 0 ..< n {
      let bits = sjtlReadU32(b, at + 4 * i)
      let v = Float(bitPattern: bits)
      if !v.isFinite {
        throw makeError("sjtl: non-finite tensor value")
      }
      out[i] = v
    }
    at += 4 * n
    return out
  }

  mutating func scales(_ rows: Int) throws -> [Float] {
    let s = try f32s(rows)
    for v in s {
      let p = Float(128.0) * v
      if !p.isFinite {
        throw makeError("sjtl: int8 scale overflows")
      }
    }
    return s
  }

  mutating func matrix(_ rows: Int, _ cols: Int) throws -> [Float] {
    if rows < 0 || cols < 0 || (cols != 0 && rows > (1 << 30) / cols) {
      throw makeError("sjtl: matrix shape overflow")
    }
    let n = rows * cols
    if !isInt8 {
      return try f32s(n)
    }
    if n < 0 || at < 0 || at > b.count || n > b.count - at {
      throw makeError("sjtl: int8 tensor data out of range")
    }
    let qStart = at
    at += n
    let sc = try scales(rows)
    var out = [Float](repeating: 0, count: n)
    for r in 0 ..< rows {
      let s = sc[r]
      let base = r * cols
      for col in 0 ..< cols {
        let q = Int8(bitPattern: b[qStart + base + col])
        let v = Float(q) * s
        if !v.isFinite {
          throw makeError("sjtl: non-finite int8 tensor value")
        }
        out[base + col] = v
      }
    }
    return out
  }
}

// MARK: - SJTLLayer

private struct SJTLLayer {
  let ln1W: [Float]
  let ln1B: [Float]
  let qkvW: [Float]
  let qkvB: [Float]
  let projW: [Float]
  let projB: [Float]
  let ln2W: [Float]
  let ln2B: [Float]
  let fc1W: [Float]
  let fc1B: [Float]
  let fc2W: [Float]
  let fc2B: [Float]
}

// MARK: - SJTLModel

/// Reader and forward pass for Bopomola's SJTL model files (SJTL0001 through
/// SJTL0006). Scores are returned in log10 probability units.
public final class SJTLModel: ModelScorer {
  // MARK: Lifecycle

  public init(data: Data) throws {
    let parsed = try Self.parse(data)
    self.config = parsed.config
    self.ids = parsed.ids
    self.sepID = parsed.sepID
    self.emb = parsed.emb
    self.pos = parsed.pos
    self.lnfW = parsed.lnfW
    self.lnfB = parsed.lnfB
    self.layers = parsed.layers
  }

  // MARK: Public

  public typealias Config = SJTLConfig

  public let config: SJTLConfig

  /// Returns the context key a stretch is scored with in Bopomola's engine:
  /// the last L characters for SJTL0005+, otherwise context_key.
  public func keyFor(_ text: String) -> String {
    if config.leftLen > 0 {
      return lastRunes(text, config.leftLen)
    }
    return contextKey(text)
  }

  /// Builds the key for a candidate pool whose longest candidate has n
  /// characters. Only SJTL0006 with the boundary flag uses n.
  public func keyForLen(_ text: String, length n: Int) -> String {
    if !config.hasBoundary || config.leftLen <= 0 {
      return keyFor(text)
    }
    let raw = Array(lastRunes(text, config.leftLen).unicodeScalars)
    let keep = config.ctx - 1 - n
    func fit(_ t: [Unicode.Scalar]) -> [Unicode.Scalar] {
      if keep <= 0 {
        return []
      }
      var t = t
      if t.count > keep {
        t = Array(t[(t.count - keep)...])
      }
      if !t.isEmpty, t[0].value == 0 {
        t.removeFirst()
      }
      return t
    }
    var long = [Unicode.Scalar]()
    long.reserveCapacity(raw.count * 2)
    for c in raw {
      if sjtlIsHan(c) {
        long.append(c)
      } else if let last = long.last, last.value != 0 {
        long.append(sjtlSepScalar)
      }
    }
    long = fit(long)
    var han = 0
    for c in long where c.value != 0 {
      han += 1
    }
    if han >= config.boundaryK {
      return String(String.UnicodeScalarView(long))
    }
    var ship = contextKey(String(String.UnicodeScalarView(raw)))
    if ship == sjtlSentinel {
      ship = ""
    }
    return String(String.UnicodeScalarView(fit(Array(ship.unicodeScalars))))
  }

  /// Returns log10 P(candidate | key) summed over candidate characters.
  public func ll(key: String, candidate: String) throws -> Double {
    let scores = try llMany(key: key, candidates: [candidate])
    return scores[0]
  }

  /// Returns log10 P(candidate | key) for each candidate.
  public func llMany(key: String, candidates: [String]) throws -> [Double] {
    var out = [Double](repeating: 0, count: candidates.count)
    if candidates.isEmpty {
      return out
    }
    let cfg = config
    let keyScalars = Array(key.unicodeScalars)
    var logits = [Double](repeating: 0, count: cfg.vocabSize)
    for (index, candidate) in candidates.enumerated() {
      let cand = Array(candidate.unicodeScalars)
      if cand.isEmpty {
        continue
      }
      if cand.count > cfg.ctx - 1 {
        throw makeError("sjtl: candidate too long: \(cand.count) characters does not fit ctx \(cfg.ctx)")
      }
      let keep = cfg.ctx - 1 - cand.count
      let kr: [Unicode.Scalar]
      if keyScalars.count > keep {
        kr = Array(keyScalars[(keyScalars.count - keep)...])
      } else {
        kr = keyScalars
      }
      var seq = [Int]()
      seq.reserveCapacity(1 + kr.count + cand.count)
      seq.append(sjtlBosID)
      for r in kr {
        seq.append(encodeKeyRune(r))
      }
      let base = seq.count
      for r in cand {
        seq.append(encodeID(r))
      }
      let hidden = forwardHidden(seq)
      var total = 0.0
      for j in 0 ..< cand.count {
        let tok = base - 1 + j
        total += logProb10(
          hidden: hidden,
          hiddenOff: tok * cfg.dim,
          target: seq[base + j],
          logits: &logits
        )
      }
      out[index] = total
    }
    return out
  }

  public func score(context: String, readingChain: [String], candidates: [String]) throws -> [Double] {
    var maxLen = 0
    for c in candidates {
      let n = c.unicodeScalars.count
      if n > maxLen {
        maxLen = n
      }
    }
    let key = keyForLen(context, length: maxLen)
    return try llMany(key: key, candidates: candidates)
  }

  // MARK: Private

  private struct Parsed {
    let config: SJTLConfig
    let ids: [Unicode.Scalar: Int]
    let sepID: Int
    let emb: [Float]
    let pos: [Float]
    let lnfW: [Float]
    let lnfB: [Float]
    let layers: [SJTLLayer]
  }

  private let ids: [Unicode.Scalar: Int]
  private let sepID: Int
  private let emb: [Float]
  private let pos: [Float]
  private let lnfW: [Float]
  private let lnfB: [Float]
  private let layers: [SJTLLayer]

  // MARK: - Parsing

  private static func parse(_ data: Data) throws -> Parsed {
    let blob = [UInt8](data)
    if blob.isEmpty || blob.count > sjtlMaxFile {
      throw makeError("sjtl: file is empty or too large")
    }
    if blob.count < 12 {
      throw makeError("sjtl: file is too short")
    }
    let version = Int(sjtlReadU32(blob, 8))
    let header = sjtlHeaderSize(version)
    if header == 0 {
      throw makeError("sjtl: unsupported magic/version")
    }
    let expectedMagic = sjtlMagicBytes(version)
    for i in 0 ..< 8 where blob[i] != expectedMagic[i] {
      throw makeError("sjtl: unsupported magic/version")
    }
    if blob.count < header {
      throw makeError("sjtl: truncated header")
    }

    let wtype = Int(sjtlReadU32(blob, 12))
    let nLayer = Int(sjtlReadU32(blob, 16))
    let nHead = Int(sjtlReadU32(blob, 20))
    let d = Int(sjtlReadU32(blob, 24))
    let ctx = Int(sjtlReadU32(blob, 28))
    let vocab = Int(sjtlReadU32(blob, 32))
    if wtype != 0 && wtype != 1 {
      throw makeError("sjtl: unsupported weight type \(wtype)")
    }
    if nLayer == 0 || nHead == 0 || d == 0 || d % nHead != 0 || ctx < 2 || vocab < 3 {
      throw makeError("sjtl: invalid model dimensions")
    }
    if nLayer > sjtlMaxLayers || d > sjtlMaxD || ctx > sjtlMaxCtx || vocab > sjtlMaxVocab {
      throw makeError("sjtl: model dimensions exceed limits")
    }

    let chatAlpha = sjtlReadF64(blob, 36)
    let chatTau = sjtlReadF64(blob, 44)
    let formalAlpha = sjtlReadF64(blob, 52)
    let formalTau = sjtlReadF64(blob, 60)
    var chatDelta = 0.0
    var formalDelta = 0.0
    if header >= 116 {
      chatDelta = sjtlReadF64(blob, 100)
      formalDelta = sjtlReadF64(blob, 108)
    }
    if !sjtlValidParams(chatAlpha, chatTau, chatDelta)
      || !sjtlValidParams(formalAlpha, formalTau, formalDelta) {
      throw makeError("sjtl: invalid rerank parameters")
    }
    var cfg = SJTLConfig(
      version: version,
      weightType: wtype,
      layers: nLayer,
      heads: nHead,
      dim: d,
      ctx: ctx,
      vocabSize: vocab,
      flags: 0,
      hasBoundary: false,
      boundaryK: 0,
      leftLen: 0,
      chatAlpha: chatAlpha,
      chatTau: chatTau,
      chatDelta: chatDelta,
      formalAlpha: formalAlpha,
      formalTau: formalTau,
      formalDelta: formalDelta,
      hasLevels: false,
      levels: [Double](repeating: 0, count: 12),
      ngramSHA: Array(blob[68 ..< 100]),
      knSHA: [UInt8](repeating: 0, count: 32),
      hasKnSHA: false
    )
    if header >= 212 {
      cfg.hasLevels = true
      for i in 0 ..< 12 {
        cfg.levels[i] = sjtlReadF64(blob, 116 + 8 * i)
      }
      for i in 0 ..< 4 {
        let off = 116 + 24 * i
        if !sjtlValidParams(
          sjtlReadF64(blob, off),
          sjtlReadF64(blob, off + 8),
          sjtlReadF64(blob, off + 16)
        ) {
          throw makeError("sjtl: invalid rerank level parameters")
        }
      }
    }
    if header >= 244 {
      cfg.knSHA = Array(blob[212 ..< 244])
      for v in cfg.knSHA where v != 0 {
        cfg.hasKnSHA = true
        break
      }
    }
    if version >= 5 {
      let l = Int(sjtlReadU32(blob, 244))
      if l < 1 || l > ctx - 2 {
        throw makeError("sjtl: left length out of range: \(l)")
      }
      cfg.leftLen = l
    }
    if version == 6 {
      let flags = sjtlReadU32(blob, 248)
      let k = Int(sjtlReadU32(blob, 252))
      cfg.flags = Int(flags)
      switch flags {
      case 0:
        if k != 0 {
          throw makeError("sjtl: boundary K set without boundary flag")
        }
      case 1:
        if k < 1 || k > ctx - 2 {
          throw makeError("sjtl: boundary K out of range: \(k)")
        }
        cfg.hasBoundary = true
        cfg.boundaryK = k
      default:
        throw makeError("sjtl: unsupported flags: \(flags)")
      }
    }

    let specials = 3 + (cfg.hasBoundary ? 1 : 0)
    if vocab < specials {
      throw makeError("sjtl: vocab too small for specials")
    }
    let nChars = vocab - specials

    // Compute the exact expected byte length before reading tensor data.
    var total = UInt64(header) + UInt64(nChars) * 4
    func addTensor(_ rows: Int, _ cols: Int, _ isMatrix: Bool) throws {
      if rows < 0 || cols < 0 {
        throw makeError("sjtl: negative tensor dimension")
      }
      if !isMatrix {
        let count = UInt64(rows)
        if count > UInt64(sjtlMaxFile) / 4 {
          throw makeError("sjtl: tensor too large")
        }
        total += count * 4
        return
      }
      if rows != 0, cols > (1 << 30) / rows {
        throw makeError("sjtl: tensor shape overflow")
      }
      if wtype == 1 {
        total += UInt64(rows) * UInt64(cols) + UInt64(rows) * 4
      } else {
        total += UInt64(rows) * UInt64(cols) * 4
      }
    }
    try addTensor(vocab, d, true)
    try addTensor(ctx, d, true)
    try addTensor(d, 0, false)
    try addTensor(d, 0, false)
    for _ in 0 ..< nLayer {
      let layerTensors: [(Int, Int, Bool)] = [
        (d, 0, false), (d, 0, false),
        (d, 3 * d, true), (3 * d, 0, false),
        (d, d, true), (d, 0, false),
        (d, 0, false), (d, 0, false),
        (d, 4 * d, true), (4 * d, 0, false),
        (4 * d, d, true), (d, 0, false),
      ]
      for t in layerTensors {
        try addTensor(t.0, t.1, t.2)
      }
    }
    if total != UInt64(blob.count) {
      throw makeError("sjtl: file length mismatch: got \(blob.count), want \(total)")
    }

    var ids = [Unicode.Scalar: Int]()
    ids.reserveCapacity(nChars)
    var off = header
    for i in 0 ..< nChars {
      let r = sjtlReadU32(blob, off)
      off += 4
      guard let scalar = Unicode.Scalar(r) else {
        throw makeError("sjtl: invalid code point")
      }
      if ids[scalar] != nil {
        throw makeError("sjtl: duplicate vocabulary entry")
      }
      ids[scalar] = i + 3
    }

    var cur = SJTLCursor(b: blob, at: off, isInt8: wtype == 1)
    let emb = try cur.matrix(vocab, d)
    let pos = try cur.matrix(ctx, d)
    let lnfW = try cur.f32s(d)
    let lnfB = try cur.f32s(d)
    var layerList = [SJTLLayer]()
    layerList.reserveCapacity(nLayer)
    for _ in 0 ..< nLayer {
      let ln1W = try cur.f32s(d)
      let ln1B = try cur.f32s(d)
      let qkvW = try cur.matrix(d, 3 * d)
      let qkvB = try cur.f32s(3 * d)
      let projW = try cur.matrix(d, d)
      let projB = try cur.f32s(d)
      let ln2W = try cur.f32s(d)
      let ln2B = try cur.f32s(d)
      let fc1W = try cur.matrix(d, 4 * d)
      let fc1B = try cur.f32s(4 * d)
      let fc2W = try cur.matrix(4 * d, d)
      let fc2B = try cur.f32s(d)
      layerList.append(SJTLLayer(
        ln1W: ln1W, ln1B: ln1B,
        qkvW: qkvW, qkvB: qkvB,
        projW: projW, projB: projB,
        ln2W: ln2W, ln2B: ln2B,
        fc1W: fc1W, fc1B: fc1B,
        fc2W: fc2W, fc2B: fc2B
      ))
    }
    if cur.at != blob.count {
      throw makeError("sjtl: trailing bytes after tensors")
    }

    let sepID = cfg.hasBoundary ? vocab - 1 : -1
    return Parsed(
      config: cfg,
      ids: ids,
      sepID: sepID,
      emb: emb,
      pos: pos,
      lnfW: lnfW,
      lnfB: lnfB,
      layers: layerList
    )
  }

  // MARK: - Keys

  private func encodeID(_ r: Unicode.Scalar) -> Int {
    ids[r] ?? sjtlUnkID
  }

  private func encodeKeyRune(_ r: Unicode.Scalar) -> Int {
    if config.hasBoundary, r.value == 0, sepID >= 0 {
      return sepID
    }
    return encodeID(r)
  }

  private func lastRunes(_ s: String, _ n: Int) -> String {
    if n <= 0 {
      return ""
    }
    let r = Array(s.unicodeScalars)
    if r.count <= n {
      return s
    }
    return String(String.UnicodeScalarView(Array(r[(r.count - n)...])))
  }

  /// Bopomola core's context_key: up to two trailing Han characters, or the
  /// "^" sentinel when there are none.
  private func contextKey(_ before: String) -> String {
    let r = Array(before.unicodeScalars)
    var tail = [Unicode.Scalar]()
    tail.reserveCapacity(2)
    var i = r.count - 1
    while i >= 0, tail.count < 2 {
      if !sjtlIsHan(r[i]) {
        break
      }
      tail.append(r[i])
      i -= 1
    }
    if tail.isEmpty {
      return sjtlSentinel
    }
    tail.reverse()
    return String(String.UnicodeScalarView(tail))
  }

  // MARK: - Scoring

  private func forwardHidden(_ seq: [Int]) -> [Double] {
    let cfg = config
    let d = cfg.dim
    let heads = cfg.heads
    let hd = d / heads
    let t = seq.count - 1
    guard t > 0 else { return [] }
    let ffDim = 4 * d
    let headScale = sqrt(Double(hd))

    var h = [Double](repeating: 0, count: t * d)
    var next = [Double](repeating: 0, count: t * d)
    var qkv = [Double](repeating: 0, count: t * 3 * d)
    var att = [Double](repeating: 0, count: t * d)

    for b in 0 ..< t {
      let id = seq[b]
      let tokOff = id * d
      let posOff = b * d
      let row = b * d
      for j in 0 ..< d {
        h[row + j] = Double(emb[tokOff + j]) + Double(pos[posOff + j])
      }
    }

    let parallel = t > 1 && ProcessInfo.processInfo.activeProcessorCount > 1

    for lyr in layers {
      // Pre-norm and QKV affine, token-parallel.
      h.withUnsafeBufferPointer { hb in
        qkv.withUnsafeMutableBufferPointer { qb in
          guard let hBase = hb.baseAddress, let qBase = qb.baseAddress else { return }
          nonisolated(unsafe) let body = { (tok: Int) in
            var norm = [Double](repeating: 0, count: d)
            norm.withUnsafeMutableBufferPointer { nb in
              guard let nBase = nb.baseAddress else { return }
              sjtlLayerNormPtr(nBase, 0, hBase, tok * d, lyr.ln1W, lyr.ln1B, d)
              sjtlAffinePtr(qBase, tok * 3 * d, nBase, 0, lyr.qkvW, lyr.qkvB, d, 3 * d)
            }
          }
          if parallel {
            DispatchQueue.concurrentPerform(iterations: t) { tok in body(tok) }
          } else {
            for tok in 0 ..< t { body(tok) }
          }
        }
      }
      // Causal attention, token-parallel.
      qkv.withUnsafeBufferPointer { qb in
        att.withUnsafeMutableBufferPointer { ab in
          guard let qBase = qb.baseAddress, let aBase = ab.baseAddress else { return }
          nonisolated(unsafe) let body = { (tok: Int) in
            var scores = [Double](repeating: 0, count: tok + 1)
            let outOff = tok * d
            let qkvRow = tok * 3 * d
            for head in 0 ..< heads {
              let off = head * hd
              let qBaseOff = qkvRow + off
              var maxS = -Double.infinity
              for j in 0 ... tok {
                let prevRow = j * 3 * d
                let kBase = prevRow + d + off
                var dot = 0.0
                for z in 0 ..< hd {
                  dot += qBase[qBaseOff + z] * qBase[kBase + z]
                }
                let s = dot / headScale
                scores[j] = s
                if s > maxS {
                  maxS = s
                }
              }
              var sum = 0.0
              for j in 0 ... tok {
                let e = exp(scores[j] - maxS)
                scores[j] = e
                sum += e
              }
              for z in 0 ..< hd {
                var acc = 0.0
                for j in 0 ... tok {
                  let prevRow = j * 3 * d
                  acc += (scores[j] / sum) * qBase[prevRow + 2 * d + off + z]
                }
                aBase[outOff + off + z] = acc
              }
            }
          }
          if parallel {
            DispatchQueue.concurrentPerform(iterations: t) { tok in body(tok) }
          } else {
            for tok in 0 ..< t { body(tok) }
          }
        }
      }
      // Projection, second norm, feed-forward, residual, token-parallel.
      h.withUnsafeBufferPointer { hb in
        att.withUnsafeBufferPointer { ab in
          next.withUnsafeMutableBufferPointer { nb in
            guard let hBase = hb.baseAddress, let aBase = ab.baseAddress,
                  let nBase = nb.baseAddress else { return }
            nonisolated(unsafe) let body = { (tok: Int) in
              var h2 = [Double](repeating: 0, count: d)
              var norm = [Double](repeating: 0, count: d)
              var ff = [Double](repeating: 0, count: ffDim)
              var out = [Double](repeating: 0, count: d)
              h2.withUnsafeMutableBufferPointer { h2b in
                norm.withUnsafeMutableBufferPointer { normb in
                  ff.withUnsafeMutableBufferPointer { ffb in
                    out.withUnsafeMutableBufferPointer { outb in
                      guard let h2Base = h2b.baseAddress,
                            let normBase = normb.baseAddress,
                            let ffBase = ffb.baseAddress,
                            let outBase = outb.baseAddress else { return }
                      sjtlAffinePtr(
                        h2Base, 0, aBase, tok * d,
                        lyr.projW, lyr.projB, d, d
                      )
                      for j in 0 ..< d {
                        h2Base[j] += hBase[tok * d + j]
                      }
                      sjtlLayerNormPtr(
                        normBase, 0, h2Base, 0,
                        lyr.ln2W, lyr.ln2B, d
                      )
                      sjtlAffinePtr(
                        ffBase, 0, normBase, 0,
                        lyr.fc1W, lyr.fc1B, d, ffDim
                      )
                      for i in 0 ..< ffDim {
                        ffBase[i] = sjtlGelu(ffBase[i])
                      }
                      sjtlAffinePtr(
                        outBase, 0, ffBase, 0,
                        lyr.fc2W, lyr.fc2B, ffDim, d
                      )
                      for j in 0 ..< d {
                        nBase[tok * d + j] = h2Base[j] + outBase[j]
                      }
                    }
                  }
                }
              }
            }
            if parallel {
              DispatchQueue.concurrentPerform(iterations: t) { tok in body(tok) }
            } else {
              for tok in 0 ..< t { body(tok) }
            }
          }
        }
      }
      swap(&h, &next)
    }

    var res = [Double](repeating: 0, count: t * d)
    let finalW = lnfW
    let finalB = lnfB
    h.withUnsafeBufferPointer { hb in
      res.withUnsafeMutableBufferPointer { rb in
        guard let hBase = hb.baseAddress, let rBase = rb.baseAddress else { return }
        nonisolated(unsafe) let body = { (tok: Int) in
          sjtlLayerNormPtr(rBase, tok * d, hBase, tok * d, finalW, finalB, d)
        }
        if parallel {
          DispatchQueue.concurrentPerform(iterations: t) { tok in body(tok) }
        } else {
          for tok in 0 ..< t { body(tok) }
        }
      }
    }
    return res
  }

  private func logProb10(
    hidden: [Double], hiddenOff: Int, target: Int, logits: inout [Double]
  )
    -> Double {
    let d = config.dim
    let v = config.vocabSize
    var maxLogit = -Double.infinity
    for tok in 0 ..< v {
      let wOff = tok * d
      var sum = 0.0
      for z in 0 ..< d {
        sum += hidden[hiddenOff + z] * Double(emb[wOff + z])
      }
      logits[tok] = sum
      if sum > maxLogit {
        maxLogit = sum
      }
    }
    var expSum = 0.0
    for tok in 0 ..< v {
      expSum += exp(logits[tok] - maxLogit)
    }
    if target < 0 || target >= v {
      return 0
    }
    return (logits[target] - maxLogit - log(expSum)) / sjtlLn10
  }
}
