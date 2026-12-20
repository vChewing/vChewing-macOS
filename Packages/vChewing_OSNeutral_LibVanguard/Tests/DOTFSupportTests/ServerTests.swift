// (c) 2026 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

@testable import DOTFSupport
import DOTFSupportMaterials4Tests
import Foundation
import Testing

private func jsonObject(_ string: String) -> [String: Any] {
  let data = Data(string.utf8)
  return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
}

private func callLine(_ server: RerankerServer, _ line: String) -> [String: Any] {
  guard let response = server.handleLine(line) else {
    Issue.record("expected response for \(line)")
    return [:]
  }
  return jsonObject(response)
}

private func sampleManifest() throws -> RerankManifest {
  let data = try Data(contentsOf: DOTFSupportTestsData.manifestURL)
  return try JSONDecoder().decode(RerankManifest.self, from: data)
}

// MARK: - StubScorer

private final class StubScorer: ModelScorer {
  // MARK: Lifecycle

  init(_ handler: @escaping (String, [String], [String]) throws -> [Double]) {
    self.handler = handler
  }

  // MARK: Internal

  let handler: (String, [String], [String]) throws -> [Double]

  func score(context: String, readingChain: [String], candidates: [String]) throws -> [Double] {
    try handler(context, readingChain, candidates)
  }
}

// MARK: - ServerTests

@Suite
struct ServerTests {
  func makeSampleServer() throws -> RerankerServer {
    try RerankerServer(manifestPath: DOTFSupportTestsData.manifestURL.path)
  }

