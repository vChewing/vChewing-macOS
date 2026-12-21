// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import Darwin
import Foundation

// MARK: - DebuggableHeadlessOutput

/// 將 protocol／CLI 結果寫到原始 stdout；其他所有 stdout 輸出改走 stderr，免得污染 MCP。
final class DebuggableHeadlessOutput {
  // MARK: Lifecycle

  init() {
    fflush(stdout)
    let duplicated = dup(STDOUT_FILENO)
    if duplicated >= 0 {
      dup2(STDERR_FILENO, STDOUT_FILENO)
      self.handle = FileHandle(fileDescriptor: duplicated, closeOnDealloc: true)
    } else {
      self.handle = .standardOutput
    }
  }

  // MARK: Internal

  func writeLine(_ line: String) {
    guard let data = (line + "\n").data(using: .utf8) else { return }
    try? handle.write(contentsOf: data)
  }

  // MARK: Private

  private let handle: FileHandle
}

// MARK: - DebuggableHeadlessError

enum DebuggableHeadlessError: LocalizedError {
  case missingArgument(String)
  case invalidArgument(String, String)
  case unexpectedPositional(String)
  case unknownCommand(String)
  case unknownOption(String)
  case missingKeys
  case missingRequest
  case missingCommand
  case engineFailed

  // MARK: Internal

  var errorDescription: String? {
    switch self {
    case let .missingArgument(name):
      return "Missing value for --\(name)."
    case let .invalidArgument(name, value):
      return "Invalid value \(value) for --\(name)."
    case let .unexpectedPositional(value):
      return "Unexpected argument: \(value)."
    case let .unknownCommand(command):
      return "Unknown command: \(command)."
    case let .unknownOption(option):
      return "Unknown option: \(option)."
    case .missingKeys:
      return "A keys string is required."
    case .missingRequest:
      return "A benchmark request JSON path is required (--request PATH)."
    case .missingCommand:
      return "A command is required after --cli."
    case .engineFailed:
      return "The engine returned an error."
    }
  }
}

// MARK: - DebuggableEngineParameters

struct DebuggableEngineParameters {
  var keys: String?
  var parser: String?
  var furious: String?
  var lexicon: String?
  var fallback: String?
  var count: Int?
  var ms: Int?
  var reset = false
  var logging = false
  var cold = false
  var memo = false
  var probe = false
  var requestPath: String?
  var outputPath: String?
}

// MARK: - DebuggableHeadless

@MainActor
enum DebuggableHeadless {
  // MARK: Internal

  static let helpText = """
  Usage:
    vChewingDebuggable --mcp [--reset-prefs]
    vChewingDebuggable --cli [--reset-prefs] <command> [options] [--cli <command> [options]]...
    vChewingDebuggable --help

  Commands:
    type <keys> [--parser N] [--furious MODE]
      Type keys through the input-method harness. Spaces commit and newlines press Return.
      Supplying parser or furious applies those preferences and resets the session first.
    state [--probe]
      Print the current harness state (displayed text, candidates, committed text, preferences).
      Without --probe the diagnostic probe key is not sent.
    reset
      Reset the harness session while keeping current preferences.
    wait [--ms N]
      Pump the main run loop for N milliseconds (default 300) so asynchronous work,
      including the debounced reranker, can finish and apply before the next command.
    bench <keys> [--count N] [--reset] [--logging] [--cold] [--memo]
                [--parser N] [--furious MODE] [--lexicon PATH] [--fallback PATH]
      Run the latency bench synchronously and print its report.
    load [--lexicon PATH] [--fallback PATH]
      Load the bundled or specified factory dictionary and reset the harness session.
    dotf
      Print the DOTF diagnostics snapshot for the current harness session as JSON.
    benchmark --request PATH [--output PATH]
      Run the JSON benchmark request through a fresh InputSession with an isolated
      in-memory preference store and print the JSON report. DOTF manifest paths
      may be absolute, relative to the request file, or relative to the Debuggable
      container Application Support directory. The report is also written to PATH
      when --output is supplied.

  Options may use --name value or --name=value. Boolean options accept an optional
  1/0, true/false, yes/no, or on/off value; otherwise their presence means true.

  Headless modes reuse the Debuggable preferences container
  (org.atelierInmu.vChewing.vChewingDebuggable.Diagnostics). Preferences persist unless
  --reset-prefs is given. Multiple --cli segments execute in order within one process, so
  harness state persists across them, for example:
    vChewingDebuggable --cli type "su3 " --cli wait --ms 300 --cli state
  The legacy --bench command-line option still launches the GUI; use --cli bench for a
  headless run.
  """

