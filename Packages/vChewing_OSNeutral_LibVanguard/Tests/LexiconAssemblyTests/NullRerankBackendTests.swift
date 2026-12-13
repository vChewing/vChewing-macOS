// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Homa
import Testing

@testable import LexiconAssembly

// MARK: - NullRerankBackendTests

struct NullRerankBackendTests {
  @Test("Null backend returns the identity permutation")
  func testIdentityPermutation() throws {
    let backend = LXAssembly.NullRerankBackend()
    let candidates = (0 ..< 3).map { _ in
      Homa.CandidatePath(steps: [], grams: [], score: 0)
    }
    let request = Homa.RerankRequest(context: "", readingChain: [], candidates: candidates)
    let order = try backend.rank(request)
    #expect(order == [0, 1, 2])
    #expect(try request.validatedOrder(order) == [0, 1, 2])
  }
}
