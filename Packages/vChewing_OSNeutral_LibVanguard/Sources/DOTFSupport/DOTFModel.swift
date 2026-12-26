// (c) 2026 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation

/// Reader and forward pass for the DOTF0001 char-level decoder-only transformer
/// used by the reranker. Scores are returned in log10 probability units.
public final class DOTFModel: ModelScorer {
  // MARK: Lifecycle

  public init(data: Data) throws {
    let parsed = try Self.parse(data)
    self.config = parsed.config
    self.ids = parsed.ids
    self.tokEmb = parsed.tokEmb
    self.posEmb = parsed.posEmb
    self.lnfG = parsed.lnfG
    self.lnfB = parsed.lnfB
    self.wout = parsed.wout
    self.bout = parsed.bout
    self.layers = parsed.layers
    #if canImport(Accelerate)
      self.woutDouble = parsed.wout.map(Double.init)
    #endif
  }

  // MARK: Public

  public struct Config: Codable, Equatable, Sendable {
    // MARK: Public

    public var layers: Int
    public var heads: Int
    public var dim: Int
    public var ffn: Int
    public var ctx: Int
    public var chars: [String]
    public var specials: [String]
    public var vocabSize: Int

    // MARK: Internal

    enum CodingKeys: String, CodingKey {
      case layers, heads, dim, ffn, ctx, chars, specials
      case vocabSize = "vocab_size"
    }
  }

  public let config: Config

  // MARK: - ModelScorer

  public func score(context: String, readingChain: [String], candidates: [String]) throws -> [Double] {
    var out = [Double](repeating: 0, count: candidates.count)
    for (i, candidate) in candidates.enumerated() {
      out[i] = scoreCandidate(context: context, candidate: candidate)
    }
    return out
  }

  /// Returns log10 P(candidate | context) for the full candidate string.
  public func scoreCandidate(context: String, candidate: String) -> Double {
    #if canImport(Accelerate)
      return scoreCandidateAccelerated(context: context, candidate: candidate)
    #else
      return scoreCandidateScalar(context: context, candidate: candidate)
    #endif
  }

  // MARK: Internal

  /// Scalar reference path; also the fallback when Accelerate is unavailable.
  func scoreCandidateScalar(context: String, candidate: String) -> Double {
    let ctxScalars = Array(context.unicodeScalars)
    let maxCtx = config.ctx - 1
    let contextPart: [Unicode.Scalar]
    if ctxScalars.count > maxCtx {
      contextPart = Array(ctxScalars[(ctxScalars.count - maxCtx)...])
    } else {
      contextPart = ctxScalars
    }
    let cand = Array(candidate.unicodeScalars)
    if cand.isEmpty {
      return 0
    }
    let candIDs = encode(cand)
    var left = [Self.bosID] + encode(contextPart)
    var total = 0.0
    var logits = [Double](repeating: 0, count: config.vocabSize)
    var pos = 0
    let room = config.ctx - 1
    while pos < candIDs.count {
      let end = min(pos + room, candIDs.count)
      let chunk = Array(candIDs[pos ..< end])
      let keep = config.ctx - chunk.count
      let ctxPart: [Int]
      if left.count > keep {
        ctxPart = Array(left[(left.count - keep)...])
      } else {
        ctxPart = left
      }
      var seq = ctxPart
      seq.append(contentsOf: chunk)
      let hidden = forwardHidden(seq)
      let base = ctxPart.count - 1
      for j in 0 ..< chunk.count {
        total += logProb10(
          hidden: hidden,
          hiddenOff: (base + j) * config.dim,
          target: chunk[j],
          logits: &logits
        )
      }
      var combined = left
      combined.append(contentsOf: chunk)
      if combined.count > config.ctx - 1 {
        combined = Array(combined[(combined.count - (config.ctx - 1))...])
      }
      left = combined
      pos = end
    }
    return total
  }

  // MARK: Private

  private struct TensorInfo: Codable {
    var name: String
    var shape: [Int]
    var offset: Int
  }

  private struct Header: Codable {
    var format: String
    var config: Config
    var tensors: [TensorInfo]
  }

  private struct Layer {
    let ln1G: [Float]
    let ln1B: [Float]
    let wqkv: [Float]
    let bqkv: [Float]
    let wo: [Float]
    let bo: [Float]
    let ln2G: [Float]
    let ln2B: [Float]
    let w1: [Float]
    let b1: [Float]
    let w2: [Float]
    let b2: [Float]
  }

