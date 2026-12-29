// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit
import Arimitsu
import Foundation
import OSFrameworkImpl
import Shared
import Testing

@testable import SettingsUI

// MARK: - ClientRuleEditorSheetCocoaTests

@Suite(.serialized)
final class ClientRuleEditorSheetCocoaTests {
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
  func testSheetBuildsWithLaidOutControls() throws {
    let draft = ClientTraitRule(
      bundleIdentifier: "ai.opencode.desktop",
      minimumVersion: "2.0",
      maximumVersion: "2.6.7",
      traits: ClientTraits(
        retainMarkedTextOnIntermediateCommit: true,
        forcePopupCompositionBuffer: true,
        disableSegmentedThickUnderline: true,
        useASCIIUnderscorePlaceholder: true,
        disableCandidateContextMenu: true
      )
    )
    let sheet = ClientRuleEditorSheetCocoa(draft: draft) { _ in }
    let window = try #require(sheet.window)
    #expect(window.title == "i18n:ClientManager.EditClient".i18n)
    let content = try #require(window.contentView)
    content.layoutSubtreeIfNeeded()
    var descendants: [NSView] = []
    func collect(_ view: NSView) {
      descendants.append(view)
      view.subviews.forEach(collect)
    }
    collect(content)
    let fields = descendants.compactMap { $0 as? AKTextField }
    let switches = descendants.compactMap { $0 as? AKSwitch }
    #expect(fields.count == 3)
    #expect(switches.count == 5)
    #expect(fields[0].stringValue == "ai.opencode.desktop")
    #expect(!fields[0].isEditable)
    #expect(fields[1].stringValue == "2.0")
    #expect(fields[2].stringValue == "2.6.7")
    #expect(switches.map(\.isOn) == [true, true, true, true, true])
    for view in fields + switches {
      let frame = view.convert(view.bounds, to: content)
      #expect(frame.width > 0 && frame.height > 0)
      #expect(frame.minX >= 0 && frame.maxX <= content.bounds.maxX + 0.5)
      #expect(frame.minY >= 0 && frame.maxY <= content.bounds.maxY + 0.5)
      #expect(!view.isHidden)
    }
    let labels = descendants.compactMap { $0 as? AKLabelView }
      .map(\.attributedStringValue.string)
    #expect(labels.contains("i18n:ClientManager.BundleIdentifier".i18n))
    #expect(labels.contains("i18n:ClientManager.Traits".i18n))
    #expect(labels.contains("i18n:ClientManager.Trait.ForcePCB".i18n))
    #expect(labels.contains("i18n:ClientManager.Trait.UseASCIIUnderscorePlaceholder".i18n))
    #expect(labels.contains("i18n:ClientManager.Trait.DisableCandidateContextMenu".i18n))
  }

  @Test
  func testSheetCommitsRuleAndReportsValidationError() throws {
    var committedRule: ClientTraitRule?
    let sheet = ClientRuleEditorSheetCocoa(draft: nil) { committedRule = $0 }
    let window = try #require(sheet.window)
    #expect(window.title == "i18n:ClientManager.AddClient".i18n)
    let content = try #require(window.contentView)
    content.layoutSubtreeIfNeeded()
    var descendants: [NSView] = []
    func collect(_ view: NSView) {
      descendants.append(view)
      view.subviews.forEach(collect)
    }
    collect(content)
    let fields = descendants.compactMap { $0 as? AKTextField }
    let switches = descendants.compactMap { $0 as? AKSwitch }
    let okButton = try #require(
      descendants.compactMap { $0 as? AKButton }.first {
        $0.title == "i18n:Common.OK".i18n
      }
    )
    #expect(fields.count == 3)
    #expect(switches.count == 5)
    fields[0].stringValue = "example.client"
    fields[1].stringValue = "2.6.7"
    fields[2].stringValue = "2.0"
    okButton.performClick(nil)
    #expect(committedRule == nil)
    let errorMessage = "i18n:ClientManager.Error.MinimumExceedsMaximum".i18n
    #expect(
      descendants.compactMap { $0 as? AKLabelView }
        .map(\.attributedStringValue.string)
        .contains(errorMessage)
    )
    fields[1].stringValue = "1.0"
    fields[2].stringValue = "2.0"
    switches.forEach { $0.isOn = true }
    okButton.performClick(nil)
    let rule = try #require(committedRule)
    #expect(rule.bundleIdentifier == "example.client")
    #expect(rule.minimumVersion == "1.0")
    #expect(rule.maximumVersion == "2.0")
    #expect(rule.traits.forcePopupCompositionBuffer)
    #expect(rule.traits.retainMarkedTextOnIntermediateCommit)
    #expect(rule.traits.disableSegmentedThickUnderline)
    #expect(rule.traits.useASCIIUnderscorePlaceholder)
    #expect(rule.traits.disableCandidateContextMenu)
  }
}
