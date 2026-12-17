// (c) 2026 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Dispatch
import Foundation

// MARK: - LingxiConcurrentWork

/// Pointer-capturing work for `DispatchQueue.concurrentPerform`.
///
/// The captured buffers outlive each worker, and every group writes disjoint rows of the output.
/// This wrapper only supplies the `Sendable` conformance that the dispatch API requires.
private struct LingxiConcurrentWork: @unchecked Sendable {
  let body: (Int) -> ()

  func callAsFunction(_ group: Int) {
    body(group)
  }
}

// MARK: - LingxiLayerWeights

private struct LingxiLayerWeights {
  var attnNorm: [Float]?
  var mlpNorm: [Float]
  var q: [Float]
  var k: [Float]
  var v: [Float]
  var o: [Float]
  var up: [Float]
  var down: [Float]
}

// MARK: - LingxiModelWeights

private struct LingxiModelWeights {
  let manifest: LingxiSequenceManifest
  let vocab: LingxiVocab
  let hidden: Int
  let layers: Int
  let heads: Int
  let headDim: Int
  let inter: Int
  let rows: Int
  let nOut: Int
  let eps: Float
  let scale: Float
  let invFreq: [Float]
  let embNorm: [Float]
  let finalNorm: [Float]
  let headNorm: [Float]
  let headDense: [Float]
  let decoder: [Float]
  let baseEmb: [Float]
  let toneEmb: [Float]
  let typeEmb: [Float]
  let outIDs: [Int64]
  let outBias: [Float]
  let outBiasFull: [Float]
  let layersW: [LingxiLayerWeights]
}

// MARK: - LingxiModel

/// A loaded 0c-sequence-d512 select model.
public final class LingxiModel: ModelScorer {
  // MARK: Lifecycle

  public init(modelPath: String, data: Data) throws {
    let (manifest, vocab) = try lingxiLoadPackage(modelPath: modelPath, raw: data)
    let graph = try lingxiParseONNX(data)
    self.weights = try lingxiLoadGraph(graph: graph, manifest: manifest, vocab: vocab)
  }

  // MARK: Public

  public static func inspect(modelPath: String, data: Data) throws -> LingxiPackageInfo {
    try lingxiInspectPackage(modelPath: modelPath, data: data)
  }

  public func score(
    context: String, readingChain: [String], candidates: [String]
  ) throws
    -> [Double] {
    let trimmed = lingxiTrimContext(context, max: weights.manifest.limits.contextRunes)
    let policy = lingxiNewSeqPolicy(weights.manifest)
    let seq = try lingxiPrepareSeq(
      vocab: weights.vocab,
      manifest: weights.manifest,
      policy: policy,
      context: trimmed,
      reading: readingChain,
      candidates: candidates
    )
    var scores = try lingxiForward(weights, seq)
    for index in 0 ..< scores.count {
      guard scores[index].isFinite else {
        throw makeError("lingxi: non-finite score")
      }
      scores[index] /= log(10.0)
    }
    return scores
  }

  // MARK: Private

  private let weights: LingxiModelWeights
}

private func lingxiTrimContext(_ text: String, max: Int) -> String {
  if max <= 0 { return "" }
  let scalars = Array(text.unicodeScalars)
  if scalars.count <= max { return text }
  return lingxiStringFromScalars(Array(scalars[(scalars.count - max) ..< scalars.count]))
}

private func lingxiGetInit(_ graph: LingxiONNXGraph, _ name: String) throws -> LingxiONNXTensor {
  guard let tensor = graph.inits[name] else {
    throw makeError("lingxi: missing initializer \"\(name)\"")
  }
  return tensor
}

private func lingxiSameDims(_ dims: [Int64], _ want: [Int64]) -> Bool {
  dims == want
}

private func lingxiGetF32(
  _ graph: LingxiONNXGraph, _ name: String, _ wantDims: [Int64]
) throws
  -> [Float] {
  let tensor = try lingxiGetInit(graph, name)
  guard tensor.dataType == 1 else {
    throw makeError("lingxi: tensor \(name) is not float32")
  }
  if !wantDims.isEmpty, !lingxiSameDims(tensor.dims, wantDims) {
    throw makeError("lingxi: tensor \(name) has shape \(tensor.dims), want \(wantDims)")
  }
  guard !tensor.f32.isEmpty else {
    throw makeError("lingxi: tensor \(name) has no float data")
  }
  return tensor.f32
}