  private struct Parsed {
    let config: Config
    let ids: [Unicode.Scalar: Int]
    let tokEmb: [Float]
    let posEmb: [Float]
    let lnfG: [Float]
    let lnfB: [Float]
    let wout: [Float]
    let bout: [Float]
    let layers: [Layer]
  }

  private static let magic = "DOTF0001"
  private static let unkID = 1
  private static let bosID = 2
  private static let lnEps = 1e-5

  private let ids: [Unicode.Scalar: Int]
  private let tokEmb: [Float]
  private let posEmb: [Float]
  private let lnfG: [Float]
  private let lnfB: [Float]
  private let wout: [Float]
  private let bout: [Float]
  private let layers: [Layer]
  #if canImport(Accelerate)
    private let woutDouble: [Double]
  #endif

  // MARK: - Parsing

  private static func readU32(_ bytes: [UInt8], _ off: Int) -> UInt32 {
    UInt32(bytes[off])
      | (UInt32(bytes[off + 1]) << 8)
      | (UInt32(bytes[off + 2]) << 16)
      | (UInt32(bytes[off + 3]) << 24)
  }

  private static func parse(_ data: Data) throws -> Parsed {
    let blob = [UInt8](data)
    if blob.count < 12 || String(decoding: blob[0 ..< 8], as: UTF8.self) != magic {
      throw makeError("model: bad DOTF magic")
    }
    let hlenU = readU32(blob, 8)
    if hlenU == 0 {
      throw makeError("model: bad header length 0")
    }
    let hlen = Int(hlenU)
    if hlen <= 0 || 12 + hlen > blob.count {
      throw makeError("model: bad header length \(hlen)")
    }
    let headerData = Data(blob[12 ..< (12 + hlen)])
    let h: Header
    do {
      h = try JSONDecoder().decode(Header.self, from: headerData)
    } catch {
      throw makeError("model: header JSON: \(error)")
    }
    if h.format != "dotf-v1" {
      throw makeError("model: unsupported format \"\(h.format)\"")
    }
    let c = h.config
    if c.layers < 1 || c.heads < 1 || c.dim < 1 || c.dim % c.heads != 0
      || c.ffn < 1 || c.ctx < 4 || c.vocabSize != c.chars.count + 3 {
      throw makeError("model: invalid config")
    }

    let payloadStart = 12 + hlen
    let payloadCount = blob.count - payloadStart
    var tensors = [String: [Float]]()
    tensors.reserveCapacity(h.tensors.count)
    for ti in h.tensors {
      var count = 1
      for s in ti.shape {
        if s < 0 {
          throw makeError("model: bad shape for \(ti.name)")
        }
        if s == 0 {
          throw makeError("model: bad shape for \(ti.name)")
        }
        if count > (1 << 30) / s {
          throw makeError("model: bad shape for \(ti.name)")
        }
        count *= s
      }
      let byteLen = count * 4
      if ti.offset < 0 || ti.offset + byteLen > payloadCount {
        throw makeError("model: tensor \(ti.name) out of range")
      }
      var v = [Float](repeating: 0, count: count)
      let base = payloadStart + ti.offset
      for i in 0 ..< count {
        let bits = readU32(blob, base + i * 4)
        v[i] = Float(bitPattern: bits)
      }
      tensors[ti.name] = v
    }

    var ids = [Unicode.Scalar: Int]()
    ids.reserveCapacity(c.chars.count)
    for (i, s) in c.chars.enumerated() {
      let scalars = s.unicodeScalars
      if scalars.count != 1 {
        throw makeError("model: vocabulary entry \"\(s)\" is not one character")
      }
      ids[scalars.first!] = i + 3
    }

    var need = [String: Int]()
    need["tok_emb"] = c.vocabSize * c.dim
    need["pos_emb"] = c.ctx * c.dim
    need["lnf_g"] = c.dim
    need["lnf_b"] = c.dim
    need["wout"] = c.dim * c.vocabSize
    need["bout"] = c.vocabSize
    for l in 0 ..< c.layers {
      need["l\(l).ln1_g"] = c.dim
      need["l\(l).ln1_b"] = c.dim
      need["l\(l).wqkv"] = c.dim * 3 * c.dim
      need["l\(l).bqkv"] = 3 * c.dim
      need["l\(l).wo"] = c.dim * c.dim
      need["l\(l).bo"] = c.dim
      need["l\(l).ln2_g"] = c.dim
      need["l\(l).ln2_b"] = c.dim
      need["l\(l).w1"] = c.dim * c.ffn
      need["l\(l).b1"] = c.ffn
      need["l\(l).w2"] = c.ffn * c.dim
      need["l\(l).b2"] = c.dim
    }
    for (name, n) in need {
      if tensors[name]?.count != n {
        throw makeError("model: tensor \(name) has \(tensors[name]?.count ?? 0) values, want \(n)")
      }
    }

    func required(_ name: String) -> [Float] {
      tensors[name]!
    }
    var layerList = [Layer]()
    layerList.reserveCapacity(c.layers)
    for l in 0 ..< c.layers {
      let p = "l\(l)."
      layerList.append(Layer(
        ln1G: required(p + "ln1_g"),
        ln1B: required(p + "ln1_b"),
        wqkv: required(p + "wqkv"),
        bqkv: required(p + "bqkv"),
        wo: required(p + "wo"),
        bo: required(p + "bo"),
        ln2G: required(p + "ln2_g"),
        ln2B: required(p + "ln2_b"),
        w1: required(p + "w1"),
        b1: required(p + "b1"),
        w2: required(p + "w2"),
        b2: required(p + "b2")
      ))
    }

    return Parsed(
      config: c,
      ids: ids,
      tokEmb: required("tok_emb"),
      posEmb: required("pos_emb"),
      lnfG: required("lnf_g"),
      lnfB: required("lnf_b"),
      wout: required("wout"),
      bout: required("bout"),
      layers: layerList
    )
  }

