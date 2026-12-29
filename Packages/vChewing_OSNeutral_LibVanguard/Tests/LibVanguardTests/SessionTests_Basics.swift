// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import Homa
import LexiconAssembly
@testable import LibVanguard
import LXAssemblyMaterials4Tests
import Shared
import SwiftExtension
import Tekkon
import Testing

// MARK: - LibVanguardTestsRoot.InputHandlerTests.Session

extension LibVanguardTestsRoot.InputHandlerTests {
  /// Session 層的跨平台單元測試群。
  ///
  /// 與父 Suite（以 `MockInputHandler` + `MockSession` 直呼 `triageInput`）不同，
  /// 本 Suite 使用真正的 `InputSession` 與真正的 `InputHandler`，經由 `SessionProtocol`
  /// 的事件入口 `handleEvent(_:)` 驅動，並以 `MockClientProxy` 取代 IMK 客體；
  /// 這樣才能涵蓋 Session 層專屬的行為（啟用／停用、熱鍵放行、打字模式提示、
  /// 客體遞交內容、選字窗導覽等）。
  ///
  /// 各用例自持一份 `TestEnvironment`（辭典、宿主、偏好容器），故與兄弟 Suite 可並行；
  /// 仍宣告為 `InputHandlerTests` 的子 Suite，只是為了沿用其共用之輔助設施與命名層級。
  @Suite("SessionTests")
  final class Session {
    // MARK: Lifecycle

    init() {
      // 各用例自持一份環境（辭典、宿主、偏好容器），故不再改寫任何行程級全域（P316）。
      let env = TestEnvironment()
      self.testEnv = env
      let host = env.host
      let lx = env.lx

      let proxy = MockClientProxy()
      let ui = MockSessionUI()
      let candidateController = MockNavigableCandidateController()
      let statusUI = MockTooltipUI()
      let pcb = MockPCB()
      let capsLockToggler = MockCapsLockToggler(isOn: false)
      ui.candidateUI = candidateController
      ui.statusUI = statusUI
      ui.pcb = pcb
      ui.capsLockToggler = capsLockToggler
      host.ui = { [weak ui] in ui }

      let session = InputSession(preallocated: (), manuallyAssignedClientProxy: proxy, host: host)
      if session.inputMode == .imeModeNULL {
        session.inputMode = .imeModeCHT
      }
      self.testLX = lx
      self.testClientProxy = proxy
      self.testUI = ui
      self.testCandidateController = candidateController
      self.testStatusUI = statusUI
      self.testPCB = pcb
      self.testCapsLockToggler = capsLockToggler
      self.testSession = session
      self.writtenUserPhrases = []

      session.inputHandler?.currentLM = lx
      session.inputHandler?.prefs = env.prefs
      session.inputHandler?.assembler.maxSegLength = env.prefs.maxCandidateLength
      session.inputHandler?.ensureKeyboardParser()
      session.inputHandler?.errorCallback = { [weak self] message in
        self?.recordedErrors.append(message)
      }
      session.inputHandler?.filterabilityChecker = host.isStateDataFilterableForMarked
      session.inputHandler?.pomSaveCallback = {}

      // 使用者語彙寫入：單元測試以記憶體記錄取代磁碟 I/O。
      host.userDictDataURL = { _, type in
        let name = type == .theFilter ? "userdata_filter" : "userdata"
        return URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(name)
      }
      host.writeUserPhrasesAtOnce = { [weak self] phrase, isFiltering in
        guard let self else { return false }
        if isFiltering {
          self.recordedFilteredPhrases.append(phrase)
        } else {
          self.writtenUserPhrases.append(phrase)
        }
        return true
      }
      host.crossConvert = { $0 }
      host.kanjiConversionIfRequired = { $0 }
      host.checkIfPhrasePairExists = { _, _, _ in false }
      host.checkIfPhrasePairIsFiltered = { _, _, _ in false }
      host.updateUserPhraseWeight = { phrase, _ in phrase }
      host.bleachSpecifiedSuggestions = { _, _, _ in }
      host.validateCandidateKeys = { _, _ in nil }
      host.postEventForClosingAllPanels = {}
      host.isKeyboardJIS = { false }
    }

    deinit {
      // 僅收拾本用例自己的 Session：辭典、宿主、偏好容器皆由本用例之 `TestEnvironment`
      // 自持（P316），故 `deinit` 不得、也無需碰觸任何行程級全域。
      mainSync {
        testSession.switchState(IMEState.ofAbortion())
        testSession.inputHandler?.errorCallback = nil
        testSession.inputHandler?.session = nil
        testEnv = nil
      }
    }

    // MARK: Internal

    var testEnv: TestEnvironment?
    let testSession: InputSession
    let testClientProxy: MockClientProxy
    let testUI: MockSessionUI
    let testCandidateController: MockNavigableCandidateController
    let testStatusUI: MockTooltipUI
    let testPCB: MockPCB
    let testCapsLockToggler: MockCapsLockToggler
    let testLX: LXAssembly.LXFacade

    var writtenUserPhrases: [UserPhraseInsertable] = []
    var recordedFilteredPhrases: [UserPhraseInsertable] = []
    var recordedErrors: [String] = []
    var recordedNotifications: [String] = []

    var testHandler: InputHandler {
      guard let handler = testSession.inputHandler else {
        fatalError("testSession.inputHandler is not initialized.")
      }
      return handler
    }

    // MARK: - 事件輔助

    /// 壓送單一按鍵（成對事件），並依 shouldHandle 針對 keyDown 斷言是否被處理。
    @discardableResult
    func press(_ key: KBEvent.KeyEventData, shouldHandle: Bool = true) -> Bool {
      handleKeyEvent(key, shouldHandle: shouldHandle)
    }

    /// 依序壓送多個按鍵（成對事件）。
    func press(_ keys: [KBEvent.KeyEventData], shouldHandle: Bool = true) {
      handleEvents(keys.map(\.asPairedEvents).flatMap { $0 }, shouldHandle: shouldHandle)
    }

    /// press(_:) 的可變參數便捷包裝。
    func pressChain(_ keys: KBEvent.KeyEventData...) {
      press(keys)
    }

    @discardableResult
    func handleKeyEvent(_ data: KBEvent.KeyEventData, shouldHandle: Bool = true) -> Bool {
      var handled = false
      data.asPairedEvents.forEach { event in
        let result = testSession.handleEvent(event)
        if event.type == .keyDown {
          if shouldHandle {
            #expect(result, "Expected keyDown to be handled for keyCode \(data.keyCode).")
          } else {
            #expect(!result, "Expected keyDown to pass through for keyCode \(data.keyCode).")
          }
          handled = result
        }
      }
      return handled
    }

    func handleEvents(_ events: [KBEvent], shouldHandle: Bool = true) {
      events.forEach { event in
        let result = testSession.handleEvent(event)
        if event.type == .keyDown {
          if shouldHandle {
            #expect(result, "Expected keyDown to be handled for keyCode \(event.keyCode).")
          } else {
            #expect(!result, "Expected keyDown to pass through for keyCode \(event.keyCode).")
          }
        }
      }
    }

    /// 輸入字串（成對事件，且逐鍵斷言被攔截）。
    func typeSentenceOrCandidates(_ sequence: String) {
      let isCandidateContainer = testSession.state.isCandidateContainer
      let stateType = testSession.state.type
      if !([.ofEmpty, .ofInputting].contains(stateType) || isCandidateContainer) { return }
      let typingSequence: [KBEvent] = sequence.compactMap { charRAW in
        KBEvent.KeyEventData(chars: charRAW.description).asPairedEvents
      }.flatMap { $0 }
      handleEvents(typingSequence)
    }

    // MARK: - 重設輔助

    func resetToAbortionAndClear() {
      testSession.switchState(.ofAbortion())
      testSession.resetInputHandler(forceComposerCleanup: true)
      testClientProxy.clear()
    }

    func resetToEmptyAndClear() {
      testSession.resetInputHandler(forceComposerCleanup: true)
      testSession.switchState(.ofEmpty())
      testClientProxy.clear()
    }

    func useSCPC(_ on: Bool) {
      testHandler.prefs.useSCPCTypingMode = on
    }

    func useRearCursorMode(_ on: Bool) {
      testHandler.prefs.useRearCursorMode = on
    }

    // MARK: - 組字輔助

    func clearTestPOM() {
      testHandler.currentLM.clearPOMData()
    }

    /// 預設測試序列是「科技蛋糕」。
    @discardableResult
    func prepareBasicComposition(sequence: String) -> String {
      testHandler.prefs.useSCPCTypingMode = false
      clearTestPOM()
      testSession.resetInputHandler(forceComposerCleanup: true)
      testClientProxy.clear()
      typeSentenceOrCandidates(sequence)
      if testSession.state.type != .ofInputting {
        testSession.switchState(testHandler.generateStateOfInputting())
      }
      return testSession.state.displayedText
    }

    // MARK: - 候選窗輔助

    /// 依當前組字內容開啟候選窗。可選擇在開啟前覆寫游標位置。
    @discardableResult
    func openCandidateWindow(cursor override: Int? = nil) -> CtlCandidateProtocol? {
      if let override {
        let limited = Swift.max(0, Swift.min(override, testHandler.assembler.length))
        testHandler.assembler.cursor = limited
        testSession.switchState(testHandler.generateStateOfInputting())
      }
      let candState = testHandler.generateStateOfCandidates()
      #expect(!(candState.candidates.isEmpty))
      testSession.switchState(candState)
      syncCandidateControllerCount()
      testSession.toggleCandidateUIVisibility(true)
      return testSession.candidateController()
    }

    /// 讓模擬選字窗控制器得知當前候選總數，供高亮導覽的邊界判定使用。
    func syncCandidateControllerCount() {
      testCandidateController.candidateCount = testSession.state.candidates.count
    }

    /// 高亮下一個候選項目：先以 Tab 推進高亮；若無變化則回退改用下箭頭。
    func highlightNextCandidate() {
      syncCandidateControllerCount()
      let beforeText = testSession.state.displayedText
      let beforeIndex = testSession.candidateController()?.highlightedIndex
      press(.tabEvent)
      let afterText = testSession.state.displayedText
      let afterIndex = testSession.candidateController()?.highlightedIndex
      if beforeText == afterText, beforeIndex == afterIndex {
        press(.nextCandidateEvent)
      }
    }

    /// 迭代移動高亮直到高亮候選等於目標字串，或達到最大步數。
    func highlightCandidateToValue(_ value: String, maxSteps: Int = 256) {
      if testSession.candidateController() == nil {
        testSession.toggleCandidateUIVisibility(true)
      }
      guard var controller = testSession.candidateController() else {
        Issue.record("Missing candidate controller while navigating to '\(value)'.")
        return
      }
      let values = testSession.state.candidates.map(\.value)
      guard let targetIndex = values.firstIndex(of: value) else {
        Issue.record("Target candidate '\(value)' not found. Candidates: \(values)")
        return
      }
      if controller.highlightedIndex == targetIndex {
        #expect(testSession.state.displayedText == value)
        return
      }
      var steps = 0
      while steps < maxSteps {
        highlightNextCandidate()
        guard let updated = testSession.candidateController() else { break }
        controller = updated
        if controller.highlightedIndex == targetIndex { break }
        steps += 1
      }
      #expect(testSession.state.displayedText == value)
    }

    /// 依 selectionKeys 對應以索引選取候選。
    func selectCandidate(at index: Int) {
      let keys = Array(testSession.selectionKeys)
      #expect(keys.count > index)
      press(KBEvent.KeyEventData(chars: String(keys[index])))
    }

    /// 以指定按鍵取消候選窗，並斷言狀態與顯示文字維持一致。
    func cancelCandidateWindowState(with keyData: KBEvent.KeyEventData) {
      let dispTextPriorToAction = testSession.state.displayedText
      press(keyData)
      #expect(testSession.state.type == .ofInputting || testSession.state.type == .ofAbortion)
      #expect(testSession.state.displayedText == dispTextPriorToAction)
    }

    // MARK: - 前文與邊界

    @Test("P403 rerank context accumulates committed text only")
    func rerankContextAccumulatesCommit() {
      testSession.commit(text: "甲乙")
      #expect(testSession.rerankContext == "甲乙")
      testSession.clearRerankContext()
      #expect(testSession.rerankContext.isEmpty)
    }