  static func printHelp() {
    guard let data = (helpText + "\n").data(using: .utf8) else { return }
    try? FileHandle.standardOutput.write(contentsOf: data)
  }

  static func runCLI(arguments: [String]) async -> Int32 {
    let output = DebuggableHeadlessOutput()
    if arguments.isEmpty || arguments.contains("--help") || arguments.contains("-h") {
      output.writeLine(helpText)
      return arguments.isEmpty ? 2 : 0
    }
    do {
      var tokens = arguments
      var resetPreferences = false
      while let index = tokens.firstIndex(of: "--reset-prefs") {
        tokens.remove(at: index)
        resetPreferences = true
      }
      guard !tokens.isEmpty else {
        output.writeLine(helpText)
        return 2
      }
      if tokens == ["help"] {
        output.writeLine(helpText)
        return 0
      }
      let segments = tokens.split(separator: "--cli", omittingEmptySubsequences: false).map(Array.init)
      var runs: [(command: String, parameters: DebuggableEngineParameters)] = []
      for segment in segments {
        guard !segment.isEmpty else { throw DebuggableHeadlessError.missingCommand }
        var segmentTokens = segment
        let command = segmentTokens.removeFirst()
        guard [
          "type", "state", "reset", "wait", "bench", "load", "dotf", "benchmark",
        ].contains(command) else {
          throw DebuggableHeadlessError.unknownCommand(command)
        }
        runs.append((command, try parseCLI(tokens: segmentTokens, command: command)))
      }
      try DebuggableEnvironment.prepare(resetPreferences: resetPreferences)
      var resultCode: Int32 = 0
      for run in runs {
        let result = try await execute(tool: run.command, parameters: run.parameters)
        output.writeLine(result)
        if isEngineError(result) {
          resultCode = 1
          break
        }
      }
      return resultCode
    } catch {
      writeStderr("vChewingDebuggable: \(error.localizedDescription)")
      return 2
    }
  }

  static func runMCP(arguments: [String]) async -> Int32 {
    let output = DebuggableHeadlessOutput()
    do {
      try DebuggableEnvironment.prepare(resetPreferences: arguments.contains("--reset-prefs"))
    } catch {
      writeStderr("vChewingDebuggable: \(error.localizedDescription)")
      return 1
    }
    while let line = readLine() {
      if let response = await handleLine(line) {
        output.writeLine(response)
      }
    }
    return 0
  }

