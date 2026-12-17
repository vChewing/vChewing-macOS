// (c) 2026 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation

// MARK: - LingxiONNXTensor

/// Minimal ONNX protobuf model structures needed by the Lingxi select
/// decoder. The graph is never executed generically: weights are extracted
/// from the fixed 0c-sequence structure and run by a dedicated forward pass.
struct LingxiONNXTensor {
  var name: String = ""
  var dims: [Int64] = []
  var dataType: Int64 = 0
  var f32: [Float] = []
  var i64: [Int64] = []
  var external: Bool = false
}

// MARK: - LingxiONNXAttribute

struct LingxiONNXAttribute {
  var typ: Int64 = 0
  var i: Int64 = 0
  var f: Float = 0
}

// MARK: - LingxiONNXNode

struct LingxiONNXNode {
  var op: String = ""
  var name: String = ""
  var inputs: [String] = []
  var outputs: [String] = []
  var attrs: [String: LingxiONNXAttribute] = [:]
}

// MARK: - LingxiONNXGraph

struct LingxiONNXGraph {
  var inputs: [String] = []
  var outputs: [String] = []
  var nodes: [LingxiONNXNode] = []
  var inits: [String: LingxiONNXTensor] = [:]
}

let lingxiSelectOps: Set<String> = [
  "Mul", "MatMul", "Add", "Transpose", "Reshape", "Slice", "Concat",
  "LayerNormalization", "Neg", "Div", "Erf", "Unsqueeze", "Softmax",
  "Split", "Gather", "GatherND", "Where", "Gemm", "Shape", "Equal",
  "Expand", "Not", "Cast", "Cos", "Sin", "LogSoftmax", "ReduceSum",
]

let lingxiSelectInputs: [String] = [
  "ids", "bases", "tones", "types", "positions",
  "mask", "proj_pos", "target_node", "target_ids",
]

private func lingxiProtoError(_ message: String) -> Error {
  makeError("lingxi: parse ONNX: \(message)")
}

/// Reads a protobuf base-128 varint with the same overflow bounds as Go's
/// `encoding/binary.Uvarint`.
private func lingxiReadVarint(
  _ buf: UnsafeBufferPointer<UInt8>, _ cursor: inout Int, _ end: Int
) throws
  -> UInt64 {
  var result: UInt64 = 0
  var index = 0
  while true {
    guard cursor < end, index < 10 else {
      throw lingxiProtoError("bad protobuf varint")
    }
    let byte = buf[cursor]
    cursor += 1
    if index == 9, byte > 1 {
      throw lingxiProtoError("bad protobuf varint")
    }
    result |= UInt64(byte & 0x7F) << UInt64(index * 7)
    if byte < 0x80 {
      return result
    }
    index += 1
  }
}

/// Iterates protobuf fields in `[start, end)`. `vStart`/`vEnd` is the byte
/// payload for length-delimited/fixed-width fields and empty for varints.
private func lingxiForEachField(
  _ buf: UnsafeBufferPointer<UInt8>,
  _ start: Int,
  _ end: Int,
  _ body: (_ num: Int, _ wire: Int, _ vStart: Int, _ vEnd: Int, _ u: UInt64) throws -> ()
) throws {
  guard start >= 0, end >= start, end <= buf.count else {
    throw lingxiProtoError("truncated protobuf field")
  }
  var cursor = start
  while cursor < end {
    let key = try lingxiReadVarint(buf, &cursor, end)
    let num = Int(key >> 3)
    let wire = Int(key & 7)
    var vStart = cursor
    var vEnd = cursor
    var u: UInt64 = 0
    switch wire {
    case 0:
      u = try lingxiReadVarint(buf, &cursor, end)
      vStart = cursor
      vEnd = cursor
    case 1:
      guard cursor <= end - 8 else {
        throw lingxiProtoError("truncated protobuf fixed64")
      }
      vStart = cursor
      vEnd = cursor + 8
      cursor = vEnd
    case 2:
      let length = try lingxiReadVarint(buf, &cursor, end)
      guard length <= UInt64(end - cursor) else {
        throw lingxiProtoError("truncated protobuf field")
      }
      vStart = cursor
      vEnd = cursor + Int(length)
      cursor = vEnd
    case 5:
      guard cursor <= end - 4 else {
        throw lingxiProtoError("truncated protobuf fixed32")
      }
      vStart = cursor
      vEnd = cursor + 4
      cursor = vEnd
    default:
      throw lingxiProtoError("unsupported protobuf wire type \(wire)")
    }
    try body(num, wire, vStart, vEnd, u)
  }
}

