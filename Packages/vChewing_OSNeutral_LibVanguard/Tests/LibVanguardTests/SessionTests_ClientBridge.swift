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

// 客體橋接：AttributedString API 與 QEMU 游標放行熱鍵。

// MARK: - SS.ClientBridge

extension LibVanguardTestsRoot.InputHandlerTests.Session {
  @Test("SS-ClientBridge-001 Attributed-string API tests")
  func test_SS_ClientBridge_001_AttrStrAPITests() throws {
    let markedClauseSegmentKey = NSAttributedString.Key(rawValue: "NSMarkedClauseSegment")
    let segments: [IMEStateParsed.AttrStrULStyle.StyledPair] = [
      ("", .single),
      ("甲", .single),
      ("", .thick),
      ("乙", .thick),
    ]
    let attributed = IMEStateParsed.AttrStrULStyle.pack(segments)
    #expect(attributed.string == "甲乙")

    var effectiveRange = NSRange(location: NSNotFound, length: 0)
    let firstValue = intValueOfAttribute(
      attributed.attribute(markedClauseSegmentKey, at: 0, effectiveRange: &effectiveRange)
    )
    #expect(firstValue == 0)
    #expect(effectiveRange.length == "甲".utf16.count)

    let secondIndex = max(0, attributed.string.utf16.count - "乙".utf16.count)
    var secondRange = NSRange(location: NSNotFound, length: 0)
    let secondValue = intValueOfAttribute(
      attributed.attribute(markedClauseSegmentKey, at: secondIndex, effectiveRange: &secondRange)
    )
    #expect(secondValue == 1)
    #expect(secondRange.length == "乙".utf16.count)
  }

  @Test("SS-ClientBridge-002 QEMU cursor release hotkey omission")
  func test_SS_ClientBridge_002_QEMUCursorReleaseHotKeyOmission() throws {
    // QEMU relies on `Control+Option+G` to release the mouse cursor.
    // This test ensures that the input method ignores this hotkey (returns false).
    resetToEmptyAndClear()
    press(.ctrlOptionGEvent, shouldHandle: false)
  }

  // MARK: - SS.MarkedText

