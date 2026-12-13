// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Dispatch
import Foundation
import Homa
import LibVanguard

// MARK: - RerankEvalCorpus

/// P407 量測語料：每個案例是一段按鍵序列與期望句；`expected` 可省略（只量候選覆蓋）。
struct RerankEvalCorpus: Codable {
  struct Case: Codable {
    var id: String?
    var keys: String
    var expected: String?
  }

  var cases: [Case]
}

// MARK: - RerankEvalReport

/// 量測報告；`summary` 由 `Homa.RerankEvalSummary` 計算，`results` 逐案保留。
struct RerankEvalReport: Codable {
  var corpus: String
  var limit: Int
  var tau: Double?
  var summary: Homa.RerankEvalSummary
  var results: [Homa.RerankEvalResult]
}

extension BenchRunner {
  /// 逐案驅動按鍵、量 `nBest` 耗時並計算覆蓋率。
  ///
  /// 全程只讀本機辭典與組字狀態：不開網路、不寫任何檔案（輸出由呼叫端決定）。
  static func runRerankEval(
    corpus: RerankEvalCorpus,
    limit: Int,
    tau: Double?
  )
    -> [Homa.RerankEvalResult]? {
    guard let session else { return nil }
    var results: [Homa.RerankEvalResult] = []
    results.reserveCapacity(corpus.cases.count)
    for (offset, item) in corpus.cases.enumerated() {
      session.switchState(.ofAbortion())
      session.resetInputHandler(forceComposerCleanup: true)
      var typedAny = false
      for character in item.keys {
        guard let entry = keyCodeMap[character] else { continue }
        typedAny = true
        let event = KBEvent(
          with: .keyDown,
          modifierFlags: entry.flags,
          timestamp: nil,
          windowNumber: 0,
          characters: String(character),
          charactersIgnoringModifiers: String(character),
          isARepeat: false,
          keyCode: entry.code
        )
        _ = session.handleEvent(event)
      }
      guard typedAny, let assembler = session.inputHandler?.assembler else { continue }
      let started = DispatchTime.now().uptimeNanoseconds
      let candidates = assembler.nBest(limit: limit)
      let elapsed = Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000
      let eligible = candidates.first.map(assembler.isEligibleForRerank) ?? false
      results.append(
        Homa.RerankEvalResult(
          caseID: item.id ?? "case-\(offset)",
          expectedText: item.expected,
          candidates: candidates,
          tau: tau,
          eligible: eligible,
          nBestMilliseconds: elapsed
        )
      )
    }
    return results
  }
}
