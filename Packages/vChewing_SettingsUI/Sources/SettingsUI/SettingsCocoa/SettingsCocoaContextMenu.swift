// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit

// MARK: - SettingsCocoaContextMenu

/// SettingsCocoa 共用之右鍵選單控制器：以 closure 作為選單項目動作，便於各面板重用。
internal final class SettingsCocoaContextMenu: NSObject {
  // MARK: Lifecycle

  override init() {
    super.init()
    menu.autoenablesItems = false
  }

  // MARK: Internal

  struct Item {
    let title: String
    var isEnabled: Bool = true
    let handler: () -> ()
  }

  var nsMenu: NSMenu { menu }

  func setItems(_ items: [Item]) {
    menu.removeAllItems()
    handlers = items.map(\.handler)
    for (index, item) in items.enumerated() {
      let menuItem = NSMenuItem(
        title: item.title,
        action: #selector(runItem(_:)),
        keyEquivalent: ""
      )
      menuItem.target = self
      menuItem.tag = index
      menuItem.isEnabled = item.isEnabled
      menu.addItem(menuItem)
    }
  }

  // MARK: Private

  private let menu = NSMenu()
  private var handlers: [() -> ()] = []

  @objc
  private func runItem(_ sender: NSMenuItem) {
    guard handlers.indices.contains(sender.tag) else { return }
    handlers[sender.tag]()
  }
}

// MARK: - SettingsCocoaContextTableView

/// 支援按右鍵所在列回傳對應 `NSMenu` 的 `NSTableView`。
internal final class SettingsCocoaContextTableView: NSTableView {
  var rowContextMenuProvider: ((Int?) -> NSMenu?)?

  override func menu(for event: NSEvent) -> NSMenu? {
    let point = convert(event.locationInWindow, from: nil)
    let row = row(at: point)
    if let menu = rowContextMenuProvider?(row >= 0 ? row : nil) {
      return menu
    }
    return super.menu(for: event)
  }
}
