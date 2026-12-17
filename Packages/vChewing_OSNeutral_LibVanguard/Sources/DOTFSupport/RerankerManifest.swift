// (c) 2026 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation

// MARK: - RerankManifest

/// vchewing-rerank-v1 manifest consumed by the stdio MCP server.
public struct RerankManifest: Codable, Equatable, Sendable {
  // MARK: Lifecycle

  public init(
    schema: String, weight: Double, margin: Double, tau: Double,
    contextRunes: Int, maxCandidates: Int, minSyllables: Int,
    maxSyllables: Int, scoreBase: String, identifier: String,
    entrypoint: String, model: String, modelCRC32: String,
    modelVersion: String
  ) {
    self.schema = schema
    self.weight = weight
    self.margin = margin
    self.tau = tau
    self.contextRunes = contextRunes
    self.maxCandidates = maxCandidates
    self.minSyllables = minSyllables
    self.maxSyllables = maxSyllables
    self.scoreBase = scoreBase
    self.identifier = identifier
    self.entrypoint = entrypoint
    self.model = model
    self.modelCRC32 = modelCRC32
    self.modelVersion = modelVersion
  }

  // MARK: Public

  public var schema: String
  public var weight: Double
  public var margin: Double
  public var tau: Double
  public var contextRunes: Int
  public var maxCandidates: Int
  public var minSyllables: Int
  public var maxSyllables: Int
  public var scoreBase: String
  public var identifier: String
  public var entrypoint: String
  public var model: String
  public var modelCRC32: String
  public var modelVersion: String

  // MARK: Internal

  enum CodingKeys: String, CodingKey {
    case schema, weight, margin, tau
    case contextRunes = "context_runes"
    case maxCandidates = "max_candidates"
    case minSyllables = "min_syllables"
    case maxSyllables = "max_syllables"
    case scoreBase = "score_base"
    case identifier, entrypoint, model
    case modelCRC32 = "model_crc32"
    case modelVersion = "model_version"
  }
}

func validateManifest(_ m: RerankManifest) throws {
  if m.schema != "vchewing-rerank-v1" {
    throw makeError("unsupported manifest schema \"\(m.schema)\"")
  }
  if !isFiniteNumber(m.weight) || m.weight <= 0 {
    throw makeError("invalid weight")
  }
  if !isFiniteNumber(m.margin) || m.margin < 0 {
    throw makeError("invalid margin")
  }
  if !isFiniteNumber(m.tau) || m.tau < 0 {
    throw makeError("invalid tau")
  }
  if m.contextRunes < 1 || m.contextRunes > 256 {
    throw makeError("invalid context_runes")
  }
  if m.maxCandidates < 1 || m.maxCandidates > 16 {
    throw makeError("invalid max_candidates")
  }
  if m.minSyllables < 1 || m.maxSyllables < m.minSyllables || m.maxSyllables > 64 {
    throw makeError("invalid syllable range")
  }
  switch m.scoreBase.lowercased() {
  case "e", "ln", "log2", "log10": break
  default: throw makeError("unsupported score_base \"\(m.scoreBase)\"")
  }
  if m.identifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
    m.modelVersion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
    m.modelCRC32.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
    throw makeError("identifier, model_version, and model_crc32 are required")
  }
  if m.entrypoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
    m.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
    throw makeError("entrypoint and model are required")
  }
}

func scoreBaseFactor(_ scoreBase: String) -> Double {
  switch scoreBase.lowercased() {
  case "log10": return 1
  case "e", "ln": return log(10.0)
  case "log2": return log2(10.0)
  default: return 0
  }
}

func trimContextSuffix(_ text: String, maxRunes: Int) -> String {
  if maxRunes <= 0 { return "" }
  let scalars = Array(text.unicodeScalars)
  if scalars.count <= maxRunes { return text }
  return String(String.UnicodeScalarView(scalars[scalars.count - maxRunes ..< scalars.count]))
}
