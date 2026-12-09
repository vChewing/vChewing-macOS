// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit
import Shared
import SwiftExtension
import Testing

@testable import SettingsUI

// MARK: - CtlSettingsCocoaWindowTests

/// AppKit 版設定窗之呈現契約：層級留在 `.normal`（只有面板可凌駕 Spotlight 與選單內嵌搜尋欄），
/// 但須跟到當前 Space——全螢幕之客體在前時，否則視窗被排到別的 Space、看似「叫不出來」。
@Suite(.serialized)
final class CtlSettingsCocoaWindowTests {
  // MARK: Lifecycle

  init() {
    OSUtils.defaultsStore = InMemoryDefaultsStore()
    OSUtils.isRunningUnitTests = true
    UserDef.resetAll()
  }

  // MARK: Internal

  @Test
  func testSettingsCocoaWindowStaysNormalAndFollowsTheActiveSpace() throws {
    CtlSettingsCocoa.show()
    defer { CtlSettingsCocoa.shared?.close() }
    RunLoop.current.run(until: Date().addingTimeInterval(0.1))
    let window = try #require(CtlSettingsCocoa.shared?.window)
    #expect(window.level == NSWindow.Level.normal, "設定窗不得抬升層級")
    #expect(window.collectionBehavior.contains(.moveToActiveSpace), "設定窗須跟到當前 Space")
  }
}