    @Test("P403 rerank context keeps the last 256 graphemes")
    func rerankContextCapsAt256() {
      let text = String(repeating: "0123456789", count: 30)
      testSession.commit(text: text)
      #expect(testSession.rerankContext.count == 256)
      #expect(testSession.rerankContext == String(text.suffix(256)))
    }

    @Test("P403 activation and deactivation clear rerank context")
    func rerankContextClearedOnLifecycle() {
      testSession.commit(text: "甲")
      #expect(!testSession.rerankContext.isEmpty)
      testSession.performServerActivation()
      #expect(testSession.rerankContext.isEmpty)
      testSession.commit(text: "乙")
      #expect(!testSession.rerankContext.isEmpty)
      testSession.performServerDeactivation()
      #expect(testSession.rerankContext.isEmpty)
    }

    @Test("P403 secure input gate drops and clears context")
    func rerankContextSecureInputGate() {
      testSession.isSecureEventInputEnabledProvider = { true }
      testSession.appendRerankContext("秘密")
      #expect(testSession.rerankContext.isEmpty)
      testSession.isSecureEventInputEnabledProvider = { false }
      #expect(testSession.rerankContext.isEmpty)
      testSession.appendRerankContext("甲")
      #expect(testSession.rerankContext == "甲")
    }

    @Test("P403 segment boundary includes cursor and explicit node edges")
    func segmentBoundaryFromSession() throws {
      try testHandler.assembler.insertKey("ㄗㄚˊ")
      try testHandler.assembler.insertKey("ㄉㄜ˙")
      guard var boundary = testSession.currentSegmentBoundary else {
        Issue.record("Missing segment boundary.")
        return
      }
      #expect(boundary.keyCount == 2)
      #expect(boundary.cursor == 2)
      #expect(boundary.boundaries.contains(0))
      #expect(boundary.boundaries.contains(2))

      guard let node = testHandler.assembler.config.segments[0][1],
            let gram = node.grams.first else {
        Issue.record("Missing node for explicit override.")
        return
      }
      try testHandler.assembler.overrideCandidate(
        Homa.CandidatePair(keyArray: gram.keyArray, value: gram.current),
        at: 0,
        type: .withSpecified,
        isExplicitlyOverridden: true
      )
      boundary = testSession.currentSegmentBoundary ?? boundary
      #expect(boundary.boundaries.contains(0))
      #expect(boundary.boundaries.contains(1))
    }

    @Test("P403 PCB overflow commits stay pending until final commit")
    func pcbOverflowContextTransaction() throws {
      let originalHardened = testHandler.prefs.securityHardenedCompositionBuffer
      let originalAssembler = testHandler.assembler
      defer {
        testHandler.prefs.securityHardenedCompositionBuffer = originalHardened
        testHandler.assembler = originalAssembler
        testSession.clearRerankContext()
      }
      testHandler.prefs.securityHardenedCompositionBuffer = true
      #expect(testSession.clientMitigationLevel >= 2)

      let grams = [
        Homa.Gram(keyArray: ["ㄉㄜ˙"], current: "的", probability: -1),
        Homa.Gram(keyArray: ["ㄉㄜ˙"], current: "得", probability: -2),
      ]
      let assembler = Homa.Assembler(gramQuerier: { _ in grams })
      for _ in 0 ..< 22 {
        try assembler.insertKey(["ㄉㄜ˙"])
      }
      assembler.assemble()
      let generation = assembler.rerankGeneration
      let paths = try #require(assembler.eligibleRerankCandidates(limit: 8))
      let target = try #require(paths.dropFirst().first)
      try assembler.apply(path: target, generation: generation)
      #expect(assembler.rerankOverlay != nil)
      testHandler.assembler = assembler
      testSession.clearRerankContext()

      let overflow = testHandler.commitOverflownComposition
      #expect(!overflow.isEmpty)
      #expect(assembler.rerankOverlay == nil)
      #expect(assembler.rerankGeneration != generation)
      #expect(assembler.length <= 20)
      #expect(testSession.rerankContext.isEmpty)

      testSession.commitIntermediate(text: overflow)
      #expect(testSession.rerankContext.isEmpty)
      testSession.commit(text: "")
      #expect(testSession.rerankContext == overflow)

      testSession.clearRerankContext()
      testSession.commitIntermediate(text: "甲")
      testSession.commit(text: "終")
      #expect(testSession.rerankContext == "甲終")
    }

    @Test("P403 overflow requires PCB and keeps the overlay when skipped")
    func pcbOverflowRequiresMitigation() throws {
      let originalHardened = testHandler.prefs.securityHardenedCompositionBuffer
      let originalAssembler = testHandler.assembler
      defer {
        testHandler.prefs.securityHardenedCompositionBuffer = originalHardened
        testHandler.assembler = originalAssembler
        testSession.clearRerankContext()
      }
      testHandler.prefs.securityHardenedCompositionBuffer = false
      #expect(testSession.clientMitigationLevel < 2)

      let gram = Homa.Gram(keyArray: ["ㄉㄜ˙"], current: "的", probability: -1)
      let assembler = Homa.Assembler(gramQuerier: { _ in [gram] })
      for _ in 0 ..< 22 {
        try assembler.insertKey(["ㄉㄜ˙"])
      }
      assembler.assemble()
      let generation = assembler.rerankGeneration
      testHandler.assembler = assembler
      testSession.clearRerankContext()
      testSession.commitIntermediate(text: "前文")

      #expect(testHandler.commitOverflownComposition.isEmpty)
      #expect(assembler.length == 22)
      #expect(assembler.rerankGeneration == generation)
      #expect(testSession.rerankContext.isEmpty)
    }

    @Test("P415 PCB overflow commits when furious solidification grows the buffer")
    func p415PCBSolidificationOverflow() {
      let originalHardened = testHandler.prefs.securityHardenedCompositionBuffer
      defer {
        testHandler.prefs.securityHardenedCompositionBuffer = originalHardened
        testSession.resetInputHandler(forceComposerCleanup: true)
        testSession.switchState(.ofAbortion())
        testSession.clearRerankContext()
        testClientProxy.clear()
      }
      enableFuriousZhuyinForRerank()
      testHandler.prefs.securityHardenedCompositionBuffer = true
      #expect(testSession.clientMitigationLevel >= 2)
      testSession.clearRerankContext()
      testClientProxy.clear()

      // 前 19 音節由自動切分固化；第 20 音節住注拼槽，再敲下一音節首鍵令其固化進組字器。
      typeSentenceOrCandidates(String(repeating: "dk", count: 20) + "d")
      #expect(testHandler.assembler.length == 20)
      press(.dataEnterReturn)

      #expect(testHandler.assembler.length <= 20)
      #expect(!testClientProxy.toString().isEmpty)
      #expect(testSession.state.displayedText.count == 20)
      #expect(testClientProxy.toString().count == 1)
      #expect(testSession.rerankContext.isEmpty)
    }

    @Test("P415 PCB overflow commits when splitting paired punctuation crosses 20 keys")
    func p415PCBSplitPairedPunctuationOverflow() throws {
      let originalHardened = testHandler.prefs.securityHardenedCompositionBuffer
      defer {
        testHandler.prefs.securityHardenedCompositionBuffer = originalHardened
        testSession.resetInputHandler(forceComposerCleanup: true)
        testSession.switchState(.ofAbortion())
        testSession.clearRerankContext()
        testClientProxy.clear()
      }
      enableFuriousZhuyinForRerank()
      testHandler.prefs.securityHardenedCompositionBuffer = true
      #expect(testSession.clientMitigationLevel >= 2)
      testSession.clearRerankContext()
      testClientProxy.clear()

      for _ in 0 ..< 19 {
        try testHandler.assembler.insertKey("ㄍㄠ")
      }
      try testHandler.assembler.insertKey("_punct_\\")
      testSession.switchState(testHandler.generateStateOfInputting())
      testSession.switchState(testHandler.generateStateOfCandidates())
      let index = try #require(
        testSession.state.candidates.firstIndex(where: { $0.value == "【】" })
      )
      testSession.candidatePairSelectionConfirmed(at: index)

      #expect(testHandler.assembler.length <= 20)
      #expect(testHandler.assembler.actualKeys.suffix(2) == ["_punct_[", "_punct_]"])
      #expect(!testClientProxy.toString().isEmpty)
      #expect(testSession.state.displayedText.count == 20)
      #expect(testSession.rerankContext.isEmpty)
    }

    @Test("OpenCode intermediate commit retains marked text for Rune commit handling")
    func openCodeIntermediateCommitRetainsMarkedText() {
      let originalHardened = testHandler.prefs.securityHardenedCompositionBuffer
      let originalBundle = testSession.clientBundleIdentifier
      let originalTracks = testClientProxy.tracksMarkedRange
      let originalDiscard = testClientProxy.discardsMarkedRangeOnTextInsertion
      let originalShortVersion = testSession.host.clientAppShortVersion
      defer {
        testHandler.prefs.securityHardenedCompositionBuffer = originalHardened
        testSession.clientBundleIdentifier = originalBundle
        testClientProxy.tracksMarkedRange = originalTracks
        testClientProxy.discardsMarkedRangeOnTextInsertion = originalDiscard
        testSession.host.clientAppShortVersion = originalShortVersion
        testSession.resetInputHandler(forceComposerCleanup: true)
        testSession.switchState(.ofAbortion())
        testSession.clearRerankContext()
        testClientProxy.clear()
      }
      testHandler.prefs.securityHardenedCompositionBuffer = true
      testClientProxy.tracksMarkedRange = true
      testClientProxy.discardsMarkedRangeOnTextInsertion = true
      testSession.host.clientAppShortVersion = { _ in "2.6.7" }
      testSession.clientBundleIdentifier = "ai.opencode.desktop"
      InputSession.current = testSession
      testSession.resetInputHandler(forceComposerCleanup: true)
      testSession.performServerActivation()
      resetToEmptyAndClear()

      typeSentenceOrCandidates("s")
      #expect(testSession.state.type == .ofInputting)
      #expect(testClientProxy.markedRangeStorage.length > 0)
      let markedCountBefore = testClientProxy.markedTexts.count

      testSession.commitIntermediate(text: "前綴")
      #expect(testClientProxy.toString() == "前綴")
      #expect(
        testClientProxy.calls.contains(.textInsertion("前綴", hasMarkedText: true)),
        "OpenCode 中間遞交不得先清 marked text，須讓 Rune 走 CommitMarked。"
      )
      #expect(testClientProxy.markedTexts.count == markedCountBefore)

