// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import Homa
import LXAssemblyMaterials4Tests
import Shared
import Testing

import HomaSharedTestComponents
@testable import LexiconAssembly
@testable import LibVanguard
@testable import Tekkon

// 選字窗角色（`CandidatePanelRole`）之產生端：狂打 copilot 窗與磁帶快選。
// 「一般選字窗／符號選單／服務選單／關聯詞語」之角色住 `SessionTests_CandidatePanelRole.swift`。

// MARK: - IH.CandidatePanelRole

extension LibVanguardTestsRoot.InputHandlerTests {
  @Test("IH-CandidatePanelRole-001 The copilot window carries its own role")
  func test_IH_CandidatePanelRole_001_CopilotRole() throws {
    guard let testHandler, let testSession else {
      Issue.record("testHandler and testSession at least one of them is nil.")
      return
    }

    clearTestPOM()
    let originalFurious = testHandler.prefs.furiousTypingEnabled4Pinyin
    defer {
      testHandler.prefs.furiousTypingEnabled4Pinyin = originalFurious
      deactivateDualpin()
    }
    testSession.resetInputHandler(forceComposerCleanup: true)
    activateDualpin(keyboardParserRawValue: KeyboardParser.ofDualpinMSPY.rawValue)
    testHandler.prefs.furiousTypingEnabled4Pinyin = true

    // 首鍵：雙拼之音節恆為兩鍵，故半截之碼即「未完成之讀音」⇒ 本窗即 copilot 窗。
    typeSentence("v")
    #expect(testSession.state.type == .ofInputting)
    #expect(!testSession.state.candidates.isEmpty)
    #expect(testSession.isFuriousCopilotCandidateWindowVisible)
    #expect(testSession.state.data.candidatePanelRole == .ofFuriousCopilot)
    #expect(testSession.candidatePanelRole == .ofFuriousCopilot)
    #expect(testSession.state.candidatePanelRole.fillsFirstPageOnly)
    #expect(testSession.state.candidatePanelRole.showsTopCaptionPane)
    // 頂部 pane 之在場與否改由角色之契約把關（MockSession 亦只做轉發）。
    #expect(testSession.unfinishedReading != nil)

    // 次鍵成碼後仍在 copilot 窗；角色不因候選內容改易而漂移。
    typeSentence("s")
    #expect(testSession.candidatePanelRole == .ofFuriousCopilot)
    #expect(!testSession.state.candidates.isEmpty)

    // 固化前方讀音後重建選字窗（方向鍵路徑之兩步即此）：角色改由候選狀態承載，
    // 其間不經第三角色。
    #expect(testHandler.solidifyFuriousFrontReading())
    #expect(!testHandler.hasFuriousFrontPending)
    let candidateState = testHandler.generateStateOfCandidates()
    #expect(!candidateState.candidates.isEmpty)
    #expect(candidateState.type == .ofCandidates)
    #expect(candidateState.data.candidatePanelRole == .ofCandidates)
    #expect(candidateState.candidatePanelRole == .ofCandidates)
    testSession.switchState(candidateState)
    #expect(testSession.candidatePanelRole == .ofCandidates)
  }

  @Test("IH-CandidatePanelRole-002 Cassette quick sets carry their own role")
  func test_IH_CandidatePanelRole_002_CassetteQuickSetRole() throws {
    guard let testHandler, let testSession else {
      Issue.record("testHandler and testSession at least one of them is nil.")
      return
    }

    let originalAsyncLoading = LXAssembly.LXFacade.asyncLoadingUserData
    LXAssembly.LXFacade.asyncLoadingUserData = false
    defer {
      LXAssembly.LXFacade.asyncLoadingUserData = originalAsyncLoading
      testHandler.prefs.cassetteEnabled = false
    }

    testHandler.prefs.cassetteEnabled = true
    testHandler.currentTypingMethod = .vChewingFactory

    guard let cassetteURL = cassetteURLForTests("array30", ext: "cin2") else {
      Issue.record("無法存取用以測試的資料。當前嘗試存取的檔案：array30.cin2")
      return
    }
    testLX?.loadCassetteData(path: cassetteURL.path)
    testHandler.clear()
    typeSentence(",,,")
    #expect(testHandler.calligrapher == ",,,")
    #expect(testSession.state.type == .ofInputting)
    #expect(!testSession.state.candidates.isEmpty)

    // 候選係由磁帶快選注入者：角色由注入者寫入，值為 `.ofCassetteQuickSet`。
    #expect(testSession.state.data.candidatePanelRole == .ofCassetteQuickSet)
    #expect(testSession.candidatePanelRole == .ofCassetteQuickSet)
    #expect(testSession.candidatePanelRole.prefersSingleLine)
    #expect(!testSession.candidatePanelRole.fillsFirstPageOnly)
    #expect(!testSession.candidatePanelRole.showsTopCaptionPane)
    #expect(testSession.unfinishedReading == nil)
    // 磁帶快選之候選 `keyArray` 恆為 `["_"]`：不顯示讀音 disambiguation（維持既有護欄）。
    #expect(testSession.state.candidates.allSatisfy { $0.keyArray == ["_"] })
  }
}