private func lingxiGetF32AnyShape(
  _ graph: LingxiONNXGraph, _ name: String
) throws
  -> ([Float], [Int64]) {
  let tensor = try lingxiGetInit(graph, name)
  guard tensor.dataType == 1 else {
    throw makeError("lingxi: tensor \(name) is not float32")
  }
  guard !tensor.f32.isEmpty else {
    throw makeError("lingxi: tensor \(name) has no float data")
  }
  return (tensor.f32, tensor.dims)
}

private func lingxiFindProducer(_ graph: LingxiONNXGraph, _ name: String) -> Int {
  for (index, node) in graph.nodes.enumerated() {
    if node.outputs.contains(name) {
      return index
    }
  }
  return -1
}

private func lingxiTraceInitializer(
  _ graph: LingxiONNXGraph, _ name: String, _ depth: Int
) throws
  -> LingxiONNXTensor {
  if depth > 16 {
    throw makeError("lingxi: initializer trace too deep for \"\(name)\"")
  }
  if let tensor = graph.inits[name] {
    return tensor
  }
  let producer = lingxiFindProducer(graph, name)
  guard producer >= 0 else {
    throw makeError("lingxi: cannot trace \"\(name)\" to an initializer")
  }
  let node = graph.nodes[producer]
  switch node.op {
  case "Cast", "Gather", "GatherND", "Identity", "Reshape", "Slice", "Unsqueeze":
    guard !node.inputs.isEmpty else {
      throw makeError("lingxi: node \(node.name) has no inputs")
    }
    return try lingxiTraceInitializer(graph, node.inputs[0], depth + 1)
  default:
    throw makeError("lingxi: unexpected producer \(node.op) for \"\(name)\"")
  }
}

private func lingxiFindLayerNormByWeight(
  _ graph: LingxiONNXGraph, _ weightName: String
) throws
  -> LingxiONNXNode {
  for node in graph.nodes {
    if node.op == "LayerNormalization", node.inputs.count >= 2,
       node.inputs[1] == weightName {
      return node
    }
  }
  throw makeError("lingxi: missing LayerNormalization with weight \"\(weightName)\"")
}

private func lingxiNodeInputIsInit(
  _ graph: LingxiONNXGraph, _ node: LingxiONNXNode, _ index: Int
)
  -> Bool {
  guard index < node.inputs.count else { return false }
  return graph.inits[node.inputs[index]] != nil
}