  private static func layerNormInto(
    _ dst: inout [Float], _ dstOff: Int,
    _ x: [Float], _ xOff: Int,
    _ g: [Float], _ b: [Float], _ d: Int
  ) {
    var mean = 0.0
    for i in 0 ..< d {
      mean += Double(x[xOff + i])
    }
    mean /= Double(d)
    var vr = 0.0
    for i in 0 ..< d {
      let dv = Double(x[xOff + i]) - mean
      vr += dv * dv
    }
    vr /= Double(d)
    let inv = 1.0 / sqrt(vr + lnEps)
    for i in 0 ..< d {
      dst[dstOff + i] = Float((Double(x[xOff + i]) - mean) * inv) * g[i] + b[i]
    }
  }

  private static func affineInto(
    _ dst: inout [Float], _ dstOff: Int,
    _ x: [Float], _ xOff: Int,
    _ w: [Float], _ b: [Float],
    _ inDim: Int, _ outDim: Int
  ) {
    for j in 0 ..< outDim {
      dst[dstOff + j] = b[j]
    }
    for i in 0 ..< inDim {
      let xi = x[xOff + i]
      if xi == 0 {
        continue
      }
      let row = i * outDim
      for j in 0 ..< outDim {
        dst[dstOff + j] += xi * w[row + j]
      }
    }
  }

  private static func gelu(_ x: Float) -> Float {
    let xf = Double(x)
    return Float(0.5 * xf * (1.0 + tanh(0.7978845608028654 * (xf + 0.044715 * xf * xf * xf))))
  }

  #if canImport(Accelerate)

    // MARK: - Accelerated scoring

