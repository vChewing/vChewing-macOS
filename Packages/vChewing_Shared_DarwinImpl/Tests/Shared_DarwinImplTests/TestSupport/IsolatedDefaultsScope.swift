// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import Foundation
@testable import Shared
import Testing

// MARK: - IsolatedDefaultsScope

/// 單一測試用例對「行程級偏好容器」之獨佔租約（以 `TestScoping` 罩住整個測試）。
///
/// `OSUtils.defaultsStore` 與 `OSUtils.isRunningUnitTests` 係行程級可變狀態，而
/// `PrefMgr.shared` 於每次存取當下解析前者、`@AppProperty` 亦隨之換域。Swift Testing 之
/// `.serialized` 只保證「同一 suite 內」之測試不並行；跨 suite 仍會並行。若各 suite 於
/// `init()` 各自換上 `InMemoryDefaultsStore` 並 `UserDef.resetAll()`，A suite 之斷言就可能
/// 讀到 B suite 剛換上、且已被其寫入之容器——反之亦然。P383 之紅燈即此型：
/// `testImportRejectsSchemaClaimingBuiltinRawID` 之「匯入失敗不得留下痕跡」讀到隔壁
/// `DualpinSchemaSerializationTests` 剛寫入之方案原文。
///
/// 本租約把「換上／還原」收斂到一處，並以一道行程級閘門把「需要動用全域容器」之測試
/// 全部序列化。之所以以 `TestScoping` 而非 suite 之 `init()`／`deinit` 掛載：Swift Testing
/// 會**先建立各用例之 suite 實例、再逐一執行**，於 `init()` 阻塞式取得閘門即令整個測試行程
/// 死鎖（實測）；`provideScope` 則在測試本體之前後執行，且等待者可讓出執行緒。
///
/// 用法：`@Suite(.serialized, IsolatedDefaultsScope())`；散裝之 `@Test` 亦同。
nonisolated struct IsolatedDefaultsScope: TestTrait, SuiteTrait, TestScoping {
  // MARK: Internal

  var isRecursive: Bool { true }

  func provideScope(
    for test: Test,
    testCase: Test.Case?,
    performing function: @Sendable () async throws -> ()
  )
    async throws {
    await DefaultsGate.shared.acquire()
    let previousStore = OSUtils.defaultsStore
    let previousIsRunningUnitTests = OSUtils.isRunningUnitTests
    // 直接換上一顆全新之空容器；其內容自始為空，故不必再 `UserDef.resetAll()`
    // （該靜態入口屬 `@MainActor`，亦不應自本 nonisolated 租約呼喚）。
    OSUtils.defaultsStore = InMemoryDefaultsStore()
    OSUtils.isRunningUnitTests = true
    do {
      try await function()
    } catch {
      restore(store: previousStore, isRunningUnitTests: previousIsRunningUnitTests)
      await DefaultsGate.shared.release()
      throw error
    }
    restore(store: previousStore, isRunningUnitTests: previousIsRunningUnitTests)
    await DefaultsGate.shared.release()
  }

  // MARK: Private

  /// 先還原、再放行：下一位租約持有者才不會把前一位之容器當成「原本的」容器。
  private func restore(store: any DefaultsStore, isRunningUnitTests: Bool) {
    OSUtils.defaultsStore = store
    OSUtils.isRunningUnitTests = isRunningUnitTests
  }
}

// MARK: - DefaultsGate

/// 跨測試用例之非同步閘門：等待者以 continuation 讓出執行緒，不佔用協作池。
///
/// 不可改用 `NSLock`／`DispatchSemaphore` 於 suite 之 `init()` 取得：Swift Testing 會先建立
/// 各用例之 suite 實例再逐一執行，於 `init()` 阻塞即令整個測試行程死鎖。
private actor DefaultsGate {
  // MARK: Internal

  static let shared = DefaultsGate()

  func acquire() async {
    guard isHeld else {
      isHeld = true
      return
    }
    await withCheckedContinuation { waiters.append($0) }
  }

  func release() {
    guard !waiters.isEmpty else {
      isHeld = false
      return
    }
    waiters.removeFirst().resume()
  }

  // MARK: Private

  private var isHeld = false
  private var waiters: [CheckedContinuation<(), Never>] = []
}
