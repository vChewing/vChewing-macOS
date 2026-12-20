// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import Homa
import SwiftExtension

extension LXAssembly {
  /// 外部 reranker 的能力宣告。沒有這份 manifest 就不載入模型。
  public struct RerankManifest: Codable, Hashable, Sendable {
    // MARK: Lifecycle

    nonisolated public init(
      schema: String,
      weight: Double,
      margin: Double,
      tau: Double,
      contextRunes: Int,
      maxCandidates: Int,
      minSyllables: Int,
      maxSyllables: Int,
      scoreBase: String,
      identifier: String,
      model: String,
      modelCRC32: String,
      modelVersion: String,
      minCandidates: Int = 2,
      modelMargin: Double = 0,
      minModelSpread: Double = 0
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
      self.model = model
      self.modelCRC32 = modelCRC32
      self.modelVersion = modelVersion
      self.minCandidates = minCandidates
      self.modelMargin = modelMargin
      self.minModelSpread = minModelSpread
    }

    nonisolated public init(from decoder: Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      self.schema = try container.decode(String.self, forKey: .schema)
      self.weight = try container.decode(Double.self, forKey: .weight)
      self.margin = try container.decode(Double.self, forKey: .margin)
      self.tau = try container.decode(Double.self, forKey: .tau)
      self.contextRunes = try container.decode(Int.self, forKey: .contextRunes)
      self.maxCandidates = try container.decode(Int.self, forKey: .maxCandidates)
      self.minSyllables = try container.decode(Int.self, forKey: .minSyllables)
      self.maxSyllables = try container.decode(Int.self, forKey: .maxSyllables)
      self.scoreBase = try container.decode(String.self, forKey: .scoreBase)
      self.identifier = try container.decode(String.self, forKey: .identifier)
      self.model = try container.decode(String.self, forKey: .model)
      self.modelCRC32 = try container.decode(String.self, forKey: .modelCRC32)
      self.modelVersion = try container.decode(String.self, forKey: .modelVersion)
      self.minCandidates = try container.decodeIfPresent(Int.self, forKey: .minCandidates) ?? 2
      self.modelMargin = try container.decodeIfPresent(Double.self, forKey: .modelMargin) ?? 0
      self.minModelSpread = try container.decodeIfPresent(Double.self, forKey: .minModelSpread) ?? 0
    }

    // MARK: Public

    nonisolated public static var schemaName: String { "vchewing-rerank-v1" }

    nonisolated public let schema: String
    nonisolated public let weight: Double
    nonisolated public let margin: Double
    nonisolated public let tau: Double
    nonisolated public let contextRunes: Int
    nonisolated public let maxCandidates: Int
    nonisolated public let minSyllables: Int
    nonisolated public let maxSyllables: Int
    nonisolated public let scoreBase: String
    nonisolated public let identifier: String
    nonisolated public let model: String
    nonisolated public let modelCRC32: String
    nonisolated public let modelVersion: String
    nonisolated public let minCandidates: Int
    nonisolated public let modelMargin: Double
    nonisolated public let minModelSpread: Double

    nonisolated public var lnBase: Double? {
      switch scoreBase.lowercased() {
      case "log10": log(10.0)
      case "e", "ln": 1.0
      case "log2": log(2.0)
      default: nil
      }
    }

    nonisolated public var effectiveWeight: Double? {
      guard let lnBase else { return nil }
      return weight * (lnBase / log(10.0))
    }

    nonisolated public static func load(from url: URL) throws -> Self {
      let data = try Data(contentsOf: url)
      do {
        return try JSONDecoder().decode(Self.self, from: data)
      } catch {
        throw RerankManifestError.malformedJSON
      }
    }

    nonisolated public static func crc32(of url: URL) throws -> String {
      let data = try Data(contentsOf: url)
      return String(format: "%08x", CRC32.checksum(data: data))
    }

    nonisolated public static func == (lhs: Self, rhs: Self) -> Bool {
      lhs.schema == rhs.schema
        && lhs.weight == rhs.weight
        && lhs.margin == rhs.margin
        && lhs.tau == rhs.tau
        && lhs.contextRunes == rhs.contextRunes
        && lhs.maxCandidates == rhs.maxCandidates
        && lhs.minSyllables == rhs.minSyllables
        && lhs.maxSyllables == rhs.maxSyllables
        && lhs.scoreBase == rhs.scoreBase
        && lhs.identifier == rhs.identifier
        && lhs.model == rhs.model
        && lhs.modelCRC32 == rhs.modelCRC32
        && lhs.modelVersion == rhs.modelVersion
        && lhs.minCandidates == rhs.minCandidates
        && lhs.modelMargin == rhs.modelMargin
        && lhs.minModelSpread == rhs.minModelSpread
    }

