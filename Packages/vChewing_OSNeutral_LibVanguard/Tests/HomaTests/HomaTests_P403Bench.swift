// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import HomaSharedTestComponents
import Testing

@testable import Homa

extension HomaTestsRoot {
  struct HomaTests_P403Bench: HomaTestSuite {
    // MARK: Internal

    @Test("P403 bench")
    func bench() throws {
      guard ProcessInfo.processInfo.environment["P403_BENCH"] == "1" else { return }
      for keyCount in [8, 16, 32] {
        let assembler = try makeAssembler(keyCount: keyCount)
        _ = assembler.assemble()
        for k in [1, 4, 8, 16] {
          var samples = [Double]()
          for _ in 0 ..< 60 {
            let start = DispatchTime.now().uptimeNanoseconds
            _ = assembler.nBest(limit: k)
            let end = DispatchTime.now().uptimeNanoseconds
            samples.append(Double(end - start) / 1_000_000)
          }
          samples.sort()
          let p50 = samples[samples.count / 2]
          let p95 = samples[Int(Double(samples.count - 1) * 0.95)]
          print(
            "HOMA keys=\(keyCount) k=\(k) p50=\(String(format: "%.3f", p50))ms p95=\(String(format: "%.3f", p95))ms"
          )
        }
      }
    }

    // MARK: Private

    private func makeAssembler(keyCount: Int) throws -> Homa.Assembler {
      var lines = [String]()
      for i in 0 ..< keyCount {
        lines.append("k\(i) A\(i) -1")
        lines.append("k\(i) B\(i) -2")
        if i > 0 {
          lines.append("k\(i) B\(i) -0.5 A\(i - 1)")
        }
        if i > 1 {
          lines.append("k\(i) C\(i) -0.25 A\(i - 1) A\(i - 2)")
        }
      }
      let lx = TestLX(rawData: lines.joined(separator: "\n"))
      let assembler = Homa.Assembler(gramQuerier: { lx.queryGrams($0) })
      for i in 0 ..< keyCount { try assembler.insertKey("k\(i)") }
      return assembler
    }
  }
}