private func lingxiParseDims(
  _ buf: UnsafeBufferPointer<UInt8>, _ start: Int, _ end: Int
) throws
  -> [Int64] {
  var out: [Int64] = []
  var cursor = start
  while cursor < end {
    let value = try lingxiReadVarint(buf, &cursor, end)
    out.append(Int64(bitPattern: value))
  }
  return out
}

private func lingxiLittleUInt32(
  _ buf: UnsafeBufferPointer<UInt8>, _ offset: Int
)
  -> UInt32 {
  UInt32(buf[offset])
    | (UInt32(buf[offset + 1]) << 8)
    | (UInt32(buf[offset + 2]) << 16)
    | (UInt32(buf[offset + 3]) << 24)
}

private func lingxiLittleUInt64(
  _ buf: UnsafeBufferPointer<UInt8>, _ offset: Int
)
  -> UInt64 {
  UInt64(buf[offset])
    | (UInt64(buf[offset + 1]) << 8)
    | (UInt64(buf[offset + 2]) << 16)
    | (UInt64(buf[offset + 3]) << 24)
    | (UInt64(buf[offset + 4]) << 32)
    | (UInt64(buf[offset + 5]) << 40)
    | (UInt64(buf[offset + 6]) << 48)
    | (UInt64(buf[offset + 7]) << 56)
}

private func lingxiDataString(
  _ buf: UnsafeBufferPointer<UInt8>, _ start: Int, _ end: Int
)
  -> String {
  if start >= end { return "" }
  return String(decoding: buf[start ..< end], as: UTF8.self)
}

private func lingxiParseTensor(
  _ buf: UnsafeBufferPointer<UInt8>, _ start: Int, _ end: Int
) throws
  -> LingxiONNXTensor {
  var tensor = LingxiONNXTensor()
  var packedDimRanges: [(Int, Int)] = []
  var floatData: [Float] = []
  var intData: [Int64] = []
  var rawStart = -1
  var rawEnd = -1

  try lingxiForEachField(buf, start, end) { num, wire, vStart, vEnd, u in
    switch num {
    case 1:
      if wire == 0 {
        tensor.dims.append(Int64(bitPattern: u))
      } else if wire == 2 {
        packedDimRanges.append((vStart, vEnd))
      }
    case 2:
      if wire == 0 {
        tensor.dataType = Int64(bitPattern: u)
      }
    case 4:
      if wire == 2 {
        var i = vStart
        while i + 4 <= vEnd {
          floatData.append(Float(bitPattern: lingxiLittleUInt32(buf, i)))
          i += 4
        }
      } else if wire == 5 {
        floatData.append(Float(bitPattern: lingxiLittleUInt32(buf, vStart)))
      }
    case 7:
      if wire == 0 {
        intData.append(Int64(bitPattern: u))
      } else if wire == 2 {
        var cursor = vStart
        while cursor < vEnd {
          let value = try lingxiReadVarint(buf, &cursor, vEnd)
          intData.append(Int64(bitPattern: value))
        }
      }
    case 8:
      tensor.name = lingxiDataString(buf, vStart, vEnd)
    case 9:
      rawStart = vStart
      rawEnd = vEnd
    case 13:
      tensor.external = true
    case 14:
      if wire == 0, u != 0 {
        tensor.external = true
      }
    default:
      break
    }
  }

  for range in packedDimRanges {
    let packed = try lingxiParseDims(buf, range.0, range.1)
    tensor.dims.append(contentsOf: packed)
  }

  switch tensor.dataType {
  case 1: // FLOAT
    if rawStart >= 0, rawEnd > rawStart {
      let length = rawEnd - rawStart
      guard length % 4 == 0 else {
        throw lingxiProtoError("tensor \(tensor.name): bad float raw length")
      }
      var values: [Float] = []
      values.reserveCapacity(length / 4)
      var i = rawStart
      while i + 4 <= rawEnd {
        values.append(Float(bitPattern: lingxiLittleUInt32(buf, i)))
        i += 4
      }
      tensor.f32 = values
    } else {
      tensor.f32 = floatData
    }
  case 7: // INT64
    if rawStart >= 0, rawEnd > rawStart {
      let length = rawEnd - rawStart
      guard length % 8 == 0 else {
        throw lingxiProtoError("tensor \(tensor.name): bad int64 raw length")
      }
      var values: [Int64] = []
      values.reserveCapacity(length / 8)
      var i = rawStart
      while i + 8 <= rawEnd {
        values.append(Int64(bitPattern: lingxiLittleUInt64(buf, i)))
        i += 8
      }
      tensor.i64 = values
    } else {
      tensor.i64 = intData
    }
  default:
    break
  }
  return tensor
}

