// (c) 2025 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import Foundation

// MARK: - MockRerankerPolicy

/// 示範用模型檔格式。真正的模型不長這樣；這裡只提供 deterministic 的規則，
/// 用來驗證 stdio 介面、manifest、generation 與選定索引的往返。
public struct MockRerankerPolicy: Codable, Sendable {
  // MARK: Lifecycle

  public init(version: Int = 1, preferences: [Preference] = []) {
    self.version = version
    self.preferences = preferences
  }

  public init(data: Data) throws {
    self = try JSONDecoder().decode(Self.self, from: data)
  }

  // MARK: Public

  public struct Preference: Codable, Sendable {
    // MARK: Lifecycle

    public init(text: String, contextContains: String? = nil) {
      self.text = text
      self.contextContains = contextContains
    }

    // MARK: Public

    public let text: String
    public let contextContains: String?

    // MARK: Internal

    enum CodingKeys: String, CodingKey {
      case text
      case contextContains = "context_contains"
    }
  }

  public let version: Int
  public let preferences: [Preference]
}

// MARK: - MockRerankerEngine

/// 一行 JSON-RPC 2.0 訊息進來、一行 JSON-RPC 2.0 回應出去（MCP over stdio）。
/// 支援 `initialize`、`notifications/initialized`、`ping`、`tools/list` 與
/// `tools/call` 的 `rerank` 工具；通知不回，其餘錯誤依 JSON-RPC 回 error object。
public struct MockRerankerEngine: Sendable {
  // MARK: Lifecycle

  public init(policy: MockRerankerPolicy = MockRerankerPolicy()) {
    self.policy = policy
  }

  // MARK: Public

  public let policy: MockRerankerPolicy

  public static func encode(_ object: [String: Any]) -> String {
    guard let data = try? JSONSerialization.data(withJSONObject: object, options: []),
          let string = String(data: data, encoding: .utf8)
    else {
      return #"{"jsonrpc":"2.0","id":null,"error":{"code":-32603,"message":"serialization"}}"#
    }
    return string
  }

  public static func decode(_ line: String) -> [String: Any]? {
    guard let data = line.data(using: .utf8) else { return nil }
    return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
  }

  public func responseLine(for line: String) -> String? {
    guard let data = line.data(using: .utf8),
          let raw = try? JSONSerialization.jsonObject(with: data)
    else {
      return Self.errorLine(id: nil, code: -32_700, message: "Parse error")
    }
    guard let object = raw as? [String: Any],
          object["jsonrpc"] as? String == "2.0",
          let method = object["method"] as? String
    else {
      return Self.errorLine(id: nil, code: -32_600, message: "Invalid Request")
    }
    guard let idValue = object["id"], !(idValue is NSNull) else {
      return nil
    }

    switch method {
    case "initialize":
      let requested = (object["params"] as? [String: Any])?["protocolVersion"] as? String
        ?? Self.protocolVersion
      return Self.encode([
        "jsonrpc": "2.0",
        "id": idValue,
        "result": [
          "protocolVersion": requested,
          "capabilities": ["tools": [String: Any]()],
          "serverInfo": ["name": "MockRerankerSputnik", "version": "1"],
        ],
      ])
    case "ping":
      return Self.encode(["jsonrpc": "2.0", "id": idValue, "result": [String: Any]()])
    case "tools/list":
      return Self.encode([
        "jsonrpc": "2.0",
        "id": idValue,
        "result": [
          "tools": [[
            "name": "rerank",
            "description": "Score every existing candidate path by original index; offline demonstration only.",
            "inputSchema": Self.rerankToolSchema(),
          ]],
        ],
      ])
    case "tools/call":
      guard let params = object["params"] as? [String: Any],
            let name = params["name"] as? String,
            let arguments = params["arguments"] as? [String: Any]
      else {
        return Self.errorLine(id: idValue, code: -32_602, message: "Invalid params")
      }
      guard name == "rerank" else {
        return Self.errorLine(id: idValue, code: -32_602, message: "Unknown tool")
      }
      let payload = rerankResponse(for: arguments)
      if let error = payload["error"] as? String {
        return Self.encode([
          "jsonrpc": "2.0",
          "id": idValue,
          "result": [
            "content": [["type": "text", "text": error]],
            "isError": true,
          ],
        ])
      }
      let text = Self.encode(payload)
      return Self.encode([
        "jsonrpc": "2.0",
        "id": idValue,
        "result": [
          "content": [["type": "text", "text": text]],
          "structuredContent": payload,
          "isError": false,
        ],
      ])
    default:
      return Self.errorLine(id: idValue, code: -32_601, message: "Method not found")
    }
  }

  // MARK: Private

  private static let protocolVersion = "2025-06-18"