  static func handleLine(_ line: String) async -> String? {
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
      let bundleVersion = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
      return resultResponse(id: idValue ?? NSNull(), result: [
        "protocolVersion": version,
        "capabilities": ["tools": [:]],
        "serverInfo": ["name": "vChewingDebuggable", "version": bundleVersion],
      ])
    case "ping":
      return resultResponse(id: idValue ?? NSNull(), result: [:])
    case "tools/list":
      return resultResponse(id: idValue ?? NSNull(), result: ["tools": toolDefinitions])
    case "tools/call":
      return await handleToolsCall(id: idValue ?? NSNull(), params: raw["params"])
    default:
      return errorResponse(id: idValue, code: -32_601, message: "Method not found")
    }
  }

  // MARK: Private

  private static let booleanOptionNames: Set<String> = ["reset", "logging", "cold", "memo", "probe"]
  private static let valueOptionNames: Set<String> = [
    "keys", "parser", "furious", "lexicon", "fallback", "count", "ms", "request", "output",
  ]

  private static var toolDefinitions: [[String: Any]] {
    [
      [
        "name": "type",
        "description": "Type keys through the input method harness. Supplying parser or furious resets the session first.",
        "inputSchema": objectSchema(
          required: ["keys"],
          properties: [
            "keys": ["type": "string"],
            "parser": ["type": "string"],
            "furious": ["type": "string"],
          ]
        ),
      ],
      [
        "name": "state",
        "description": "Return the current harness state. The diagnostic probe key is off by default.",
        "inputSchema": objectSchema(
          required: [],
          properties: ["probe": ["type": "boolean"]]
        ),
      ],
      [
        "name": "reset",
        "description": "Reset the input method harness session.",
        "inputSchema": objectSchema(required: [], properties: [:]),
      ],
      [
        "name": "wait",
        "description": "Pump the main run loop for the given milliseconds so asynchronous rerank work can settle.",
        "inputSchema": objectSchema(
          required: [],
          properties: ["ms": ["type": "integer"]]
        ),
      ],
      [
        "name": "bench",
        "description": "Run the typing bench synchronously and return its report.",
        "inputSchema": objectSchema(
          required: ["keys"],
          properties: [
            "keys": ["type": "string"],
            "count": ["type": "integer"],
            "reset": ["type": "boolean"],
            "logging": ["type": "boolean"],
            "cold": ["type": "boolean"],
            "memo": ["type": "boolean"],
            "parser": ["type": "string"],
            "furious": ["type": "string"],
            "lexicon": ["type": "string"],
            "fallback": ["type": "string"],
          ]
        ),
      ],
      [
        "name": "load",
        "description": "Load the bundled or specified factory dictionary and reset the harness session.",
        "inputSchema": objectSchema(
          required: [],
          properties: [
            "lexicon": ["type": "string"],
            "fallback": ["type": "string"],
          ]
        ),
      ],
      [
        "name": "dotf",
        "description": "Return the DOTF diagnostics snapshot for the current harness session as JSON.",
        "inputSchema": objectSchema(required: [], properties: [:]),
      ],
      [
        "name": "benchmark",
        "description": "Run a JSON benchmark request through a fresh InputSession with isolated preferences and return the JSON report.",
        "inputSchema": objectSchema(
          required: ["request"],
          properties: [
            "request": ["type": "string"],
            "output": ["type": "string"],
          ]
        ),
      ],
    ]
  }

  private static func objectSchema(required: [String], properties: [String: Any]) -> [String: Any] {
    var schema: [String: Any] = ["type": "object", "properties": properties]
    if !required.isEmpty {
      schema["required"] = required
    }
    return schema
  }

  private static func execute(
    tool: String,
    parameters: DebuggableEngineParameters
  ) async throws
    -> String {
    switch tool {
    case "type":
      guard let keys = parameters.keys else { throw DebuggableHeadlessError.missingKeys }
      if parameters.parser != nil || parameters.furious != nil {
        EngineHarness.applyHarnessPreferences(parser: parameters.parser, furious: parameters.furious)
        EngineHarness.resetSession()
      }
      return EngineHarness.typeKeys(keys)
    case "state":
      return EngineHarness.stateSnapshot(sendProbe: parameters.probe)
    case "reset":
      EngineHarness.resetSession()
      return "Engine harness session reset."
    case "wait":
      return EngineHarness.settlePendingWork(milliseconds: parameters.ms ?? 300)
    case "bench":
      guard let keys = parameters.keys else { throw DebuggableHeadlessError.missingKeys }
      if parameters.parser != nil || parameters.furious != nil {
        EngineHarness.applyHarnessPreferences(parser: parameters.parser, furious: parameters.furious)
        EngineHarness.resetSession()
      }
      guard let result = EngineHarness.runBench(
        keys: keys,
        repeats: parameters.count ?? 100,
        emulateRealLogging: parameters.logging,
        resetEachRound: parameters.reset,
        skipWarmup: parameters.cold,
        memoizeStore: parameters.memo,
        lexicon: parameters.lexicon,
        fallback: parameters.fallback
      ) else {
        throw DebuggableHeadlessError.engineFailed
      }
      return result.report
    case "load":
      return EngineHarness.loadFactoryDictionary(lexicon: parameters.lexicon, fallback: parameters.fallback)
    case "dotf":
      return EngineHarness.dotfDiagnosticsSnapshot()
    case "benchmark":
      guard let requestPath = parameters.requestPath else {
        throw DebuggableHeadlessError.missingRequest
      }
      return try await DebuggableBenchmark.run(
        requestPath: requestPath,
        outputPath: parameters.outputPath
      )
    default:
      throw DebuggableHeadlessError.unknownCommand(tool)
    }
  }

  private static func isEngineError(_ report: String) -> Bool {
    ["[TYPE] ERROR", "[STATE] ERROR", "[BENCH] ERROR", "[LOAD] ERROR", "[DOTF] ERROR"].contains {
      report.hasPrefix($0)
    }
  }
}