private func lingxiLoadGraph(
  graph: LingxiONNXGraph,
  manifest: LingxiSequenceManifest,
  vocab: LingxiVocab
) throws
  -> LingxiModelWeights {
  let hidden = manifest.spec.hidden
  let layers = manifest.spec.layers
  let heads = manifest.spec.heads
  let inter = manifest.spec.intermediate
  guard hidden % heads == 0 else {
    throw makeError("lingxi: hidden \(hidden) is not divisible by heads \(heads)")
  }
  let headDim = hidden / heads
  guard headDim % 2 == 0 else {
    throw makeError("lingxi: head_dim \(headDim) must be even")
  }

  let embNorm = try lingxiGetF32(
    graph, "m.network.model.embeddings.norm.weight", [Int64(hidden)]
  )
  let finalNorm = try lingxiGetF32(
    graph, "m.network.model.final_norm.weight", [Int64(hidden)]
  )
  let headNorm = try lingxiGetF32(
    graph, "m.network.lm_head.norm.weight", [Int64(hidden)]
  )
  let headDense = try lingxiGetF32(
    graph, "m.network.lm_head.dense.weight", [Int64(hidden), Int64(hidden)]
  )

  let (decoder, decoderDims) = try lingxiGetF32AnyShape(graph, "m.network.decoder.weight")
  guard decoderDims.count == 2,
        decoderDims[1] == Int64(hidden),
        decoderDims[0] == Int64(vocab.charCount + 8)
  else {
    throw makeError("lingxi: decoder weight shape \(decoderDims) does not match vocab")
  }
  let rows = Int(decoderDims[0])

  let baseEmb = try lingxiGetF32(
    graph, "m.base_embedding.weight", [Int64(vocab.baseCount + 2), Int64(hidden)]
  )

  let (toneEmb, toneDims) = try lingxiGetF32AnyShape(graph, "m.tone_embedding.weight")
  guard toneDims.count == 2,
        toneDims[1] == Int64(hidden),
        toneDims[0] >= 6
  else {
    throw makeError("lingxi: tone_embedding shape \(toneDims)")
  }

  let (typeEmb, typeDims) = try lingxiGetF32AnyShape(graph, "m.type_embedding.weight")
  guard typeDims.count == 2,
        typeDims[1] == Int64(hidden),
        typeDims[0] == 3
  else {
    throw makeError("lingxi: type_embedding shape \(typeDims)")
  }

  // Collect the 6*layers MatMul linears in graph order: q, k, v, o, up, down.
  var linears: [Int] = []
  for (index, node) in graph.nodes.enumerated() {
    if node.op == "MatMul", lingxiNodeInputIsInit(graph, node, 1) {
      linears.append(index)
    }
  }
  guard linears.count == 6 * layers else {
    throw makeError("lingxi: found \(linears.count) MatMul linears, want \(6 * layers)")
  }

  let widths: [(String, [Int64])] = [
    ("q", [Int64(hidden), Int64(hidden)]),
    ("k", [Int64(hidden), Int64(hidden)]),
    ("v", [Int64(hidden), Int64(hidden)]),
    ("o", [Int64(hidden), Int64(hidden)]),
    ("up", [Int64(hidden), Int64(2 * inter)]),
    ("down", [Int64(inter), Int64(hidden)]),
  ]

  var layersW: [LingxiLayerWeights] = []
  layersW.reserveCapacity(layers)
  for l in 0 ..< layers {
    let widx = Array(linears[(6 * l) ..< (6 * l + 6)])
    var weights: [[Float]] = Array(repeating: [], count: 6)
    for j in 0 ..< 6 {
      let node = graph.nodes[widx[j]]
      guard lingxiNodeInputIsInit(graph, node, 1) else {
        throw makeError("lingxi: linear \(widx[j]) input is not an initializer")
      }
      let name = node.inputs[1]
      let dims = widths[j].1
      let raw: [Float]
      do {
        raw = try lingxiGetF32(graph, name, dims)
      } catch {
        throw makeError(
          "lingxi: layer \(l) \(widths[j].0): \(error.localizedDescription)"
        )
      }
      weights[j] = lingxiTranspose2D(raw, rows: Int(dims[0]), cols: Int(dims[1]))
    }

    let attnNormWeightName: String
    var attnNorm: [Float]?
    if l == 0 {
      attnNormWeightName = "m.network.model.embeddings.norm.weight"
    } else {
      attnNormWeightName = "m.network.model.layers.\(l).attn_norm.weight"
      attnNorm = try lingxiGetF32(graph, attnNormWeightName, [Int64(hidden)])
    }
    let attnLN = try lingxiFindLayerNormByWeight(graph, attnNormWeightName)
    guard let attnOutput = attnLN.outputs.first else {
      throw makeError("lingxi: layer \(l) attn LayerNormalization has no output")
    }
    for j in 0 ..< 3 {
      let node = graph.nodes[widx[j]]
      guard let input = node.inputs.first, input == attnOutput else {
        throw makeError("lingxi: layer \(l) q/k/v input mismatch")
      }
    }

    let mlpNormName = "m.network.model.layers.\(l).mlp_norm.weight"
    let mlpNorm = try lingxiGetF32(graph, mlpNormName, [Int64(hidden)])
    let mlpLN = try lingxiFindLayerNormByWeight(graph, mlpNormName)
    guard let mlpOutput = mlpLN.outputs.first else {
      throw makeError("lingxi: layer \(l) mlp LayerNormalization has no output")
    }
    let upNode = graph.nodes[widx[4]]
    guard let upInput = upNode.inputs.first, upInput == mlpOutput else {
      throw makeError("lingxi: layer \(l) up input mismatch")
    }

    layersW.append(LingxiLayerWeights(
      attnNorm: attnNorm,
      mlpNorm: mlpNorm,
      q: weights[0],
      k: weights[1],
      v: weights[2],
      o: weights[3],
      up: weights[4],
      down: weights[5]
    ))
  }

  // RoPE frequencies: a MatMul whose first input is an initializer with
  // shape [1, head_dim/2, 1].
  var invFreq: [Float] = []
  var found = 0
  let ropeDims: [Int64] = [1, Int64(headDim / 2), 1]
  for node in graph.nodes {
    guard node.op == "MatMul", let first = node.inputs.first,
          let tensor = graph.inits[first] else {
      continue
    }
    if lingxiSameDims(tensor.dims, ropeDims) {
      found += 1
      guard tensor.dataType == 1, tensor.f32.count == headDim / 2 else {
        throw makeError("lingxi: unsupported RoPE inv_freq tensor")
      }
      invFreq = tensor.f32
    }
  }
  guard found == 1 else {
    throw makeError("lingxi: expected one RoPE inv_freq matrix, found \(found)")
  }

  // Head dense Gemm must use transB=1.
  var denseGemmFound = false
  for node in graph.nodes {
    guard node.op == "Gemm",
          node.inputs.count >= 2,
          node.inputs[1] == "m.network.lm_head.dense.weight" else {
      continue
    }
    guard let attr = node.attrs["transB"], attr.i == 1 else {
      throw makeError("lingxi: head dense Gemm must have transB=1")
    }
    denseGemmFound = true
  }
  guard denseGemmFound else {
    throw makeError("lingxi: missing head dense Gemm")
  }

  // Output head: LogSoftmax <- Gemm(transB=1) with bias/out_ids from GatherND.
  var logSoftmax: LingxiONNXNode?
  for node in graph.nodes where node.op == "LogSoftmax" {
    if logSoftmax != nil {
      throw makeError("lingxi: multiple LogSoftmax nodes")
    }
    logSoftmax = node
  }
  guard let softmax = logSoftmax, let softmaxInput = softmax.inputs.first else {
    throw makeError("lingxi: missing LogSoftmax")
  }
  let gemmIndex = lingxiFindProducer(graph, softmaxInput)
  guard gemmIndex >= 0, graph.nodes[gemmIndex].op == "Gemm" else {
    throw makeError("lingxi: LogSoftmax input is not a Gemm")
  }
  let outGemm = graph.nodes[gemmIndex]
  guard let outAttr = outGemm.attrs["transB"], outAttr.i == 1 else {
    throw makeError("lingxi: output Gemm must have transB=1")
  }
  guard outGemm.inputs.count >= 3 else {
    throw makeError("lingxi: output Gemm has no bias")
  }
  let biasInit: LingxiONNXTensor
  do {
    biasInit = try lingxiTraceInitializer(graph, outGemm.inputs[2], 0)
  } catch {
    throw makeError("lingxi: output bias: \(error.localizedDescription)")
  }
  guard biasInit.dataType == 1, biasInit.f32.count == rows else {
    throw makeError("lingxi: full output bias shape mismatch")
  }
  let outBiasFull = biasInit.f32

  var idsInit: LingxiONNXTensor?
  let biasProducer = lingxiFindProducer(graph, outGemm.inputs[2])
  if biasProducer >= 0 {
    let producer = graph.nodes[biasProducer]
    if producer.op == "GatherND", producer.inputs.count >= 2 {
      if let traced = try? lingxiTraceInitializer(graph, producer.inputs[1], 0) {
        idsInit = traced
      }
    }
  }
  if idsInit == nil {
    // Fallback: identify the unique 1-D int64 initializer with the
    // expected output-row count and the character mapping.
    let wantLen = vocab.charCount + 2
    for (_, tensor) in graph.inits {
      guard tensor.dataType == 7,
            tensor.i64.count == wantLen,
            tensor.dims.count == 1 else {
        continue
      }
      var ok = true
      for i in 0 ..< vocab.charCount {
        if tensor.i64[i + 2] != Int64(i) + lingxiCharOffset {
          ok = false
          break
        }
      }
      if ok {
        if idsInit != nil {
          throw makeError("lingxi: ambiguous out_ids initializer")
        }
        idsInit = tensor
      }
    }
  }
  guard let ids = idsInit, ids.dataType == 7 else {
    throw makeError("lingxi: cannot identify out_ids")
  }
  guard ids.i64.count == vocab.charCount + 2 else {
    throw makeError(
      "lingxi: out_ids length \(ids.i64.count), want \(vocab.charCount + 2)"
    )
  }
  let outIDs = ids.i64
  let nOut = outIDs.count
  var outBias = [Float](repeating: 0, count: nOut)
  var seenIDs = Set<Int64>()
  for (i, id) in outIDs.enumerated() {
    guard id >= 0, id < Int64(rows), !seenIDs.contains(id) else {
      throw makeError("lingxi: out_ids range/duplicate")
    }
    seenIDs.insert(id)
    let bias = outBiasFull[Int(id)]
    guard bias.isFinite else {
      throw makeError("lingxi: output bias is not finite")
    }
    outBias[i] = bias
  }
  for i in 0 ..< vocab.charCount {
    guard outIDs[i + 2] == Int64(i) + lingxiCharOffset else {
      throw makeError("lingxi: out_ids mapping mismatch at \(i)")
    }
  }

  return LingxiModelWeights(
    manifest: manifest,
    vocab: vocab,
    hidden: hidden,
    layers: layers,
    heads: heads,
    headDim: headDim,
    inter: inter,
    rows: rows,
    nOut: nOut,
    eps: Float(1e-5),
    scale: Float(1.0 / sqrt(Double(headDim))),
    invFreq: invFreq,
    embNorm: embNorm,
    finalNorm: finalNorm,
    headNorm: headNorm,
    headDense: headDense,
    decoder: decoder,
    baseEmb: baseEmb,
    toneEmb: toneEmb,
    typeEmb: typeEmb,
    outIDs: outIDs,
    outBias: outBias,
    outBiasFull: outBiasFull,
    layersW: layersW
  )
}

