// (c) 2026 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import Foundation
import Shared
import SwiftExtension
import Testing

@testable import SettingsUI

// MARK: - RerankPrewarmSettingsTests

struct RerankPrewarmSettingsTests {
  // MARK: Internal

  @Test
  func testPreferenceChangePrewarmsOnlyWhenEnabled() async throws {
    let prefs = PrefMgr(store: InMemoryDefaultsStore())
    prefs.externalRerankerManifestPath = "/tmp/vchewing-test-manifest.json"
    let factoryCount = Counter()
    let runtime = LXAssembly.RerankRuntime(
      backendFactory: {
        factoryCount.increment()
        return LXAssembly.NullRerankBackend()
      },
      prefs: prefs
    )

    RerankSettingsSupport.rerankerPreferenceDidChange(prefs: prefs, runtime: runtime)
    try await Task.sleep(nanoseconds: 20_000_000)
    #expect(factoryCount.value == 0)
    #expect(!runtime.isPrepared)

    prefs.useExternalReranker = true
    RerankSettingsSupport.rerankerPreferenceDidChange(prefs: prefs, runtime: runtime)
    try await Self.waitUntilPrepared(runtime)
    #expect(factoryCount.value == 1)

    prefs.useExternalReranker = false
    RerankSettingsSupport.rerankerPreferenceDidChange(prefs: prefs, runtime: runtime)
    #expect(!runtime.isPrepared)
    #expect(factoryCount.value == 1)
  }

  @Test
  func testManifestPathChangePrewarmsWhenEnabled() async throws {
    let prefs = PrefMgr(store: InMemoryDefaultsStore())
    prefs.useExternalReranker = true
    let factoryCount = Counter()
    let runtime = LXAssembly.RerankRuntime(
      backendFactory: {
        factoryCount.increment()
        return LXAssembly.NullRerankBackend()
      },
      prefs: prefs
    )

    RerankSettingsSupport.manifestPathDidChange(
      "/tmp/vchewing-test-manifest.json",
      prefs: prefs,
      runtime: runtime
    )
    try await Self.waitUntilPrepared(runtime)
    #expect(factoryCount.value == 1)
  }

  // MARK: Private

  private static func waitUntilPrepared(
    _ runtime: LXAssembly.RerankRuntime,
    timeout: TimeInterval = 5
  ) async throws {
    let deadline = Date().addingTimeInterval(timeout)
    while !runtime.isPrepared, Date() < deadline {
      try await Task.sleep(nanoseconds: 5_000_000)
    }
    #expect(runtime.isPrepared)
  }
}

// MARK: - Counter

private final class Counter: @unchecked Sendable {
  // MARK: Internal

  nonisolated var value: Int {
    lock.lock()
    defer { lock.unlock() }
    return storage
  }

  nonisolated func increment() {
    lock.lock()
    storage += 1
    lock.unlock()
  }

  // MARK: Private

  private let lock = NSLock()
  nonisolated(unsafe) private var storage = 0
}