      testSession.updateCompositionBufferDisplay()
      #expect(
        testClientProxy.markedTexts.count == markedCountBefore + 1,
        "Rune 於 CommitMarked 清空 marked text 後，剩餘組字之標記文字須經探測補送。"
      )
      #expect(testClientProxy.markedRangeStorage.length > 0)
    }

    @Test("Non-OpenCode intermediate commit still clears inline display first")
    func otherClientIntermediateCommitClearsInlineDisplay() {
      let originalHardened = testHandler.prefs.securityHardenedCompositionBuffer
      let originalBundle = testSession.clientBundleIdentifier
      let originalTracks = testClientProxy.tracksMarkedRange
      defer {
        testHandler.prefs.securityHardenedCompositionBuffer = originalHardened
        testSession.clientBundleIdentifier = originalBundle
        testClientProxy.tracksMarkedRange = originalTracks
        testSession.resetInputHandler(forceComposerCleanup: true)
        testSession.switchState(.ofAbortion())
        testSession.clearRerankContext()
        testClientProxy.clear()
      }
      testHandler.prefs.securityHardenedCompositionBuffer = true
      testClientProxy.tracksMarkedRange = true
      testSession.clientBundleIdentifier = "com.example.OtherClient"
      InputSession.current = testSession
      testSession.resetInputHandler(forceComposerCleanup: true)
      testSession.performServerActivation()
      resetToEmptyAndClear()

      typeSentenceOrCandidates("s")
      #expect(testSession.state.type == .ofInputting)
      let markedCountBefore = testClientProxy.markedTexts.count

      testSession.commitIntermediate(text: "前綴")
      #expect(testClientProxy.toString() == "前綴")
      #expect(
        testClientProxy.calls.contains(.textInsertion("前綴", hasMarkedText: false)),
        "非 OpenCode 客體之中間遞交仍須先清 marked text（WeChat 相容路徑）。"
      )
      #expect(testClientProxy.markedTexts.count == markedCountBefore + 1)
      #expect(testClientProxy.markedTexts.last == "")
    }

    @Test("OpenCode 2.6.7 applies retain-marked trait without forcing PCB")
    func legacyOpenCodeRetainsMarkedTextOutsideClientManager() {
      let originalHardened = testHandler.prefs.securityHardenedCompositionBuffer
      let originalBundle = testSession.clientBundleIdentifier
      let originalRulesJSON = testHandler.prefs.clientTraitRulesJSON
      let originalShortVersion = testSession.host.clientAppShortVersion
      defer {
        testHandler.prefs.securityHardenedCompositionBuffer = originalHardened
        testSession.clientBundleIdentifier = originalBundle
        testHandler.prefs.clientTraitRulesJSON = originalRulesJSON
        testSession.host.clientAppShortVersion = originalShortVersion
        testSession.resetInputHandler(forceComposerCleanup: true)
        testSession.switchState(.ofAbortion())
        testClientProxy.clear()
      }
      testHandler.prefs.securityHardenedCompositionBuffer = false
      let userRules = [
        ClientTraitRule(
          bundleIdentifier: "ai.opencode.desktop",
          traits: ClientTraits(disableSegmentedThickUnderline: true)
        ),
      ]
      testHandler.prefs.clientTraitRulesJSON = ClientRuleSet(rules: userRules).jsonString()
      let rulesBefore = testHandler.prefs.clientTraitRulesJSON
      testSession.host.clientAppShortVersion = { _ in "2.6.7" }
      testSession.clientBundleIdentifier = "ai.opencode.desktop"
      InputSession.current = testSession
      testSession.resetInputHandler(forceComposerCleanup: true)
      testSession.performServerActivation()
      resetToEmptyAndClear()

      #expect(testSession.clientMitigationLevel == 0)
      #expect(!testSession.effectiveClientTraits.forcePopupCompositionBuffer)
      #expect(testSession.effectiveClientTraits.retainMarkedTextOnIntermediateCommit)
      #expect(testSession.effectiveClientTraits.disableSegmentedThickUnderline)
      #expect(
        testHandler.prefs.clientTraitRulesJSON == rulesBefore,
        "內建相容目錄不得改寫使用者客體規則。"
      )
      typeSentenceOrCandidates("s")
      #expect(!testSession.isPopupCompositionBufferDesired, "OpenCode 2.6.7 不強制走浮動組字窗。")
    }

    @Test("Built-in rule opt-out skips catalog traits without weakening security hardening")
    func builtInRuleOptOutSkipsCatalogTraits() {
      let originalHardened = testHandler.prefs.securityHardenedCompositionBuffer
      let originalBundle = testSession.clientBundleIdentifier
      let originalRulesJSON = testHandler.prefs.clientTraitRulesJSON
      let originalDisabledIDs = testHandler.prefs.clientManagerDisabledBuiltInRuleIDs
      let originalShortVersion = testSession.host.clientAppShortVersion
      defer {
        testHandler.prefs.securityHardenedCompositionBuffer = originalHardened
        testSession.clientBundleIdentifier = originalBundle
        testHandler.prefs.clientTraitRulesJSON = originalRulesJSON
        testHandler.prefs.clientManagerDisabledBuiltInRuleIDs = originalDisabledIDs
        testSession.host.clientAppShortVersion = originalShortVersion
        testSession.resetInputHandler(forceComposerCleanup: true)
        testSession.switchState(.ofAbortion())
        testClientProxy.clear()
      }
      testHandler.prefs.securityHardenedCompositionBuffer = false
      testHandler.prefs.clientTraitRulesJSON = ClientRuleSet(rules: []).jsonString()
      testHandler.prefs.clientManagerDisabledBuiltInRuleIDs = [
        "#BuiltinRule:ai.opencode.desktop",
      ]
      testSession.host.clientAppShortVersion = { _ in "2.6.7" }
      testSession.clientBundleIdentifier = "ai.opencode.desktop"
      InputSession.current = testSession
      testSession.resetInputHandler(forceComposerCleanup: true)
      testSession.performServerActivation()
      resetToEmptyAndClear()

      #expect(testSession.effectiveClientTraits.isEmpty)
      #expect(testSession.clientMitigationLevel == 0)
      typeSentenceOrCandidates("s")
      #expect(!testSession.isPopupCompositionBufferDesired)

      testHandler.prefs.securityHardenedCompositionBuffer = true
      testSession.refreshClientTraits()
      #expect(testSession.clientMitigationLevel >= 2)
      testSession.resetInputHandler(forceComposerCleanup: true)
      resetToEmptyAndClear()
      typeSentenceOrCandidates("s")
      #expect(testSession.isPopupCompositionBufferDesired)
    }

    @Test("OpenCode legacy workaround stops after 2.6.7")
    func openCodeVersionGate() {
      let originalHardened = testHandler.prefs.securityHardenedCompositionBuffer
      let originalBundle = testSession.clientBundleIdentifier
      let originalRulesJSON = testHandler.prefs.clientTraitRulesJSON
      let originalShortVersion = testSession.host.clientAppShortVersion
      defer {
        testHandler.prefs.securityHardenedCompositionBuffer = originalHardened
        testSession.clientBundleIdentifier = originalBundle
        testHandler.prefs.clientTraitRulesJSON = originalRulesJSON
        testSession.host.clientAppShortVersion = originalShortVersion
      }
      testHandler.prefs.securityHardenedCompositionBuffer = false
      testHandler.prefs.clientTraitRulesJSON = ClientRuleSet(rules: []).jsonString()
      testSession.host.clientAppShortVersion = { _ in nil }
      testSession.clientBundleIdentifier = "ai.opencode.desktop"
      let cases: [(version: String?, expectedRetainMarked: Bool)] = [
        ("2.6.7", true),
        ("2.6.7-beta.1", true),
        ("2.6.8", false),
        ("2.7.0", false),
        ("3.0.0", false),
        (nil, false),
      ]
      for testCase in cases {
        testSession.host.clientAppShortVersion = { _ in testCase.version }
        testSession.refreshClientTraits()
        #expect(testSession.clientMitigationLevel == 0)
        #expect(!testSession.effectiveClientTraits.forcePopupCompositionBuffer)
        #expect(
          (testSession.effectiveClientTraits.retainMarkedTextOnIntermediateCommit)
            == testCase.expectedRetainMarked,
          "version \(testCase.version ?? "nil") unexpected client trait result."
        )
      }
    }

    @Test("Built-in LINE rule forces PCB only below 26.7.0")
    func builtInLineRuleVersionGate() {
      let originalHardened = testHandler.prefs.securityHardenedCompositionBuffer
      let originalBundle = testSession.clientBundleIdentifier
      let originalRulesJSON = testHandler.prefs.clientTraitRulesJSON
      let originalDisabledIDs = testHandler.prefs.clientManagerDisabledBuiltInRuleIDs
      let originalShortVersion = testSession.host.clientAppShortVersion
      defer {
        testHandler.prefs.securityHardenedCompositionBuffer = originalHardened
        testSession.clientBundleIdentifier = originalBundle
        testHandler.prefs.clientTraitRulesJSON = originalRulesJSON
        testHandler.prefs.clientManagerDisabledBuiltInRuleIDs = originalDisabledIDs
        testSession.host.clientAppShortVersion = originalShortVersion
      }
      testHandler.prefs.securityHardenedCompositionBuffer = false
      testHandler.prefs.clientTraitRulesJSON = ClientRuleSet(rules: []).jsonString()
      testHandler.prefs.clientManagerDisabledBuiltInRuleIDs = []
      testSession.clientBundleIdentifier = "jp.naver.line.mac"
      let cases: [(version: String?, expectedPCB: Bool)] = [
        ("26.6.9", true),
        ("26.7.0", false),
        ("26.7.1", false),
        (nil, false),
      ]
      for testCase in cases {
        testSession.host.clientAppShortVersion = { _ in testCase.version }
        testSession.refreshClientTraits()
        #expect(
          (testSession.clientMitigationLevel >= 2) == testCase.expectedPCB,
          "version \(testCase.version ?? "nil") unexpected LINE compatibility result."
        )
        #expect(
          testSession.effectiveClientTraits.forcePopupCompositionBuffer == testCase.expectedPCB
        )
        #expect(!testSession.effectiveClientTraits.retainMarkedTextOnIntermediateCommit)
      }
    }

    @Test("OpenCode newer than 2.6.7 keeps clear-before-intermediate behavior")
    func newerOpenCodeDoesNotUseLegacyIntermediateWorkaround() {
      let originalHardened = testHandler.prefs.securityHardenedCompositionBuffer
      let originalBundle = testSession.clientBundleIdentifier
      let originalTracks = testClientProxy.tracksMarkedRange
      let originalShortVersion = testSession.host.clientAppShortVersion
      defer {
        testHandler.prefs.securityHardenedCompositionBuffer = originalHardened
        testSession.clientBundleIdentifier = originalBundle
        testClientProxy.tracksMarkedRange = originalTracks
        testSession.host.clientAppShortVersion = originalShortVersion
        testSession.resetInputHandler(forceComposerCleanup: true)
        testSession.switchState(.ofAbortion())
        testSession.clearRerankContext()
        testClientProxy.clear()
      }
      testHandler.prefs.securityHardenedCompositionBuffer = true
      testClientProxy.tracksMarkedRange = true
      testSession.host.clientAppShortVersion = { _ in "2.6.8" }
      testSession.clientBundleIdentifier = "ai.opencode.desktop"
      InputSession.current = testSession
      testSession.resetInputHandler(forceComposerCleanup: true)
      testSession.performServerActivation()
      resetToEmptyAndClear()

      typeSentenceOrCandidates("s")
      let markedCountBefore = testClientProxy.markedTexts.count
      testSession.commitIntermediate(text: "前綴")
      #expect(
        testClientProxy.calls.contains(.textInsertion("前綴", hasMarkedText: false)),
        "2.6.7 之後的版本不得套用舊版 OpenCode 中間遞交規避。"
      )
      #expect(testClientProxy.markedTexts.count == markedCountBefore + 1)
    }

    @Test("User rule with version range applies retain-marked trait to another Rune-like client")
    func otherRuneClientUsesUserRuleVersionRange() {
      let originalBundle = testSession.clientBundleIdentifier
      let originalRulesJSON = testHandler.prefs.clientTraitRulesJSON
      let originalShortVersion = testSession.host.clientAppShortVersion
      let originalTracks = testClientProxy.tracksMarkedRange
      let originalDiscard = testClientProxy.discardsMarkedRangeOnTextInsertion
      defer {
        testSession.clientBundleIdentifier = originalBundle
        testHandler.prefs.clientTraitRulesJSON = originalRulesJSON
        testSession.host.clientAppShortVersion = originalShortVersion
        testClientProxy.tracksMarkedRange = originalTracks
        testClientProxy.discardsMarkedRangeOnTextInsertion = originalDiscard
        testSession.resetInputHandler(forceComposerCleanup: true)
        testSession.switchState(.ofAbortion())
        testSession.clearRerankContext()
        testClientProxy.clear()
      }
      let rule = ClientTraitRule(
        bundleIdentifier: "com.example.RuneClient",
        minimumVersion: "1.0",
        maximumVersion: "2.0",
        traits: ClientTraits(retainMarkedTextOnIntermediateCommit: true)
      )
      testHandler.prefs.clientTraitRulesJSON = ClientRuleSet(rules: [rule]).jsonString()
      testSession.host.clientAppShortVersion = { _ in "1.5" }
      testClientProxy.tracksMarkedRange = true
      testClientProxy.discardsMarkedRangeOnTextInsertion = true
      testSession.clientBundleIdentifier = "com.example.RuneClient"
      InputSession.current = testSession
      testSession.resetInputHandler(forceComposerCleanup: true)
      testSession.performServerActivation()
      resetToEmptyAndClear()

      #expect(testSession.effectiveClientTraits.retainMarkedTextOnIntermediateCommit)
      typeSentenceOrCandidates("s")
      testSession.commitIntermediate(text: "前綴")
      #expect(
        testClientProxy.calls.contains(.textInsertion("前綴", hasMarkedText: true)),
        "使用者規則套用保留 marked text trait 時中間遞交亦須保留 marked text。"
      )

      testSession.host.clientAppShortVersion = { _ in "2.1" }
      testSession.refreshClientTraits()
      #expect(!testSession.effectiveClientTraits.retainMarkedTextOnIntermediateCommit)
    }

    @Test("Electron policy is resolved as a trait suite")
    func electronTraitSuiteMatchesLegacyMitigation() {
      let originalHardened = testHandler.prefs.securityHardenedCompositionBuffer
      let originalAlwaysPCB = testHandler.prefs.alwaysUsePCBWithElectronBasedClients
      let originalElectron = testSession.host.isElectronBasedApp
      let originalBundle = testSession.clientBundleIdentifier
      defer {
        testHandler.prefs.securityHardenedCompositionBuffer = originalHardened
        testHandler.prefs.alwaysUsePCBWithElectronBasedClients = originalAlwaysPCB
        testSession.host.isElectronBasedApp = originalElectron
        testSession.clientBundleIdentifier = originalBundle
        testSession.resetInputHandler(forceComposerCleanup: true)
        testSession.switchState(.ofAbortion())
        testClientProxy.clear()
      }
      testHandler.prefs.securityHardenedCompositionBuffer = false
      testHandler.prefs.alwaysUsePCBWithElectronBasedClients = true
      testSession.host.isElectronBasedApp = { _ in true }
      testSession.clientBundleIdentifier = "com.example.ElectronClient"
      InputSession.current = testSession
      testSession.isActivated = false
      testSession.resetInputHandler(forceComposerCleanup: true)
      testSession.performServerActivation()
      resetToEmptyAndClear()

      #expect(testSession.isClientElectronBased)
      #expect(testSession.effectiveClientTraits.forcePopupCompositionBuffer)
      #expect(testSession.clientMitigationLevel >= 2)

      testHandler.prefs.alwaysUsePCBWithElectronBasedClients = false
      #expect(testSession.effectiveClientTraits.isEmpty)
      #expect(!testSession.effectiveClientTraits.forcePopupCompositionBuffer)
      #expect(testSession.clientMitigationLevel == 0)
    }

    @Test("disableSegmentedThickUnderline trait controls inline marking style")
    func disableSegmentedThickUnderlineTraitControlsInlineMarkingStyle() {
      let originalBundle = testSession.clientBundleIdentifier
      let originalRulesJSON = testHandler.prefs.clientTraitRulesJSON
      let originalShortVersion = testSession.host.clientAppShortVersion
      let originalHardened = testHandler.prefs.securityHardenedCompositionBuffer
      defer {
        testSession.clientBundleIdentifier = originalBundle
        testHandler.prefs.clientTraitRulesJSON = originalRulesJSON
        testSession.host.clientAppShortVersion = originalShortVersion
        testHandler.prefs.securityHardenedCompositionBuffer = originalHardened
      }
      testHandler.prefs.securityHardenedCompositionBuffer = false
      testSession.host.clientAppShortVersion = { _ in "1.0" }
      testSession.clientBundleIdentifier = "com.example.Underline"

      testHandler.prefs.clientTraitRulesJSON = ClientRuleSet(rules: []).jsonString()
      testSession.refreshClientTraits()
      #expect(!testSession.shouldDisableSegmentedThickUnderlineForInlineDisplay())

      testHandler.prefs.clientTraitRulesJSON = ClientRuleSet(rules: [
        ClientTraitRule(
          bundleIdentifier: "com.example.Underline",
          traits: ClientTraits(disableSegmentedThickUnderline: true)
        ),
      ]).jsonString()
      testSession.refreshClientTraits()
      #expect(testSession.shouldDisableSegmentedThickUnderlineForInlineDisplay())

      testHandler.prefs.clientTraitRulesJSON = ClientRuleSet(rules: [
        ClientTraitRule(
          bundleIdentifier: "com.example.Underline",
          traits: ClientTraits(disableSegmentedThickUnderline: false)
        ),
      ]).jsonString()
      testSession.refreshClientTraits()
      #expect(!testSession.shouldDisableSegmentedThickUnderlineForInlineDisplay())

      testHandler.prefs.clientTraitRulesJSON = ClientRuleSet(rules: [
        ClientTraitRule(
          bundleIdentifier: "com.example.Underline",
          traits: ClientTraits(disableSegmentedThickUnderline: true)
        ),
      ]).jsonString()
      testSession.refreshClientTraits()
      testHandler.prefs.securityHardenedCompositionBuffer = true
      #expect(
        !testSession.shouldDisableSegmentedThickUnderlineForInlineDisplay(),
        "PCB 路徑內文僅佔位符，不進入底線替換。"
      )
    }

    @Test("Security hardening cannot be lowered by traits or user rules")
    func securityHardenedCompositionBufferIsInvariant() {
      let originalHardened = testHandler.prefs.securityHardenedCompositionBuffer
      let originalBundle = testSession.clientBundleIdentifier
      let originalRulesJSON = testHandler.prefs.clientTraitRulesJSON
      defer {
        testHandler.prefs.securityHardenedCompositionBuffer = originalHardened
        testSession.clientBundleIdentifier = originalBundle
        testHandler.prefs.clientTraitRulesJSON = originalRulesJSON
        testSession.resetInputHandler(forceComposerCleanup: true)
        testSession.switchState(.ofAbortion())
        testSession.clearRerankContext()
        testClientProxy.clear()
      }
      testHandler.prefs.securityHardenedCompositionBuffer = true
      let rule = ClientTraitRule(
        bundleIdentifier: "com.example.PlainClient",
        traits: ClientTraits(
          forcePopupCompositionBuffer: false,
          disableSegmentedThickUnderline: false
        )
      )
      testHandler.prefs.clientTraitRulesJSON = ClientRuleSet(rules: [rule]).jsonString()
      testSession.clientBundleIdentifier = "com.example.PlainClient"
      InputSession.current = testSession
      testSession.resetInputHandler(forceComposerCleanup: true)
      testSession.performServerActivation()
      resetToEmptyAndClear()

      typeSentenceOrCandidates("s")
      #expect(testSession.clientMitigationLevel == 2)
      #expect(testSession.isPopupCompositionBufferDesired)
      #expect(
        testSession.attributedStringSecured.value.string
          == IMEStateParsed(testSession.state).attributedStringPlaceholder.string,
        "安全強化開啟時，內文組字區只能有佔位符，不得顯示實際 preedit。"
      )

      testSession.clientBundleIdentifier = "org.mozilla.firefox"
      testSession.refreshClientTraits()
      #expect(testSession.effectiveClientTraits.useASCIIUnderscorePlaceholder)
      #expect(
        testSession.attributedStringSecured.value.string == "_",
        "內建 Mozilla 規則開啟時，PCB 佔位符應為 ASCII 下劃線。"
      )
    }

    @Test("P403 abort, deactivation and clear discard pending rerank context")
    func pendingRerankContextLifecycle() {
      testSession.clearRerankContext()
      testSession.commitIntermediate(text: "甲")
      testSession.switchState(IMEState.ofAbortion())
      #expect(testSession.rerankContext.isEmpty)
      testSession.commit(text: "乙")
      #expect(testSession.rerankContext == "乙")

      testSession.clearRerankContext()
      testSession.commitIntermediate(text: "丙")
      testSession.performServerDeactivation()
      #expect(testSession.rerankContext.isEmpty)
      testSession.commit(text: "丁")
      #expect(testSession.rerankContext == "丁")

      testSession.clearRerankContext()
      testSession.commitIntermediate(text: "戊")
      testSession.discardPendingRerankContext()
      testSession.commit(text: "")
      #expect(testSession.rerankContext.isEmpty)

      testSession.clearRerankContext()
      testSession.commitIntermediate(text: "己")
      testSession.commitComposition()
      testSession.commit(text: "")
      #expect(testSession.rerankContext.isEmpty)
    }

    // MARK: - 接線輔助

    /// 建立四個同讀音「ㄉㄜ˙」的組字，確保有多候選可供診斷模式辨識。
    @discardableResult
    func prepareSessionRerankFixture() throws -> Homa.Assembler {
      let grams = [
        Homa.Gram(keyArray: ["ㄉㄜ˙"], current: "的", probability: -1),
        Homa.Gram(keyArray: ["ㄉㄜ˙"], current: "得", probability: -2),
      ]
      let assembler = Homa.Assembler(gramQuerier: { _ in grams })
      for _ in 0 ..< 4 {
        try assembler.insertKey(["ㄉㄜ˙"])
      }
      assembler.assemble()
      testHandler.assembler = assembler
      testSession.switchState(testHandler.generateStateOfInputting())
      return assembler
    }

    /// 把 Session 測試環境切為注音狂打，供 idle 排程與 commit 行為測試使用。
    func enableFuriousZhuyinForRerank() {
      testHandler.prefs.cassetteEnabled = false
      testHandler.prefs.useSCPCTypingMode = false
      testHandler.prefs.furiousTypingEnabled4Pinyin = false
      testHandler.prefs.furiousTypingEnabled4Zhuyin = true
      testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = false
      testHandler.composer.ensureParser(arrange: .ofDachen)
      testSession.resetInputHandler(forceComposerCleanup: true)
    }

    @Test("P403 diagnostic rerank records the model choice without changing the sentence")
    func p403DiagnosticRerankDoesNotApply() async throws {
      let env = testEnv!
      let backend = RerankTestBackend(selectingIndex: 1)
      let runtime = LXAssembly.RerankRuntime(backendFactory: { backend }, prefs: env.prefs)
      env.host.rerankRuntime = { runtime }
      env.prefs.useExternalReranker = true
      defer {
        testSession.resetRerankScheduling()
        testSession.clearRerankContext()
        env.prefs.useExternalReranker = false
        runtime.free()
      }

      let assembler = try prepareSessionRerankFixture()
      let baseline = assembler.assembledSentence.values.joined()
      #expect((assembler.eligibleRerankCandidates()?.count ?? 0) >= 2)

      testSession.rerankScheduleAfterTriage()
      let coordinator = try #require(testSession.rerankCoordinator)
      coordinator.isDiagnosticMode = true
      #expect(coordinator.scheduledCount == 1)
      #expect(coordinator.isDiagnosticMode)
      for _ in 0 ..< 400 {
        if coordinator.completedCount == 1 { break }
        try await Task.sleep(nanoseconds: 10_000_000)
      }

      #expect(coordinator.completedCount == 1)
      #expect(coordinator.lastOutcome == .diagnosed(selected: 1))
      #expect(backend.runCount == 1)
      #expect(backend.lastContext != nil)
      #expect(assembler.assembledSentence.values.joined() == baseline)
      #expect(assembler.rerankOverlay == nil)
    }

    @Test("P403 visible rerank applies atomically to the inputting state")
    func p403VisibleRerankAppliesToInputting() async throws {
      let env = testEnv!
      let backend = RerankTestBackend(selectingIndex: 1)
      let runtime = LXAssembly.RerankRuntime(backendFactory: { backend }, prefs: env.prefs)
      env.host.rerankRuntime = { runtime }
      env.prefs.useExternalReranker = true
      defer {
        testSession.resetRerankScheduling()
        testSession.clearRerankContext()
        env.prefs.useExternalReranker = false
        runtime.free()
      }

      let assembler = try prepareSessionRerankFixture()
      let baseline = assembler.assembledSentence.values.joined()
      let candidates = try #require(assembler.eligibleRerankCandidates(limit: 16))
      let selected = candidates[1]
      testSession.rerankScheduleAfterTriage()
      let coordinator = try #require(testSession.rerankCoordinator)
      for _ in 0 ..< 400 {
        if coordinator.completedCount == 1 { break }
        try await Task.sleep(nanoseconds: 10_000_000)
      }

      #expect(coordinator.completedCount == 1)
      #expect(coordinator.lastOutcome == .applied(selected: 1))
      #expect(assembler.assembledSentence.values.joined() == selected.text)
      #expect(selected.text != baseline)
      #expect(testSession.state.type == .ofInputting)
      #expect(testSession.state.displayedText == selected.text)
      #expect(assembler.rerankOverlay != nil)
      #expect(testClientProxy.toString().isEmpty)
    }

    @Test("P403 visible rerank preserves the candidate window cursor and marker")
    func p403VisibleRerankPreservesCandidateState() async throws {
      let env = testEnv!
      let backend = RerankTestBackend(selectingIndex: 1)
      let runtime = LXAssembly.RerankRuntime(backendFactory: { backend }, prefs: env.prefs)
      env.host.rerankRuntime = { runtime }
      env.prefs.useExternalReranker = true
      defer {
        testSession.resetRerankScheduling()
        env.prefs.useExternalReranker = false
        runtime.free()
      }

      let assembler = try prepareSessionRerankFixture()
      var candidateState = testHandler.generateStateOfCandidates(dodge: false)
      candidateState.cursor = 2
      candidateState.marker = 2
      candidateState.highlightedCandidateIndex = 0
      testSession.switchState(candidateState)
      let before = testSession.state
      let oldHighlightedValue = try #require(before.candidates.first?.value)
      #expect(before.type == .ofCandidates)
      #expect((assembler.eligibleRerankCandidates()?.count ?? 0) >= 2)

      testSession.rerankScheduleAfterTriage()
      let coordinator = try #require(testSession.rerankCoordinator)
      for _ in 0 ..< 400 {
        if coordinator.completedCount == 1 { break }
        try await Task.sleep(nanoseconds: 10_000_000)
      }

      #expect(coordinator.completedCount == 1)
      #expect(coordinator.lastOutcome == .applied(selected: 1))
      #expect(testSession.state.type == .ofCandidates)
      #expect(testSession.state.cursor == before.cursor)
      #expect(testSession.state.marker == before.marker)
      #expect(testSession.state.displayedText == assembler.assembledSentence.values.joined())
      #expect(assembler.rerankOverlay != nil)
      #expect(testSession.state.candidates.map(\.value).contains(oldHighlightedValue))
      #expect(
        testSession.state.candidates[testSession.state.highlightedCandidateIndex ?? 0]
          .value == oldHighlightedValue
      )
    }

    @Test("P403 visible apply failure rolls the session and assembler back together")
    func p403VisibleRerankFailureRollsBack() async throws {
      let env = testEnv!
      let backend = RerankTestBackend(selectingIndex: 1)
      let runtime = LXAssembly.RerankRuntime(backendFactory: { backend }, prefs: env.prefs)
      env.host.rerankRuntime = { runtime }
      env.prefs.useExternalReranker = true
      defer {
        testSession.resetRerankScheduling()
        env.prefs.useExternalReranker = false
        runtime.free()
      }

      let assembler = try prepareSessionRerankFixture()
      let baseline = assembler.assembledSentence.values.joined()
      testSession.rerankScheduleAfterTriage()
      let coordinator = try #require(testSession.rerankCoordinator)
      coordinator.visibleApplyHandler = { computation, assembler, generation, client in
        runtime.apply(
          computation,
          to: assembler,
          expectedGeneration: generation,
          clientBundleIdentifier: client,
          precommit: { _, _ in throw Homa.RerankApplyError.ineligiblePath }
        )
      }
      for _ in 0 ..< 400 {
        if coordinator.completedCount == 1 { break }
        try await Task.sleep(nanoseconds: 10_000_000)
      }

      #expect(coordinator.completedCount == 1)
      #expect(coordinator.lastOutcome == .failed(.rejected))
      #expect(assembler.assembledSentence.values.joined() == baseline)
      #expect(assembler.rerankOverlay == nil)
      #expect(testSession.state.type == .ofInputting)
      #expect(testSession.state.displayedText == baseline)
    }

    @Test("P403 stale rerank never replaces later edits")
    func p403StaleRerankDoesNotApply() async throws {
      let env = testEnv!
      let gate = DispatchSemaphore(value: 0)
      let backend = RerankTestBackend(selectingIndex: 1, runGate: gate)
      let runtime = LXAssembly.RerankRuntime(backendFactory: { backend }, prefs: env.prefs)
      env.host.rerankRuntime = { runtime }
      env.prefs.useExternalReranker = true
      defer {
        gate.signal()
        testSession.resetRerankScheduling()
        env.prefs.useExternalReranker = false
        runtime.free()
      }

      let assembler = try prepareSessionRerankFixture()
      testSession.rerankScheduleAfterTriage()
      let coordinator = try #require(testSession.rerankCoordinator)
      for _ in 0 ..< 400 {
        if backend.runCount == 1 { break }
        try await Task.sleep(nanoseconds: 10_000_000)
      }
      #expect(backend.runCount == 1)
      #expect(coordinator.hasInFlightJob)

      try assembler.insertKey(["ㄉㄜ˙"])
      assembler.assemble()
      testSession.switchState(testHandler.generateStateOfInputting())
      let edited = assembler.assembledSentence.values.joined()
      gate.signal()
      for _ in 0 ..< 400 {
        if !coordinator.hasInFlightJob { break }
        try await Task.sleep(nanoseconds: 10_000_000)
      }

      #expect(!coordinator.hasInFlightJob)
      #expect(coordinator.lastOutcome == nil)
      #expect(coordinator.staleDropCount == 1)
      #expect(assembler.assembledSentence.values.joined() == edited)
      #expect(assembler.rerankOverlay == nil)
      #expect(testSession.state.displayedText == edited)
    }

    @Test("P403 furious rerank waits for idle and still applies main assembler")
    func p403FuriousRerankWaitsForIdle() async throws {
      let env = testEnv!
      let backend = RerankTestBackend(selectingIndex: 1)
      let runtime = LXAssembly.RerankRuntime(backendFactory: { backend }, prefs: env.prefs)
      env.host.rerankRuntime = { runtime }
      env.prefs.useExternalReranker = true
      defer {
        testSession.resetRerankScheduling()
        testSession.clearRerankContext()
        env.prefs.useExternalReranker = false
        testHandler.prefs.furiousTypingEnabled4Zhuyin = false
        testHandler.prefs.furiousTypingEnabled4Pinyin = false
        testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = true
        runtime.free()
      }
      enableFuriousZhuyinForRerank()

      let assembler = try prepareSessionRerankFixture()
      let candidates = try #require(assembler.eligibleRerankCandidates(limit: 16))
      #expect(candidates.count >= 2)
      #expect(candidates[1].text != assembler.assembledSentence.values.joined())
      #expect(testHandler.isFuriousCopilotEligible)

      testSession.rerankScheduleAfterTriage()
      let coordinator = try #require(testSession.rerankCoordinator)
      #expect(coordinator.scheduledCount == 1)
      #expect(backend.runCount == 0)
      #expect(!coordinator.hasInFlightJob)
      for _ in 0 ..< 1_000 {
        if coordinator.completedCount >= 1 { break }
        try await Task.sleep(nanoseconds: 10_000_000)
      }

      #expect(coordinator.completedCount == 1)
      #expect(backend.runCount == 1)
      #expect(coordinator.lastOutcome == .applied(selected: 1))
      #expect(assembler.assembledSentence.values.joined() == candidates[1].text)
      #expect(testSession.state.displayedText == candidates[1].text)
    }

    @Test("P403 furious preserved append reschedules idle rerank on the new generation")
    func p403FuriousPreservedAppendReschedules() async throws {
      let env = testEnv!
      let backend = RerankTestBackend(selectingIndex: 1)
      let runtime = LXAssembly.RerankRuntime(backendFactory: { backend }, prefs: env.prefs)
      env.host.rerankRuntime = { runtime }
      env.prefs.useExternalReranker = true
      defer {
        testSession.resetRerankScheduling()
        testSession.clearRerankContext()
        env.prefs.useExternalReranker = false
        testHandler.prefs.furiousTypingEnabled4Zhuyin = false
        testHandler.prefs.furiousTypingEnabled4Pinyin = false
        testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = true
        runtime.free()
      }
      enableFuriousZhuyinForRerank()

      let assembler = try prepareSessionRerankFixture()
      testSession.rerankScheduleAfterTriage()
      let coordinator = try #require(testSession.rerankCoordinator)
      for _ in 0 ..< 300 {
        if coordinator.completedCount == 1 { break }
        try await Task.sleep(nanoseconds: 10_000_000)
      }
      #expect(coordinator.completedCount == 1)
      #expect(backend.runCount == 1)
      let firstGeneration = assembler.rerankGeneration
      #expect(coordinator.lastEvaluatedGeneration == firstGeneration)

      try assembler.insertKeyPreservingRerankOverlay("ㄉㄜ˙")
      #expect(assembler.rerankOverlay != nil)
      #expect(assembler.rerankGeneration != firstGeneration)
      testSession.switchState(testHandler.generateStateOfInputting())
      testSession.rerankScheduleAfterTriage()
      #expect(coordinator.scheduledCount == 2)
      for _ in 0 ..< 300 {
        if coordinator.completedCount == 2 { break }
        try await Task.sleep(nanoseconds: 10_000_000)
      }
      #expect(coordinator.completedCount == 2)
      #expect(backend.runCount == 2)
      #expect(coordinator.lastEvaluatedGeneration == assembler.rerankGeneration)
    }

    @Test("P403 furious preserved append keeps the DOTF overlay when baseline wins idle rerank")
    func p403FuriousPreservedAppendKeepsOverlayOnBaseline() async throws {
      let env = testEnv!
      let backend = RerankTestBackend(selectingIndices: [1, 0])
      let runtime = LXAssembly.RerankRuntime(backendFactory: { backend }, prefs: env.prefs)
      env.host.rerankRuntime = { runtime }
      env.prefs.useExternalReranker = true
      defer {
        testSession.resetRerankScheduling()
        testSession.clearRerankContext()
        env.prefs.useExternalReranker = false
        testHandler.prefs.furiousTypingEnabled4Zhuyin = false
        testHandler.prefs.furiousTypingEnabled4Pinyin = false
        testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = true
        runtime.free()
      }
      enableFuriousZhuyinForRerank()

      let assembler = try prepareSessionRerankFixture()
      testSession.rerankScheduleAfterTriage()
      let coordinator = try #require(testSession.rerankCoordinator)
      for _ in 0 ..< 300 {
        if coordinator.completedCount == 1 { break }
        try await Task.sleep(nanoseconds: 10_000_000)
      }
      #expect(coordinator.completedCount == 1)
      #expect(backend.runCount == 1)
      #expect(coordinator.lastOutcome == .applied(selected: 1))
      let firstOverlay = try #require(assembler.rerankOverlay)
      let firstGeneration = assembler.rerankGeneration
      #expect(testSession.state.displayedText == firstOverlay.text)

      try assembler.insertKeyPreservingRerankOverlay("ㄉㄜ˙")
      testSession.switchState(testHandler.generateStateOfInputting())
      let extendedOverlay = try #require(assembler.rerankOverlay)
      let extendedText = assembler.assembledSentence.values.joined()
      let baselineText = try #require(assembler.nBest(limit: 1).first?.text)
      #expect(extendedOverlay.text == extendedText)
      #expect(extendedText != baselineText)
      #expect(assembler.rerankGeneration != firstGeneration)

      testSession.rerankScheduleAfterTriage()
      #expect(coordinator.scheduledCount == 2)
      for _ in 0 ..< 300 {
        if coordinator.completedCount == 2 { break }
        try await Task.sleep(nanoseconds: 10_000_000)
      }
      #expect(coordinator.completedCount == 2)
      #expect(backend.runCount == 2)
      #expect(coordinator.lastOutcome == .applied(selected: 0))
      #expect(assembler.isRerankOverlayActive)
      #expect(assembler.rerankOverlay?.text == extendedText)
      #expect(assembler.assembledSentence.values.joined() == extendedText)
      #expect(testSession.state.displayedText == extendedText)
      #expect(testSession.state.displayedText != baselineText)
    }

    @Test("P415 furious pending front reading defers idle rerank until resolved")
    func p415FuriousPendingReadingDefersIdleRerank() async throws {
      let env = testEnv!
      let backend = RerankTestBackend(selectingIndex: 1)
      let runtime = LXAssembly.RerankRuntime(backendFactory: { backend }, prefs: env.prefs)
      env.host.rerankRuntime = { runtime }
      env.prefs.useExternalReranker = true
      defer {
        testSession.resetRerankScheduling()
        testSession.clearRerankContext()
        env.prefs.useExternalReranker = false
        testHandler.prefs.furiousTypingEnabled4Zhuyin = false
        testHandler.prefs.furiousTypingEnabled4Pinyin = false
        testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = true
        runtime.free()
      }
      enableFuriousZhuyinForRerank()

      let assembler = try prepareSessionRerankFixture()
      testHandler.composer.receiveKey(fromString: "e") // ㄍ：未完成之前方讀音
      #expect(testHandler.hasFuriousFrontPending)
      testSession.switchState(testHandler.generateStateOfInputting())

      testSession.rerankScheduleAfterTriage()
      #expect(testSession.rerankCoordinator == nil)
      #expect(backend.runCount == 0)

      testHandler.composer.clear()
      try assembler.insertKeyPreservingRerankOverlay("ㄉㄜ˙")
      #expect(!testHandler.hasFuriousFrontPending)
      testSession.switchState(testHandler.generateStateOfInputting())
      testSession.rerankScheduleAfterTriage()
      let coordinator = try #require(testSession.rerankCoordinator)
      #expect(coordinator.scheduledCount == 1)
      for _ in 0 ..< 400 {
        if coordinator.completedCount == 1 { break }
        try await Task.sleep(nanoseconds: 10_000_000)
      }
      #expect(coordinator.completedCount == 1)
      #expect(coordinator.lastOutcome == .applied(selected: 1))
      #expect(assembler.rerankOverlay != nil)
    }

    @Test("P415 furious pending front reading cancels stale in-flight rerank")
    func p415FuriousPendingReadingCancelsInFlightRerank() async throws {
      let env = testEnv!
      let gate = DispatchSemaphore(value: 0)
      let backend = RerankTestBackend(selectingIndex: 1, runGate: gate)
      let runtime = LXAssembly.RerankRuntime(backendFactory: { backend }, prefs: env.prefs)
      env.host.rerankRuntime = { runtime }
      env.prefs.useExternalReranker = true
      defer {
        gate.signal()
        testSession.resetRerankScheduling()
        testSession.clearRerankContext()
        env.prefs.useExternalReranker = false
        testHandler.prefs.furiousTypingEnabled4Zhuyin = false
        testHandler.prefs.furiousTypingEnabled4Pinyin = false
        testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = true
        runtime.free()
      }
      enableFuriousZhuyinForRerank()

      let assembler = try prepareSessionRerankFixture()
      testSession.rerankScheduleAfterTriage()
      let coordinator = try #require(testSession.rerankCoordinator)
      for _ in 0 ..< 400 {
        if backend.runCount == 1 { break }
        try await Task.sleep(nanoseconds: 10_000_000)
      }
      #expect(backend.runCount == 1)
      #expect(coordinator.hasInFlightJob)

      let scheduledCountBefore = coordinator.scheduledCount
      testHandler.composer.receiveKey(fromString: "e")
      #expect(testHandler.hasFuriousFrontPending)
      testSession.switchState(testHandler.generateStateOfInputting())
      testSession.rerankScheduleAfterTriage()
      #expect(coordinator.scheduledCount == scheduledCountBefore)

      gate.signal()
      for _ in 0 ..< 400 {
        if !coordinator.hasInFlightJob { break }
        try await Task.sleep(nanoseconds: 10_000_000)
      }
      #expect(!coordinator.hasInFlightJob)
      #expect(coordinator.lastOutcome == nil)
      #expect(coordinator.staleDropCount == 1)
      #expect(assembler.rerankOverlay == nil)
    }

    @Test("P415 furious pending reading blocks in-flight apply even without a cancel")
    func p415FuriousPendingReadingBlocksInFlightApplyAtGate() async throws {
      let env = testEnv!
      let gate = DispatchSemaphore(value: 0)
      let backend = RerankTestBackend(selectingIndex: 1, runGate: gate)
      let runtime = LXAssembly.RerankRuntime(backendFactory: { backend }, prefs: env.prefs)
      env.host.rerankRuntime = { runtime }
      env.prefs.useExternalReranker = true
      defer {
        gate.signal()
        testSession.resetRerankScheduling()
        testSession.clearRerankContext()
        env.prefs.useExternalReranker = false
        testHandler.prefs.furiousTypingEnabled4Zhuyin = false
        testHandler.prefs.furiousTypingEnabled4Pinyin = false
        testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = true
        runtime.free()
      }
      enableFuriousZhuyinForRerank()

      let assembler = try prepareSessionRerankFixture()
      testSession.rerankScheduleAfterTriage()
      let coordinator = try #require(testSession.rerankCoordinator)
      for _ in 0 ..< 400 {
        if backend.runCount == 1 { break }
        try await Task.sleep(nanoseconds: 10_000_000)
      }
      #expect(backend.runCount == 1)
      #expect(coordinator.hasInFlightJob)

      // 模擬漏掉排程取消的分支：前方讀音直接出現在注拼槽，世代不變。
      testHandler.composer.receiveKey(fromString: "e")
      #expect(testHandler.hasFuriousFrontPending)
      let generationAtStart = assembler.rerankGeneration

      gate.signal()
      for _ in 0 ..< 400 {
        if !coordinator.hasInFlightJob { break }
        try await Task.sleep(nanoseconds: 10_000_000)
      }
      #expect(!coordinator.hasInFlightJob)
      #expect(coordinator.lastOutcome == nil)
      #expect(coordinator.staleDropCount == 1)
      #expect(assembler.rerankGeneration == generationAtStart)
      #expect(assembler.rerankOverlay == nil)
    }

    @Test("P415 candidate highlight preview preserves the active rerank overlay and generation")
    func p415CandidatePreviewPreservesOverlayGeneration() async throws {
      let env = testEnv!
      let backend = RerankTestBackend(selectingIndex: 1)
      let runtime = LXAssembly.RerankRuntime(backendFactory: { backend }, prefs: env.prefs)
      env.host.rerankRuntime = { runtime }
      env.prefs.useExternalReranker = true
      let savedConsolidate = testHandler.prefs.consolidateContextOnCandidateSelection
      testHandler.prefs.consolidateContextOnCandidateSelection = false
      defer {
        testHandler.prefs.consolidateContextOnCandidateSelection = savedConsolidate
        testSession.resetRerankScheduling()
        env.prefs.useExternalReranker = false
        runtime.free()
      }

      let assembler = try prepareSessionRerankFixture()
      var candidateState = testHandler.generateStateOfCandidates(dodge: false)
      candidateState.highlightedCandidateIndex = 0
      testSession.switchState(candidateState)
      #expect(testSession.state.candidates.count >= 2)
      testSession.rerankScheduleAfterTriage()
      let coordinator = try #require(testSession.rerankCoordinator)
      for _ in 0 ..< 400 {
        if coordinator.completedCount == 1 { break }
        try await Task.sleep(nanoseconds: 10_000_000)
      }
      #expect(coordinator.completedCount == 1)
      let generationBeforePreview = assembler.rerankGeneration
      let overlayBeforePreview = try #require(assembler.rerankOverlay)

      testSession.candidatePairHighlightChanged(at: 1)

      #expect(assembler.rerankGeneration == generationBeforePreview)
      #expect(assembler.isRerankOverlayActive)
      #expect(assembler.rerankOverlay?.text == overlayBeforePreview.text)
      #expect(assembler.assembledSentence.values.joined() == overlayBeforePreview.text)
    }

    @Test("P403 furious commit commits visible text without waiting for rerank")
    func p403FuriousCommitUsesVisibleTextOnly() async throws {
      let env = testEnv!
      let gate = DispatchSemaphore(value: 0)
      let backend = RerankTestBackend(selectingIndex: 1, runGate: gate)
      let runtime = LXAssembly.RerankRuntime(backendFactory: { backend }, prefs: env.prefs)
      env.host.rerankRuntime = { runtime }
      env.prefs.useExternalReranker = true
      defer {
        gate.signal()
        testSession.resetRerankScheduling()
        testSession.clearRerankContext()
        env.prefs.useExternalReranker = false
        testHandler.prefs.furiousTypingEnabled4Zhuyin = false
        testHandler.prefs.furiousTypingEnabled4Pinyin = false
        testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = true
        runtime.free()
      }
      enableFuriousZhuyinForRerank()

      let assembler = try prepareSessionRerankFixture()
      let baseline = assembler.assembledSentence.values.joined()
      let candidates = try #require(assembler.eligibleRerankCandidates(limit: 16))
      #expect(candidates[1].text != baseline)
      #expect(testHandler.isFuriousCopilotEligible)

      testSession.rerankScheduleAfterTriage()
      let coordinator = try #require(testSession.rerankCoordinator)
      for _ in 0 ..< 120 {
        if backend.runCount == 1 { break }
        try await Task.sleep(nanoseconds: 10_000_000)
      }
      #expect(backend.runCount == 1)
      #expect(coordinator.hasInFlightJob)

      let start = Date()
      press(.dataEnterReturn)
      let elapsed = Date().timeIntervalSince(start)
      #expect(elapsed < 0.1, "Furious commit must not wait for rerank; elapsed = \(elapsed)")
      #expect(testClientProxy.toString() == baseline)
      #expect(testSession.state.type == .ofEmpty)
      #expect(assembler.rerankOverlay == nil)

      gate.signal()
      try await Task.sleep(nanoseconds: 80_000_000)
      #expect(coordinator.lastOutcome == nil)
      #expect(assembler.rerankOverlay == nil)
      #expect(testClientProxy.toString() == baseline)
    }

    @Test("P403 furious commit commits the already-visible rerank result")
    func p403FuriousCommitCommitsVisibleOverlay() async throws {
      let env = testEnv!
      let backend = RerankTestBackend(selectingIndex: 1)
      let runtime = LXAssembly.RerankRuntime(backendFactory: { backend }, prefs: env.prefs)
      env.host.rerankRuntime = { runtime }
      env.prefs.useExternalReranker = true
      defer {
        testSession.resetRerankScheduling()
        testSession.clearRerankContext()
        env.prefs.useExternalReranker = false
        testHandler.prefs.furiousTypingEnabled4Zhuyin = false
        testHandler.prefs.furiousTypingEnabled4Pinyin = false
        testHandler.prefs.fetchSuggestionsFromPerceptionOverrideModel = true
        runtime.free()
      }
      enableFuriousZhuyinForRerank()

      let assembler = try prepareSessionRerankFixture()
      let candidates = try #require(assembler.eligibleRerankCandidates(limit: 16))
      testSession.rerankScheduleAfterTriage()
      let coordinator = try #require(testSession.rerankCoordinator)
      for _ in 0 ..< 300 {
        if coordinator.completedCount == 1 { break }
        try await Task.sleep(nanoseconds: 10_000_000)
      }
      #expect(coordinator.completedCount == 1)
      #expect(coordinator.lastOutcome == .applied(selected: 1))
      #expect(testSession.state.displayedText == candidates[1].text)

      press(.dataEnterReturn)
      #expect(testClientProxy.toString() == candidates[1].text)
      #expect(testSession.state.type == .ofEmpty)
    }

    @Test("P403 closed, per-app and Secure Input gates never schedule or read context")
    func p403HardGatesBlockScheduling() throws {
      let env = testEnv!
      let backend = RerankTestBackend(selectingIndex: 1)
      let runtime = LXAssembly.RerankRuntime(backendFactory: { backend }, prefs: env.prefs)
      env.host.rerankRuntime = { runtime }
      defer {
        testSession.resetRerankScheduling()
        testSession.isSecureEventInputEnabledProvider = { false }
        env.prefs.useExternalReranker = false
        env.prefs.externalRerankerDisabledClients = []
        runtime.free()
      }

      _ = try prepareSessionRerankFixture()
      testClientProxy.clientContextText = "客體前文"
      testClientProxy.markedRangeStorage = NSRange(location: 4, length: 0)

      env.prefs.useExternalReranker = false
      testSession.rerankScheduleAfterTriage()
      #expect(testSession.rerankCoordinator == nil)
      #expect(testClientProxy.contextQueryCount == 0)

      env.prefs.useExternalReranker = true
      env.prefs.externalRerankerDisabledClients = [testSession.clientBundleIdentifier]
      testSession.rerankScheduleAfterTriage()
      #expect(testSession.rerankCoordinator == nil)

      env.prefs.externalRerankerDisabledClients = []
      testSession.isSecureEventInputEnabledProvider = { true }
      testSession.rerankScheduleAfterTriage()
      #expect(testSession.rerankCoordinator == nil)
      #expect(testClientProxy.contextQueryCount == 0)

      testSession.isSecureEventInputEnabledProvider = { false }
      testSession.rerankScheduleAfterTriage()
      #expect(testSession.rerankCoordinator != nil)
      #expect(testSession.rerankCoordinator?.scheduledCount == 1)
    }

    @Test("P403/P423 Chinese mode behavior gates rerank scheduling")
    func p403ChineseModeLimitGatesRerank() throws {
      let env = testEnv!
      let backend = RerankTestBackend(selectingIndex: 1)
      let runtime = LXAssembly.RerankRuntime(backendFactory: { backend }, prefs: env.prefs)
      env.host.rerankRuntime = { runtime }
      env.prefs.useExternalReranker = true
      defer {
        testSession.resetRerankScheduling()
        testSession.rerankCoordinator = nil
        env.prefs.useExternalReranker = false
        env.prefs.externalRerankerChineseModeBehavior = 0
        testSession.inputMode = .imeModeCHT
        runtime.free()
      }
      let cases: [(Int, Shared.InputMode, Bool)] = [
        (2, .imeModeCHS, true),
        (2, .imeModeCHT, false),
        (0, .imeModeCHS, true),
        (0, .imeModeCHT, true),
        (1, .imeModeCHS, false),
        (1, .imeModeCHT, true),
        (3, .imeModeCHS, true),
        (3, .imeModeCHT, true),
        (4, .imeModeCHS, true),
        (4, .imeModeCHT, true),
      ]
      for (limit, mode, allowed) in cases {
        env.prefs.externalRerankerChineseModeBehavior = limit
        if testSession.inputMode != mode {
          testSession.inputMode = mode
        }
        _ = try prepareSessionRerankFixture()
        testSession.rerankCoordinator = nil
        testSession.rerankScheduleAfterTriage()
        let label = "limit=\(limit), mode=\(mode.rawValue)"
        if allowed {
          #expect(testSession.rerankCoordinator != nil, "\(label) 應允許排程")
          #expect(testSession.rerankCoordinator?.scheduledCount == 1, "\(label) 應排程一次")
        } else {
          #expect(testSession.rerankCoordinator == nil, "\(label) 不應排程")
        }
      }
    }

    @Test("P403 active rerank overlay blocks rescheduling")
    func p403ActiveOverlayBlocksRescheduling() throws {
      let env = testEnv!
      let backend = RerankTestBackend(selectingIndex: 1)
      let runtime = LXAssembly.RerankRuntime(backendFactory: { backend }, prefs: env.prefs)
      env.host.rerankRuntime = { runtime }
      env.prefs.useExternalReranker = true
      defer {
        testSession.resetRerankScheduling()
        env.prefs.useExternalReranker = false
        runtime.free()
      }

      let assembler = try prepareSessionRerankFixture()
      let paths = try #require(assembler.eligibleRerankCandidates(limit: 16))
      let target = try #require(paths.dropFirst().first)
      try assembler.apply(path: target, generation: assembler.rerankGeneration)

      testSession.rerankScheduleAfterTriage()
      #expect(testSession.rerankCoordinator == nil)

      assembler.invalidateRerankOverlay()
      testSession.rerankScheduleAfterTriage()
      let coordinator = try #require(testSession.rerankCoordinator)
      #expect(coordinator.scheduledCount == 1)
    }

    @Test("P403 punctuation insertion keeps the applied overlay")
    func p403PunctuationKeepsOverlay() throws {
      let assembler = try prepareSessionRerankFixture()
      let paths = try #require(assembler.eligibleRerankCandidates(limit: 16))
      let target = try #require(paths.dropFirst().first)
      try assembler.apply(path: target, generation: assembler.rerankGeneration)
      testSession.switchState(testHandler.generateStateOfInputting())
      let previousText = testSession.state.displayedText
      let previousKeyCount = assembler.keys.count
      let savedSCPC = testHandler.prefs.useSCPCTypingMode
      let savedHalfWidthPunctuation = testHandler.prefs.halfWidthPunctuationEnabled
      testHandler.prefs.useSCPCTypingMode = false
      testHandler.prefs.halfWidthPunctuationEnabled = false
      defer {
        testHandler.prefs.useSCPCTypingMode = savedSCPC
        testHandler.prefs.halfWidthPunctuationEnabled = savedHalfWidthPunctuation
      }

      let shiftCommaEvent = KBEvent.KeyEventData(
        type: .keyDown,
        flags: .shift,
        chars: "<",
        charsSansModifiers: ",",
        keyCode: mapKeyCodesANSIForTests[","] ?? 43
      )
      _ = press(shiftCommaEvent)

      #expect(assembler.keys.count == previousKeyCount + 1)
      #expect(assembler.isRerankOverlayActive)
      #expect(assembler.assembledSentence.values.joined().count == previousText.count + 1)
      #expect(testSession.state.displayedText == assembler.assembledSentence.values.joined())
    }

    @Test("P403 SCPC punctuation keeps the applied overlay")
    func p403SCPCPunctuationKeepsOverlay() throws {
      let assembler = try prepareSessionRerankFixture()
      let paths = try #require(assembler.eligibleRerankCandidates(limit: 16))
      let target = try #require(paths.dropFirst().first)
      try assembler.apply(path: target, generation: assembler.rerankGeneration)
      testSession.switchState(testHandler.generateStateOfInputting())
      let previousKeyCount = assembler.keys.count
      let savedSCPC = testHandler.prefs.useSCPCTypingMode
      let savedHalfWidthPunctuation = testHandler.prefs.halfWidthPunctuationEnabled
      testHandler.prefs.useSCPCTypingMode = true
      testHandler.prefs.halfWidthPunctuationEnabled = false
      defer {
        testHandler.prefs.useSCPCTypingMode = savedSCPC
        testHandler.prefs.halfWidthPunctuationEnabled = savedHalfWidthPunctuation
      }

      let shiftCommaEvent = KBEvent.KeyEventData(
        type: .keyDown,
        flags: .shift,
        chars: "<",
        charsSansModifiers: ",",
        keyCode: mapKeyCodesANSIForTests[","] ?? 43
      )
      _ = press(shiftCommaEvent)

      #expect(assembler.keys.count == previousKeyCount + 1)
      #expect(testSession.state.type == .ofCandidates)
      #expect(testSession.state.candidates.count >= 2)
      #expect(assembler.isRerankOverlayActive)
    }

    @Test("P403 clean Enter waits at most the commit barrier and commits fail-open")
    func p403EnterBarrierIsBounded() async throws {
      let env = testEnv!
      let gate = DispatchSemaphore(value: 0)
      let backend = RerankTestBackend(selectingIndex: 1, runGate: gate)
      let runtime = LXAssembly.RerankRuntime(backendFactory: { backend }, prefs: env.prefs)
      env.host.rerankRuntime = { runtime }
      env.prefs.useExternalReranker = true
      defer {
        gate.signal()
        testSession.resetRerankScheduling()
        env.prefs.useExternalReranker = false
        runtime.free()
      }

      let assembler = try prepareSessionRerankFixture()
      let baseline = assembler.assembledSentence.values.joined()
      testSession.rerankScheduleAfterTriage()
      let coordinator = try #require(testSession.rerankCoordinator)
      for _ in 0 ..< 100 {
        if backend.runCount == 1 { break }
        try await Task.sleep(nanoseconds: 5_000_000)
      }
      #expect(backend.runCount == 1)
      #expect(coordinator.hasInFlightJob)

      let start = Date()
      press(.dataEnterReturn)
      let elapsed = Date().timeIntervalSince(start)
      #expect(elapsed < 0.5, "Enter barrier must stay bounded; elapsed = \(elapsed)")
      #expect(testClientProxy.toString() == baseline)
      #expect(testSession.state.type == .ofEmpty)
      #expect(coordinator.lastOutcome == nil)

      gate.signal()
      try await Task.sleep(nanoseconds: 80_000_000)
      #expect(coordinator.lastOutcome == nil)
      #expect(assembler.rerankOverlay == nil)
    }

    @Test("P403 client context is preferred and PCB overflow uses the self-recorded buffer")
    func p403RerankContextSelection() {
      testSession.clearRerankContext()
      defer {
        testSession.clearRerankContext()
        testSession.discardPendingRerankContext()
        testClientProxy.clientContextText = nil
        testClientProxy.markedRangeStorage = NSRange(location: NSNotFound, length: 0)
      }

      testClientProxy.clientContextText = "客體前文"
      testClientProxy.markedRangeStorage = NSRange(location: 4, length: 0)
      #expect(testSession.rerankContextForScheduling() == "客體前文")

      testSession.commitIntermediate(text: "溢出片段")
      testClientProxy.clientContextText = "客體前文溢出片段"
      #expect(testSession.rerankContextForScheduling() == "")
      testSession.commit(text: "最終")
      #expect(testSession.rerankContextForScheduling() == "客體前文")

      testClientProxy.clientContextText = nil
      testClientProxy.markedRangeStorage = NSRange(location: 4, length: 0)
      #expect(testSession.rerankContextForScheduling() == "溢出片段最終")
    }

    @Test("P403 rerank context keeps punctuation and newlines intact")
    func p403ContextKeepsPunctuationAndNewline() {
      testSession.clearRerankContext()
      defer {
        testSession.clearRerankContext()
        testClientProxy.clientContextText = nil
        testClientProxy.markedRangeStorage = NSRange(location: NSNotFound, length: 0)
      }

      let punctuated = "舊句。新句，尾巴"
      testClientProxy.clientContextText = punctuated
      testClientProxy.markedRangeStorage = NSRange(
        location: (punctuated as NSString).length,
        length: 0
      )
      #expect(testSession.rerankContextForScheduling() == punctuated)

      let multiline = "上一行\n第二行"
      testClientProxy.clientContextText = multiline
      testClientProxy.markedRangeStorage = NSRange(
        location: (multiline as NSString).length,
        length: 0
      )
      #expect(testSession.rerankContextForScheduling() == multiline)

      testClientProxy.clientContextText = nil
      testClientProxy.markedRangeStorage = NSRange(location: NSNotFound, length: 0)
      testSession.clearRerankContext()
      testSession.appendRerankContext("甲、乙")
      #expect(testSession.rerankContextForScheduling() == "甲、乙")
    }

    @Test("P403 single-key segments never schedule DOTF")
    func p403SingleKeySkipsScheduling() throws {
      let env = testEnv!
      let backend = RerankTestBackend(selectingIndex: 1)
      let runtime = LXAssembly.RerankRuntime(backendFactory: { backend }, prefs: env.prefs)
      env.host.rerankRuntime = { runtime }
      env.prefs.useExternalReranker = true
      defer {
        testSession.resetRerankScheduling()
        testSession.clearRerankContext()
        env.prefs.useExternalReranker = false
        runtime.free()
      }

      let gramsByReading: [String: [Homa.Gram]] = [
        "ㄅㄚ˙": [
          Homa.Gram(keyArray: ["ㄅㄚ˙"], current: "吧", probability: -1),
          Homa.Gram(keyArray: ["ㄅㄚ˙"], current: "八", probability: -5),
        ],
        "_punct_。": [
          Homa.Gram(keyArray: ["_punct_。"], current: "。", probability: -1),
          Homa.Gram(keyArray: ["_punct_。"], current: "、", probability: -1),
        ],
      ]
      for (keys, expected) in [(["ㄅㄚ˙"], "吧"), (["ㄅㄚ˙", "_punct_。"], "吧。")] {
        let assembler = Homa.Assembler(gramQuerier: { keyArray in
          guard keyArray.count == 1 else { return [] }
          for value in keyArray[0].allValues {
            if let grams = gramsByReading[value] { return grams }
          }
          return []
        })
        try keys.forEach { try assembler.insertKey($0) }
        assembler.assemble()
        testHandler.assembler = assembler
        testSession.switchState(testHandler.generateStateOfInputting())
        #expect(assembler.assembledSentence.values.joined() == expected)
        #expect(assembler.rerankSegments().isEmpty)

        testSession.rerankScheduleAfterTriage()
        #expect(testSession.rerankCoordinator == nil)
        #expect(backend.runCount == 0)
        #expect(testClientProxy.contextQueryCount == 0)
        #expect(assembler.assembledSentence.values.joined() == expected)
        #expect(assembler.rerankOverlay == nil)
      }
    }

    @Test("P403 SCPC and cassette modes never schedule DOTF")
    func p403SCPCAndCassetteSkipScheduling() throws {
      let env = testEnv!
      let backend = RerankTestBackend(selectingIndex: 1)
      let runtime = LXAssembly.RerankRuntime(backendFactory: { backend }, prefs: env.prefs)
      env.host.rerankRuntime = { runtime }
      env.prefs.useExternalReranker = true
      defer {
        testSession.resetRerankScheduling()
        testSession.clearRerankContext()
        env.prefs.useExternalReranker = false
        env.prefs.useSCPCTypingMode = false
        env.prefs.cassetteEnabled = false
        runtime.free()
      }

      for mode in ["scpc", "cassette"] {
        env.prefs.useSCPCTypingMode = false
        env.prefs.cassetteEnabled = false
        if mode == "scpc" {
          env.prefs.useSCPCTypingMode = true
        } else {
          env.prefs.cassetteEnabled = true
        }
        let assembler = try prepareSessionRerankFixture()
        testSession.rerankScheduleAfterTriage()
        #expect(testSession.rerankCoordinator == nil, "mode = \(mode)")
        #expect(backend.runCount == 0, "mode = \(mode)")
        #expect(testClientProxy.contextQueryCount == 0, "mode = \(mode)")
        #expect(assembler.rerankOverlay == nil, "mode = \(mode)")
      }
    }

    @Test("P403 multi-sentence composition reranks every language segment")
    func p403MultiSentenceRerankAppliesBothSegments() async throws {
      let env = testEnv!
      let backend = RerankTestBackend(selectingIndex: 1)
      let runtime = LXAssembly.RerankRuntime(backendFactory: { backend }, prefs: env.prefs)
      env.host.rerankRuntime = { runtime }
      env.prefs.useExternalReranker = true
      defer {
        testSession.resetRerankScheduling()
        testSession.clearRerankContext()
        env.prefs.useExternalReranker = false
        runtime.free()
      }

      let gramsByReading: [String: [Homa.Gram]] = [
        "ㄋㄧˇ": [Homa.Gram(keyArray: ["ㄋㄧˇ"], current: "你", probability: -1)],
        "ㄏㄠˇ": [
          Homa.Gram(keyArray: ["ㄏㄠˇ"], current: "好", probability: -1),
          Homa.Gram(keyArray: ["ㄏㄠˇ"], current: "郝", probability: -2),
        ],
        "_punct_。": [
          Homa.Gram(keyArray: ["_punct_。"], current: "。", probability: -1),
          Homa.Gram(keyArray: ["_punct_。"], current: "、", probability: -1),
        ],
      ]
      let assembler = Homa.Assembler(gramQuerier: { keyArray in
        guard keyArray.count == 1 else { return [] }
        for value in keyArray[0].allValues {
          if let grams = gramsByReading[value] { return grams }
        }
        return []
      })
      try ["ㄋㄧˇ", "ㄏㄠˇ", "_punct_。", "ㄋㄧˇ", "ㄏㄠˇ", "_punct_。"].forEach {
        try assembler.insertKey($0)
      }
      assembler.assemble()
      #expect(assembler.assembledSentence.values.joined() == "你好。你好。")
      testHandler.assembler = assembler
      testSession.switchState(testHandler.generateStateOfInputting())

      testSession.rerankScheduleAfterTriage()
      let coordinator = try #require(testSession.rerankCoordinator)
      for _ in 0 ..< 400 {
        if coordinator.completedCount == 1 { break }
        try await Task.sleep(nanoseconds: 10_000_000)
      }

      #expect(coordinator.completedCount == 1)
      #expect(coordinator.lastOutcome == .applied(selected: 1))
      #expect(backend.runCount == 2)
      #expect(assembler.assembledSentence.values.joined() == "你郝。你郝。")
      #expect(testSession.state.displayedText == "你郝。你郝。")
      #expect(assembler.assembledSentence.count { $0.keyArray.contains("_punct_。") } == 2)
    }

    #if !os(Windows)
      @Test("P403 real process rerank applies through InputSession")
      func p403ProcessRerankEndToEnd() async throws {
        let env = testEnv!
        let fixture = try RerankTestFixture()
        defer { fixture.remove() }
        let runtime = LXAssembly.RerankRuntime(backendFactory: {
          try LXAssembly.ProcessRerankBackend(
            manifestURL: fixture.manifestURL,
            executableURL: fixture.executableURL,
            requireSignature: false,
            timeout: 0.5
          )
        }, prefs: env.prefs)
        env.host.rerankRuntime = { runtime }
        env.prefs.useExternalReranker = true
        defer {
          testSession.resetRerankScheduling()
          testSession.clearRerankContext()
          env.prefs.useExternalReranker = false
          runtime.free()
          env.host.rerankRuntime = { LXAssembly.RerankRuntime.shared }
        }

        let gramsByReading: [String: [Homa.Gram]] = [
          "ㄉㄜ˙": [
            Homa.Gram(keyArray: ["ㄉㄜ˙"], current: "的", probability: -1),
            Homa.Gram(keyArray: ["ㄉㄜ˙"], current: "得", probability: -2),
          ],
          "ㄋㄧˇ": [
            Homa.Gram(keyArray: ["ㄋㄧˇ"], current: "你", probability: -1),
          ],
        ]
        let assembler = Homa.Assembler(gramQuerier: { keyArray in
          guard keyArray.count == 1 else { return [] }
          for value in keyArray[0].allValues {
            if let grams = gramsByReading[value] { return grams }
          }
          return []
        })
        try assembler.insertKey(["ㄉㄜ˙"])
        try assembler.insertKey(["ㄋㄧˇ"])
        assembler.assemble()
        testHandler.assembler = assembler
        testSession.switchState(testHandler.generateStateOfInputting())
        let baseline = assembler.assembledSentence.values.joined()
        let candidates = try #require(assembler.eligibleRerankCandidates(limit: 16))
        let selected = try #require(candidates.dropFirst().first)
        #expect(baseline == "的你")
        #expect(candidates.count == 2)
        #expect(selected.text != baseline)

        testSession.rerankScheduleAfterTriage()
        let coordinator = try #require(testSession.rerankCoordinator)
        for _ in 0 ..< 600 {
          if coordinator.completedCount == 1 { break }
          try await Task.sleep(nanoseconds: 10_000_000)
        }

        #expect(coordinator.completedCount == 1)
        #expect(coordinator.lastOutcome == .applied(selected: 1))
        #expect(assembler.assembledSentence.values.joined() == selected.text)
        #expect(testSession.state.displayedText == selected.text)
        #expect(assembler.rerankOverlay != nil)
      }
    #endif

    // MARK: - 卡匣資料輔助

    func withSynchronousLXUserData(_ body: () -> ()) {
      let original = LXAssembly.LXFacade.asyncLoadingUserData
      LXAssembly.LXFacade.asyncLoadingUserData = false
      defer { LXAssembly.LXFacade.asyncLoadingUserData = original }
      body()
    }

    // MARK: - 碼點模式輔助

    func enterCodePointMode() {
      handleEvents(KBEvent.KeyEventData.symbolMenuKeyEventIntlWithOpt.asPairedEvents)
      #expect(testHandler.currentTypingMethod == .codePoint)
    }

    func typeCodePoint(_ hex: String) {
      typeSentenceOrCandidates(hex)
    }

    // MARK: - 常用斷言

    func assertStateIsEmptyOrCommitting() {
      #expect(testSession.state.type == .ofEmpty || testSession.state.type == .ofCommitting)
    }

    func assertDisplayed(_ expected: String) {
      #expect(testSession.state.displayedText == expected)
    }

    func assertCursorUnchanged(_ old: Int) {
      #expect(testHandler.assembler.cursor == old)
    }

    func assertCandidatesContain(_ value: String) {
      #expect(testSession.state.candidates.map(\.value).contains(value))
    }
  }
}