private func lingxiLayerNormRow(
  _ x: [Float], offset: Int, weight: [Float], eps: Float
)
  -> [Float] {
  let d = weight.count
  var mean = 0.0
  for i in 0 ..< d {
    mean += Double(x[offset + i])
  }
  mean /= Double(d)
  var variance = 0.0
  for i in 0 ..< d {
    let diff = Double(x[offset + i]) - mean
    variance += diff * diff
  }
  variance /= Double(d)
  let inv = Float(1.0 / sqrt(variance + Double(eps)))
  var out = [Float](repeating: 0, count: d)
  for i in 0 ..< d {
    out[i] = Float((Double(x[offset + i]) - mean) * Double(inv)) * weight[i]
  }
  return out
}

private func lingxiLayerNormRows(
  _ x: [Float], count: Int, hidden: Int, weight: [Float], eps: Float
)
  -> [Float] {
  var out = [Float](repeating: 0, count: count * hidden)
  for row in 0 ..< count {
    let normalized = lingxiLayerNormRow(
      x, offset: row * hidden, weight: weight, eps: eps
    )
    let base = row * hidden
    for i in 0 ..< hidden {
      out[base + i] = normalized[i]
    }
  }
  return out
}

private func lingxiGelu(_ value: Float) -> Float {
  let x = Double(value)
  return Float(x * 0.5 * (1.0 + erf(x / Double(2.0).squareRoot())))
}