    private func forwardHiddenAccelerated(_ seq: [Int]) -> [Float] {
      let c = config
      let d = c.dim
      let heads = c.heads
      let hd = d / heads
      let tlen = seq.count
      let ffn = c.ffn

      var h = [Float](repeating: 0, count: tlen * d)
      for t in 0 ..< tlen {
        let id = seq[t]
        let tokBase = id * d
        let posBase = t * d
        let rowBase = t * d
        for j in 0 ..< d {
          h[rowBase + j] = tokEmb[tokBase + j] + posEmb[posBase + j]
        }
      }
      var xn = [Float](repeating: 0, count: tlen * d)
      var qkv = [Float](repeating: 0, count: tlen * 3 * d)
      var attOut = [Float](repeating: 0, count: tlen * d)
      var h2 = [Float](repeating: 0, count: tlen * d)
      var ln2 = [Float](repeating: 0, count: tlen * d)
      var ff1 = [Float](repeating: 0, count: tlen * ffn)
      var ffScratch = [Float](repeating: 0, count: tlen * ffn)
      var ff2 = [Float](repeating: 0, count: tlen * d)
      var scores = [Float](repeating: 0, count: tlen)

      for lyr in layers {
        for t in 0 ..< tlen {
          let off = t * d
          Self.layerNormInto(&xn, off, h, off, lyr.ln1G, lyr.ln1B, d)
        }
        ModelAccel.fillBias(tlen, 3 * d, bias: lyr.bqkv, into: &qkv)
        xn.withUnsafeBufferPointer { aBuf in
          lyr.wqkv.withUnsafeBufferPointer { bBuf in
            qkv.withUnsafeMutableBufferPointer { cBuf in
              guard let aBase = aBuf.baseAddress, let bBase = bBuf.baseAddress,
                    let cBase = cBuf.baseAddress
              else { return }
              ModelAccel.sgemm(
                rows: tlen, cols: 3 * d, inner: d,
                a: aBase, lda: d, b: bBase, ldb: 3 * d,
                beta: 1, c: cBase, ldc: 3 * d
              )
            }
          }
        }
        for t in 0 ..< tlen {
          let outBase = t * d
          for head in 0 ..< heads {
            let off = head * hd
            var maxScore = -Double.infinity
            let qRow = t * 3 * d
            for j in 0 ... t {
              let prevRow = j * 3 * d
              var dot = 0.0
              for z in 0 ..< hd {
                dot += Double(qkv[qRow + off + z]) * Double(qkv[prevRow + d + off + z])
              }
              let score = Float(dot / sqrt(Double(hd)))
              scores[j] = score
              if Double(score) > maxScore {
                maxScore = Double(score)
              }
            }
            var sum = 0.0
            for j in 0 ... t {
              let value = exp(Double(scores[j]) - maxScore)
              scores[j] = Float(value)
              sum += value
            }
            let sumF = Float(sum)
            for z in 0 ..< hd {
              var acc = 0.0
              for j in 0 ... t {
                let prevRow = j * 3 * d
                acc += Double(scores[j] / sumF) * Double(qkv[prevRow + 2 * d + off + z])
              }
              attOut[outBase + off + z] = Float(acc)
            }
          }
        }
        ModelAccel.fillBias(tlen, d, bias: lyr.bo, into: &h2)
        attOut.withUnsafeBufferPointer { aBuf in
          lyr.wo.withUnsafeBufferPointer { bBuf in
            h2.withUnsafeMutableBufferPointer { cBuf in
              guard let aBase = aBuf.baseAddress, let bBase = bBuf.baseAddress,
                    let cBase = cBuf.baseAddress
              else { return }
              ModelAccel.sgemm(
                rows: tlen, cols: d, inner: d,
                a: aBase, lda: d, b: bBase, ldb: d,
                beta: 1, c: cBase, ldc: d
              )
            }
          }
        }
        for i in 0 ..< tlen * d {
          h2[i] += h[i]
        }
        for t in 0 ..< tlen {
          let off = t * d
          Self.layerNormInto(&ln2, off, h2, off, lyr.ln2G, lyr.ln2B, d)
        }
        ModelAccel.fillBias(tlen, ffn, bias: lyr.b1, into: &ff1)
        ln2.withUnsafeBufferPointer { aBuf in
          lyr.w1.withUnsafeBufferPointer { bBuf in
            ff1.withUnsafeMutableBufferPointer { cBuf in
              guard let aBase = aBuf.baseAddress, let bBase = bBuf.baseAddress,
                    let cBase = cBuf.baseAddress
              else { return }
              ModelAccel.sgemm(
                rows: tlen, cols: ffn, inner: d,
                a: aBase, lda: d, b: bBase, ldb: ffn,
                beta: 1, c: cBase, ldc: ffn
              )
            }
          }
        }
        ff1.withUnsafeMutableBufferPointer { ffBuf in
          ffScratch.withUnsafeMutableBufferPointer { scratchBuf in
            guard let ffBase = ffBuf.baseAddress, let sBase = scratchBuf.baseAddress else { return }
            ModelAccel.geluInPlace(ffBase, scratch: sBase, count: tlen * ffn)
          }
        }
        ModelAccel.fillBias(tlen, d, bias: lyr.b2, into: &ff2)
        ff1.withUnsafeBufferPointer { aBuf in
          lyr.w2.withUnsafeBufferPointer { bBuf in
            ff2.withUnsafeMutableBufferPointer { cBuf in
              guard let aBase = aBuf.baseAddress, let bBase = bBuf.baseAddress,
                    let cBase = cBuf.baseAddress
              else { return }
              ModelAccel.sgemm(
                rows: tlen, cols: d, inner: ffn,
                a: aBase, lda: ffn, b: bBase, ldb: d,
                beta: 1, c: cBase, ldc: d
              )
            }
          }
        }
        for i in 0 ..< tlen * d {
          h[i] = h2[i] + ff2[i]
        }
      }

      var res = [Float](repeating: 0, count: tlen * d)
      for t in 0 ..< tlen {
        let off = t * d
        Self.layerNormInto(&res, off, h, off, lnfG, lnfB, d)
      }
      return res
    }