  private static func errorLine(id: Any?, code: Int, message: String) -> String {
    let responseID: Any = id ?? NSNull()
    return encode([
      "jsonrpc": "2.0",
      "id": responseID,
      "error": ["code": code, "message": message],
    ])
  }

  private static func rerankToolSchema() -> [String: Any] {
    let readingKeys: [String: Any] = [
      "type": "array",
      "items": [
        "type": "array",
        "items": ["type": "string"],
      ],
    ]
    let candidate: [String: Any] = [
      "type": "object",
      "properties": [
        "text": ["type": "string"],
        "score": ["type": "number"],
        "readingKeys": readingKeys,
      ],
      "required": ["text", "score"],
    ]
    return [
      "type": "object",
      "properties": [
        "generation": ["type": "integer"],
        "context": ["type": "string"],
        "readingChain": [
          "type": "array",
          "items": ["type": "string"],
        ],
        "candidates": [
          "type": "array",
          "items": candidate,
        ],
      ],
      "required": ["generation", "candidates"],
    ]
  }

  private func rerankResponse(for object: [String: Any]) -> [String: Any] {
    guard let generation = object["generation"] as? Int,
          let candidates = object["candidates"] as? [[String: Any]]
    else {
      return ["error": "malformed rerank request"]
    }
    let texts = candidates.compactMap { $0["text"] as? String }
    guard texts.count == candidates.count else {
      return ["error": "candidate text missing"]
    }
    let context = object["context"] as? String ?? ""
    for preference in policy.preferences {
      if let contextContains = preference.contextContains,
         !context.contains(contextContains) { continue }
      guard let index = texts.firstIndex(of: preference.text) else { continue }
      var scores = Array(repeating: -1.0, count: texts.count)
      scores[index] = 0.0
      return [
        "generation": generation,
        "scores": scores,
      ]
    }

    return [
      "generation": generation,
      "scores": Array(repeating: 0.0, count: texts.count),
    ]
  }
}

// MARK: - MockRerankerManifestBuilder

public enum MockRerankerManifestBuilder {
  public static let modelFileName = "mock-model.json"

  public static func modelData(preferredTexts: [String]) throws -> Data {
    let preferences = preferredTexts.map { ["text": $0] as [String: Any] }
    let object: [String: Any] = [
      "version": 1,
      "preferences": preferences,
    ]
    return try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted])
  }

  public static func manifestData(
    entrypoint: String,
    modelCRC32: String
  ) throws
    -> Data {
    let object: [String: Any] = [
      "schema": "vchewing-rerank-v1",
      "weight": 1.8,
      "margin": 0.0,
      "tau": 0.5,
      "context_runes": 62,
      "max_candidates": 8,
      "min_syllables": 1,
      "max_syllables": 64,
      "score_base": "log10",
      "identifier": "org.vchewing.rerank.mock",
      "entrypoint": entrypoint,
      "model": modelFileName,
      "model_crc32": modelCRC32.lowercased(),
      "model_version": "1",
    ]
    return try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted])
  }

  @discardableResult
  public static func write(
    directory: URL,
    entrypoint: String,
    preferredTexts: [String]
  ) throws
    -> (modelURL: URL, manifestURL: URL) {
    try FileManager.default.createDirectory(
      at: directory,
      withIntermediateDirectories: true
    )
    let modelData = try modelData(preferredTexts: preferredTexts)
    let modelURL = directory.appendingPathComponent(modelFileName)
    try modelData.write(to: modelURL)
    let manifestData = try manifestData(
      entrypoint: entrypoint,
      modelCRC32: MockCRC32.hexString(modelData)
    )
    let manifestURL = directory.appendingPathComponent("manifest.json")
    try manifestData.write(to: manifestURL)
    return (modelURL, manifestURL)
  }
}

// MARK: - MockCRC32

/// 與 `SwiftExtension.CRC32` 相同的 IEEE CRC-32；不引入任何平台專屬函式庫，
/// 讓 mock app 能同時在 5.10 legacy 與 6.4 工具鏈編譯。
public enum MockCRC32 {
  // MARK: Public

  public static func checksum(_ data: Data) -> UInt32 {
    var crc: UInt32 = 0xFFFF_FFFF
    for byte in data {
      let index = Int((crc ^ UInt32(byte)) & 0xFF)
      crc = table[index] ^ (crc >> 8)
    }
    return crc ^ 0xFFFF_FFFF
  }

  public static func hexString(_ data: Data) -> String {
    String(format: "%08x", checksum(data))
  }

  // MARK: Private

  private static let table: [UInt32] = (0 ..< 256).map { value in
    var crc = UInt32(value)
    for _ in 0 ..< 8 {
      crc = (crc & 1) != 0 ? 0xEDB8_8320 ^ (crc >> 1) : crc >> 1
    }
    return crc
  }
}
