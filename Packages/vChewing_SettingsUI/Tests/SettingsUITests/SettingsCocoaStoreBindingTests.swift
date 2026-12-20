// (c) 2026 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit
import Shared
import SwiftExtension
import Testing

@testable import SettingsUI

// MARK: - SettingsCocoaStoreBindingTests

/// AppKit 設定介面之開關偏好寫回可注入之 `OSUtils.defaultsStore`（P398）。
///
/// 舊實作以 `NSUserDefaultsController` 之 `.value` 繫結直寫 `UserDefaults.standard`，
/// 與 `PrefMgr` 實際讀取之儲存後端不一致時，開關看似切換卻不會改變偏好，
/// 也不會令依附於該偏好之動作（副廠核心辭典重載）生效。
@Suite(.serialized)
final class SettingsCocoaStoreBindingTests {
  // MARK: Lifecycle

  init() {
    OSUtils.defaultsStore = InMemoryDefaultsStore()
    OSUtils.isRunningUnitTests = true
    UserDef.resetAll()
  }

  deinit {
    OSUtils.isRunningUnitTests = false
  }

  // MARK: Internal

  @Test
  func testAftermarketCoreLexiconSwitchWritesInjectedStoreAndReloads() throws {
    let key = UserDef.kUseAftermarketCoreLexicon.rawValue
    OSUtils.defaultsStore.set(false, forKey: key)
    let oldHost = SettingsUIHost.shared
    defer { SettingsUIHost.shared = oldHost }
    var reloadCount = 0
    var valueSeenByReload: Bool?
    let host = SettingsUIHost()
    host.reloadAftermarketCoreLexicon = {
      reloadCount += 1
      valueSeenByReload = OSUtils.defaultsStore.bool(forKey: key)
    }
    SettingsUIHost.shared = host

    let pane = SettingsPanesCocoa.Dictionary()
    _ = pane.view
    let checkBox = try #require(Self.aftermarketSwitch(in: pane.view))
    #expect(!checkBox.isOn)
    checkBox.mouseDown(with: Self.mouseDownEvent())
    #expect(checkBox.isOn)
    #expect(OSUtils.defaultsStore.bool(forKey: key))
    #expect(reloadCount == 1)
    #expect(valueSeenByReload == true)
  }

  @Test
  func testUnsetBoolSwitchUsesUserDefDefaultValue() throws {
    let def = UserDef.kCoreLexiconMMAPEnabled
    #expect(def.boolDefaultValue)
    let view = try #require(def.renderCocoa())
    let checkBox = try #require(Self.firstSwitch(in: view))
    #expect(checkBox.isOn == def.boolDefaultValue)
  }

  @Test
  func testCandidateKeysComboWritesInjectedStore() throws {
    let def = UserDef.kCandidateKeys
    OSUtils.defaultsStore.set("asdfgh", forKey: def.rawValue)
    let oldHost = SettingsUIHost.shared
    defer { SettingsUIHost.shared = oldHost }
    SettingsUIHost.shared = SettingsUIHost()

    let pane = SettingsPanesCocoa.Candidates()
    _ = pane.view
    let comboBox = try #require(Self.candidateKeysCombo(in: pane.view))
    #expect(comboBox.cell != nil)
    #expect(comboBox.stringValue == "asdfgh")
    comboBox.stringValue = "qwerty"
    comboBox.controlTextDidEndEditing(Notification(
      name: NSControl.textDidEndEditingNotification,
      object: comboBox
    ))
    #expect(OSUtils.defaultsStore.string(forKey: def.rawValue) == "qwerty")
  }

  // MARK: Private

  private static func firstSwitch(in view: NSView) -> AKSwitch? {
    var queue = [view]
    while !queue.isEmpty {
      let current = queue.removeFirst()
      if let checkBox = current as? AKSwitch { return checkBox }
      queue.append(contentsOf: current.subviews)
    }
    return nil
  }

  private static func aftermarketSwitch(in view: NSView) -> AKSwitch? {
    var queue = [view]
    while !queue.isEmpty {
      let current = queue.removeFirst()
      if let checkBox = current as? AKSwitch,
         checkBox.accessibilityLabelText?.contains("UseAftermarketCoreLexicon") == true {
        return checkBox
      }
      queue.append(contentsOf: current.subviews)
    }
    return nil
  }

  private static func candidateKeysCombo(in view: NSView) -> AKComboBox? {
    var queue = [view]
    while !queue.isEmpty {
      let current = queue.removeFirst()
      if let comboBox = current as? AKComboBox { return comboBox }
      queue.append(contentsOf: current.subviews)
    }
    return nil
  }

  private static func mouseDownEvent() -> NSEvent {
    NSEvent.mouseEvent(
      with: .leftMouseDown,
      location: .zero,
      modifierFlags: [],
      timestamp: 0,
      windowNumber: 0,
      context: nil,
      eventNumber: 0,
      clickCount: 1,
      pressure: 1
    )!
  }
}
