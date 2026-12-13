// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Homa
import Testing

@testable import LexiconAssembly

// MARK: - NullRerankBackendTests

struct NullRerankBackendTests {
  @Test("Null backend scores every candidate equally")
  func testIdentityScores() throws {
    let backend = LXAssembly.NullRerankBackend()
    let candidates = (0 ..< 3).map { _ in
      Homa.CandidatePath(steps: [], grams: [], score: 0)
    }
    let request = Homa.RerankRequest(context: "", readingChain: [], candidates: candidates)
    let scores = try backend.score(request)
    #expect(scores == [0, 0, 0])
    #expect(try request.validatedScores(scores) == [0, 0, 0])
    #expect(backend.policy.shouldSkipByTau(hostScores: [0, 0, 0]) == false)
    #expect(backend.policy.selectedIndex(hostScores: [0, 0, 0], modelScores: scores) == 0)
  }
}