    private func scoreCandidateAccelerated(context: String, candidate: String) -> Double {
      let ctxScalars = Array(context.unicodeScalars)
      let maxCtx = config.ctx - 1
      let contextPart: [Unicode.Scalar]
      if ctxScalars.count > maxCtx {
        contextPart = Array(ctxScalars[(ctxScalars.count - maxCtx)...])
      } else {
        contextPart = ctxScalars
      }
      let cand = Array(candidate.unicodeScalars)
      if cand.isEmpty {
        return 0
      }
      let candIDs = encode(cand)
      var left = [Self.bosID] + encode(contextPart)
      var total = 0.0
      let room = config.ctx - 1
      let d = config.dim
      let v = config.vocabSize
      let ln10 = log(10.0)
      let maxChunk = min(room, candIDs.count)
      var hiddenDouble = [Double](repeating: 0, count: maxChunk * d)
      var logits = [Double](repeating: 0, count: maxChunk * v)
      var scratch = [Double](repeating: 0, count: v)
      var pos = 0
      while pos < candIDs.count {
        let end = min(pos + room, candIDs.count)
        let chunk = Array(candIDs[pos ..< end])
        let keep = config.ctx - chunk.count
        let ctxPart: [Int]
        if left.count > keep {
          ctxPart = Array(left[(left.count - keep)...])
        } else {
          ctxPart = left
        }
        var seq = ctxPart
        seq.append(contentsOf: chunk)
        let hidden = forwardHiddenAccelerated(seq)
        let base = ctxPart.count - 1
        let count = chunk.count
        let rowStart = base * d
        hidden.withUnsafeBufferPointer { hb in
          hiddenDouble.withUnsafeMutableBufferPointer { db in
            guard let hBase = hb.baseAddress, let dBase = db.baseAddress else { return }
            for i in 0 ..< count * d {
              dBase[i] = Double(hBase[rowStart + i])
            }
          }
        }
        woutDouble.withUnsafeBufferPointer { wb in
          hiddenDouble.withUnsafeBufferPointer { hb in
            logits.withUnsafeMutableBufferPointer { lb in
              guard let wBase = wb.baseAddress, let hBase = hb.baseAddress,
                    let lBase = lb.baseAddress
              else { return }
              ModelAccel.dgemm(
                rows: count, cols: v, inner: d,
                a: hBase, lda: d, b: wBase, ldb: v,
                c: lBase, ldc: v
              )
            }
          }
        }
        logits.withUnsafeMutableBufferPointer { lb in
          scratch.withUnsafeMutableBufferPointer { sb in
            guard let lBase = lb.baseAddress, let sBase = sb.baseAddress else { return }
            for j in 0 ..< count {
              let row = lBase.advanced(by: j * v)
              for tok in 0 ..< v {
                row[tok] += Double(bout[tok])
              }
              total += ModelAccel.logProb10(
                row: UnsafePointer(row), count: v, target: chunk[j],
                scratch: sBase, ln10: ln10
              )
            }
          }
        }
        var combined = left
        combined.append(contentsOf: chunk)
        if combined.count > config.ctx - 1 {
          combined = Array(combined[(combined.count - (config.ctx - 1))...])
        }
        left = combined
        pos = end
      }
      return total
    }
  #endif

  // MARK: - Forward pass

  private func encode(_ scalars: [Unicode.Scalar]) -> [Int] {
    var out = [Int](repeating: Self.unkID, count: scalars.count)
    for i in 0 ..< scalars.count {
      if let id = ids[scalars[i]] {
        out[i] = id
      }
    }
    return out
  }