// MARK: - RerankTestBackend

/// Session 接線測試用的可控 backend；只記錄次數與 context，不啟動子行程。
private final class RerankTestBackend: LXAssembly.RerankBackend, @unchecked Sendable {
  // MARK: Lifecycle

  nonisolated init(
    selectingIndex: Int = 1,
    selectingIndices: [Int]? = nil,
    runGate: DispatchSemaphore? = nil
  ) {
    self.selectingIndex = selectingIndex
    self.selectingIndices = selectingIndices
    self.runGate = runGate
  }

  // MARK: Internal

  nonisolated let policy = LXAssembly.RerankPolicy(
    weight: 1.8,
    margin: 0,
    tau: 0,
    scoreBase: "log10"
  )

  nonisolated var runCount: Int {
    lock.lock()
    defer { lock.unlock() }
    return runCountStorage
  }

  nonisolated var lastContext: String? {
    lock.lock()
    defer { lock.unlock() }
    return lastContextStorage
  }

  nonisolated func prepare() throws {}

  nonisolated func take(
    _ request: Homa.RerankRequest,
    generation: Int
  ) throws
    -> LXAssembly.RerankJob {
    LXAssembly.RerankJob(request: request, generation: generation)
  }

  nonisolated func run(_ job: LXAssembly.RerankJob) throws -> LXAssembly.RerankResult {
    lock.lock()
    let runIndex = runCountStorage
    runCountStorage += 1
    lastContextStorage = job.request.context
    let count = job.request.candidates.count
    let preferredIndex: Int
    if let selectingIndices, !selectingIndices.isEmpty {
      preferredIndex = selectingIndices[min(runIndex, selectingIndices.count - 1)]
    } else {
      preferredIndex = selectingIndex
    }
    let index = min(preferredIndex, max(count - 1, 0))
    var scores = Array(repeating: 0.0, count: count)
    if count > 0 { scores[index] = 10 }
    lock.unlock()
    runGate?.wait()
    return LXAssembly.RerankResult(generation: job.generation, scores: scores)
  }