extension DebuggableHeadless {
  private static func parseCLI(tokens: [String], command: String) throws -> DebuggableEngineParameters {
    let (positionals, rawOptions) = try parseCLIOptions(tokens)
    let options = try applyingCLIPositionals(positionals, command: command, options: rawOptions)
    return try makeCLIParameters(options: options, command: command)
  }

  private static func parseCLIOptions(_ tokens: [String]) throws -> ([String], [String: String]) {
    var positionals = [String]()
    var options = [String: String]()
    var index = 0
    while index < tokens.count {
      let token = tokens[index]
      index += 1
      if token == "--" {
        positionals.append(contentsOf: tokens[index...])
        break
      }
      guard token.hasPrefix("--") else {
        positionals.append(token)
        continue
      }
      let (name, inlineValue) = try splitCLIOption(token)
      try consumeCLIOption(
        name: name,
        inlineValue: inlineValue,
        tokens: tokens,
        index: &index,
        options: &options
      )
    }
    return (positionals, options)
  }

  private static func splitCLIOption(_ token: String) throws -> (name: String, inlineValue: String?) {
    let body = String(token.dropFirst(2))
    if let equal = body.firstIndex(of: "=") {
      let name = String(body[..<equal])
      let value = String(body[body.index(after: equal)...])
      guard !name.isEmpty else { throw DebuggableHeadlessError.unknownOption(token) }
      return (name, value)
    }
    guard !body.isEmpty else { throw DebuggableHeadlessError.unknownOption(token) }
    return (body, nil)
  }

  private static func consumeCLIOption(
    name: String,
    inlineValue: String?,
    tokens: [String],
    index: inout Int,
    options: inout [String: String]
  ) throws {
    if booleanOptionNames.contains(name) {
      try consumeBooleanOption(
        name: name,
        inlineValue: inlineValue,
        tokens: tokens,
        index: &index,
        options: &options
      )
    } else if valueOptionNames.contains(name) {
      try consumeValueOption(
        name: name,
        inlineValue: inlineValue,
        tokens: tokens,
        index: &index,
        options: &options
      )
    } else {
      throw DebuggableHeadlessError.unknownOption("--\(name)")
    }
  }

  private static func consumeBooleanOption(
    name: String,
    inlineValue: String?,
    tokens: [String],
    index: inout Int,
    options: inout [String: String]
  ) throws {
    if let inlineValue {
      guard let value = parseBool(inlineValue) else {
        throw DebuggableHeadlessError.invalidArgument(name, inlineValue)
      }
      options[name] = value ? "1" : "0"
      return
    }
    if index < tokens.count, let value = parseBool(tokens[index]) {
      options[name] = value ? "1" : "0"
      index += 1
    } else {
      options[name] = "1"
    }
  }

