// (c) 2026 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import Foundation
import LexiconAssembly
import Testing

@testable import MainAssembly4Darwin

// MARK: - DOTFDiagnosticsFormatterTests

struct DOTFDiagnosticsFormatterTests {
  @Test
  func formatterShowsOutcomeFailureDiagnosticsAndEvents() {
    let timestamp = Date(timeIntervalSince1970: 1_700_000_000)
    let segment = LXAssembly.RerankSegmentDiagnostics(
      keyRange: 0 ..< 4,
      candidateCount: 2,
      baselineText: "甲乙",
      dpScores: [-4, -5],
      modelScores: nil,
      fusedScores: nil,
      fusedGap: nil,
      selectedIndex: 0,
      selectedText: "甲乙",
      skippedByTau: false,
      skipReason: .none,
      failure: .timeout
    )
    let snapshot = LXAssembly.RerankDiagnosticsSnapshot(
      timestamp: timestamp,
      isEnabled: true,
      isPrepared: true,
      candidateLimit: 8,
      clientBundleIdentifier: "com.example.client",
      lastOutcome: .failed(.timeout),
      lastEvaluatedGeneration: 3,
      lastDiagnostics: [segment],
      lastLatencyMilliseconds: 12.5,
      counters: .init(failed: 1, timeout: 1),
      latency: .init(samplesMilliseconds: [10, 20]),
      scheduledCount: 1,
      completedCount: 1,
      staleDropCount: 0,
      circuitBreakerState: .closed,
      circuitBreakerSampleCount: 1,
      circuitBreakerTimeoutRate: 1,
      circuitBreakerOverrideRate: 0,
      recentEvents: [
        LXAssembly.RerankEvent(
          sequence: 1,
          timestamp: timestamp,
          generation: 3,
          kind: .completed(.failed(.timeout)),
          latencyMilliseconds: 12.5,
          segmentCount: 1
        ),
      ]
    )

    let text = DOTFDiagnosticsFormatter.render(snapshot: snapshot, localize: { $0 })
    #expect(text.contains("i18n:settings.externalReranker.diagnostics.status"))
    #expect(text.contains("lastOutcome=failed(timeout)"))
    #expect(text.contains("timeout=1"))
    #expect(text.contains("failure=timeout"))
    #expect(text.contains("kind=completed(failed(timeout))"))
    #expect(text.contains("client=com.example.client"))
  }
}