private func lingxiTranspose2D(_ src: [Float], rows: Int, cols: Int) -> [Float] {
  var dst = [Float](repeating: 0, count: rows * cols)
  for i in 0 ..< rows {
    for j in 0 ..< cols {
      dst[j * rows + i] = src[i * cols + j]
    }
  }
  return dst
}

private func lingxiMatmulOut(
  x: [Float], m: Int, k: Int, n: Int, wt: [Float], rowIndex: [Int64]
)
  -> [Float] {
  var y = [Float](repeating: 0, count: m * n)
  if m == 0 || k == 0 || n == 0 {
    return y
  }
  let groups = (m + 3) / 4
  let workers = max(1, min(ProcessInfo.processInfo.activeProcessorCount, groups))
  x.withUnsafeBufferPointer { xb in
    wt.withUnsafeBufferPointer { wb in
      y.withUnsafeMutableBufferPointer { yb in
        guard let xBase = xb.baseAddress, let wBase = wb.baseAddress,
              let yBase = yb.baseAddress else {
          return
        }
        let hasRowIndex = !rowIndex.isEmpty
        @inline(__always)
        func rowOffset(_ j: Int) -> Int {
          if hasRowIndex {
            return Int(rowIndex[j]) * k
          }
          return j * k
        }
        let work = LingxiConcurrentWork { (group: Int) in
          let r0 = group * 4
          let rows = min(4, m - r0)
          var jStart = 0
          while jStart < n {
            let jEnd = min(jStart + 32, n)
            if rows == 4 {
              let x0 = xBase.advanced(by: r0 * k)
              let x1 = xBase.advanced(by: (r0 + 1) * k)
              let x2 = xBase.advanced(by: (r0 + 2) * k)
              let x3 = xBase.advanced(by: (r0 + 3) * k)
              var j = jStart
              while j + 4 <= jEnd {
                let w0 = wBase.advanced(by: rowOffset(j))
                let w1 = wBase.advanced(by: rowOffset(j + 1))
                let w2 = wBase.advanced(by: rowOffset(j + 2))
                let w3 = wBase.advanced(by: rowOffset(j + 3))
                var s00: Float = 0
                var s01: Float = 0
                var s02: Float = 0
                var s03: Float = 0
                var s10: Float = 0
                var s11: Float = 0
                var s12: Float = 0
                var s13: Float = 0
                var s20: Float = 0
                var s21: Float = 0
                var s22: Float = 0
                var s23: Float = 0
                var s30: Float = 0
                var s31: Float = 0
                var s32: Float = 0
                var s33: Float = 0
                for t in 0 ..< k {
                  let a0 = x0[t]
                  let a1 = x1[t]
                  let a2 = x2[t]
                  let a3 = x3[t]
                  let b0 = w0[t]
                  let b1 = w1[t]
                  let b2 = w2[t]
                  let b3 = w3[t]
                  s00 += a0 * b0
                  s01 += a0 * b1
                  s02 += a0 * b2
                  s03 += a0 * b3
                  s10 += a1 * b0
                  s11 += a1 * b1
                  s12 += a1 * b2
                  s13 += a1 * b3
                  s20 += a2 * b0
                  s21 += a2 * b1
                  s22 += a2 * b2
                  s23 += a2 * b3
                  s30 += a3 * b0
                  s31 += a3 * b1
                  s32 += a3 * b2
                  s33 += a3 * b3
                }
                let o0 = (r0 + 0) * n + j
                let o1 = (r0 + 1) * n + j
                let o2 = (r0 + 2) * n + j
                let o3 = (r0 + 3) * n + j
                yBase[o0] = s00
                yBase[o0 + 1] = s01
                yBase[o0 + 2] = s02
                yBase[o0 + 3] = s03
                yBase[o1] = s10
                yBase[o1 + 1] = s11
                yBase[o1 + 2] = s12
                yBase[o1 + 3] = s13
                yBase[o2] = s20
                yBase[o2 + 1] = s21
                yBase[o2 + 2] = s22
                yBase[o2 + 3] = s23
                yBase[o3] = s30
                yBase[o3 + 1] = s31
                yBase[o3 + 2] = s32
                yBase[o3 + 3] = s33
                j += 4
              }
              while j < jEnd {
                let w = wBase.advanced(by: rowOffset(j))
                var s0: Float = 0
                var s1: Float = 0
                var s2: Float = 0
                var s3: Float = 0
                for t in 0 ..< k {
                  let wv = w[t]
                  s0 += x0[t] * wv
                  s1 += x1[t] * wv
                  s2 += x2[t] * wv
                  s3 += x3[t] * wv
                }
                yBase[(r0 + 0) * n + j] = s0
                yBase[(r0 + 1) * n + j] = s1
                yBase[(r0 + 2) * n + j] = s2
                yBase[(r0 + 3) * n + j] = s3
                j += 1
              }
            } else {
              for j in jStart ..< jEnd {
                let w = wBase.advanced(by: rowOffset(j))
                for rr in 0 ..< rows {
                  let xr = xBase.advanced(by: (r0 + rr) * k)
                  var sum: Float = 0
                  for t in 0 ..< k {
                    sum += xr[t] * w[t]
                  }
                  yBase[(r0 + rr) * n + j] = sum
                }
              }
            }
            jStart = jEnd
          }
        }
        if workers == 1 || groups < 2 {
          for g in 0 ..< groups {
            work(g)
          }
        } else {
          DispatchQueue.concurrentPerform(iterations: groups) { group in
            work(group)
          }
        }
      }
    }
  }
  return y
}

