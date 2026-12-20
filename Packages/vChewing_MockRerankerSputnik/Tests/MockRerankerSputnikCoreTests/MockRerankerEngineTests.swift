// (c) 2025 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import Foundation
@testable import MockRerankerSputnikCore
import Testing

private func requestLine(
  _ method: String,
  id: Int,
  params: [String: Any]? = nil
)
  -> String {
  var object: [String: Any] = ["jsonrpc": "2.0", "id": id, "method": method]
  if let params {
    object["params"] = params
  }
  let data = try! JSONSerialization.data(withJSONObject: object, options: [])
  return String(data: data, encoding: .utf8)!
}

private func initializeHandshake(_ engine: MockRerankerEngine) throws {
  let line = requestLine("initialize", id: 1, params: ["protocolVersion": "2025-06-18"])
  let response = try decodeResponse(engine.responseLine(for: line))
  let result = try #require(response["result"] as? [String: Any])
  #expect(result["protocolVersion"] as? String == "2025-06-18")
  #expect(engine.responseLine(for: #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#) == nil)
  let listLine = requestLine("tools/list", id: 2)
  let listResponse = try decodeResponse(engine.responseLine(for: listLine))
  let listResult = try #require(listResponse["result"] as? [String: Any])
  let tools = try #require(listResult["tools"] as? [[String: Any]])
  #expect(tools.contains { ($0["name"] as? String) == "rerank" })
}

private func rerankLine(
  generation: Int,
  context: String,
  readingChain: [String] = ["a", "b"],
  candidates: [(String, Double)] = [("甲", -1), ("乙", -2)],
  id: Int = 10
)
  -> String {
  let arguments: [String: Any] = [
    "generation": generation,
    "context": context,
    "readingChain": readingChain,
    "candidates": candidates.map { ["text": $0.0, "score": $0.1] },
  ]
  return requestLine(
    "tools/call",
    id: id,
    params: ["name": "rerank", "arguments": arguments]
  )
}

private func decodeResponse(_ line: String?) throws -> [String: Any] {
  let raw = try #require(line)
  return try #require(MockRerankerEngine.decode(raw))
}

private func toolPayload(_ response: [String: Any]) throws -> [String: Any] {
  #expect(response["jsonrpc"] as? String == "2.0")
  let result = try #require(response["result"] as? [String: Any])
  #expect(result["isError"] as? Bool == false)
  return try #require(result["structuredContent"] as? [String: Any])
}

// MARK: - MockRerankerEngineTests

@Suite("MockRerankerSputnikCoreTests")
struct MockRerankerEngineTests {
  @Test("initialize and tools/list handshake")
  func testHandshake() throws {
    let engine = MockRerankerEngine()
    try initializeHandshake(engine)
  }

  @Test("ping")
  func testPing() throws {
    let engine = MockRerankerEngine()
    let line = requestLine("ping", id: 7)
    let response = try decodeResponse(engine.responseLine(for: line))
    #expect(response["id"] as? Int == 7)
    #expect(response["result"] is [String: Any])
  }

  @Test("identity rerank")
  func testIdentityRerank() throws {
    let engine = MockRerankerEngine()
    let line = rerankLine(generation: 7, context: "")
    let response = try decodeResponse(engine.responseLine(for: line))
    let payload = try toolPayload(response)
    #expect(payload["generation"] as? Int == 7)
    let scores = try #require(payload["scores"] as? [NSNumber]).map(\.doubleValue)
    #expect(scores == [0, 0])
  }

  @Test("preferred candidate")
  func testPreferredCandidate() throws {
    let policy = MockRerankerPolicy(preferences: [
      .init(text: "乙", contextContains: "測試"),
    ])
    let engine = MockRerankerEngine(policy: policy)
    let line = rerankLine(generation: 3, context: "測試前文")
    let response = try decodeResponse(engine.responseLine(for: line))
    let payload = try toolPayload(response)
    #expect(payload["generation"] as? Int == 3)
    let scores = try #require(payload["scores"] as? [NSNumber]).map(\.doubleValue)
    #expect(scores == [-1, 0])
  }

  @Test("context mismatch keeps identity")
  func testContextMismatch() throws {
    let policy = MockRerankerPolicy(preferences: [
      .init(text: "乙", contextContains: "不存在"),
    ])
    let engine = MockRerankerEngine(policy: policy)
    let line = rerankLine(generation: 1, context: "測試", readingChain: [])
    let response = try decodeResponse(engine.responseLine(for: line))
    let payload = try toolPayload(response)
    let scores = try #require(payload["scores"] as? [NSNumber]).map(\.doubleValue)
    #expect(scores == [0, 0])
  }

  @Test("malformed request")
  func testMalformedRequest() throws {
    let engine = MockRerankerEngine()
    let response = try decodeResponse(engine.responseLine(for: "not json"))
    let error = try #require(response["error"] as? [String: Any])
    #expect(error["code"] as? Int == -32_700)
  }

  @Test("unknown method")
  func testUnknownMethod() throws {
    let engine = MockRerankerEngine()
    let line = requestLine("unknown/method", id: 3)
    let response = try decodeResponse(engine.responseLine(for: line))
    let error = try #require(response["error"] as? [String: Any])
    #expect(error["code"] as? Int == -32_601)
  }

  @Test("unknown tool")
  func testUnknownTool() throws {
    let engine = MockRerankerEngine()
    let line = requestLine("tools/call", id: 4, params: ["name": "other", "arguments": [:]])
    let response = try decodeResponse(engine.responseLine(for: line))
    let error = try #require(response["error"] as? [String: Any])
    #expect(error["code"] as? Int == -32_602)
  }

  @Test("tool argument error")
  func testToolArgumentError() throws {
    let engine = MockRerankerEngine()
    let line = requestLine(
      "tools/call",
      id: 5,
      params: ["name": "rerank", "arguments": [String: Any]()]
    )
    let response = try decodeResponse(engine.responseLine(for: line))
    let result = try #require(response["result"] as? [String: Any])
    #expect(result["isError"] as? Bool == true)
  }

  @Test("CRC32 standard vector")
  func testCRC32() {
    #expect(MockCRC32.hexString(Data("123456789".utf8)) == "cbf43926")
  }

  @Test("manifest builder")
  func testManifestBuilder() throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("mock-reranker-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    let result = try MockRerankerManifestBuilder.write(
      directory: directory,
      entrypoint: "MockRerankerSputnik",
      preferredTexts: ["乙"]
    )
    let manifest = try #require(
      JSONSerialization.jsonObject(with: Data(contentsOf: result.manifestURL)) as? [String: Any]
    )
    #expect(manifest["schema"] as? String == "vchewing-rerank-v1")
    #expect(manifest["entrypoint"] as? String == "MockRerankerSputnik")
    #expect(manifest["model"] as? String == "mock-model.json")
    #expect(manifest["model_crc32"] as? String == MockCRC32.hexString(
      try Data(contentsOf: result.modelURL)
    ))
  }
}