  private static func consumeValueOption(
    name: String,
    inlineValue: String?,
    tokens: [String],
    index: inout Int,
    options: inout [String: String]
  ) throws {
    if let inlineValue {
      options[name] = inlineValue
      return
    }
    guard index < tokens.count else {
      throw DebuggableHeadlessError.missingArgument(name)
    }
    options[name] = tokens[index]
    index += 1
  }

  private static func applyingCLIPositionals(
    _ positionals: [String],
    command: String,
    options: [String: String]
  ) throws
    -> [String: String] {
    var options = options
    guard !positionals.isEmpty else { return options }
    guard command == "type" || command == "bench" else {
      throw DebuggableHeadlessError.unexpectedPositional(positionals.joined(separator: " "))
    }
    guard options["keys"] == nil else {
      throw DebuggableHeadlessError.unexpectedPositional(positionals.joined(separator: " "))
    }
    options["keys"] = positionals.joined(separator: " ")
    return options
  }

  private static func makeCLIParameters(
    options: [String: String],
    command: String
  ) throws
    -> DebuggableEngineParameters {
    var parameters = DebuggableEngineParameters()
    parameters.keys = options["keys"]
    parameters.parser = options["parser"]
    parameters.furious = options["furious"]
    parameters.lexicon = options["lexicon"]
    parameters.fallback = options["fallback"]
    parameters.reset = options["reset"] == "1"
    parameters.logging = options["logging"] == "1"
    parameters.cold = options["cold"] == "1"
    parameters.memo = options["memo"] == "1"
    parameters.probe = options["probe"] == "1"
    parameters.requestPath = options["request"]
    parameters.outputPath = options["output"]
    try applyNumericCLIOptions(options: options, to: &parameters)
    if command == "type" || command == "bench" {
      guard parameters.keys != nil else { throw DebuggableHeadlessError.missingKeys }
    }
    if command == "benchmark" {
      guard parameters.requestPath != nil else {
        throw DebuggableHeadlessError.missingRequest
      }
    }
    return parameters
  }

  private static func applyNumericCLIOptions(
    options: [String: String],
    to parameters: inout DebuggableEngineParameters
  ) throws {
    if let rawCount = options["count"] {
      guard let count = Int(rawCount), count > 0 else {
        throw DebuggableHeadlessError.invalidArgument("count", rawCount)
      }
      parameters.count = count
    }
    if let rawMS = options["ms"] {
      guard let ms = Int(rawMS), ms >= 0 else {
        throw DebuggableHeadlessError.invalidArgument("ms", rawMS)
      }
      parameters.ms = ms
    }
  }

  private static func parseBool(_ value: String) -> Bool? {
    switch value.lowercased() {
    case "1", "on", "true", "yes":
      return true
    case "0", "false", "no", "off":
      return false
    default:
      return nil
    }
  }

  private static func handleToolsCall(id: Any, params: Any?) async -> String? {
    guard let params = params as? [String: Any],
          let name = params["name"] as? String,
          [
            "type", "state", "reset", "wait", "bench", "load", "dotf", "benchmark",
          ].contains(name) else {
      return errorResponse(id: id, code: -32_602, message: "Invalid params")
    }
    let arguments = (params["arguments"] as? [String: Any]) ?? [:]
    do {
      let parameters = try parameters(from: arguments, tool: name)
      let report = try await execute(tool: name, parameters: parameters)
      return resultResponse(id: id, result: [
        "content": [["type": "text", "text": report]],
        "isError": isEngineError(report),
      ])
    } catch {
      return resultResponse(id: id, result: [
        "content": [["type": "text", "text": error.localizedDescription]],
        "isError": true,
      ])
    }
  }

