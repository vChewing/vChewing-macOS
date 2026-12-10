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

// 就地加詞：升權／降權／過濾於當前組字器立即生效。

// MARK: - SS.UserPhrase

extension LibVanguardTestsRoot.InputHandlerTests.Session {
  /// 就地加詞（升權／降權／過濾）必須立刻在**當前的 Homa 組字器實例**內生效。
  ///
  /// 生效機制是使用者片語辭庫的「臨時資料插入」：`performUserPhraseOperation` 於寫檔之後
  /// 先 `insertTemporaryData`、再 `updateUnigramData()` 就地熱重載組字器。
  /// 次序若顛倒（或熱重載拿到過時快取），本測試即紅：組字器會停在舊的元圖快照上，
  /// 直到遞交組字區才改觀。
  @Test("SS-UserPhrase-001 In-place user phrase operations apply to current assembler immediately")
  func test_SS_UserPhrase_001_InPlaceUserPhraseOperationsApplyToCurrentAssemblerImmediately() throws {
    testHandler.prefs.useSCPCTypingMode = false
    let originalFilterabilityChecker = testHandler.filterabilityChecker
    testHandler.filterabilityChecker = { _ in true }
    // 復刻宿主（`UserPhraseImpl`）在 marking 按鍵下指派權重的契約：
    // 升權不填權重（視為 0）、降權賦以極端低權重、過濾不填權重。
    testEnv?.host.updateUserPhraseWeight = { phrase, action in
      var phrase = phrase
      switch action {
      case .toBoost: phrase.weight = nil
      case .toNerf: phrase.weight = -114.514
      case .toFilter: phrase.weight = nil
      }
      return phrase
    }
    defer {
      testHandler.currentLM.clearTemporaryData(isFiltering: false)
      testHandler.currentLM.clearTemporaryData(isFiltering: true)
      testHandler.filterabilityChecker = originalFilterabilityChecker
      testEnv?.host.updateUserPhraseWeight = { phrase, _ in phrase }
    }

    /// 以較低權重預置「年中」後敲出該讀音，作為就地加詞的觀測對象。
    func prepareCompositionWithYearMid() -> String {
      testHandler.currentLM.clearTemporaryData(isFiltering: false)
      testHandler.currentLM.clearTemporaryData(isFiltering: true)
      testHandler.currentLM.insertTemporaryData(
        unigram: .init(keyArray: ["ㄋㄧㄢˊ", "ㄓㄨㄥ"], current: "年中", probability: -4.329),
        isFiltering: false
      )
      return prepareBasicComposition(sequence: "su065j/ ")
    }

    /// 讀取當前組字器內「年中」一詞的元圖權重（無此記錄時回 nil）。
    func yearMidScore() -> Double? {
      let keyArray = ["ㄋㄧㄢˊ", "ㄓㄨㄥ"]
      for segment in testHandler.assembler.segments {
        for (_, node) in segment {
          for gram in node.grams where gram.keyArray == keyArray && gram.current == "年中" {
            return gram.probability
          }
        }
      }
      return nil
    }

    func enterMarkingState() {
      press(.shiftLeftEvent)
      press(.shiftLeftEvent)
      #expect(testSession.state.type == .ofMarking)
      #expect(testSession.state.markedRange == 0 ..< 2)
    }

    // ① 升權（Enter）：權重立刻升為臨時資料所給的 0。
    #expect(prepareCompositionWithYearMid() == "年中")
    #expect(yearMidScore() == -4.329)
    enterMarkingState()
    press(.dataEnterReturn)
    #expect(testSession.state.type == .ofInputting)
    #expect(yearMidScore() == 0, "升權後，當前組字器節點內「年中」的權重應立刻變成臨時資料的 0。")
    #expect(testHandler.assembler.assembledSentence.map(\.value).joined() == "年中")

    // ② 降權（Shift+Command+Enter）：權重立刻降為 -114.514，組句立刻改用另一競品。
    #expect(prepareCompositionWithYearMid() == "年中")
    #expect(yearMidScore() == -4.329)
    enterMarkingState()
    var nerfEnter = KBEvent.KeyEventData.dataEnterReturn
    nerfEnter.flags = [.shift, .command]
    press(nerfEnter)
    #expect(testSession.state.type == .ofInputting)
    #expect(yearMidScore() == -114.514, "降權後，當前組字器節點內「年中」的權重應立刻變成 -114.514。")
    #expect(
      testHandler.assembler.assembledSentence.map(\.value).joined() == "年終",
      "降權後，當前組字結果應立刻改用另一競品，無需遞交組字區。"
    )

