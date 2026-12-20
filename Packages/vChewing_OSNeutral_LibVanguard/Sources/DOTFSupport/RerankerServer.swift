// (c) 2026 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import SwiftExtension

/// vchewing-rerank-v1 stdio MCP server.
public final class RerankerServer {
  // MARK: Lifecycle

  public init(manifestPath: String) throws {
    let manifestData: Data
    do {
      manifestData = try Data(contentsOf: URL(fileURLWithPath: manifestPath))
    } catch {
      throw makeError("read manifest: \(error.localizedDescription)")
    }
    let decoded: RerankManifest
    do {
      decoded = try JSONDecoder().decode(RerankManifest.self, from: manifestData)
    } catch {
      throw makeError("manifest JSON: \(error.localizedDescription)")
    }
    try validateManifest(decoded)
    let root = URL(fileURLWithPath: manifestPath).deletingLastPathComponent()
    let modelURL = root.appendingPathComponent(decoded.model)
    let modelData: Data
    do {
      modelData = try Data(contentsOf: modelURL)
    } catch {
      throw makeError("read model: \(error.localizedDescription)")
    }
    let actual = String(format: "%08x", CRC32.checksum(data: modelData))
    if actual.lowercased() != decoded.modelCRC32.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
      throw makeError("model CRC32 mismatch: manifest \(decoded.modelCRC32), actual \(actual)")
    }
    self.manifest = decoded
    self.model = try loadModel(modelPath: modelURL.path, data: modelData)
  }

  /// Internal test seam: inject a scorer with an already-validated manifest.
  init(manifest: RerankManifest, model: ModelScorer) {
    self.manifest = manifest
    self.model = model
  }

  // MARK: Public

  public let manifest: RerankManifest

  /// Handles one complete JSON-RPC line. Returns nil when no response should
  /// be written (notifications and blank lines).
  public func handleLine(_ line: String) -> String? {
    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty { return nil }
    guard let lineData = trimmed.data(using: .utf8) else { return nil }
    let parsed: Any
    do {
      parsed = try JSONSerialization.jsonObject(with: lineData, options: [.fragmentsAllowed])
    } catch {
      return errorResponse(id: nil, code: -32_700, message: "Parse error")
    }
    guard let raw = parsed as? [String: Any] else {
      return errorResponse(id: nil, code: -32_600, message: "Invalid Request")
    }
    let rawID = raw["id"]
    let isNotification = rawID == nil || rawID is NSNull
    let idValue: Any? = isNotification ? nil : rawID

    guard let jsonrpc = raw["jsonrpc"] as? String, jsonrpc == "2.0" else {
      if isNotification { return nil }
      return errorResponse(id: idValue, code: -32_600, message: "Invalid Request")
    }
    guard let method = raw["method"] as? String, !method.isEmpty else {
      if isNotification { return nil }
      return errorResponse(id: idValue, code: -32_600, message: "Invalid Request")
    }
    if isNotification { return nil }

    switch method {
    case "initialize":
      var version = "2025-06-18"
      if let params = raw["params"] as? [String: Any],
         let requested = params["protocolVersion"] as? String,
         !requested.isEmpty {
        version = requested
      }
      return resultResponse(id: idValue ?? NSNull(), result: [
        "protocolVersion": version,
        "capabilities": ["tools": [:]],
        "serverInfo": ["name": "vChewing-DOTF-Reranker", "version": "1"],
      ])
    case "ping":
      return resultResponse(id: idValue ?? NSNull(), result: [:])
    case "tools/list":
      return resultResponse(id: idValue ?? NSNull(), result: [
        "tools": [[
          "name": "rerank",
          "description": "Score existing candidate paths; the host fuses and selects.",
          "inputSchema": [
            "type": "object",
            "required": ["generation", "candidates"],
            "properties": [
              "generation": ["type": "integer"],
              "context": ["type": "string"],
              "readingChain": [
                "type": "array",
                "items": ["type": "string"],
              ],
              "candidates": [
                "type": "array",
                "items": [
                  "type": "object",
                  "required": ["text", "score"],
                  "properties": [
                    "text": ["type": "string"],
                    "score": ["type": "number"],
                    "readingKeys": [
                      "type": "array",
                      "items": [
                        "type": "array",
                        "items": ["type": "string"],
                      ],
                    ],
                  ],
                ],
              ],
            ],
          ],
        ]],
      ])
    case "tools/call":
      return handleToolsCall(id: idValue ?? NSNull(), params: raw["params"])
    default:
      return errorResponse(id: idValue, code: -32_601, message: "Method not found")
    }
  }

  // MARK: Internal

  let model: ModelScorer

  // MARK: Private

  private func encodeJSON(_ object: Any) -> Data? {
    try? JSONSerialization.data(withJSONObject: object, options: [])
  }

  private func errorResponse(id: Any?, code: Int, message: String) -> String? {
    let response: [String: Any] = [
      "jsonrpc": "2.0",
      "id": id ?? NSNull(),
      "error": ["code": code, "message": message],
    ]
    guard let data = encodeJSON(response) else { return nil }
    return String(data: data, encoding: .utf8)
  }

  private func resultResponse(id: Any, result: Any) -> String? {
    let response: [String: Any] = ["jsonrpc": "2.0", "id": id, "result": result]
    guard let data = encodeJSON(response) else { return nil }
    return String(data: data, encoding: .utf8)
  }

  private func handleToolsCall(id: Any, params: Any?) -> String? {
    guard let params = params as? [String: Any],
          let name = params["name"] as? String, !name.isEmpty else {
      return errorResponse(id: id, code: -32_602, message: "Invalid params")
    }
    if name != "rerank" {
      return errorResponse(id: id, code: -32_602, message: "Unknown tool")
    }
    let (payload, errorText) = rerank(arguments: params["arguments"])
    if let errorText = errorText {
      return resultResponse(id: id, result: [
        "content": [["type": "text", "text": errorText]],
        "isError": true,
      ])
    }
    guard let payloadData = encodeJSON(payload),
          let payloadText = String(data: payloadData, encoding: .utf8),
          let structured = try? JSONSerialization.jsonObject(with: payloadData, options: [])
    else {
      return errorResponse(id: id, code: -32_603, message: "Internal error")
    }
    return resultResponse(id: id, result: [
      "content": [["type": "text", "text": payloadText]],
      "structuredContent": structured,
      "isError": false,
    ])
  }

  private func parseInteger(_ value: Any) -> Int64? {
    guard let number = value as? NSNumber else { return nil }
    let type = String(cString: number.objCType)
    if type == "c" || type == "B" || type == "f" || type == "d" { return nil }
    return number.int64Value
  }

  private func parseFiniteNumber(_ value: Any) -> Double? {
    guard let number = value as? NSNumber else { return nil }
    let type = String(cString: number.objCType)
    if type == "c" || type == "B" { return nil }
    let d = number.doubleValue
    return d.isFinite ? d : nil
  }

  private func rerank(arguments: Any?) -> (payload: [String: Any], errorText: String?) {
    guard let args = arguments as? [String: Any] else {
      return ([:], "invalid rerank arguments")
    }
    guard let genRaw = args["generation"] else {
      return ([:], "generation is required")
    }
    guard let generation = parseInteger(genRaw) else {
      return ([:], "generation must be an integer")
    }
    var context = ""
    if let rawContext = args["context"], !(rawContext is NSNull) {
      guard let string = rawContext as? String else {
        return ([:], "context must be a string")
      }
      context = string
    }
    var readingChain: [String] = []
    if let rawChain = args["readingChain"], !(rawChain is NSNull) {
      guard let array = rawChain as? [Any],
            array.allSatisfy({ $0 is String }) else {
        return ([:], "readingChain must be an array of strings")
      }
      readingChain = array.compactMap { $0 as? String }
      if readingChain.count < manifest.minSyllables || readingChain.count > manifest.maxSyllables {
        return ([:], "readingChain length \(readingChain.count) out of range")
      }
    }
    guard let candidatesRaw = args["candidates"] else {
      return ([:], "candidates is required")
    }
    guard let candidateArray = candidatesRaw as? [Any], !candidateArray.isEmpty else {
      return ([:], "candidates must be a non-empty array")
    }
    if candidateArray.count > manifest.maxCandidates {
      return ([:], "too many candidates: \(candidateArray.count)")
    }
    var texts: [String] = []
    texts.reserveCapacity(candidateArray.count)
    for (index, item) in candidateArray.enumerated() {
      guard let dict = item as? [String: Any] else {
        return ([:], "candidate \(index): invalid object")
      }
      guard let textRaw = dict["text"], !(textRaw is NSNull) else {
        return ([:], "candidate \(index): text is required")
      }
      guard let text = textRaw as? String else {
        return ([:], "candidate \(index): text must be a string")
      }
      guard let scoreRaw = dict["score"], !(scoreRaw is NSNull) else {
        return ([:], "candidate \(index): score is required")
      }
      guard parseFiniteNumber(scoreRaw) != nil else {
        return ([:], "candidate \(index): score must be a finite number")
      }
      if let keysRaw = dict["readingKeys"], !(keysRaw is NSNull) {
        guard let keys = keysRaw as? [Any],
              keys.allSatisfy({ inner in
                guard let innerArray = inner as? [Any] else { return false }
                return innerArray.allSatisfy { $0 is String }
              }) else {
          return ([:], "candidate \(index): readingKeys must be an array of arrays of strings")
        }
      }
      texts.append(text)
    }
    context = trimContextSuffix(context, maxRunes: manifest.contextRunes)

    let factor = scoreBaseFactor(manifest.scoreBase)
    guard factor > 0 else {
      return ([:], "unsupported score_base: \(manifest.scoreBase)")
    }
    let rawScores: [Double]
    do {
      rawScores = try model.score(context: context, readingChain: readingChain, candidates: texts)
    } catch {
      return ([:], "model error: \(error.localizedDescription)")
    }
    guard rawScores.count == texts.count else {
      return ([:], "model output count mismatch: expected \(texts.count), got \(rawScores.count)")
    }
    var scores = [Double]()
    scores.reserveCapacity(rawScores.count)
    for (index, raw) in rawScores.enumerated() {
      let scaled = raw * factor
      guard raw.isFinite, scaled.isFinite else {
        return ([:], "model output non-finite at index \(index)")
      }
      scores.append(scaled)
    }
    return (["generation": generation, "scores": scores], nil)
  }
}