  nonisolated func apply(
    _ result: LXAssembly.RerankResult,
    to job: LXAssembly.RerankJob
  ) throws
    -> [Double] {
    try job.request.validatedScores(result.scores)
  }

  nonisolated func cancel() {}
  nonisolated func free() {}

  // MARK: Private

  nonisolated private let selectingIndex: Int
  nonisolated private let selectingIndices: [Int]?
  nonisolated private let runGate: DispatchSemaphore?
  private let lock = NSLock()
  nonisolated(unsafe) private var runCountStorage = 0
  nonisolated(unsafe) private var lastContextStorage: String?
}

#if !os(Windows)

  // MARK: - RerankTestFixture

  /// 端到端測試用的 mock MCP reranker：真實啟動子行程，回傳 [0, 10] 分數。
  private final class RerankTestFixture {
    // MARK: Lifecycle

    init() throws {
      self.root = FileManager.default.temporaryDirectory
        .appendingPathComponent("vchewing-p403-\(UUID().uuidString)", isDirectory: true)
      try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
      let modelURL = root.appendingPathComponent("model.bin")
      try Data("model-bytes".utf8).write(to: modelURL)
      self.executableURL = root.appendingPathComponent("rerank.sh")
      try Self.script.write(to: executableURL, atomically: true, encoding: .utf8)
      try FileManager.default.setAttributes(
        [.posixPermissions: 0o755],
        ofItemAtPath: executableURL.path
      )
      let manifest: [String: Any] = [
        "schema": LXAssembly.RerankManifest.schemaName,
        "weight": 1.8,
        "margin": 0.0,
        "tau": 0.0,
        "context_runes": 62,
        "max_candidates": 8,
        "min_syllables": 1,
        "max_syllables": 32,
        "score_base": "log10",
        "identifier": "org.vchewing.rerank.p403",
        "model": "model.bin",
        "model_crc32": try LXAssembly.RerankManifest.crc32(of: modelURL),
        "model_version": "test-1",
      ]
      self.manifestURL = root.appendingPathComponent("manifest.json")
      try JSONSerialization.data(withJSONObject: manifest, options: [.sortedKeys])
        .write(to: manifestURL)
    }

    // MARK: Internal

    let root: URL
    let manifestURL: URL
    let executableURL: URL

    func remove() {
      try? FileManager.default.removeItem(at: root)
    }

    // MARK: Private

    private static let script = #"""
    #!/bin/sh
    while IFS= read -r line; do
      line=$(printf '%s' "$line" | sed 's#\\/#/#g')
      id=$(printf '%s' "$line" | sed -E -n 's/.*"id":([0-9][0-9]*).*/\1/p')
      case "$line" in
        *'"method":"initialize"'*) printf '{"jsonrpc":"2.0","id":%s,"result":{"protocolVersion":"2025-06-18","capabilities":{"tools":{}},"serverInfo":{"name":"p403","version":"1"}}}\n' "$id" ;;
        *'"method":"tools/list"'*) printf '{"jsonrpc":"2.0","id":%s,"result":{"tools":[{"name":"rerank","description":"p403","inputSchema":{"type":"object"}}]}}\n' "$id" ;;
        *'"method":"tools/call"'*)
          gen=$(printf '%s' "$line" | sed -E -n 's/.*"generation":([0-9][0-9]*).*/\1/p' | head -1)
          printf '{"jsonrpc":"2.0","id":%s,"result":{"content":[],"structuredContent":{"generation":%s,"scores":[0,10]},"isError":false}}\n' "$id" "$gen"
          ;;
      esac
    done
    """#
  }
#endif
