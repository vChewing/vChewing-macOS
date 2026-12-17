// (c) 2026 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation

// MARK: - ModelScorer

/// A model that scores host-supplied candidate paths. Scores are returned in
/// log10 probability units; the host applies manifest score_base, weight,
/// margin, and tau.
public protocol ModelScorer {
  func score(context: String, readingChain: [String], candidates: [String]) throws -> [Double]
}

// MARK: - RerankerError

public enum RerankerError: Error, LocalizedError, Equatable {
  case message(String)

  // MARK: Public

  public var errorDescription: String? {
    switch self {
    case let .message(text): return text
    }
  }
}

func makeError(_ text: String) -> Error {
  RerankerError.message(text)
}

@inline(__always)
func isFiniteNumber(_ value: Double) -> Bool {
  value.isFinite
}
