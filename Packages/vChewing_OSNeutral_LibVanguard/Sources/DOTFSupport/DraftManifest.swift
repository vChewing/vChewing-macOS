// (c) 2026 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import SwiftExtension

/// Scans a DOTF/SJTL model file, a Lingxi select package directory, or its
/// model.onnx and writes a draft vchewing-rerank-v1 manifest.
public func writeDraftManifest(targetPath: String, outputPath: String, out: FileHandle = .standardOutput) throws {
  let targetURL = URL(fileURLWithPath: targetPath).standardizedFileURL
  let outputURL: URL? = outputPath.isEmpty ? nil : URL(fileURLWithPath: outputPath).standardizedFileURL
  let baseDir: URL
  if let outputURL = outputURL {
    baseDir = outputURL.deletingLastPathComponent()
  } else {
    baseDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).standardizedFileURL
  }
  let manifest = try buildDraftManifest(targetPath: targetURL.path, baseDir: baseDir.path)
  let encoder = JSONEncoder()
  encoder.outputFormatting = [.prettyPrinted]
  let data: Data
  do {
    data = try encoder.encode(manifest)
  } catch {
    throw makeError("draft manifest: encode: \(error.localizedDescription)")
  }
  var output = data
  output.append(0x0A)
  if let outputURL = outputURL {
    do {
      try output.write(to: outputURL)
    } catch {
      throw makeError("draft manifest: write \(outputURL.path): \(error.localizedDescription)")
    }
  } else {
    out.write(output)
  }
}

func buildDraftManifest(targetPath: String, baseDir: String) throws -> RerankManifest {
  let fm = FileManager.default
  var isDir: ObjCBool = false
  guard fm.fileExists(atPath: targetPath, isDirectory: &isDir) else {
    throw makeError("draft manifest: \(targetPath): no such file or directory")
  }
  var modelPath = targetPath
  if isDir.boolValue {
    modelPath = URL(fileURLWithPath: targetPath).appendingPathComponent("model.onnx").path
    var modelIsDir: ObjCBool = false
    guard fm.fileExists(atPath: modelPath, isDirectory: &modelIsDir), !modelIsDir.boolValue else {
      throw makeError(
        "draft manifest: \(targetPath) must be a model file or a Lingxi select directory containing model.onnx"
      )
    }
  }
  let raw: Data
  do {
    raw = try Data(contentsOf: URL(fileURLWithPath: modelPath))
  } catch {
    throw makeError("draft manifest: read model: \(error.localizedDescription)")
  }
  let rel = relativePath(from: baseDir, to: modelPath)
  var m = RerankManifest(
    schema: "vchewing-rerank-v1",
    weight: 1.0, margin: 0.0, tau: 0.0,
    contextRunes: 64, maxCandidates: 8,
    minSyllables: 1, maxSyllables: 64,
    scoreBase: "log10", identifier: "",
    entrypoint: "bin/reranker", model: rel,
    modelCRC32: String(format: "%08x", CRC32.checksum(data: raw)), modelVersion: "1"
  )
  let bytes = [UInt8](raw.prefix(8))
  let magic = String(bytes: bytes, encoding: .ascii) ?? ""
  if magic == "DOTF0001" {
    m.identifier = "org.vchewing.rerank.dotf.draft"
  } else if magic.count == 8, magic.hasPrefix("SJTL"),
            (magic.dropFirst(4).allSatisfy { $0.isNumber }),
            magic.count >= 8,
            ["0001", "0002", "0003", "0004", "0005", "0006"].contains(String(magic.suffix(4))) {
    m.identifier = "org.vchewing.rerank.sjtl.draft"
  } else if URL(fileURLWithPath: modelPath).pathExtension.lowercased() == "onnx" {
    let info: LingxiPackageInfo
    do {
      info = try LingxiModel.inspect(modelPath: modelPath, data: raw)
    } catch {
      throw makeError("draft manifest: \(error.localizedDescription)")
    }
    m.identifier = "org.vchewing.rerank.lingxi.draft"
    m.weight = info.weight
    m.margin = info.margin
    m.contextRunes = info.contextRunes
    m.maxCandidates = info.maxCandidates
    m.minSyllables = 1
    m.maxSyllables = info.maxSyllables
  } else {
    throw makeError("draft manifest: unsupported model format (expected DOTF0001, SJTL0001..0006, or model.onnx)")
  }
  do {
    try validateManifest(m)
  } catch {
    throw makeError("draft manifest: \(error.localizedDescription)")
  }
  return m
}

private func relativePath(from baseDir: String, to targetPath: String) -> String {
  let base = URL(fileURLWithPath: baseDir).standardizedFileURL.pathComponents
  let target = URL(fileURLWithPath: targetPath).standardizedFileURL.pathComponents
  var common = 0
  while common < base.count, common < target.count, base[common] == target[common] {
    common += 1
  }
  var parts = [String](repeating: "..", count: base.count - common)
  parts.append(contentsOf: target[common...])
  return parts.isEmpty ? "." : parts.joined(separator: "/")
}
