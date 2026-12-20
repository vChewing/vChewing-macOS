// (c) 2026 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import DOTFSupport
import Foundation
#if canImport(Darwin)
  import Darwin
#endif

func usage() -> Never {
  FileHandle.standardError.write(Data(
    "usage: reranker --write-draft-manifest <model-file-or-package-dir> [--output <path>]\n".utf8
  ))
  exit(2)
}

var writeDraftTarget: String?
var outputPath: String?
var index = 1
while index < CommandLine.arguments.count {
  let arg = CommandLine.arguments[index]
  if arg == "--write-draft-manifest" {
    index += 1
    guard index < CommandLine.arguments.count else { usage() }
    writeDraftTarget = CommandLine.arguments[index]
  } else if arg.hasPrefix("--write-draft-manifest=") {
    writeDraftTarget = String(arg.dropFirst("--write-draft-manifest=".count))
  } else if arg == "--output" {
    index += 1
    guard index < CommandLine.arguments.count else { usage() }
    outputPath = CommandLine.arguments[index]
  } else if arg.hasPrefix("--output=") {
    outputPath = String(arg.dropFirst("--output=".count))
  } else {
    usage()
  }
  index += 1
}

if let target = writeDraftTarget {
  do {
    try writeDraftManifest(targetPath: target, outputPath: outputPath ?? "")
  } catch {
    FileHandle.standardError.write(Data("reranker: \(error.localizedDescription)\n".utf8))
    exit(1)
  }
  exit(0)
}

if outputPath != nil {
  usage()
}

let manifestPath = ProcessInfo.processInfo.environment["DOTF_MANIFEST"] ?? "manifest.json"
let server: RerankerServer
do {
  server = try RerankerServer(manifestPath: manifestPath)
} catch {
  FileHandle.standardError.write(Data("reranker: \(error.localizedDescription)\n".utf8))
  exit(1)
}

var buffer = Data()
while true {
  let chunk = FileHandle.standardInput.availableData
  if chunk.isEmpty { break }
  buffer.append(chunk)
  while let newlineIndex = buffer.firstIndex(of: 0x0A) {
    let lineData = buffer.subdata(in: buffer.startIndex ..< newlineIndex)
    buffer.removeSubrange(buffer.startIndex ... newlineIndex)
    guard let line = String(data: lineData, encoding: .utf8) else { continue }
    if let response = server.handleLine(line) {
      FileHandle.standardOutput.write(Data((response + "\n").utf8))
    }
  }
}

if !buffer.isEmpty {
  guard let line = String(data: buffer, encoding: .utf8) else { exit(0) }
  if let response = server.handleLine(line) {
    FileHandle.standardOutput.write(Data((response + "\n").utf8))
  }
}