private func lingxiApplyRoPE(
  _ t: inout [Float], L: Int, hidden: Int, heads: Int, headDim: Int,
  cosT: [Float], sinT: [Float]
) {
  let half = headDim / 2
  t.withUnsafeMutableBufferPointer { tb in
    cosT.withUnsafeBufferPointer { cb in
      sinT.withUnsafeBufferPointer { sb in
        guard let tBase = tb.baseAddress, let cBase = cb.baseAddress,
              let sBase = sb.baseAddress else {
          return
        }
        for i in 0 ..< L {
          for h in 0 ..< heads {
            let base = i * hidden + h * headDim
            let angleBase = i * half
            for d in 0 ..< half {
              let c = cBase[angleBase + d]
              let s = sBase[angleBase + d]
              let x1 = tBase[base + d]
              let x2 = tBase[base + d + half]
              tBase[base + d] = x1 * c - x2 * s
              tBase[base + d + half] = x2 * c + x1 * s
            }
          }
        }
      }
    }
  }
}

private func lingxiDot32(
  _ a: UnsafeBufferPointer<Float>, _ aOffset: Int,
  _ b: UnsafeBufferPointer<Float>, _ bOffset: Int,
  _ count: Int
)
  -> Float {
  var s0: Float = 0
  var s1: Float = 0
  var s2: Float = 0
  var s3: Float = 0
  var i = 0
  while i + 4 <= count {
    s0 += a[aOffset + i] * b[bOffset + i]
    s1 += a[aOffset + i + 1] * b[bOffset + i + 1]
    s2 += a[aOffset + i + 2] * b[bOffset + i + 2]
    s3 += a[aOffset + i + 3] * b[bOffset + i + 3]
    i += 4
  }
  var sum = s0 + s1 + s2 + s3
  while i < count {
    sum += a[aOffset + i] * b[bOffset + i]
    i += 1
  }
  return sum
}