  private static func parameters(
    from arguments: [String: Any],
    tool: String
  )
    throws -> DebuggableEngineParameters {
    var parameters = DebuggableEngineParameters()
    switch tool {
    case "type":
      parameters.keys = try requiredString(arguments, "keys")
      parameters.parser = try optionalString(arguments, "parser")
      parameters.furious = try optionalString(arguments, "furious")
    case "state":
      parameters.probe = try optionalBool(arguments, "probe") ?? false
    case "dotf", "reset":
      break
    case "wait":
      parameters.ms = try optionalInt(arguments, "ms")
    case "bench":
      parameters.keys = try requiredString(arguments, "keys")
      parameters.count = try optionalInt(arguments, "count")
      parameters.reset = try optionalBool(arguments, "reset") ?? false
      parameters.logging = try optionalBool(arguments, "logging") ?? false
      parameters.cold = try optionalBool(arguments, "cold") ?? false
      parameters.memo = try optionalBool(arguments, "memo") ?? false
      parameters.parser = try optionalString(arguments, "parser")
      parameters.furious = try optionalString(arguments, "furious")
      parameters.lexicon = try optionalString(arguments, "lexicon")
      parameters.fallback = try optionalString(arguments, "fallback")
    case "load":
      parameters.lexicon = try optionalString(arguments, "lexicon")
      parameters.fallback = try optionalString(arguments, "fallback")
    case "benchmark":
      parameters.requestPath = try requiredString(arguments, "request")
      parameters.outputPath = try optionalString(arguments, "output")
    default:
      throw DebuggableHeadlessError.unknownCommand(tool)
    }
    return parameters
  }

  private static func requiredString(_ arguments: [String: Any], _ key: String) throws -> String {
    if let value = arguments[key], !(value is NSNull) {
      guard let string = value as? String else {
        throw DebuggableHeadlessError.invalidArgument(key, String(describing: value))
      }
      return string
    }
    throw DebuggableHeadlessError.missingArgument(key)
  }

  private static func optionalString(_ arguments: [String: Any], _ key: String) throws -> String? {
    guard let value = arguments[key], !(value is NSNull) else { return nil }
    guard let string = value as? String else {
      throw DebuggableHeadlessError.invalidArgument(key, String(describing: value))
    }
    return string
  }

  private static func optionalBool(_ arguments: [String: Any], _ key: String) throws -> Bool? {
    guard let value = arguments[key], !(value is NSNull) else { return nil }
    if let bool = value as? Bool { return bool }
    if let number = value as? NSNumber { return number.boolValue }
    if let string = value as? String, let bool = parseBool(string) { return bool }
    throw DebuggableHeadlessError.invalidArgument(key, String(describing: value))
  }

  private static func optionalInt(_ arguments: [String: Any], _ key: String) throws -> Int? {
    guard let value = arguments[key], !(value is NSNull) else { return nil }
    if let int = value as? Int { return int }
    if let number = value as? NSNumber { return number.intValue }
    if let string = value as? String, let int = Int(string) { return int }
    throw DebuggableHeadlessError.invalidArgument(key, String(describing: value))
  }

  private static func encodeJSON(_ object: Any) -> Data? {
    try? JSONSerialization.data(withJSONObject: object, options: [])
  }

  private static func errorResponse(id: Any?, code: Int, message: String) -> String? {
    let response: [String: Any] = [
      "jsonrpc": "2.0",
      "id": id ?? NSNull(),
      "error": ["code": code, "message": message],
    ]
    guard let data = encodeJSON(response) else { return nil }
    return String(data: data, encoding: .utf8)
  }

  private static func resultResponse(id: Any, result: Any) -> String? {
    let response: [String: Any] = ["jsonrpc": "2.0", "id": id, "result": result]
    guard let data = encodeJSON(response) else { return nil }
    return String(data: data, encoding: .utf8)
  }

  private static func writeStderr(_ message: String) {
    guard let data = (message + "\n").data(using: .utf8) else { return }
    try? FileHandle.standardError.write(contentsOf: data)
  }
}
