// (c) 2026 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation

/// Loads a DOTF0001 / SJTL file or a Lingxi select package's model.onnx.
func loadModel(modelPath: String, data: Data) throws -> ModelScorer {
  let bytes = [UInt8](data.prefix(8))
  if bytes.count >= 8, String(bytes: bytes[0 ..< 8], encoding: .ascii) == "DOTF0001" {
    return try DOTFModel(data: data)
  }
  if bytes.count >= 8, String(bytes: bytes[0 ..< 4], encoding: .ascii) == "SJTL" {
    return try SJTLModel(data: data)
  }
  if URL(fileURLWithPath: modelPath).pathExtension.lowercased() == "onnx" {
    do {
      return try LingxiModel(modelPath: modelPath, data: data)
    } catch {
      throw makeError("model: lingxi package: \(error.localizedDescription)")
    }
  }
  throw makeError("model: unsupported format (expected DOTF0001, SJTL0001..0006, or a Lingxi .onnx package)")
}