  private func forwardHidden(_ seq: [Int]) -> [Float] {
    let c = config
    let d = c.dim
    let heads = c.heads
    let hd = d / heads
    let tlen = seq.count
    let ffn = c.ffn

    var h = [Float](repeating: 0, count: tlen * d)
    for t in 0 ..< tlen {
      let id = seq[t]
      let tokBase = id * d
      let posBase = t * d
      let rowBase = t * d
      for j in 0 ..< d {
        h[rowBase + j] = tokEmb[tokBase + j] + posEmb[posBase + j]
      }
    }

    var xn = [Float](repeating: 0, count: tlen * d)
    var qkv = [Float](repeating: 0, count: tlen * 3 * d)
    var attOut = [Float](repeating: 0, count: tlen * d)
    var h2 = [Float](repeating: 0, count: tlen * d)
    var ln2 = [Float](repeating: 0, count: tlen * d)
    var ff1 = [Float](repeating: 0, count: tlen * ffn)
    var ff2 = [Float](repeating: 0, count: tlen * d)
    var scores = [Float](repeating: 0, count: tlen)

    for lyr in layers {
      for t in 0 ..< tlen {
        let off = t * d
        Self.layerNormInto(&xn, off, h, off, lyr.ln1G, lyr.ln1B, d)
        Self.affineInto(&qkv, t * 3 * d, xn, off, lyr.wqkv, lyr.bqkv, d, 3 * d)
      }
      for t in 0 ..< tlen {
        let outBase = t * d
        for head in 0 ..< heads {
          let off = head * hd
          var maxScore = -Double.infinity
          let qRow = t * 3 * d
          for j in 0 ... t {
            let prevRow = j * 3 * d
            var dot = 0.0
            for z in 0 ..< hd {
              dot += Double(qkv[qRow + off + z]) * Double(qkv[prevRow + d + off + z])
            }
            let s = Float(dot / sqrt(Double(hd)))
            scores[j] = s
            if Double(s) > maxScore {
              maxScore = Double(s)
            }
          }
          var sum = 0.0
          for j in 0 ... t {
            let e = exp(Double(scores[j]) - maxScore)
            scores[j] = Float(e)
            sum += e
          }
          let sumF = Float(sum)
          for z in 0 ..< hd {
            var acc = 0.0
            for j in 0 ... t {
              let prevRow = j * 3 * d
              acc += Double(scores[j] / sumF) * Double(qkv[prevRow + 2 * d + off + z])
            }
            attOut[outBase + off + z] = Float(acc)
          }
        }
      }
      for t in 0 ..< tlen {
        let off = t * d
        Self.affineInto(&h2, off, attOut, off, lyr.wo, lyr.bo, d, d)
        for j in 0 ..< d {
          h2[off + j] += h[off + j]
        }
        Self.layerNormInto(&ln2, off, h2, off, lyr.ln2G, lyr.ln2B, d)
        Self.affineInto(&ff1, t * ffn, ln2, off, lyr.w1, lyr.b1, d, ffn)
        for i in 0 ..< ffn {
          ff1[t * ffn + i] = Self.gelu(ff1[t * ffn + i])
        }
        Self.affineInto(&ff2, off, ff1, t * ffn, lyr.w2, lyr.b2, ffn, d)
        for j in 0 ..< d {
          h[off + j] = h2[off + j] + ff2[off + j]
        }
      }
    }

    var res = [Float](repeating: 0, count: tlen * d)
    for t in 0 ..< tlen {
      let off = t * d
      Self.layerNormInto(&res, off, h, off, lnfG, lnfB, d)
    }
    return res
  }

  private func logProb10(
    hidden: [Float], hiddenOff: Int, target: Int, logits: inout [Double]
  )
    -> Double {
    let d = config.dim
    let v = config.vocabSize
    var maxLogit = -Double.infinity
    for tok in 0 ..< v {
      var dot = 0.0
      for z in 0 ..< d {
        dot += Double(hidden[hiddenOff + z]) * Double(wout[z * v + tok])
      }
      let lg = dot + Double(bout[tok])
      logits[tok] = lg
      if lg > maxLogit {
        maxLogit = lg
      }
    }
    var sum = 0.0
    for tok in 0 ..< v {
      sum += exp(logits[tok] - maxLogit)
    }
    return (logits[target] - maxLogit - log(sum)) / log(10.0)
  }
}
