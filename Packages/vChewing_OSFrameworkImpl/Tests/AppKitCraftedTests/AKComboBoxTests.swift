// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit
import Testing

@testable import AppKitCrafted

// MARK: - AKComboBoxTests

@Suite(.serialized)
final class AKComboBoxTests {
  @Test
  func testStringValueRoundTrip() {
    let combo = AKComboBox(frame: NSRect(x: 0, y: 0, width: 128, height: 22))
    combo.objectValue = "asdfghjkl;"
    #expect(combo.stringValue == "asdfghjkl;")
    combo.stringValue = "1234567890"
    #expect(combo.objectValue as? String == "1234567890")
  }

  @Test
  func testSuggestionSelectionWritesValueAndSendsAction() {
    // `NSControl.sendAction` 經 `NSApp` 派送；測試行程若尚未有 `NSApplication`，action 會靜默落空。
    _ = NSApplication.shared
    let combo = AKComboBox(frame: NSRect(x: 0, y: 0, width: 128, height: 22))
    combo.suggestions = ["1234567890", "asdfghjkl;"]
    final class Probe: NSObject {
      var count = 0
      @objc
      func hit(_: Any?) { count += 1 }
    }
    let probe = Probe()
    combo.target = probe
    combo.action = #selector(Probe.hit(_:))
    let item = NSMenuItem(title: "asdfghjkl;", action: nil, keyEquivalent: "")
    combo.suggestionSelected(item)
    #expect(combo.stringValue == "asdfghjkl;")
    #expect(combo.objectValue as? String == "asdfghjkl;")
    #expect(probe.count == 1)
  }

  @Test
  func testComboBoxExposesAccessibility() {
    let combo = AKComboBox(frame: NSRect(x: 0, y: 0, width: 128, height: 22))
    combo.accessibilityLabelText = "選字鍵"
    combo.objectValue = "1234567890"
    if #unavailable(macOS 10.10) {
      // 10.9 無 AX API。
    } else {
      combo.viewDidMoveToWindow()
      #expect(combo.accessibilityRole() == .comboBox)
      #expect(combo.accessibilityLabel() == "選字鍵")
      #expect((combo.accessibilityValue() as? String) == "1234567890")
    }
  }

  /// 內嵌之欄位必須是單行、且過長時裁切（不換行、不加省略號）：combo box 之慣例。
  @Test
  func testEditorIsSingleLineAndClips() {
    let combo = AKComboBox(frame: NSRect(x: 0, y: 0, width: 128, height: 22))
    guard let field = combo.subviews.compactMap({ $0 as? NSTextField }).first,
          let cell = field.cell as? NSTextFieldCell else {
      Issue.record("combo box 未內嵌 NSTextField")
      return
    }
    #expect(cell.usesSingleLineMode)
    #expect(!cell.wraps)
    #expect(cell.isScrollable)
    #expect(cell.lineBreakMode == .byClipping)
    #expect(!cell.truncatesLastVisibleLine)
  }

  /// 打字途中不得公告 `objectValue`：否則 `.value` 繫結會逐鍵寫回偏好，偏好的 `didSet`
  /// 會把「還沒打完」的字串當成非法值糾正掉，Enter 時就沒有非法值可報。
  @Test
  func testTypingDoesNotPublishObjectValue() {
    let combo = AKComboBox(frame: NSRect(x: 0, y: 0, width: 128, height: 22))
    combo.objectValue = "1234567890"
    final class KVOCounter: NSObject {
      nonisolated(unsafe) var observedChanges = 0
      nonisolated override func observeValue(
        forKeyPath _: String?,
        of _: Any?,
        change _: [NSKeyValueChangeKey: Any]?,
        context _: UnsafeMutableRawPointer?
      ) {
        observedChanges += 1
      }
    }
    let counter = KVOCounter()
    combo.addObserver(counter, forKeyPath: "objectValue", options: [.new], context: nil)
    defer { combo.removeObserver(counter, forKeyPath: "objectValue") }
    combo.controlTextDidChange(
      Notification(name: NSControl.textDidChangeNotification, object: combo)
    )
    #expect(counter.observedChanges == 0, "打字途中公告了 objectValue，繫結會逐鍵寫回偏好")
  }

  /// 編輯結束時須以欄位編輯器之現值寫回、並發送 action：合法性檢查端才看得到使用者打的字。
  @Test
  func testEndEditingCommitsTypedTextAndSendsAction() {
    _ = NSApplication.shared
    let combo = AKComboBox(frame: NSRect(x: 0, y: 0, width: 128, height: 22))
    combo.objectValue = "1234567890"
    final class Probe: NSObject {
      var seen: [String] = []
      @objc
      func hit(_ sender: Any?) { seen.append((sender as? AKComboBox)?.stringValue ?? "nil") }
    }
    let probe = Probe()
    combo.target = probe
    combo.action = #selector(Probe.hit(_:))
    let fieldEditor = NSTextView()
    fieldEditor.string = "zz!"
    combo.controlTextDidEndEditing(
      Notification(
        name: NSControl.textDidEndEditingNotification,
        object: combo,
        userInfo: ["NSFieldEditor": fieldEditor]
      )
    )
    #expect(combo.stringValue == "zz!")
    #expect(probe.seen == ["zz!"])
  }
}
