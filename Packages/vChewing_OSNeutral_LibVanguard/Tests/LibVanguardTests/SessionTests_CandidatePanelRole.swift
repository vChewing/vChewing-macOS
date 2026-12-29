// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import Homa
import LXAssemblyMaterials4Tests
import Shared
import SwiftExtension
import Tekkon
import Testing

import HomaSharedTestComponents
@testable import LexiconAssembly
@testable import LibVanguard

// 選字窗角色（`CandidatePanelRole`）：狀態寫入了哪個角色，以及會話側之窗口契約。

// MARK: - SS.CandidatePanelRole

extension LibVanguardTestsRoot.InputHandlerTests.Session {
  @Test("SS-CandidatePanelRole-001 Roles of the state factories and the I1 invariant")
  func test_SS_CandidatePanelRole_001_StateFactoryRoles() throws {
    // 不變式 I1：非候選容器者一律 `.ofNone`。
    #expect(IMEState.ofEmpty().candidatePanelRole == .ofNone)
    #expect(IMEState.ofCommitting(textToCommit: "測").candidatePanelRole == .ofNone)
    #expect(IMEState.ofDeactivated().candidatePanelRole == .ofNone)
    #expect(
      IMEState.ofMarking(
        displayTextSegments: ["測"], markedReadings: ["ㄘㄜˋ"], cursor: 0, marker: 1
      ).candidatePanelRole == .ofNone
    )
    // 空候選清單者亦然——角色不得與 `isCandidateContainer` 相悖。
    #expect(
      IMEState.ofCandidates(candidates: [], displayTextSegments: ["測"], cursor: 0)
        .candidatePanelRole == .ofNone
    )
    #expect(IMEState.ofAssociates(candidates: []).candidatePanelRole == .ofNone)
    #expect(IMEState.ofInputting(displayTextSegments: ["測"], cursor: 1).candidatePanelRole == .ofNone)

    // 三個工廠直接寫入對應角色。
    let candidates = IMEState.ofCandidates(
      candidates: [(["ㄘㄜˋ"], "測")], displayTextSegments: ["測"], cursor: 0
    )
    #expect(candidates.data.candidatePanelRole == .ofCandidates)
    #expect(candidates.candidatePanelRole == .ofCandidates)
    let associates = IMEState.ofAssociates(candidates: [(["ㄘㄜˋ"], "測")])
    #expect(associates.data.candidatePanelRole == .ofAssociates)
    #expect(associates.candidatePanelRole == .ofAssociates)

    // 符號選單：空節點不成候選容器（I1 收斂為 `.ofNone`）；帶成員者為 `.ofSymbolMenu`。
    #expect(IMEState.ofSymbolTable(node: .init(name: "…")).candidatePanelRole == .ofNone)
    let symbolMenu = IMEState.ofSymbolTable(node: .init(name: "符號", symbols: ["…", "、"]))
    #expect(symbolMenu.data.candidatePanelRole == .ofSymbolMenu)
    #expect(symbolMenu.candidatePanelRole == .ofSymbolMenu)

    // 服務選單：由 getter 依 `node.containsCandidateServices` 細分，不必改存值。
    let service = try #require(
      CandidateTextService(
        key: "Google", definedValue: "@URL:https://www.google.com/search?q=%s", param: "測"
      )
    )
    let serviceMenu = IMEState.ofSymbolTable(node: .init(name: "測", services: [service]))
    #expect(serviceMenu.data.candidatePanelRole == .ofSymbolMenu)
    #expect(serviceMenu.candidatePanelRole == .ofServiceMenu)
    #expect(serviceMenu.isCandidateContainer)

    // 窗體以「角色非 `.ofNone`」取代 `delegate.isCandidateState`（後者已自 `CtlCandidateDelegate`
    // 移除）：故 I1 之等價須逐狀態釘住——角色非 `.ofNone` ⇔ 候選容器。
    let probes: [IMEState] = [
      .ofEmpty(),
      .ofCommitting(textToCommit: "測"),
      .ofMarking(displayTextSegments: ["測"], markedReadings: ["ㄘㄜˋ"], cursor: 0, marker: 1),
      .ofInputting(displayTextSegments: ["測"], cursor: 1),
      .ofCandidates(candidates: [(["ㄘㄜˋ"], "測")], displayTextSegments: ["測"], cursor: 0),
      .ofAssociates(candidates: [(["ㄘㄜˋ"], "測")]),
      .ofSymbolTable(node: .init(name: "符號", symbols: ["…"])),
      .ofSymbolTable(node: .init(name: "…")),
    ]
    for probe in probes {
      #expect(
        (probe.candidatePanelRole != .ofNone) == probe.isCandidateContainer,
        "角色非 `.ofNone` 須等價於候選容器（\(probe.type)）"
      )
    }
  }

  @Test("SS-CandidatePanelRole-002 Window contracts of an ordinary candidate state")
  func test_SS_CandidatePanelRole_002_OrdinaryCandidateWindowContracts() throws {
    restoreOrdinaryCandidateWindowPrefs()
    testHandler.prefs.cassetteEnabled = false
    let originalBundleID = testSession.clientBundleIdentifier
    testSession.clientBundleIdentifier = "org.atelierInmu.vChewing.MainAssembly.UnitTests"
    defer { testSession.clientBundleIdentifier = originalBundleID }

    prepareBasicComposition(sequence: "dk ru4204el ") // 科技蛋糕
    press(.dataArrowDown) // 叫出選字窗。
    #expect(testSession.state.type == .ofCandidates)
    #expect(testSession.candidatePanelRole == .ofCandidates)
    #expect(testSession.state.data.candidatePanelRole == .ofCandidates)

    // 一般選字窗之 tooltip 恆空（既有 else-if 鏈之末項）；磁帶模式才有 `📼`。
    #expect(testSession.candidateToolTip(shortened: false).isEmpty)
    #expect(testSession.candidateToolTip(shortened: true).isEmpty)
    #expect(testSession.isCandidateContextMenuEnabled)
    #expect(!testSession.isCandidateWindowSingleLine)
    #expect(!testSession.isVerticalCandidateWindow)

    testHandler.prefs.cassetteEnabled = true
    defer { testHandler.prefs.cassetteEnabled = false }
    #expect(testSession.candidateToolTip(shortened: true) == "📼")
  }

  @Test("SS-CandidatePanelRole-003 Service menu keeps its own role and window contracts")
  func test_SS_CandidatePanelRole_003_ServiceMenuRole() throws {
    restoreOrdinaryCandidateWindowPrefs()
    testHandler.prefs.cassetteEnabled = false
    let originalBundleID = testSession.clientBundleIdentifier
    testSession.clientBundleIdentifier = "org.atelierInmu.vChewing.MainAssembly.UnitTests"
    defer { testSession.clientBundleIdentifier = originalBundleID }

    prepareBasicComposition(sequence: "dk ru4204el ") // 科技蛋糕
    press(.dataArrowDown)
    #expect(testSession.state.type == .ofCandidates)
    press(.symbolMenuKeyEventIntlWithOpt) // 服務選單。
    #expect(testSession.state.type == .ofSymbolTable)
    #expect(testSession.state.node.containsCandidateServices)
    #expect(testSession.candidatePanelRole == .ofServiceMenu)
    #expect(testSession.isServiceMenuState)

    // 服務選單：恆縱排、恆單行、不許右鍵、tooltip 為 `🌎`。
    #expect(testSession.isVerticalCandidateWindow)
    #expect(testSession.isCandidateWindowSingleLine)
    #expect(!testSession.isCandidateContextMenuEnabled)
    #expect(testSession.candidateToolTip(shortened: true) == "🌎")
    #expect(testSession.candidateToolTip(shortened: false).hasPrefix("🌎 "))
    #expect(!testSession.candidatePanelRole.allowsContextMenu)
    #expect(testSession.candidatePanelRole.showsReadingDisambiguation == false)
  }

  @Test("SS-CandidatePanelRole-004 Symbol menu without services is not a service menu")
  func test_SS_CandidatePanelRole_004_SymbolMenuRole() throws {
    restoreOrdinaryCandidateWindowPrefs()
    testHandler.prefs.cassetteEnabled = false

    // 符號選單之節點樹在生產端由 `CandidateNode.load(url:)` 自原廠資料載入；單元測試
    // 不碰那個行程級靜態，故就地造一棵帶成員、不含服務之節點樹。
    let symbolNode = CandidateNode(name: "符號", symbols: ["…", "、"])
    testSession.switchState(.ofSymbolTable(node: symbolNode))
    #expect(testSession.state.type == .ofSymbolTable)
    #expect(!testSession.state.node.containsCandidateServices)
    #expect(testSession.state.isCandidateContainer)
    #expect(testSession.candidatePanelRole == .ofSymbolMenu)
    #expect(!testSession.isServiceMenuState)

    // 符號選單：不恆縱排、不恆單行、不許右鍵、tooltip 恆空（磁帶關時）。
    #expect(!testSession.isVerticalCandidateWindow)
    #expect(!testSession.isCandidateWindowSingleLine)
    #expect(!testSession.isCandidateContextMenuEnabled)
    #expect(testSession.candidateToolTip(shortened: false).isEmpty)
    // 本 phase 新立之契約：符號選單不顯示讀音 disambiguation。
    #expect(!testSession.candidatePanelRole.showsReadingDisambiguation)
  }

  @Test("SS-CandidatePanelRole-005 Context menu is two axes: role times client trait")
  func test_SS_CandidatePanelRole_005_ContextMenuTwoAxes() throws {
    restoreOrdinaryCandidateWindowPrefs()
    let originalBundleID = testSession.clientBundleIdentifier
    defer { testSession.clientBundleIdentifier = originalBundleID }

    // 軸一：角色允許（一般選字窗）× 客體 trait 禁用右鍵 ⇒ 禁。
    prepareBasicComposition(sequence: "dk ru4204el ")
    press(.dataArrowDown)
    #expect(testSession.candidatePanelRole.allowsContextMenu)
    testSession.clientBundleIdentifier = "com.apple.Spotlight"
    #expect(!testSession.isCandidateContextMenuEnabled)
    testSession.clientBundleIdentifier = "com.raycast.macos"
    #expect(!testSession.isCandidateContextMenuEnabled)
    testSession.clientBundleIdentifier = "org.atelierInmu.vChewing.MainAssembly.UnitTests"
    #expect(testSession.isCandidateContextMenuEnabled)

    // 軸二：角色不允許（符號選單）× 客體不在黑名單 ⇒ 亦禁。
    testSession.switchState(.ofSymbolTable(node: .init(name: "符號", symbols: ["…", "、"])))
    #expect(testSession.candidatePanelRole == .ofSymbolMenu)
    #expect(!testSession.candidatePanelRole.allowsContextMenu)
    #expect(!testSession.isCandidateContextMenuEnabled)
  }

  @Test("SS-CandidatePanelRole-006 Preview refresh keeps the state-carried role")
  func test_SS_CandidatePanelRole_006_PreviewRefreshKeepsRole() throws {
    restoreOrdinaryCandidateWindowPrefs()
    prepareBasicComposition(sequence: "dk ru4204el ")
    openCandidateWindow()
    #expect(testSession.candidatePanelRole == .ofCandidates)
    let roleBefore = testSession.state.data.candidatePanelRole
    syncCandidateControllerCount()
    // Tab 推進高亮 ⇒ `candidatePairHighlightChanged` ⇒ 預覽就地換狀態（不經 `switchState`）。
    #expect(press(.tabEvent))
    #expect(testSession.state.type == .ofCandidates)
    #expect(testSession.state.data.candidatePanelRole == roleBefore)
    #expect(testSession.candidatePanelRole == .ofCandidates)
  }

  @Test("SS-CandidatePanelRole-007 Associates role and tooltip")
  func test_SS_CandidatePanelRole_007_AssociatesRole() throws {
    testHandler.currentLM.injectTestData(
      associates: { lxAssociatesObj in
        lxAssociatesObj.replaceData(textData: "芳 苑 鄰 香 心 齡 訊 草 華 蹤 魂 名錄 名\n")
      }
    )
    testHandler.prefs.useSCPCTypingMode = true
    testHandler.prefs.associatedPhrasesEnabled = true
    defer {
      testHandler.prefs.useSCPCTypingMode = false
      testHandler.prefs.associatedPhrasesEnabled = false
    }
    #expect(!testHandler.currentLM.lxAssociates.strData.isEmpty)
    typeSentenceOrCandidates("z; ")
    typeSentenceOrCandidates("2")
    #expect(testSession.state.type == .ofAssociates)
    #expect(testSession.candidatePanelRole == .ofAssociates)
    #expect(testSession.candidatePanelRole.prefersSingleLine == false)
    #expect(testSession.candidatePanelRole.prefersVertical == false)
    #expect(!testSession.isCandidateContextMenuEnabled)
    #expect(testSession.candidateToolTip(shortened: true) == "⇧")
    #expect(!testSession.candidateToolTip(shortened: false).isEmpty)
  }

  // MARK: Private

  /// 把會影響「窗口契約」之偏好還原為一般選字窗之基準值（多行、橫排、非逐字選字）。
  private func restoreOrdinaryCandidateWindowPrefs() {
    testHandler.prefs.useSCPCTypingMode = false
    testHandler.prefs.candidateWindowShowOnlyOneLine = false
    testHandler.prefs.useHorizontalCandidateList = true
    testHandler.prefs.cassetteEnabled = false
    testHandler.prefs.alwaysExpandCandidateWindow = false
  }
}
