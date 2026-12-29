// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
@testable import Shared
import Testing

@Suite("客體性狀模型與解析器")
struct ClientTraitsTests {
  @Test("版本比較：數值核心、缺段補零與後綴忽略")
  func versionComparison() {
    #expect(ClientVersion.parse("2.6.7") == ClientVersion.parse("2.6.7.0"))
    #expect(ClientVersion.parse("2.6") == ClientVersion.parse("2.6.0"))
    #expect(ClientVersion.parse("2.6.7-beta.1") == ClientVersion.parse("2.6.7"))
    #expect(ClientVersion.parse("2.6.7")! < ClientVersion.parse("2.6.8")!)
    #expect(ClientVersion.parse("2.9")! < ClientVersion.parse("2.10")!)
    #expect(ClientVersion.parse("2.6.10")! > ClientVersion.parse("2.6.7")!)
    #expect(ClientVersion.parse("v2.6.7") == nil)
    #expect(ClientVersion.parse("2..6") == nil)
    #expect(ClientVersion.parse("") == nil)
    #expect(ClientVersion.parse("abc") == nil)
  }

  @Test("版本界線：含端點、可選上下界、版本缺失不命中")
  func versionBoundsAreInclusiveAndOptional() {
    let bounded = ClientMatch(
      bundleIdentifier: "com.example.App",
      minimumVersion: "1.0",
      maximumVersion: "2.6.7"
    )
    #expect(bounded.validationError == nil)
    #expect(bounded.matches(bundleIdentifier: "com.example.App", shortVersion: "1.0"))
    #expect(bounded.matches(bundleIdentifier: "com.example.App", shortVersion: "2.6.7"))
    #expect(bounded.matches(bundleIdentifier: "com.example.App", shortVersion: "2.6.7-beta.1"))
    #expect(!bounded.matches(bundleIdentifier: "com.example.App", shortVersion: "0.9.9"))
    #expect(!bounded.matches(bundleIdentifier: "com.example.App", shortVersion: "2.6.8"))
    #expect(!bounded.matches(bundleIdentifier: "com.example.App", shortVersion: nil))
    #expect(!bounded.matches(bundleIdentifier: "com.example.App", shortVersion: "abc"))
    #expect(!bounded.matches(bundleIdentifier: "com.example.App.beta", shortVersion: "1.5"))
    #expect(bounded.matches(bundleIdentifier: "com.example.App", shortVersion: "1.5"))

    let minOnly = ClientMatch(bundleIdentifier: "com.example.App", minimumVersion: "2.0")
    #expect(minOnly.matches(bundleIdentifier: "com.example.App", shortVersion: "2.0"))
    #expect(minOnly.matches(bundleIdentifier: "com.example.App", shortVersion: "9.0"))
    #expect(!minOnly.matches(bundleIdentifier: "com.example.App", shortVersion: "1.9"))

    let maxOnly = ClientMatch(bundleIdentifier: "com.example.App", maximumVersion: "2.0")
    #expect(maxOnly.matches(bundleIdentifier: "com.example.App", shortVersion: "1.0"))
    #expect(maxOnly.matches(bundleIdentifier: "com.example.App", shortVersion: "2.0"))
    #expect(!maxOnly.matches(bundleIdentifier: "com.example.App", shortVersion: "2.1"))

    let unbounded = ClientMatch(bundleIdentifier: "com.example.App")
    #expect(unbounded.matches(bundleIdentifier: "com.example.App", shortVersion: nil))

    let exclusiveMax = ClientMatch(
      bundleIdentifier: "com.example.App",
      maximumVersion: "26.7.0",
      maximumVersionIsExclusive: true
    )
    #expect(exclusiveMax.matches(bundleIdentifier: "com.example.App", shortVersion: "26.6.9"))
    #expect(!exclusiveMax.matches(bundleIdentifier: "com.example.App", shortVersion: "26.7.0"))
    #expect(!exclusiveMax.matches(bundleIdentifier: "com.example.App", shortVersion: "26.7.1"))
  }