  @Test
  func testHandshakeAndToolsList() throws {
    let server = try makeSampleServer()
    #expect((server.handleLine(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)) == nil)
    let initObj = callLine(
      server,
      #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}"#
    )
    let initResult = initObj["result"] as? [String: Any]
    #expect((initResult?["protocolVersion"] as? String) == "2025-06-18")
    let list = callLine(server, #"{"jsonrpc":"2.0","id":"abc","method":"tools/list"}"#)
    #expect((list["id"] as? String) == "abc")
    let tools = (list["result"] as? [String: Any])?["tools"] as? [[String: Any]]
    #expect((tools?.first?["name"] as? String) == "rerank")
    #expect((tools?.first?["description"] as? String) == "Score existing candidate paths; the host fuses and selects.")
    let ping = callLine(server, #"{"jsonrpc":"2.0","id":2,"method":"ping"}"#)
    #expect((ping["result"] as? [String: Any]) != nil)
  }

  @Test
  func testRerankScoresOnlyShape() throws {
    let server = try makeSampleServer()
    let candidates =
      #"{"text":"事情","score":-2.0,"readingKeys":[["shi4","qing2"]]},{"text":"事件","score":-3.0,"readingKeys":[["shi4","jian4"]]}"#
    let line =
      #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"rerank","arguments":{"generation":7,"context":"在提瓦特的官修歷史裡，安娜絲塔夏只死過一次。","readingChain":["wo3","men5"],"candidates":[\#(candidates)]}}}"#
    let obj = callLine(server, line)
    let result = obj["result"] as? [String: Any]
    #expect((result?["isError"] as? Bool) == false)
    let structured = result?["structuredContent"] as? [String: Any]
    #expect((structured?["generation"] as? Int64) == 7)
    #expect((structured?.count) == 2)
    #expect((structured?["selected"]) == nil)
    #expect((structured?["order"]) == nil)
    #expect((structured?["confidence"]) == nil)
    let scores = structured?["scores"] as? [Double]
    #expect((scores?.count) == 2)
    #expect(scores?.allSatisfy { $0.isFinite } ?? false)
    let content = (result?["content"] as? [[String: Any]])?.first
    if let text = content?["text"] as? String {
      #expect((jsonObject(text) as NSDictionary) == (structured as NSDictionary?))
    } else {
      Issue.record("missing content text")
    }
  }

  @Test
  func testInvalidInputAndSingleCandidate() throws {
    let server = try makeSampleServer()
    let single = callLine(
      server,
      #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"rerank","arguments":{"generation":1,"candidates":[{"text":"事情","score":-1.0}]}}}"#
    )
    let singleResult = single["result"] as? [String: Any]
    #expect((singleResult?["isError"] as? Bool) == false)
    let singleScores = (singleResult?["structuredContent"] as? [String: Any])?["scores"] as? [Double]
    #expect((singleScores?.count) == 1)
    #expect(singleScores?.first?.isFinite ?? false)

    let badLines = [
      #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"rerank","arguments":{"candidates":[{"text":"x","score":0}]}}}"#,
      #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"rerank","arguments":{"generation":"1","candidates":[{"text":"x","score":0}]}}}"#,
      #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"rerank","arguments":{"generation":1,"candidates":[]}}}"#,
      #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"rerank","arguments":{"generation":1,"candidates":[{"text":"x"}]}}}"#,
    ]
    for bad in badLines {
      let obj = callLine(server, bad)
      #expect(((obj["result"] as? [String: Any])?["isError"] as? Bool) == true)
    }
    let unknownMethod = callLine(server, #"{"jsonrpc":"2.0","id":4,"method":"nope"}"#)
    let error = unknownMethod["error"] as? [String: Any]
    #expect((error?["code"] as? Int) == -32_601)
    let unknownTool = callLine(server, #"{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"other"}}"#)
    #expect(((unknownTool["error"] as? [String: Any])?["code"] as? Int) == -32_602)
    let parseError = server.handleLine("not json")
    #expect(parseError?.contains("-32700") ?? false)
  }

  @Test
  func testPKSMFavoredServer() throws {
    let manifestURL = DOTFSupportTestsData.pksmTestdataURL
      .appendingPathComponent("manifest-favored.json")
    let server = try RerankerServer(manifestPath: manifestURL.path)
    let line =
      #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"rerank","arguments":{"generation":1,"context":"候選","readingChain":["ㄏㄡˋ","ㄒㄩㄢˇ"],"candidates":[{"text":"候選字","score":-1.0},{"text":"候選自","score":-2.0}]}}}"#
    let obj = callLine(server, line)
    let result = obj["result"] as? [String: Any]
    #expect((result?["isError"] as? Bool) == false)
    let scores = (result?["structuredContent"] as? [String: Any])?["scores"] as? [Double]
    #expect(scores?.count == 2)
    #expect(scores?.allSatisfy { $0.isFinite } ?? false)
    #expect((scores?[1] ?? 0) > (scores?[0] ?? 0))
  }

  @Test
  func testFailureReturnsToolError() throws {
    let manifest = try sampleManifest()
    let line =
      #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"rerank","arguments":{"generation":1,"context":"測試","candidates":[{"text":"事情","score":-1},{"text":"事件","score":-2}]}}}"#
    let cases: [(String, StubScorer, String)] = [
      ("model error", StubScorer { _, _, _ in throw RerankerError.message("boom") }, "model error: boom"),
      (
        "unknown character",
        StubScorer { _, _, _ in throw RerankerError.message("unknown_character") },
        "unknown_character"
      ),
      ("short output", StubScorer { _, _, _ in [1] }, "model output count mismatch"),
      ("non-finite output", StubScorer { _, _, _ in [.nan, 0] }, "model output non-finite"),
    ]
    for (_, stub, expectedText) in cases {
      let server = RerankerServer(manifest: manifest, model: stub)
      let obj = callLine(server, line)
      let result = obj["result"] as? [String: Any]
      #expect((result?["isError"] as? Bool) == true)
      #expect(result?["structuredContent"] == nil)
      let content = result?["content"] as? [[String: Any]]
      let text = content?.first?["text"] as? String ?? ""
      #expect(text.contains(expectedText))
    }
  }

  @Test
  func testSlowScorerKeepsFiniteScores() throws {
    let manifest = try sampleManifest()
    let stub = StubScorer { _, _, _ in
      Thread.sleep(forTimeInterval: 0.12)
      return [-1, -2]
    }
    let server = RerankerServer(manifest: manifest, model: stub)
    let line =
      #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"rerank","arguments":{"generation":1,"context":"測試","candidates":[{"text":"事情","score":-1},{"text":"事件","score":-2}]}}}"#
    let obj = callLine(server, line)
    let result = obj["result"] as? [String: Any]
    #expect((result?["isError"] as? Bool) == false)
    let scores = (result?["structuredContent"] as? [String: Any])?["scores"] as? [Double]
    #expect(scores == [-1, -2])
  }

  @Test
  func testPolicyFieldsDoNotAffectScoresAndScoreBaseConversion() throws {
    let manifest = try sampleManifest()
    let line =
      #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"rerank","arguments":{"generation":1,"context":"測試","candidates":[{"text":"事情","score":-2},{"text":"事件","score":-3}]}}}"#
    let baseModel = StubScorer { _, _, _ in [-1, -2] }
    let base = RerankerServer(manifest: manifest, model: baseModel)
    let baseScores =
      ((callLine(
        base,
        line
      )["result"] as? [String: Any])?["structuredContent"] as? [String: Any])?["scores"] as? [Double]
    #expect(baseScores == [-1, -2])
    var mutated = manifest
    mutated.weight = 999
    mutated.margin = 1_000
    mutated.tau = 1_000
    let mutatedServer = RerankerServer(manifest: mutated, model: baseModel)
    let mutatedScores =
      ((callLine(
        mutatedServer,
        line
      )["result"] as? [String: Any])?["structuredContent"] as? [String: Any])?["scores"] as? [Double]
    #expect(mutatedScores == baseScores)

    for (base, factor) in [("ln", log(10.0)), ("e", log(10.0)), ("log2", log2(10.0))] {
      var m = manifest
      m.scoreBase = base
      let server = RerankerServer(manifest: m, model: baseModel)
      let scores =
        ((callLine(
          server,
          line
        )["result"] as? [String: Any])?["structuredContent"] as? [String: Any])?["scores"] as? [Double]
      #expect(abs((scores?[0] ?? .nan) - (factor * -1)) <= 1e-12)
      #expect(abs((scores?[1] ?? .nan) - (factor * -2)) <= 1e-12)
    }
  }

  @Test
  func testReadingScorerReceivesSuffixContextAndReadingChain() throws {
    final class Capture {
      var context = ""
      var chain: [String] = []
      var candidates: [String] = []
    }
    let capture = Capture()
    let manifest = try sampleManifest()
    let stub = StubScorer { context, chain, candidates in
      capture.context = context
      capture.chain = chain
      capture.candidates = candidates
      return [0.5, 0.25]
    }
    let server = RerankerServer(manifest: manifest, model: stub)
    let line =
      #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"rerank","arguments":{"generation":1,"context":"甲乙丙丁","readingChain":["ㄕˋ","ㄑㄧㄥˊ"],"candidates":[{"text":"事情","score":-1},{"text":"事件","score":-2}]}}}"#
    let obj = callLine(server, line)
    let result = obj["result"] as? [String: Any]
    #expect((result?["isError"] as? Bool) == false)
    #expect((capture.context) == "甲乙丙丁")
    #expect((capture.chain) == ["ㄕˋ", "ㄑㄧㄥˊ"])
    #expect((capture.candidates) == ["事情", "事件"])
  }

  @Test
  func testSampleManifestCalibration() throws {
    let manifest = try sampleManifest()
    #expect(manifest.weight == 2.5)
    #expect(manifest.margin == 3.0)
    #expect(manifest.tau == 1.5)
    #expect(manifest.maxCandidates == 16)
  }

  @Test
  func testManifestValidationRejectsInvalidValues() throws {
    let sample = try sampleManifest()
    try validateManifest(sample)
    for mutate in [
      { (m: inout RerankManifest) in m.schema = "v2" },
      { (m: inout RerankManifest) in m.weight = 0 },
      { (m: inout RerankManifest) in m.margin = -1 },
      { (m: inout RerankManifest) in m.tau = -1 },
      { (m: inout RerankManifest) in m.contextRunes = 0 },
      { (m: inout RerankManifest) in m.contextRunes = 257 },
      { (m: inout RerankManifest) in m.maxCandidates = 17 },
      { (m: inout RerankManifest) in m.minSyllables = 0 },
      { (m: inout RerankManifest) in m.maxSyllables = 65 },
      { (m: inout RerankManifest) in m.scoreBase = "binary" },
      { (m: inout RerankManifest) in m.identifier = "" },
      { (m: inout RerankManifest) in m.modelVersion = "" },
    ] {
      var m = sample
      mutate(&m)
      #expect(throws: (any Error).self) { try validateManifest(m) }
    }
  }
}
