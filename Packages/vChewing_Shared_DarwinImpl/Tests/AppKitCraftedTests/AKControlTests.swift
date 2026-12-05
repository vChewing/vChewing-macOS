// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit
import Foundation
import Testing

@testable import AppKitCrafted

// MARK: - AKCheckboxTests

/// 自繪核取方塊之繫結語義：必須與既有之 `NSUserDefaultsController` 繫結寫法相容。
@Suite(.serialized)
struct AKCheckboxTests {
  @Test
  func testValueBindingRoundTrip() {
    let suiteName = "AppKitCrafted.Tests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }
    defaults.removePersistentDomain(forName: suiteName)
    let controller = NSUserDefaultsController(defaults: defaults, initialValues: [:])
    controller.setValue(true, forKeyPath: "values.testOn")

    let box = AKCheckbox(frame: NSRect(x: 0, y: 0, width: 18, height: 18))
    box.bind(
      .value,
      to: controller,
      withKeyPath: "values.testOn",
      options: [.continuouslyUpdatesValue: true]
    )
    spinRunLoop()
    #expect(box.isOn, "繫結端之初始值未傳入控制項")

    box.toggle()
    spinRunLoop()
    #expect(!box.isOn)
    #expect(!defaults.bool(forKey: "testOn"), "控制項之切換未寫回偏好")

    controller.setValue(true, forKeyPath: "values.testOn")
    spinRunLoop()
    #expect(box.isOn, "偏好之變更未回傳控制項")
  }

  @Test
  func testEnabledBinding() {
    let suiteName = "AppKitCrafted.Tests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }
    defaults.removePersistentDomain(forName: suiteName)
    let controller = NSUserDefaultsController(defaults: defaults, initialValues: [:])
    controller.setValue(true, forKeyPath: "values.gate")

    let box = AKCheckbox(frame: NSRect(x: 0, y: 0, width: 18, height: 18))
    box.bind(.enabled, to: controller, withKeyPath: "values.gate", options: [:])
    spinRunLoop()
    #expect(box.isEnabled)

    controller.setValue(false, forKeyPath: "values.gate")
    spinRunLoop()
    #expect(!box.isEnabled, "`.enabled` 繫結未生效")
  }

  @Test
  func testObjectValueNumericForms() {
    let box = AKCheckbox(frame: NSRect(x: 0, y: 0, width: 18, height: 18))
    box.objectValue = NSNumber(value: 1)
    #expect(box.isOn)
    box.objectValue = 0
    #expect(!box.isOn)
    box.objectValue = true
    #expect(box.isOn)
  }
}

// MARK: - AKPopUpButtonTests

/// 自繪下拉選單之繫結語義：`selectedTag` 與 `selectedObject` 須與 `NSPopUpButton` 同形。
@Suite(.serialized)
struct AKPopUpButtonTests {
  // MARK: Internal

  @Test
  func testSelectionUpdatesTagAndObject() {
    let popup = AKPopUpButton(frame: NSRect(x: 0, y: 0, width: 120, height: 22))
    let menu = NSMenu()
    ["a", "b"].forEach { identifier in
      let item = NSMenuItem(title: identifier.uppercased(), action: nil, keyEquivalent: "")
      item.representedObject = identifier
      item.tag = identifier == "a" ? 1 : 2
      menu.addItem(item)
    }
    popup.popupMenu = menu
    popup.select(menu.items[1])
    #expect(popup.selectedTitle == "B")
    #expect(popup.selectedTag() == 2)
    #expect(popup.selectedObject as? String == "b")

    popup.menuItemSelected(menu.items[0])
    #expect(popup.selectedTitle == "A")
    #expect(popup.selectedTag() == 1)
    #expect(popup.selectedObject as? String == "a")
  }

  @Test
  func testSelectDoesNotSendAction() {
    let popup = makePopup()
    final class Probe: NSObject {
      var count = 0
      @objc
      func hit(_: Any?) { count += 1 }
    }
    let probe = Probe()
    popup.target = probe
    popup.action = #selector(Probe.hit(_:))
    popup.select(popup.popupMenu!.items[1])
    #expect(probe.count * 1 == 0)
    popup.menuItemSelected(popup.popupMenu!.items[0])
    #expect(probe.count == 1)
  }

  // MARK: Private

  private func makePopup() -> AKPopUpButton {
    let popup = AKPopUpButton(frame: NSRect(x: 0, y: 0, width: 120, height: 22))
    let menu = NSMenu()
    [(1, "甲"), (2, "乙"), (3, "丙")].forEach { tag, title in
      let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
      item.tag = tag
      menu.addItem(item)
    }
    popup.popupMenu = menu
    return popup
  }
}

// MARK: - Helpers

private func spinRunLoop() {
  RunLoop.current.run(until: Date().addingTimeInterval(0.05))
}