private func lingxiAttention(
  q: [Float], k: [Float], v: [Float], mask: [Bool], L: Int,
  hidden: Int, heads: Int, headDim: Int, scale: Float
)
  -> [Float] {
  var out = [Float](repeating: 0, count: L * hidden)
  var scores = [Double](repeating: 0, count: L)
  q.withUnsafeBufferPointer { qb in
    k.withUnsafeBufferPointer { kb in
      v.withUnsafeBufferPointer { vb in
        mask.withUnsafeBufferPointer { mb in
          out.withUnsafeMutableBufferPointer { ob in
            for h in 0 ..< heads {
              for i in 0 ..< L {
                let qiBase = i * hidden + h * headDim
                var any = false
                var maxValue = -Double.infinity
                for j in 0 ..< L {
                  if !mb[i * L + j] {
                    continue
                  }
                  let kjBase = j * hidden + h * headDim
                  let score = Double(lingxiDot32(
                    qb, qiBase, kb, kjBase, headDim
                  )) * Double(scale)
                  scores[j] = score
                  if score > maxValue {
                    maxValue = score
                  }
                  any = true
                }
                if !any {
                  maxValue = 0
                  for j in 0 ..< L {
                    scores[j] = 0
                  }
                }
                var sum = 0.0
                for j in 0 ..< L {
                  if !any || mb[i * L + j] {
                    scores[j] = exp(scores[j] - maxValue)
                    sum += scores[j]
                  } else {
                    scores[j] = 0
                  }
                }
                if sum == 0 {
                  sum = 1
                }
                let oiBase = i * hidden + h * headDim
                for j in 0 ..< L {
                  let weight = Float(scores[j] / sum)
                  if weight == 0 {
                    continue
                  }
                  let vjBase = j * hidden + h * headDim
                  for d in 0 ..< headDim {
                    ob[oiBase + d] += weight * vb[vjBase + d]
                  }
                }
              }
            }
          }
        }
      }
    }
  }
  return out
}

