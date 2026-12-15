// (c) 2025 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import Foundation
import MockRerankerSputnikCore

// MARK: - Helpers

func fail(_ message: String, code: Int32 = 1) -> Never {
  let data = Data((message + "\n").utf8)
  FileHandle.standardError.write(data)
  exit(code)
}

func writeLine(_ line: String) {
  FileHandle.standardOutput.write(Data((line + "\n").utf8))
}

func value(for flag: String, in arguments: [String]) -> String? {
  guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else {
    return nil
  }
  return arguments[index + 1]
}

func values(for flag: String, in arguments: [String]) -> [String] {
  var result: [String] = []
  var index = 0
  while index < arguments.count {
    if arguments[index] == flag, index + 1 < arguments.count {
      result.append(arguments[index + 1])
      index += 2
    } else {
      index += 1
    }
  }
  return result
}

let arguments = Array(CommandLine.arguments.dropFirst())

if arguments.contains("--help") || arguments.contains("-h") {
  print("""
  MockRerankerSputnik — stdio MCP mock reranker for vchewing-rerank-v1

  Usage:
    MockRerankerSputnik
      以目前工作目錄的 mock-model.json 讀取規則，stdin/stdout 逐行處理 MCP JSON-RPC。

    MockRerankerSputnik --write-manifest <dir> [options]
      --entrypoint <name>         manifest 內的 entrypoint 檔名（預設 MockRerankerSputnik）
      --preferred-text <text>     可重複；命中候選時優先選它
      建立 mock-model.json 與 manifest.json，並把目前的執行檔複製到 <dir>。
  """)
  exit(0)
}

// MARK: - Manifest generation

if let directoryPath = value(for: "--write-manifest", in: arguments) {
  let entrypoint = value(for: "--entrypoint", in: arguments) ?? "MockRerankerSputnik"
  let preferredTexts = values(for: "--preferred-text", in: arguments)
  let directory = URL(fileURLWithPath: directoryPath)
  do {
    let result = try MockRerankerManifestBuilder.write(
      directory: directory,
      entrypoint: entrypoint,
      preferredTexts: preferredTexts
    )
    let destination = directory.appendingPathComponent(entrypoint)
    let source = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
    if source != destination.standardizedFileURL {
      try FileManager.default.createDirectory(
        at: destination.deletingLastPathComponent(),
        withIntermediateDirectories: true
      )
      if FileManager.default.fileExists(atPath: destination.path) {
        try FileManager.default.removeItem(at: destination)
      }
      try FileManager.default.copyItem(at: source, to: destination)
    }
    print("model: \(result.modelURL.path)")
    print("manifest: \(result.manifestURL.path)")
    print("entrypoint: \(destination.path)")
  } catch {
    fail("failed to write manifest: \(error)")
  }
  exit(0)
}

// MARK: - stdio loop

let currentDirectory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let modelURL = currentDirectory.appendingPathComponent(MockRerankerManifestBuilder.modelFileName)
let policy: MockRerankerPolicy
if FileManager.default.fileExists(atPath: modelURL.path) {
  do {
    policy = try MockRerankerPolicy(data: Data(contentsOf: modelURL))
  } catch {
    fail("failed to load \(modelURL.path): \(error)")
  }
} else {
  policy = MockRerankerPolicy()
}

let engine = MockRerankerEngine(policy: policy)
while let line = readLine() {
  let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
  guard !trimmed.isEmpty else { continue }
  if let response = engine.responseLine(for: trimmed) {
    writeLine(response)
  }
}