    /// 驗證 manifest 的純量欄位；不檢查模型檔是否存在或其 CRC。
    nonisolated public func validatePolicy() throws {
      guard schema == Self.schemaName else {
        throw RerankManifestError.unsupportedSchema(schema)
      }
      guard weight.isFinite, weight > 0 else { throw RerankManifestError.invalidWeight }
      guard margin.isFinite, margin >= 0 else { throw RerankManifestError.invalidMargin }
      guard tau.isFinite, tau >= 0 else { throw RerankManifestError.invalidTau }
      guard (1 ... 256).contains(contextRunes) else {
        throw RerankManifestError.invalidContextRunes
      }
      guard (1 ... 16).contains(maxCandidates) else {
        throw RerankManifestError.invalidMaxCandidates
      }
      guard (1 ... maxCandidates).contains(minCandidates) else {
        throw RerankManifestError.invalidMinCandidates
      }
      guard modelMargin.isFinite, modelMargin >= 0 else {
        throw RerankManifestError.invalidModelMargin
      }
      guard minModelSpread.isFinite, minModelSpread >= 0 else {
        throw RerankManifestError.invalidMinModelSpread
      }
      guard minSyllables >= 1, maxSyllables >= minSyllables, maxSyllables <= 64 else {
        throw RerankManifestError.invalidSyllableRange
      }
      guard lnBase != nil else { throw RerankManifestError.unsupportedScoreBase(scoreBase) }
      guard !identifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        throw RerankManifestError.invalidIdentifier
      }
      guard !modelVersion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        throw RerankManifestError.invalidModelVersion
      }
      guard !modelCRC32.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        throw RerankManifestError.invalidModelCRC
      }
    }

    /// 驗證 manifest 與實際檔案；`rootURL` 是 manifest 所在資料夾。
    nonisolated public func validate(rootURL: URL) throws {
      try validatePolicy()
      let modelURL = rootURL.appendingPathComponent(model)
      guard FileManager.default.fileExists(atPath: modelURL.path) else {
        throw RerankManifestError.modelNotFound(model)
      }
      let actualCRC = try Self.crc32(of: modelURL)
      guard actualCRC.lowercased() == modelCRC32.lowercased() else {
        throw RerankManifestError.modelCRCMismatch(
          expected: modelCRC32.lowercased(),
          actual: actualCRC.lowercased()
        )
      }
    }

    nonisolated public func encode(to encoder: Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(schema, forKey: .schema)
      try container.encode(weight, forKey: .weight)
      try container.encode(margin, forKey: .margin)
      try container.encode(tau, forKey: .tau)
      try container.encode(contextRunes, forKey: .contextRunes)
      try container.encode(maxCandidates, forKey: .maxCandidates)
      try container.encode(minSyllables, forKey: .minSyllables)
      try container.encode(maxSyllables, forKey: .maxSyllables)
      try container.encode(scoreBase, forKey: .scoreBase)
      try container.encode(identifier, forKey: .identifier)
      try container.encode(model, forKey: .model)
      try container.encode(modelCRC32, forKey: .modelCRC32)
      try container.encode(modelVersion, forKey: .modelVersion)
      if minCandidates != 2 { try container.encode(minCandidates, forKey: .minCandidates) }
      if modelMargin != 0 { try container.encode(modelMargin, forKey: .modelMargin) }
      if minModelSpread != 0 { try container.encode(minModelSpread, forKey: .minModelSpread) }
    }

    nonisolated public func hash(into hasher: inout Hasher) {
      hasher.combine(schema)
      hasher.combine(weight)
      hasher.combine(margin)
      hasher.combine(tau)
      hasher.combine(contextRunes)
      hasher.combine(maxCandidates)
      hasher.combine(minSyllables)
      hasher.combine(maxSyllables)
      hasher.combine(scoreBase)
      hasher.combine(identifier)
      hasher.combine(model)
      hasher.combine(modelCRC32)
      hasher.combine(modelVersion)
      hasher.combine(minCandidates)
      hasher.combine(modelMargin)
      hasher.combine(minModelSpread)
    }

    // MARK: Private

    private enum CodingKeys: String, CodingKey {
      case schema
      case weight
      case margin
      case tau
      case contextRunes = "context_runes"
      case maxCandidates = "max_candidates"
      case minSyllables = "min_syllables"
      case maxSyllables = "max_syllables"
      case scoreBase = "score_base"
      case identifier
      case model
      case modelCRC32 = "model_crc32"
      case modelVersion = "model_version"
      case minCandidates = "min_candidates"
      case modelMargin = "model_margin"
      case minModelSpread = "min_model_spread"
    }
  }

  public enum RerankManifestError: Error, Equatable, Sendable {
    case malformedJSON
    case unsupportedSchema(String)
    case invalidWeight
    case invalidMargin
    case invalidTau
    case invalidContextRunes
    case invalidMaxCandidates
    case invalidMinCandidates
    case invalidModelMargin
    case invalidMinModelSpread
    case invalidSyllableRange
    case unsupportedScoreBase(String)
    case invalidIdentifier
    case invalidModelVersion
    case invalidModelCRC
    case modelNotFound(String)
    case modelCRCMismatch(expected: String, actual: String)
  }
}