    // ③ 過濾（Backspace）：該詞立刻自當前組字器節點內除名，組句立刻改用另一競品。
    #expect(prepareCompositionWithYearMid() == "年中")
    enterMarkingState()
    press(.backspaceEvent)
    #expect(testSession.state.type == .ofInputting)
    #expect(yearMidScore() == nil, "過濾後，當前組字器節點內不應再留有「年中」。")
    #expect(testHandler.assembler.assembledSentence.map(\.value).joined() == "年終")
  }

  /// 就地加詞／控頻成功後，成功提示須附記本次寫入之記錄（詞與讀音）。
  ///
  /// 三條界線：
  /// ① 附記者即方才寫入之那一列，且只有**當前繁簡模式**那一列（就地加詞另會寫入跨簡繁之
  ///   一列，該列不在提示中）。
  /// ② 讀音之呈現與 marking 模式所示之讀音行同源：本測試以 marking 態之提示行取讀音、
  ///   再逐字比對附記行，故不論全域偏好落在注音或漢語拼音、教科書式與否，皆須一致。
  ///   詞與讀音分居「◆」「◇」兩行——詞再長也不佔讀音那一行的橫幅。
  /// ③ 增權（Enter）與降權（Shift+Command+Enter）皆屬控頻，兩者之提示皆附記。
  @Test("SS-UserPhrase-008 Success tooltip appends the recorded phrase and its reading")
  func test_SS_UserPhrase_008_SuccessTooltipAppendsRecordedPhraseAndReading() throws {
    testHandler.prefs.useSCPCTypingMode = false
    let originalFilterabilityChecker = testHandler.filterabilityChecker
    testHandler.filterabilityChecker = { _ in true }
    testEnv?.host.updateUserPhraseWeight = { phrase, action in
      var phrase = phrase
      switch action {
      case .toBoost: phrase.weight = nil
      case .toNerf: phrase.weight = -114.514
      case .toFilter: phrase.weight = nil
      }
      return phrase
    }
    defer {
      testHandler.currentLM.clearTemporaryData(isFiltering: false)
      testHandler.currentLM.clearTemporaryData(isFiltering: true)
      testHandler.filterabilityChecker = originalFilterabilityChecker
      testEnv?.host.updateUserPhraseWeight = { phrase, _ in phrase }
    }

    /// 以較低權重預置「年中」後敲出該讀音、並選取整詞進入標記態。
    func prepareMarkedYearMid() -> String {
      testHandler.currentLM.clearTemporaryData(isFiltering: false)
      testHandler.currentLM.clearTemporaryData(isFiltering: true)
      testHandler.currentLM.insertTemporaryData(
        unigram: .init(keyArray: ["ㄋㄧㄢˊ", "ㄓㄨㄥ"], current: "年中", probability: -4.329),
        isFiltering: false
      )
      let composed = prepareBasicComposition(sequence: "su065j/ ")
      press(.shiftLeftEvent)
      press(.shiftLeftEvent)
      #expect(testSession.state.type == .ofMarking)
      #expect(testSession.state.markedRange == 0 ..< 2)
      return composed
    }

    /// 取 marking 態提示末行（＝「◆  讀音」）之讀音部分。
    func markingReading() -> String {
      let lines = testSession.state.tooltip.components(separatedBy: "\n")
      let readingLine = lines.last ?? ""
      #expect(readingLine.hasPrefix("◆  "), "實際得到：\(testSession.state.tooltip)")
      return String(readingLine.dropFirst(3))
    }

    // ① 增權：提示附記「◆  詞」與「◇  讀音」兩行，且讀音與 marking 態所示一致。
    #expect(prepareMarkedYearMid() == "年中")
    let boostReading = markingReading()
    #expect(!boostReading.isEmpty)
    press(.dataEnterReturn)
    #expect(testSession.state.type == .ofInputting)
    #expect(writtenUserPhrases.last?.value == "年中")
    var lines = testSession.state.tooltip.components(separatedBy: "\n")
    #expect(lines.count == 3, "實際得到：\(testSession.state.tooltip)")
    #expect(lines.first == "i18n:PhraseOperation.AddBoostUserPhraseSucceeded".i18n)
    #expect(lines[1] == "◆  年中", "實際得到：\(testSession.state.tooltip)")
    #expect(lines.last == "◇  \(boostReading)", "實際得到：\(testSession.state.tooltip)")

    // ② 降權：同一組附記行，訊息本身換為降權文案。
    #expect(prepareMarkedYearMid() == "年中")
    let nerfReading = markingReading()
    var nerfEnter = KBEvent.KeyEventData.dataEnterReturn
    nerfEnter.flags = [.shift, .command]
    press(nerfEnter)
    #expect(testSession.state.type == .ofInputting)
    lines = testSession.state.tooltip.components(separatedBy: "\n")
    #expect(lines.count == 3, "實際得到：\(testSession.state.tooltip)")
    #expect(lines.first == "i18n:PhraseOperation.NerfUserPhraseSucceeded".i18n)
    #expect(lines[1] == "◆  年中", "實際得到：\(testSession.state.tooltip)")
    #expect(lines.last == "◇  \(nerfReading)", "實際得到：\(testSession.state.tooltip)")
  }

  /// 附記行只示當前繁簡模式那一列：詞取自標記內容本身，不經繁簡換寫。
  ///
  /// 就地加詞會把同一筆記錄另以跨簡繁換寫後寫入另一模式之片語表；若把兩列都擺進提示，
  /// 使用者會見到兩種字形。此處以「年終／年终」為對：附記行只容前者。
  @Test("SS-UserPhrase-009 Record line only shows the current-mode row")
  func test_SS_UserPhrase_009_RecordLineOnlyShowsCurrentModeRow() throws {
    let marking = IMEState.ofMarking(
      displayTextSegments: ["年終"],
      markedReadings: ["ㄋㄧㄢˊ", "ㄓㄨㄥ"],
      cursor: 0,
      marker: 2,
      rawDisplayTextSegments: ["年終"]
    )
    let parsed = IMEStateParsed(marking)
    let reading = parsed.readingThreadForDisplay
    #expect(!reading.isEmpty)
    let recordLine = parsed.userPhraseOperationRecordLine
    let recordLines = recordLine.components(separatedBy: "\n")
    #expect(recordLines.count == 2, "實際得到：\(recordLine)")
    #expect(recordLines.first == "◆  年終", "實際得到：\(recordLine)")
    #expect(recordLines.last == "◇  \(reading)", "實際得到：\(recordLine)")
    #expect(!recordLine.contains("年终"), "不得把跨簡繁換寫之另一列也擺進提示")
    #expect(recordLine.hasSuffix("◇  \(reading)"), "附記行不得帶尾端換行")
    // 無標記內容時不附記。
    #expect(IMEStateParsed(IMEState.ofEmpty()).userPhraseOperationRecordLine.isEmpty)
  }
}
