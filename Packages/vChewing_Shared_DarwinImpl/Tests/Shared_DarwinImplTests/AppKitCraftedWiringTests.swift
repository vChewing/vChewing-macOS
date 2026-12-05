// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit
import SwiftExtension
import Testing

@testable import Shared_DarwinImpl

// MARK: - AppKitCraftedWiringTests

/// 自繪控制項與偏好繪製層之接線：布林偏好須落成 `AKCheckbox`、列舉偏好須落成 `AKPopUpButton`，
/// 且下拉選單之寫回代理須寫入 `OSUtils.defaultsStore`。
@Suite(.serialized)
final class AppKitCraftedWiringTests {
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
  func testBoolPreferenceRendersCraftedCheckbox() {
    let view = UserDef.kSecurityHardenedCompositionBuffer.renderCocoa(fixWidth: 600)
    let all = descendants(of: view)
    #expect(all.contains { $0 is AKCheckbox })
    #expect(!all.contains { $0 is NSSwitch })
    #expect(!all.contains { $0 is NSButton })
  }

  @Test
  func testEnumPreferenceRendersCraftedPopUp() {
    let view = UserDef.kKeyboardParser4Zhuyin.renderCocoa(fixWidth: 600)
    let all = descendants(of: view)
    #expect(all.contains { $0 is AKPopUpButton })
    #expect(!all.contains { $0 is NSPopUpButton })
  }

  @Test
  func testPopupProxyWritesTagIntoStore() {
    let popup = AKPopUpButton(frame: NSRect(x: 0, y: 0, width: 120, height: 22))
    let menu = NSMenu()
    [(1, "甲"), (2, "乙")].forEach { tag, title in
      let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
      item.tag = tag
      menu.addItem(item)
    }
    popup.popupMenu = menu
    popup.select(menu.items[1])
    let proxy = PopupPrefsActionProxy(
      userDef: .kKeyboardParser4Zhuyin,
      objectMode: false,
      popup: popup
    )
    proxy.commit(popup)
    #expect(OSUtils.defaultsStore.integer(forKey: UserDef.kKeyboardParser4Zhuyin.rawValue) == 2)
  }

  @Test
  func testPopupProxyFollowsExternalDefaultsChanges() {
    let popup = AKPopUpButton(frame: NSRect(x: 0, y: 0, width: 120, height: 22))
    let menu = NSMenu()
    [(1, "甲"), (2, "乙")].forEach { tag, title in
      let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
      item.tag = tag
      menu.addItem(item)
    }
    popup.popupMenu = menu
    popup.select(menu.items[0])
    let proxy = PopupPrefsActionProxy(
      userDef: .kKeyboardParser4Zhuyin,
      objectMode: false,
      popup: popup
    )
    defer { withExtendedLifetime(proxy) {} }
    OSUtils.defaultsStore.set(2, forKey: UserDef.kKeyboardParser4Zhuyin.rawValue)
    NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: nil)
    #expect(popup.selectedTag() == 2, "外部改寫偏好後未同步下拉選單")
    #expect(popup.selectedTitle == "乙")
  }

  // MARK: Private

  private func descendants(of view: NSView?) -> [NSView] {
    guard let view else { return [] }
    return [view] + view.subviews.flatMap { descendants(of: $0) }
  }
}