  @Test("規則驗證：空 bundle id、非法版本與 min > max")
  func ruleValidation() {
    #expect(
      ClientTraitRule(bundleIdentifier: "").validationError == .emptyBundleIdentifier
    )
    #expect(
      ClientTraitRule(bundleIdentifier: "com.example.App", minimumVersion: "v1")
        .validationError == .invalidMinimumVersion
    )
    #expect(
      ClientTraitRule(bundleIdentifier: "com.example.App", maximumVersion: "")
        .validationError == .invalidMaximumVersion
    )
    #expect(
      ClientTraitRule(bundleIdentifier: "com.example.App", minimumVersion: "2.0", maximumVersion: "1.0")
        .validationError == .minimumExceedsMaximum
    )
    #expect(ClientTraitRule(bundleIdentifier: "com.example.App").isValid)
  }

  @Test("bundle identifier：內建前綴匹配、使用者規則精確匹配")
  func bundleMatchingStyles() {
    let prefix = ClientMatch(
      bundleIdentifier: "ai.opencode.desktop",
      matchStyle: .prefix,
      maximumVersion: "2.6.7"
    )
    #expect(prefix.matches(bundleIdentifier: "ai.opencode.desktop", shortVersion: "2.6.7"))
    #expect(prefix.matches(bundleIdentifier: "ai.opencode.desktop.beta", shortVersion: "2.6.7"))
    #expect(!prefix.matches(bundleIdentifier: "ai.opencode.other", shortVersion: "2.6.7"))

    let rule = ClientTraitRule(bundleIdentifier: "com.example.App")
    #expect(rule.match.matches(bundleIdentifier: "com.example.App", shortVersion: nil))
    #expect(!rule.match.matches(bundleIdentifier: "com.example.App.helper", shortVersion: nil))

    let contains = ClientMatch(bundleIdentifier: "com.apple.Spotlight", matchStyle: .contains)
    #expect(contains.matches(bundleIdentifier: "com.apple.Spotlight", shortVersion: nil))
    #expect(contains.matches(bundleIdentifier: "com.apple.Spotlight.helper", shortVersion: nil))
    #expect(!contains.matches(bundleIdentifier: "com.raycast.macos", shortVersion: nil))
  }

  @Test("內建 OpenCode 目錄：≤2.6.7 只給保留 marked text trait、不強制 PCB")
  func builtInOpenCodeCatalog() {
    let legacy = ClientCompatibilityCatalog.matchedTraits(
      bundleIdentifier: "ai.opencode.desktop",
      shortVersion: "2.6.7"
    )
    #expect(legacy.retainMarkedTextOnIntermediateCommit)
    #expect(!legacy.forcePopupCompositionBuffer)
    #expect(!legacy.disableSegmentedThickUnderline)

    let prerelease = ClientCompatibilityCatalog.matchedTraits(
      bundleIdentifier: "ai.opencode.desktop",
      shortVersion: "2.6.7-beta.1"
    )
    #expect(prerelease.retainMarkedTextOnIntermediateCommit)
    #expect(!prerelease.forcePopupCompositionBuffer)

    for version in ["2.6.8", "2.7.0", "3.0.0", nil] as [String?] {
      let traits = ClientCompatibilityCatalog.matchedTraits(
        bundleIdentifier: "ai.opencode.desktop",
        shortVersion: version
      )
      #expect(!traits.retainMarkedTextOnIntermediateCommit)
      #expect(!traits.forcePopupCompositionBuffer)
      #expect(traits.isEmpty)
    }

    let other = ClientCompatibilityCatalog.matchedTraits(
      bundleIdentifier: "com.example.Other",
      shortVersion: "1.0"
    )
    #expect(other.isEmpty)
  }

  @Test("內建 Naver LINE 目錄：僅 <26.7.0 強制 PCB，含端點外之版本不命中")
  func builtInLineCatalog() {
    let supportedVersions = ["26.6.9", "26.6.0", "25.99.99"]
    for version in supportedVersions {
      let traits = ClientCompatibilityCatalog.matchedTraits(
        bundleIdentifier: "jp.naver.line.mac",
        shortVersion: version
      )
      #expect(traits.forcePopupCompositionBuffer, "LINE \(version) 應命中內建強制 PCB")
      #expect(!traits.retainMarkedTextOnIntermediateCommit)
    }
    for version in ["26.7.0", "26.7.0-beta.1", "26.7.1", "27.0.0", nil] as [String?] {
      let traits = ClientCompatibilityCatalog.matchedTraits(
        bundleIdentifier: "jp.naver.line.mac",
        shortVersion: version
      )
      #expect(!traits.forcePopupCompositionBuffer, "LINE \(version ?? "nil") 不應命中內建強制 PCB")
    }
    let other = ClientCompatibilityCatalog.matchedTraits(
      bundleIdentifier: "jp.naver.line.mac.helper",
      shortVersion: "26.6.9"
    )
    #expect(!other.forcePopupCompositionBuffer)
    #expect(
      ClientCompatibilityCatalog.entries.contains {
        $0.id == "#BuiltinRule:jp.naver.line.mac"
          && $0.match.maximumVersion == "26.7.0"
          && $0.match.maximumVersionIsExclusive
      }
    )
  }

  @Test("內建 Steam 目錄：僅 <5.0 強制 PCB；ChatGPT 無版本限制")
  func builtInSteamAndChatGPTCatalog() {
    let steamSupported = ["1.0", "4.9.9", "4.99.99"]
    for version in steamSupported {
      let traits = ClientCompatibilityCatalog.matchedTraits(
        bundleIdentifier: "com.valvesoftware.steam",
        shortVersion: version
      )
      #expect(traits.forcePopupCompositionBuffer, "Steam \(version) 應命中內建強制 PCB")
      #expect(!traits.retainMarkedTextOnIntermediateCommit)
    }
    for version in ["5.0", "5.0-beta.1", "5.0.1", "6.0", nil] as [String?] {
      let traits = ClientCompatibilityCatalog.matchedTraits(
        bundleIdentifier: "com.valvesoftware.steam",
        shortVersion: version
      )
      #expect(!traits.forcePopupCompositionBuffer, "Steam \(version ?? "nil") 不應命中內建強制 PCB")
    }
    let steamHelper = ClientCompatibilityCatalog.matchedTraits(
      bundleIdentifier: "com.valvesoftware.steam.helper",
      shortVersion: "4.0"
    )
    #expect(!steamHelper.forcePopupCompositionBuffer)
    #expect(
      ClientCompatibilityCatalog.entries.contains {
        $0.id == "#BuiltinRule:com.valvesoftware.steam"
          && $0.match.maximumVersion == "5.0"
          && $0.match.maximumVersionIsExclusive
      }
    )

    for version in ["1.0", "10.0", nil] as [String?] {
      let traits = ClientCompatibilityCatalog.matchedTraits(
        bundleIdentifier: "com.openai.chat",
        shortVersion: version
      )
      #expect(traits.forcePopupCompositionBuffer, "ChatGPT \(version ?? "nil") 應命中內建強制 PCB")
      #expect(!traits.retainMarkedTextOnIntermediateCommit)
    }
    let chatGPTLegacyApp = ClientCompatibilityCatalog.matchedTraits(
      bundleIdentifier: "com.openai.chat.helper",
      shortVersion: "1.0"
    )
    #expect(!chatGPTLegacyApp.forcePopupCompositionBuffer)
    #expect(
      ClientCompatibilityCatalog.entries.contains {
        $0.id == "#BuiltinRule:com.openai.chat"
          && $0.match.minimumVersion == nil
          && $0.match.maximumVersion == nil
      }
    )
  }

  @Test("新 traits：ASCII 下劃線佔位符與禁用選字窗右鍵選單")
  func placeholderAndContextMenuTraits() throws {
    let mozillaIDs = [
      "org.mozilla.thunderbird",
      "org.mozilla.thunderbirdbeta",
      "org.mozilla.thunderbird-daily",
      "org.mozilla.thunderbirddebug",
      "org.mozilla.firefox",
      "org.mozilla.firefoxdeveloperedition",
      "org.mozilla.nightly",
      "org.mozilla.nightlyunofficial",
      "com.hnc.Discord",
    ]
    for bundleID in mozillaIDs {
      let traits = ClientCompatibilityCatalog.matchedTraits(
        bundleIdentifier: bundleID,
        shortVersion: "1.0"
      )
      #expect(traits.useASCIIUnderscorePlaceholder, "\(bundleID) 應使用 ASCII 下劃線佔位符")
      #expect(!traits.disableCandidateContextMenu)
      #expect(
        ClientCompatibilityCatalog.entries.contains {
          $0.id == "#BuiltinRule:\(bundleID)" && $0.match.matchStyle == .exact
        }
      )
    }
    let firefoxHelper = ClientCompatibilityCatalog.matchedTraits(
      bundleIdentifier: "org.mozilla.firefox.helper",
      shortVersion: "1.0"
    )
    #expect(!firefoxHelper.useASCIIUnderscorePlaceholder)

    for bundleID in ["com.apple.Spotlight", "com.raycast.macos"] {
      for candidate in [bundleID, "\(bundleID).helper"] {
        let traits = ClientCompatibilityCatalog.matchedTraits(
          bundleIdentifier: candidate,
          shortVersion: "1.0"
        )
        #expect(traits.disableCandidateContextMenu, "\(candidate) 應禁用選字窗右鍵選單")
        #expect(!traits.useASCIIUnderscorePlaceholder)
      }
      let disabled = ClientCompatibilityCatalog.matchedTraits(
        bundleIdentifier: bundleID,
        shortVersion: "1.0",
        disabledBuiltInRuleIDs: ["#BuiltinRule:\(bundleID)"]
      )
      #expect(!disabled.disableCandidateContextMenu)
    }

    let newTraits = ClientTraits(
      useASCIIUnderscorePlaceholder: true,
      disableCandidateContextMenu: true
    )
    let rule = ClientTraitRule(bundleIdentifier: "com.example.NewTraits", traits: newTraits)
    let decoded = try #require(
      ClientRuleSet.decode(jsonString: ClientRuleSet(rules: [rule]).jsonString())
    )
    #expect(decoded.rules == [rule])

    let legacyJSON =
      #"{"version":1,"rules":[{"bundleIdentifier":"com.example.Old","minimumVersion":null,"maximumVersion":null,"traits":{"retainMarkedTextOnIntermediateCommit":true,"forcePopupCompositionBuffer":false,"disableSegmentedThickUnderline":false}}]}"#
    let decodedLegacy = try #require(ClientRuleSet.decode(jsonString: legacyJSON))
    let legacyTraits = try #require(decodedLegacy.rules.first?.traits)
    #expect(legacyTraits.retainMarkedTextOnIntermediateCommit)
    #expect(!legacyTraits.useASCIIUnderscorePlaceholder)
    #expect(!legacyTraits.disableCandidateContextMenu)
  }

  @Test("內建規則 ID 公開格式，停用清單跳過目錄但不影響使用者規則與其他來源")
  func builtInRuleIDAndOptOut() {
    for entry in ClientCompatibilityCatalog.entries {
      #expect(entry.id == "#BuiltinRule:\(entry.match.bundleIdentifier)")
      #expect(entry.id.hasPrefix(ClientCompatibilityCatalog.builtInRuleIDPrefix))
    }
    let openCodeRuleID = "#BuiltinRule:ai.opencode.desktop"
    #expect(ClientCompatibilityCatalog.entries.first?.id == openCodeRuleID)

    let disabledCatalogTraits = ClientCompatibilityCatalog.matchedTraits(
      bundleIdentifier: "ai.opencode.desktop",
      shortVersion: "2.6.7",
      disabledBuiltInRuleIDs: [openCodeRuleID]
    )
    #expect(disabledCatalogTraits.isEmpty)

    let userRules = [
      ClientTraitRule(
        bundleIdentifier: "ai.opencode.desktop",
        traits: ClientTraits(disableSegmentedThickUnderline: true)
      ),
    ]
    let resolved = ClientTraitResolver.resolve(
      bundleIdentifier: "ai.opencode.desktop",
      shortVersion: "2.6.7",
      userRules: userRules,
      disabledBuiltInRuleIDs: [openCodeRuleID]
    )
    #expect(!resolved.retainMarkedTextOnIntermediateCommit)
    #expect(!resolved.forcePopupCompositionBuffer)
    #expect(resolved.disableSegmentedThickUnderline)

    let unknownDisabled = ClientTraitResolver.resolve(
      bundleIdentifier: "ai.opencode.desktop",
      shortVersion: "2.6.7",
      userRules: [],
      disabledBuiltInRuleIDs: ["#BuiltinRule:unknown"]
    )
    #expect(unknownDisabled.retainMarkedTextOnIntermediateCommit)
    #expect(!unknownDisabled.forcePopupCompositionBuffer)
  }

  @Test("解析器：內建、使用者規則與 Electron suite 聯集；使用者不得削弱內建")
  func resolverUnionsAllSources() {
    let userRules = [
      ClientTraitRule(
        bundleIdentifier: "ai.opencode.desktop",
        traits: ClientTraits(disableSegmentedThickUnderline: true)
      ),
      ClientTraitRule(
        bundleIdentifier: "com.example.RuneSibling",
        minimumVersion: "1.0",
        maximumVersion: "2.0",
        traits: ClientTraits(retainMarkedTextOnIntermediateCommit: true)
      ),
    ]
    let openCode = ClientTraitResolver.resolve(
      bundleIdentifier: "ai.opencode.desktop",
      shortVersion: "2.6.7",
      userRules: userRules
    )
    #expect(openCode.retainMarkedTextOnIntermediateCommit)
    #expect(!openCode.forcePopupCompositionBuffer)
    #expect(openCode.disableSegmentedThickUnderline)

    let sibling = ClientTraitResolver.resolve(
      bundleIdentifier: "com.example.RuneSibling",
      shortVersion: "1.5",
      userRules: userRules
    )
    #expect(sibling.retainMarkedTextOnIntermediateCommit)
    #expect(!sibling.forcePopupCompositionBuffer)

    let siblingOutOfRange = ClientTraitResolver.resolve(
      bundleIdentifier: "com.example.RuneSibling",
      shortVersion: "2.1",
      userRules: userRules
    )
    #expect(siblingOutOfRange.isEmpty)

    let electronPCB = ClientTraitResolver.resolve(
      bundleIdentifier: "com.example.Electron",
      shortVersion: "1.0",
      userRules: [],
      isElectronBasedApp: true,
      alwaysUsePCBWithElectronBasedClients: true
    )
    #expect(electronPCB.forcePopupCompositionBuffer)
    #expect(!electronPCB.disableSegmentedThickUnderline)

    let electronInline = ClientTraitResolver.resolve(
      bundleIdentifier: "com.example.Electron",
      shortVersion: "1.0",
      userRules: [],
      isElectronBasedApp: true,
      alwaysUsePCBWithElectronBasedClients: false
    )
    #expect(electronInline.isEmpty)
    #expect(!electronInline.forcePopupCompositionBuffer)
  }

  @Test("JSON：完整往返、布林 trait、空字串與顯式空規則集區分")
  func ruleSetJSONRoundTrip() throws {
    let rule = ClientTraitRule(
      bundleIdentifier: "com.example.App",
      minimumVersion: "1.0",
      maximumVersion: "2.0",
      traits: ClientTraits(
        retainMarkedTextOnIntermediateCommit: true,
        forcePopupCompositionBuffer: true,
        disableSegmentedThickUnderline: true
      )
    )
    let json = ClientRuleSet(rules: [rule]).jsonString()
    let decoded = try #require(ClientRuleSet.decode(jsonString: json))
    #expect(decoded.version == 1)
    #expect(decoded.rules == [rule])

    #expect(ClientRuleSet.decode(jsonString: "not json") == nil)
    #expect(ClientRuleSet.decode(jsonString: "{}") == nil)
    #expect(ClientRuleSet.decode(jsonString: #"{"version":2,"rules":[]}"#) == nil)
    #expect(ClientRuleSet.decode(jsonString: #"{"version":1,"rules":"x"}"#) == nil)

    let defaults = ClientRuleSet.rules(fromJSONString: "")
    #expect(defaults.isEmpty)
    #expect(
      ClientRuleSet.rules(fromJSONString: ClientRuleSet(rules: []).jsonString()).isEmpty
    )
    #expect(ClientRuleSet.rules(fromJSONString: "broken json").isEmpty)
  }

  @Test("舊字典／字串陣列轉規則：true 給強制 PCB、false 依舊全域設定轉分段底線 trait")
  func legacyConversion() {
    let dictRules = ClientRuleSet.rules(fromLegacyDictionary: [
      "a": true, "b": false,
    ])
    #expect(dictRules.map(\.bundleIdentifier) == ["a", "b"])
    #expect(dictRules[0].traits.forcePopupCompositionBuffer)
    #expect(!dictRules[0].traits.disableSegmentedThickUnderline)
    #expect(!dictRules[1].traits.forcePopupCompositionBuffer)
    #expect(!dictRules[1].traits.disableSegmentedThickUnderline)

    let dictRulesWithLegacyPref = ClientRuleSet.rules(
      fromLegacyDictionary: ["a": true, "b": false],
      legacyDisableSegmentedThickUnderlineForUnchecked: true
    )
    #expect(!dictRulesWithLegacyPref[0].traits.disableSegmentedThickUnderline)
    #expect(dictRulesWithLegacyPref[1].traits.disableSegmentedThickUnderline)

    let idsRules = ClientRuleSet.rules(fromLegacyIdentifiers: ["b", "a", "b"])
    #expect(idsRules.map(\.bundleIdentifier) == ["a", "b"])
    #expect(idsRules.allSatisfy { $0.traits.forcePopupCompositionBuffer })
  }
}