private func lingxiForward(
  _ weights: LingxiModelWeights, _ seq: LingxiSeqInputs
) throws
  -> [Double] {
  let L = seq.L
  let D = weights.hidden
  let heads = weights.heads
  let headDim = weights.headDim
  let inter = weights.inter
  let half = headDim / 2
  let baseRows = weights.baseEmb.count / D
  let toneRows = weights.toneEmb.count / D
  let typeRows = weights.typeEmb.count / D

  var h = [Float](repeating: 0, count: L * D)
  for i in 0 ..< L {
    let type = seq.types[i]
    guard type >= 0, type < Int64(typeRows) else {
      throw makeError("lingxi: type id out of range")
    }
    let typeOffset = Int(type) * D
    if type == 1 {
      let base = seq.bases[i]
      let tone = seq.tones[i]
      guard base >= 0, base < Int64(baseRows),
            tone >= 0, tone < Int64(toneRows) else {
        throw makeError("lingxi: base/tone index out of range")
      }
      let baseOffset = Int(base) * D
      let toneOffset = Int(tone) * D
      let dst = i * D
      for d in 0 ..< D {
        h[dst + d] = weights.baseEmb[baseOffset + d]
          + weights.toneEmb[toneOffset + d]
          + weights.typeEmb[typeOffset + d]
      }
    } else {
      let id = seq.ids[i]
      guard id >= 0, id < Int64(weights.rows) else {
        throw makeError("lingxi: token id out of range")
      }
      let tokenOffset = Int(id) * D
      let dst = i * D
      for d in 0 ..< D {
        h[dst + d] = weights.decoder[tokenOffset + d]
          + weights.typeEmb[typeOffset + d]
      }
    }
  }
  h = lingxiLayerNormRows(
    h, count: L, hidden: D, weight: weights.embNorm, eps: weights.eps
  )

  var cosT = [Float](repeating: 0, count: L * half)
  var sinT = [Float](repeating: 0, count: L * half)
  for i in 0 ..< L {
    let position = seq.positions[i]
    for d in 0 ..< half {
      let angle = Float(position) * weights.invFreq[d]
      cosT[i * half + d] = Float(cos(Double(angle)))
      sinT[i * half + d] = Float(sin(Double(angle)))
    }
  }

  for l in 0 ..< weights.layers {
    let layer = weights.layersW[l]
    var attnIn = h
    if let attnNorm = layer.attnNorm {
      attnIn = lingxiLayerNormRows(
        h, count: L, hidden: D, weight: attnNorm, eps: weights.eps
      )
    }
    var q = lingxiMatmulOut(
      x: attnIn, m: L, k: D, n: D, wt: layer.q, rowIndex: []
    )
    var k = lingxiMatmulOut(
      x: attnIn, m: L, k: D, n: D, wt: layer.k, rowIndex: []
    )
    let v = lingxiMatmulOut(
      x: attnIn, m: L, k: D, n: D, wt: layer.v, rowIndex: []
    )
    lingxiApplyRoPE(
      &q, L: L, hidden: D, heads: heads, headDim: headDim,
      cosT: cosT, sinT: sinT
    )
    lingxiApplyRoPE(
      &k, L: L, hidden: D, heads: heads, headDim: headDim,
      cosT: cosT, sinT: sinT
    )
    let attn = lingxiAttention(
      q: q, k: k, v: v, mask: seq.mask, L: L,
      hidden: D, heads: heads, headDim: headDim, scale: weights.scale
    )
    let o = lingxiMatmulOut(
      x: attn, m: L, k: D, n: D, wt: layer.o, rowIndex: []
    )
    for index in 0 ..< h.count {
      h[index] += o[index]
    }

    let normalized = lingxiLayerNormRows(
      h, count: L, hidden: D, weight: layer.mlpNorm, eps: weights.eps
    )
    let u = lingxiMatmulOut(
      x: normalized, m: L, k: D, n: 2 * inter, wt: layer.up, rowIndex: []
    )
    var act = [Float](repeating: 0, count: L * inter)
    for r in 0 ..< L {
      let sourceBase = r * 2 * inter
      let destBase = r * inter
      for j in 0 ..< inter {
        let gate = u[sourceBase + j]
        let upValue = u[sourceBase + inter + j]
        act[destBase + j] = lingxiGelu(gate) * upValue
      }
    }
    let down = lingxiMatmulOut(
      x: act, m: L, k: inter, n: D, wt: layer.down, rowIndex: []
    )
    for index in 0 ..< h.count {
      h[index] += down[index]
    }
  }

  let P = seq.projPos.count
  var projIn = [Float](repeating: 0, count: P * D)
  for p in 0 ..< P {
    let row = Int(seq.projPos[p])
    guard row >= 0, row < L else {
      throw makeError("lingxi: proj_pos out of range")
    }
    let norm = lingxiLayerNormRow(
      h, offset: row * D, weight: weights.finalNorm, eps: weights.eps
    )
    let dst = p * D
    for d in 0 ..< D {
      projIn[dst + d] = norm[d]
    }
  }
  let denseAll = lingxiMatmulOut(
    x: projIn, m: P, k: D, n: D, wt: weights.headDense, rowIndex: []
  )
  var g = [Float](repeating: 0, count: P * D)
  for p in 0 ..< P {
    let base = p * D
    var dense = [Float](repeating: 0, count: D)
    for d in 0 ..< D {
      dense[d] = lingxiGelu(denseAll[base + d])
    }
    let norm = lingxiLayerNormRow(
      dense, offset: 0, weight: weights.headNorm, eps: weights.eps
    )
    for d in 0 ..< D {
      g[base + d] = norm[d]
    }
  }

  var uses = [[(row: Int, id: Int64)]](repeating: [], count: P)
  let R = seq.R
  let N = seq.N
  guard seq.targetNode.count == R * N, seq.targetIDs.count == R * N else {
    throw makeError("lingxi: target arrays have wrong length")
  }
  for r in 0 ..< R {
    for i in 0 ..< N {
      let idx = r * N + i
      let p = Int(seq.targetNode[idx])
      let tid = seq.targetIDs[idx]
      guard p >= 0, p < P, tid >= 0, tid < Int64(weights.nOut) else {
        throw makeError("lingxi: target node/id out of range")
      }
      uses[p].append((row: r, id: tid))
    }
  }

  var logits = lingxiMatmulOut(
    x: g, m: P, k: D, n: weights.nOut, wt: weights.decoder, rowIndex: weights.outIDs
  )
  var logProbs = [[Double]](repeating: [], count: P)
  for p in 0 ..< P {
    let base = p * weights.nOut
    var maxValue = -Float.infinity
    for j in 0 ..< weights.nOut {
      let value = logits[base + j] + weights.outBias[j]
      logits[base + j] = value
      if value > maxValue {
        maxValue = value
      }
    }
    var sum = 0.0
    for j in 0 ..< weights.nOut {
      sum += exp(Double(logits[base + j] - maxValue))
    }
    let logSum = log(sum)
    var lp: [Double] = []
    lp.reserveCapacity(uses[p].count)
    for use in uses[p] {
      lp.append(
        Double(logits[base + Int(use.id)]) - Double(maxValue) - logSum
      )
    }
    logProbs[p] = lp
  }
  var sums = [Double](repeating: 0, count: R)
  for p in 0 ..< P {
    let list = uses[p]
    let lps = logProbs[p]
    for i in 0 ..< list.count {
      sums[list[i].row] += lps[i]
    }
  }
  return try lingxiFold(sums, candidates: seq.candidates, rows: R)
}