private func lingxiParseAttribute(
  _ buf: UnsafeBufferPointer<UInt8>, _ start: Int, _ end: Int
) throws
  -> (String, LingxiONNXAttribute) {
  var name = ""
  var attr = LingxiONNXAttribute()
  try lingxiForEachField(buf, start, end) { num, wire, vStart, vEnd, u in
    switch num {
    case 1:
      name = lingxiDataString(buf, vStart, vEnd)
    case 2:
      if wire == 5 {
        attr.f = Float(bitPattern: lingxiLittleUInt32(buf, vStart))
      }
    case 3:
      if wire == 0 {
        attr.i = Int64(bitPattern: u)
      }
    case 20:
      if wire == 0 {
        attr.typ = Int64(bitPattern: u)
      }
    default:
      break
    }
  }
  return (name, attr)
}

private func lingxiParseNode(
  _ buf: UnsafeBufferPointer<UInt8>, _ start: Int, _ end: Int
) throws
  -> LingxiONNXNode {
  var node = LingxiONNXNode()
  try lingxiForEachField(buf, start, end) { num, _, vStart, vEnd, _ in
    switch num {
    case 1:
      node.inputs.append(lingxiDataString(buf, vStart, vEnd))
    case 2:
      node.outputs.append(lingxiDataString(buf, vStart, vEnd))
    case 3:
      node.name = lingxiDataString(buf, vStart, vEnd)
    case 4:
      node.op = lingxiDataString(buf, vStart, vEnd)
    case 5:
      let (name, attr) = try lingxiParseAttribute(buf, vStart, vEnd)
      node.attrs[name] = attr
    default:
      break
    }
  }
  return node
}

private func lingxiParseValueInfo(
  _ buf: UnsafeBufferPointer<UInt8>, _ start: Int, _ end: Int
) throws
  -> String {
  var name = ""
  try lingxiForEachField(buf, start, end) { num, _, vStart, vEnd, _ in
    if num == 1 {
      name = lingxiDataString(buf, vStart, vEnd)
    }
  }
  return name
}

private func lingxiParseGraph(
  _ buf: UnsafeBufferPointer<UInt8>, _ start: Int, _ end: Int
) throws
  -> LingxiONNXGraph {
  var graph = LingxiONNXGraph()
  try lingxiForEachField(buf, start, end) { num, _, vStart, vEnd, _ in
    switch num {
    case 1:
      graph.nodes.append(try lingxiParseNode(buf, vStart, vEnd))
    case 5:
      let tensor = try lingxiParseTensor(buf, vStart, vEnd)
      if tensor.external {
        throw lingxiProtoError("external tensor data is not supported")
      }
      graph.inits[tensor.name] = tensor
    case 11:
      graph.inputs.append(try lingxiParseValueInfo(buf, vStart, vEnd))
    case 12:
      graph.outputs.append(try lingxiParseValueInfo(buf, vStart, vEnd))
    default:
      break
    }
  }
  return graph
}

private func lingxiParseONNXBytes(_ buf: UnsafeBufferPointer<UInt8>) throws -> LingxiONNXGraph {
  guard !buf.isEmpty else {
    throw makeError("lingxi: ONNX model has no graph")
  }
  var graph: LingxiONNXGraph?
  try lingxiForEachField(buf, 0, buf.count) { num, _, vStart, vEnd, _ in
    if num == 7 {
      graph = try lingxiParseGraph(buf, vStart, vEnd)
    }
  }
  guard let modelGraph = graph else {
    throw makeError("lingxi: ONNX model has no graph")
  }
  if modelGraph.inputs.count != lingxiSelectInputs.count {
    throw makeError("lingxi: unexpected ONNX inputs \(modelGraph.inputs)")
  }
  let wanted = Set(lingxiSelectInputs)
  var seen = Set<String>()
  for name in modelGraph.inputs {
    guard wanted.contains(name), !seen.contains(name) else {
      throw makeError("lingxi: unexpected ONNX input \"\(name)\"")
    }
    seen.insert(name)
  }
  if modelGraph.outputs.count != 1 || modelGraph.outputs[0] != "scores" {
    throw makeError("lingxi: unexpected ONNX outputs \(modelGraph.outputs)")
  }
  for node in modelGraph.nodes where !lingxiSelectOps.contains(node.op) {
    throw makeError("lingxi: unsupported ONNX op \"\(node.op)\"")
  }
  return modelGraph
}

func lingxiParseONNX(_ data: Data) throws -> LingxiONNXGraph {
  if data.isEmpty {
    throw makeError("lingxi: ONNX model has no graph")
  }
  return try data.withUnsafeBytes { raw -> LingxiONNXGraph in
    let bytes = raw.bindMemory(to: UInt8.self)
    do {
      return try lingxiParseONNXBytes(bytes)
    } catch let error as RerankerError {
      throw error
    } catch {
      throw makeError("lingxi: parse ONNX: \(error)")
    }
  }
}