  /// FCPX 所需之既有緩解：同一客體仍持有相同內容時，重複的 setMarkedText 必須省略。
  @Test("SS-MarkedText-001 Identical marked text is skipped while the client still holds it")
  func test_SS_MarkedText_001_DuplicateMarkedTextIsSkipped() throws {
    let originalHardened = testHandler.prefs.securityHardenedCompositionBuffer
    let originalTracks = testClientProxy.tracksMarkedRange
    defer {
      testHandler.prefs.securityHardenedCompositionBuffer = originalHardened
      testClientProxy.tracksMarkedRange = originalTracks
    }
    testHandler.prefs.securityHardenedCompositionBuffer = false
    testClientProxy.tracksMarkedRange = true
    InputSession.current = testSession
    testSession.resetInputHandler(forceComposerCleanup: true)
    testSession.performServerActivation()
    resetToEmptyAndClear()

    typeSentenceOrCandidates("s")
    let countAfterTyping = testClientProxy.markedTexts.count
    let lastText = try #require(testClientProxy.markedTexts.last)
    #expect(!lastText.isEmpty, "組字中應於客體落下標記文字。")

    testSession.updateCompositionBufferDisplay()
    #expect(
      testClientProxy.markedTexts.count == countAfterTyping,
      "客體仍持有相同標記文字時，不得重複呼叫 setMarkedText。"
    )
  }

  /// 客體（如 OpenCode 之 Rune 介面）自行丟棄 marked text 後，下一次相同顯示更新仍須送達。
  @Test("SS-MarkedText-002 Client-side discard causes identical marked text to be resent")
  func test_SS_MarkedText_002_ClientDiscardResendsIdenticalMarkedText() throws {
    let originalHardened = testHandler.prefs.securityHardenedCompositionBuffer
    let originalTracks = testClientProxy.tracksMarkedRange
    defer {
      testHandler.prefs.securityHardenedCompositionBuffer = originalHardened
      testClientProxy.tracksMarkedRange = originalTracks
    }
    testHandler.prefs.securityHardenedCompositionBuffer = false
    testClientProxy.tracksMarkedRange = true
    InputSession.current = testSession
    testSession.resetInputHandler(forceComposerCleanup: true)
    testSession.performServerActivation()
    resetToEmptyAndClear()

    typeSentenceOrCandidates("s")
    let countAfterTyping = testClientProxy.markedTexts.count
    let lastText = try #require(testClientProxy.markedTexts.last)
    #expect(!lastText.isEmpty)

    // Rune 之 discardMarkedText 等客體自清，不會通知輸入法。
    testClientProxy.markedRangeStorage = NSRange(location: NSNotFound, length: 0)
    testSession.updateCompositionBufferDisplay()
    #expect(
      testClientProxy.markedTexts.count == countAfterTyping + 1,
      "客體已遺失 marked text 時，縱使顯示內容未變亦須重新送達。"
    )
    #expect(testClientProxy.markedTexts.last == lastText)

    // 客體狀態既已恢復，再次重複更新仍回到省略路徑。
    testSession.updateCompositionBufferDisplay()
    #expect(testClientProxy.markedTexts.count == countAfterTyping + 1)
  }

  /// replacementRange 異動時，即使文字與 selectionRange 相同也不得省略。
  @Test("SS-MarkedText-003 Replacement range change invalidates marked text dedupe")
  func test_SS_MarkedText_003_ReplacementRangeChangeInvalidatesDedupe() throws {
    let originalHardened = testHandler.prefs.securityHardenedCompositionBuffer
    let originalTracks = testClientProxy.tracksMarkedRange
    let originalProvider = testSession.replacementRangeProvider
    defer {
      testHandler.prefs.securityHardenedCompositionBuffer = originalHardened
      testClientProxy.tracksMarkedRange = originalTracks
      testSession.replacementRangeProvider = originalProvider
    }
    testHandler.prefs.securityHardenedCompositionBuffer = false
    testClientProxy.tracksMarkedRange = true
    InputSession.current = testSession
    testSession.resetInputHandler(forceComposerCleanup: true)
    testSession.performServerActivation()
    resetToEmptyAndClear()

    typeSentenceOrCandidates("s")
    let countAfterTyping = testClientProxy.markedTexts.count
    #expect(!(testClientProxy.markedTextSetups.last?.text.isEmpty ?? true))

    let newReplacement = NSRange(location: 7, length: 0)
    testSession.replacementRangeProvider = { newReplacement }
    testSession.updateCompositionBufferDisplay()
    #expect(testClientProxy.markedTexts.count == countAfterTyping + 1)
    #expect(testClientProxy.markedTextSetups.last?.replacementRange == newReplacement)

    testSession.updateCompositionBufferDisplay()
    #expect(testClientProxy.markedTexts.count == countAfterTyping + 1)
  }

  /// 會話格被重新綁定至另一枚 controller 時，快取不得跨客體沿用。
  @Test("SS-MarkedText-004 Client rebinding invalidates marked text dedupe")
  func test_SS_MarkedText_004_ClientRebindingInvalidatesDedupe() throws {
    let originalHardened = testHandler.prefs.securityHardenedCompositionBuffer
    let originalTracks = testClientProxy.tracksMarkedRange
    let originalAddr = try #require(testSession.inputControllerAssignedAddr)
    defer {
      testHandler.prefs.securityHardenedCompositionBuffer = originalHardened
      testClientProxy.tracksMarkedRange = originalTracks
      testSession.reassign(toAddr: originalAddr)
    }
    testHandler.prefs.securityHardenedCompositionBuffer = false
    testClientProxy.tracksMarkedRange = true
    InputSession.current = testSession
    testSession.resetInputHandler(forceComposerCleanup: true)
    testSession.performServerActivation()
    resetToEmptyAndClear()

    typeSentenceOrCandidates("s")
    let lastText = try #require(testClientProxy.markedTexts.last)
    let cachedText = try #require(testSession.recentMarkedText.text)
    #expect(!lastText.isEmpty)

    let anotherProxy = MockClientProxy()
    anotherProxy.tracksMarkedRange = true
    let anotherAddr = UInt(bitPattern: Unmanaged.passUnretained(anotherProxy).toOpaque())
    testSession.reassign(toAddr: anotherAddr)
    testClientProxy.clear()

    testSession.doSetMarkedText(cachedText)
    #expect(anotherProxy.markedTexts == [lastText], "新綁定之客體不得因舊快取而漏收標記文字。")
  }

  /// 派送當下沒有客體時不得寫入快取，否則稍後同內容更新會被誤判為重複。
  @Test("SS-MarkedText-005 Missing client does not poison the marked text cache")
  func test_SS_MarkedText_005_MissingClientDoesNotPoisonCache() throws {
    let originalHardened = testHandler.prefs.securityHardenedCompositionBuffer
    let originalAddr = try #require(testSession.inputControllerAssignedAddr)
    defer {
      testHandler.prefs.securityHardenedCompositionBuffer = originalHardened
      testSession.inputControllerAssignedAddr = originalAddr
    }
    testHandler.prefs.securityHardenedCompositionBuffer = false
    InputSession.current = testSession
    testSession.resetInputHandler(forceComposerCleanup: true)
    testSession.performServerActivation()
    resetToEmptyAndClear()

    let attributed = IMEStateParsed.AttrStrULStyle.single.getMarkedAttrStr("你")
    testSession.inputControllerAssignedAddr = nil
    testSession.doSetMarkedText(attributed)
    #expect(testClientProxy.markedTexts.isEmpty)

    testSession.inputControllerAssignedAddr = originalAddr
    testSession.doSetMarkedText(attributed)
    #expect(testClientProxy.markedTexts == ["你"])
  }

  /// 快取認為空字串之際，若客體仍持有 marked text，清空呼叫不得被 no-op 省略。
  @Test("SS-MarkedText-006 Empty clear is delivered when the client still has marked text")
  func test_SS_MarkedText_006_EmptyClearDeliveredWhenClientHasStaleMarkedText() throws {
    let originalHardened = testHandler.prefs.securityHardenedCompositionBuffer
    let originalTracks = testClientProxy.tracksMarkedRange
    defer {
      testHandler.prefs.securityHardenedCompositionBuffer = originalHardened
      testClientProxy.tracksMarkedRange = originalTracks
    }
    testHandler.prefs.securityHardenedCompositionBuffer = false
    testClientProxy.tracksMarkedRange = true
    InputSession.current = testSession
    testSession.resetInputHandler(forceComposerCleanup: true)
    testSession.performServerActivation()
    resetToEmptyAndClear()

    // 建立「客體無 marked text」之空快取：不應實際送出 setMarkedText("")。
    testSession.clearInlineDisplay()
    #expect(testClientProxy.markedTexts.isEmpty)

    // 模擬客體殘留 marked text（快取仍以為是空）。
    testClientProxy.markedRangeStorage = NSRange(location: 0, length: 1)
    testSession.clearInlineDisplay()
    #expect(testClientProxy.markedTexts == [""], "客體仍持有標記文字時須實際清空。")
  }

  /// 客體若無法可靠回報 markedRange，僅容許一次探測；其後仍沿用舊快取省略以免效能退化。
  @Test("SS-MarkedText-007 Unreliable client markedRange falls back to cache-only dedupe")
  func test_SS_MarkedText_007_UnreliableClientMarkedRangeFallsBackToCache() throws {
    let originalHardened = testHandler.prefs.securityHardenedCompositionBuffer
    let originalTracks = testClientProxy.tracksMarkedRange
    defer {
      testHandler.prefs.securityHardenedCompositionBuffer = originalHardened
      testClientProxy.tracksMarkedRange = originalTracks
    }
    testHandler.prefs.securityHardenedCompositionBuffer = false
    testClientProxy.tracksMarkedRange = false
    InputSession.current = testSession
    testSession.resetInputHandler(forceComposerCleanup: true)
    testSession.performServerActivation()
    resetToEmptyAndClear()

    let attributed = IMEStateParsed.AttrStrULStyle.single.getMarkedAttrStr("你")
    testSession.doSetMarkedText(attributed)
    #expect(testClientProxy.markedTexts.count == 1)
    testSession.doSetMarkedText(attributed)
    #expect(testClientProxy.markedTexts.count == 2, "首次不一致僅容許一次補送探測。")
    testSession.doSetMarkedText(attributed)
    #expect(testClientProxy.markedTexts.count == 2, "確認客體不回報 markedRange 後應沿用快取省略。")
  }

  /// 客體查詢回報不可用時不得誤當成 cleared，也不得因此永久關閉後續探測。
  @Test("SS-MarkedText-008 Unavailable markedRange neither resends nor disables later probes")
  func test_SS_MarkedText_008_UnavailableMarkedRangeDoesNotPoisonDedupe() throws {
    let originalHardened = testHandler.prefs.securityHardenedCompositionBuffer
    let originalTracks = testClientProxy.tracksMarkedRange
    defer {
      testHandler.prefs.securityHardenedCompositionBuffer = originalHardened
      testClientProxy.tracksMarkedRange = originalTracks
    }
    testHandler.prefs.securityHardenedCompositionBuffer = false
    testClientProxy.tracksMarkedRange = true
    InputSession.current = testSession
    testSession.resetInputHandler(forceComposerCleanup: true)
    testSession.performServerActivation()
    resetToEmptyAndClear()

    typeSentenceOrCandidates("s")
    let countAfterTyping = testClientProxy.markedTexts.count
    let lastText = try #require(testClientProxy.markedTexts.last)
    #expect(!lastText.isEmpty)

    // 模擬 IMK 查詢逾時／不支援：位置與長度皆為 NSNotFound（未知，非 cleared）。
    testClientProxy.markedRangeStorage = NSRange(location: NSNotFound, length: NSNotFound)
    testSession.updateCompositionBufferDisplay()
    #expect(
      testClientProxy.markedTexts.count == countAfterTyping,
      "markedRange 不可用時不得當成不符而重送 setMarkedText。"
    )

    // 客體其後才真正自清：仍須因先前的未知結果而保有補送能力。
    testClientProxy.markedRangeStorage = NSRange(location: NSNotFound, length: 0)
    testSession.updateCompositionBufferDisplay()
    #expect(testClientProxy.markedTexts.count == countAfterTyping + 1)
    #expect(testClientProxy.markedTexts.last == lastText)
  }

  /// 回退為只信快取的狀態不得跨新文字沿用；新文字須重新探測。
  @Test("SS-MarkedText-009 Cache-only fallback resets when marked text content changes")
  func test_SS_MarkedText_009_CacheFallbackResetsOnContentChange() throws {
    let originalHardened = testHandler.prefs.securityHardenedCompositionBuffer
    let originalTracks = testClientProxy.tracksMarkedRange
    defer {
      testHandler.prefs.securityHardenedCompositionBuffer = originalHardened
      testClientProxy.tracksMarkedRange = originalTracks
    }
    testHandler.prefs.securityHardenedCompositionBuffer = false
    testClientProxy.tracksMarkedRange = false
    InputSession.current = testSession
    testSession.resetInputHandler(forceComposerCleanup: true)
    testSession.performServerActivation()
    resetToEmptyAndClear()

    let first = IMEStateParsed.AttrStrULStyle.single.getMarkedAttrStr("你")
    let second = IMEStateParsed.AttrStrULStyle.single.getMarkedAttrStr("妳")
    testSession.doSetMarkedText(first)
    #expect(testClientProxy.markedTexts.count == 1)
    testSession.doSetMarkedText(first)
    #expect(testClientProxy.markedTexts.count == 2)
    testSession.doSetMarkedText(first)
    #expect(testClientProxy.markedTexts.count == 2)

    testSession.doSetMarkedText(second)
    #expect(testClientProxy.markedTexts.count == 3)
    testSession.doSetMarkedText(second)
    #expect(
      testClientProxy.markedTexts.count == 4,
      "內容變更後須重新探測，不得沿用前一文字之只信快取回退。"
    )
  }

  /// 非同步派送亂序時，較舊 snapshot 不得覆蓋較新狀態；同長度內容亦須正確。
  @Test("SS-MarkedText-010 Out-of-order async delivery drops superseded snapshot")
  func test_SS_MarkedText_010_OutOfOrderAsyncDeliveryDropsStaleSnapshot() throws {
    let originalHardened = testHandler.prefs.securityHardenedCompositionBuffer
    let originalTracks = testClientProxy.tracksMarkedRange
    let originalActivated = testSession.isActivated
    let originalScheduler = testSession.markedTextAsyncScheduler
    var scheduled: [() -> ()] = []
    defer {
      testHandler.prefs.securityHardenedCompositionBuffer = originalHardened
      testClientProxy.tracksMarkedRange = originalTracks
      testSession.isActivated = originalActivated
      testSession.markedTextAsyncScheduler = originalScheduler
    }
    testHandler.prefs.securityHardenedCompositionBuffer = false
    testClientProxy.tracksMarkedRange = true
    InputSession.current = testSession
    testSession.resetInputHandler(forceComposerCleanup: true)
    testSession.performServerActivation()
    resetToEmptyAndClear()
    testSession.isActivated = false
    testSession.markedTextAsyncScheduler = { work in scheduled.append(work) }

    let older = IMEStateParsed.AttrStrULStyle.single.getMarkedAttrStr("你")
    let newer = IMEStateParsed.AttrStrULStyle.single.getMarkedAttrStr("妳")
    testSession.doSetMarkedText(older)
    testSession.doSetMarkedText(newer)
    #expect(scheduled.count == 2)

    // 先執行較新的派送，再執行較舊者：舊者必須被丟棄。
    scheduled[1]()
    #expect(testClientProxy.markedTexts == ["妳"])
    scheduled[0]()
    #expect(
      testClientProxy.markedTexts == ["妳"],
      "較舊的非同步 snapshot 不得覆蓋較新的客體標記文字。"
    )

    // 同長度新內容既已在客體上，重複更新應省略。
    let countAfterDelivery = testClientProxy.markedTexts.count
    testSession.doSetMarkedText(newer)
    #expect(testClientProxy.markedTexts.count == countAfterDelivery)
  }

  /// 啟用回呼內不得同步清理客體之標記文字：一律強制非同步派送，縮短 IMK
  /// `activateServer:` 之阻塞窗口（P427）。
  @Test("SS-MarkedText-012 Activation clears inline display asynchronously")
  func test_SS_MarkedText_012_ActivationClearIsAsync() throws {
    let originalHardened = testHandler.prefs.securityHardenedCompositionBuffer
    let originalTracks = testClientProxy.tracksMarkedRange
    let originalActivated = testSession.isActivated
    let originalScheduler = testSession.markedTextAsyncScheduler
    let originalRecent = testSession.recentMarkedText
    var scheduled: [() -> ()] = []
    defer {
      testHandler.prefs.securityHardenedCompositionBuffer = originalHardened
      testClientProxy.tracksMarkedRange = originalTracks
      testSession.isActivated = originalActivated
      testSession.markedTextAsyncScheduler = originalScheduler
      testSession.recentMarkedText = originalRecent
    }
    testHandler.prefs.securityHardenedCompositionBuffer = false
    testClientProxy.tracksMarkedRange = true
    InputSession.current = testSession
    testSession.resetInputHandler(forceComposerCleanup: true)
    testSession.isActivated = true
    testSession.updateClientProxyObjectIdentifier(testSession.clientProxy)
    testSession.markedTextAsyncScheduler = { work in scheduled.append(work) }
    // 快取記得曾送出標記文字（唯音自身知情之殘留）：啟用時須清理，但不得同步為之。
    // 快取已空之情形不在此列——該情形須反問客體方能得知，而回呼內不得反問（見 SS-MarkedText-013）。
    testSession.recentMarkedText = RecentMarkedTextState(
      text: NSAttributedString(string: "妳"),
      clientIdentity: testSession.clientProxy.map { ObjectIdentifier($0 as AnyObject) }
    )
    testClientProxy.markedRangeStorage = NSRange(location: 0, length: 1)
    let countBefore = testClientProxy.markedTexts.count

    testSession.performServerActivation()

    #expect(
      testClientProxy.markedTexts.count == countBefore,
      "啟用回呼不得同步清理客體標記文字。"
    )
    #expect(!scheduled.isEmpty, "啟用期之清理須經非同步排程。")
    scheduled.forEach { $0() }
    #expect(testClientProxy.markedTexts.last == "", "排程執行後仍須完成清理。")
  }

  /// 啟用與停用等伺服器回呼內不得同步反問客體 marked range：客體此時正在等待
  /// 本輸入法回覆，兩邊互等會令客體（如 Logic Pro）卡到逾時為止。
  @Test("SS-MarkedText-013 Lifecycle callbacks never query the client synchronously")
  func test_SS_MarkedText_013_LifecycleCallbacksNeverQueryClient() throws {
    let originalHardened = testHandler.prefs.securityHardenedCompositionBuffer
    let originalTracks = testClientProxy.tracksMarkedRange
    let originalActivated = testSession.isActivated
    let originalRecent = testSession.recentMarkedText
    defer {
      testHandler.prefs.securityHardenedCompositionBuffer = originalHardened
      testClientProxy.tracksMarkedRange = originalTracks
      testSession.isActivated = originalActivated
      testSession.recentMarkedText = originalRecent
      InputSession.current = testSession
    }
    testHandler.prefs.securityHardenedCompositionBuffer = false
    testClientProxy.tracksMarkedRange = true
    testSession.resetInputHandler(forceComposerCleanup: true)

    // 完整路徑。
    InputSession.current = nil
    testSession.isActivated = false
    testSession.recentMarkedText = RecentMarkedTextState()
    var before = testClientProxy.markedRangeQueryCount
    testSession.performServerActivation()
    #expect(testClientProxy.markedRangeQueryCount == before, "完整啟用路徑不得反問客體。")

    // 快速路徑。
    testSession.updateClientProxyObjectIdentifier(testSession.clientProxy)
    testSession.recentMarkedText = RecentMarkedTextState()
    before = testClientProxy.markedRangeQueryCount
    testSession.performServerActivation()
    #expect(testClientProxy.markedRangeQueryCount == before, "快速啟用路徑不得反問客體。")

    // 停用（現行 Session 已是別人）。
    InputSession.current = nil
    testSession.recentMarkedText = RecentMarkedTextState()
    before = testClientProxy.markedRangeQueryCount
    testSession.performServerDeactivation()
    #expect(testClientProxy.markedRangeQueryCount == before, "停用不得反問客體。")
    #expect(!testSession.isActivated)

    // 回呼結束後，平時的探測須照舊運作。
    InputSession.current = testSession
    testSession.performServerActivation()
    testClientProxy.markedRangeStorage = NSRange(location: 0, length: 1)
    before = testClientProxy.markedRangeQueryCount
    testSession.clearInlineDisplay()
    #expect(testClientProxy.markedRangeQueryCount == before + 1, "回呼之外仍須探測客體。")
    #expect(testClientProxy.markedTexts.last == "")
  }

  /// 伺服器回呼內之標記文字派送一律非同步：縱快取非空亦不得同步呼叫客體，
  /// 且回呼結束後旗標不得殘留而影響平時路徑。
  @Test("SS-MarkedText-014 Lifecycle callbacks dispatch marked-text changes asynchronously")
  func test_SS_MarkedText_014_LifecycleCallbacksDispatchAsync() throws {
    let originalHardened = testHandler.prefs.securityHardenedCompositionBuffer
    let originalTracks = testClientProxy.tracksMarkedRange
    let originalActivated = testSession.isActivated
    let originalScheduler = testSession.markedTextAsyncScheduler
    let originalRecent = testSession.recentMarkedText
    var scheduled: [() -> ()] = []
    defer {
      testHandler.prefs.securityHardenedCompositionBuffer = originalHardened
      testClientProxy.tracksMarkedRange = originalTracks
      testSession.isActivated = originalActivated
      testSession.markedTextAsyncScheduler = originalScheduler
      testSession.recentMarkedText = originalRecent
      InputSession.current = testSession
    }
    testHandler.prefs.securityHardenedCompositionBuffer = false
    testClientProxy.tracksMarkedRange = true
    testSession.resetInputHandler(forceComposerCleanup: true)
    testSession.isActivated = true
    testSession.updateClientProxyObjectIdentifier(testSession.clientProxy)
    testSession.markedTextAsyncScheduler = { work in scheduled.append(work) }
    let cached = RecentMarkedTextState(
      text: NSAttributedString(string: "妳"),
      clientIdentity: testSession.clientProxy.map { ObjectIdentifier($0 as AnyObject) },
      clientReportsMarkedRange: true
    )

    // 停用（現行 Session 已是別人）：快取非空時之清理不得同步送出。
    InputSession.current = nil
    testSession.recentMarkedText = cached
    testClientProxy.markedRangeStorage = NSRange(location: 0, length: 1)
    var countBefore = testClientProxy.markedTexts.count
    var queryBefore = testClientProxy.markedRangeQueryCount
    testSession.performServerDeactivation()
    #expect(testClientProxy.markedTexts.count == countBefore, "停用回呼不得同步送出清理。")
    #expect(testClientProxy.markedRangeQueryCount == queryBefore, "停用回呼不得反問客體。")
    #expect(!scheduled.isEmpty, "停用期之清理須經非同步排程。")
    #expect(!testSession.isInServerLifecycleCallback, "回呼結束後旗標不得殘留。")
    scheduled.forEach { $0() }
    scheduled.removeAll()
    #expect(testClientProxy.markedTexts.last == "", "排程執行後仍須完成清理。")

    // 自動遞交：同樣不得同步送出或反問客體。
    InputSession.current = testSession
    testSession.isActivated = true
    testSession.recentMarkedText = cached
    testClientProxy.markedRangeStorage = NSRange(location: 0, length: 1)
    countBefore = testClientProxy.markedTexts.count
    queryBefore = testClientProxy.markedRangeQueryCount
    testSession.commitComposition()
    #expect(testClientProxy.markedTexts.count == countBefore, "自動遞交回呼不得同步送出清理。")
    #expect(testClientProxy.markedRangeQueryCount == queryBefore, "自動遞交回呼不得反問客體。")
    #expect(!scheduled.isEmpty, "自動遞交期之清理須經非同步排程。")
    #expect(!testSession.isInServerLifecycleCallback, "回呼結束後旗標不得殘留。")
    scheduled.forEach { $0() }
    #expect(testClientProxy.markedTexts.last == "", "排程執行後仍須完成清理。")
  }

  /// activation 必須清除只信快取的回退，讓新生命週期重新探測客體。
  @Test("SS-MarkedText-011 Activation resets cache-only fallback")
  func test_SS_MarkedText_011_ActivationResetsCacheFallback() throws {
    let originalHardened = testHandler.prefs.securityHardenedCompositionBuffer
    let originalTracks = testClientProxy.tracksMarkedRange
    defer {
      testHandler.prefs.securityHardenedCompositionBuffer = originalHardened
      testClientProxy.tracksMarkedRange = originalTracks
    }
    testHandler.prefs.securityHardenedCompositionBuffer = false
    testClientProxy.tracksMarkedRange = false
    InputSession.current = testSession
    testSession.resetInputHandler(forceComposerCleanup: true)
    testSession.performServerActivation()
    resetToEmptyAndClear()

    let attributed = IMEStateParsed.AttrStrULStyle.single.getMarkedAttrStr("你")
    testSession.doSetMarkedText(attributed)
    testSession.doSetMarkedText(attributed)
    #expect(testClientProxy.markedTexts.count == 2)
    testSession.doSetMarkedText(attributed)
    #expect(testClientProxy.markedTexts.count == 2)

    testClientProxy.tracksMarkedRange = true
    testSession.performServerActivation()
    testSession.doSetMarkedText(attributed)
    let countBeforeClear = testClientProxy.markedTexts.count
    testClientProxy.markedRangeStorage = NSRange(location: NSNotFound, length: 0)
    testSession.doSetMarkedText(attributed)
    #expect(
      testClientProxy.markedTexts.count == countBeforeClear + 1,
      "reactivation 後不得延續前次的只信快取回退，客體自清仍須被偵測。"
    )
  }

  // MARK: - Test harness

  /// 跨平台讀取 `NSAttributedString` 屬性內的整數值。
  ///
  /// Darwin 端該值會橋接為 `NSNumber`；Linux／Windows 端則可能原樣保留為 `Int`。
  private func intValueOfAttribute(_ value: Any?) -> Int? {
    if let number = value as? NSNumber { return number.intValue }
    return value as? Int
  }
}
