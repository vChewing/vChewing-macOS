// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import Testing

@testable import Shared

// MARK: - CandidatePanelRoleTests

/// 選字窗角色之導出表：窗體自此只問角色一次，其餘頁面契約一律查表。
///
/// 本檔只驗**純值**（角色 → 旗標）；「狀態寫入了哪個角色」住
/// `LibVanguardTests/SessionTests_CandidatePanelRole.swift`，「角色下推至資料池後之頁面
/// （截斷、頁碼、讀音 disambiguation）」住 `TDK4AppKitTests`。
@Suite("CandidatePanelRole")
struct CandidatePanelRoleTests {
  // MARK: Internal

  @Test
  func derivationTableCoversEveryCase() throws {
    #expect(CandidatePanelRole.allCases.count == Self.expectedFlags.count)
    for role in CandidatePanelRole.allCases {
      let flags = try #require(Self.expectedFlags[role], "角色 \(role.rawValue) 未登錄於導出表")
      #expect(role.fillsFirstPageOnly == flags.fillsFirstPageOnly, "\(role.rawValue) fillsFirstPageOnly")
      #expect(role.showsTopCaptionPane == flags.showsTopCaptionPane, "\(role.rawValue) showsTopCaptionPane")
      #expect(role.showsReadingDisambiguation == flags.showsReadingDisambiguation, "\(role.rawValue) disambiguation")
      #expect(role.prefersVertical == flags.prefersVertical, "\(role.rawValue) prefersVertical")
      #expect(role.prefersSingleLine == flags.prefersSingleLine, "\(role.rawValue) prefersSingleLine")
      #expect(role.allowsContextMenu == flags.allowsContextMenu, "\(role.rawValue) allowsContextMenu")
    }
  }

  @Test
  func rawValuesAreDistinctFromStateType() {
    // 角色與 `StateType` 是不同軸：`.ofSymbolMenu` 不得與 `.ofSymbolTable` 同字。
    #expect(CandidatePanelRole.ofSymbolMenu.rawValue == "SymbolMenu")
    #expect(CandidatePanelRole.ofSymbolMenu.rawValue != StateType.ofSymbolTable.rawValue)
    #expect(Set(CandidatePanelRole.allCases.map(\.rawValue)).count == CandidatePanelRole.allCases.count)
  }

  @Test
  func onlyTheCopilotRoleTruncatesTheList() {
    let allRoles = CandidatePanelRole.allCases
    #expect(
      allRoles.filter { $0.truncatesList(candidateCount: 7, firstPageCapacity: 6) }
        == [.ofFuriousCopilot]
    )
    for role in allRoles {
      #expect(!role.truncatesList(candidateCount: 6, firstPageCapacity: 6), "\(role.rawValue) 恰滿一頁不截斷")
      #expect(!role.truncatesList(candidateCount: 0, firstPageCapacity: 6), "\(role.rawValue) 空清單不截斷")
    }
  }

  @Test
  func pageLabelStyleFollowsRoleAndLineCount() {
    #expect(CandidatePanelRole.ofCandidates.pageLabelStyle(isTruncated: false, lineCount: 3) == .exact)
    #expect(CandidatePanelRole.ofCandidates.pageLabelStyle(isTruncated: true, lineCount: 1) == .ellipsis)
    #expect(CandidatePanelRole.ofCandidates.pageLabelStyle(isTruncated: true, lineCount: 4) == .atLeast)
  }

  @Test
  func tooltipStyleFollowsRoleAndCassetteFlag() {
    for role in CandidatePanelRole.allCases {
      let plain = role.tooltipStyle(cassetteEnabled: false)
      let cassette = role.tooltipStyle(cassetteEnabled: true)
      let expected = Self.expectedTooltipStyles[role]
      #expect(plain == expected?.plain, "\(role.rawValue) tooltip（磁帶關）")
      #expect(cassette == expected?.cassette, "\(role.rawValue) tooltip（磁帶開）")
    }
  }

  // MARK: Private

  private struct Flags {
    let fillsFirstPageOnly: Bool
    let showsTopCaptionPane: Bool
    let showsReadingDisambiguation: Bool
    let prefersVertical: Bool
    let prefersSingleLine: Bool
    let allowsContextMenu: Bool
  }

  private static let expectedFlags: [CandidatePanelRole: Flags] = [
    .ofNone: .init(
      fillsFirstPageOnly: false, showsTopCaptionPane: false, showsReadingDisambiguation: false,
      prefersVertical: false, prefersSingleLine: false, allowsContextMenu: false
    ),
    .ofCandidates: .init(
      fillsFirstPageOnly: false, showsTopCaptionPane: false, showsReadingDisambiguation: true,
      prefersVertical: false, prefersSingleLine: false, allowsContextMenu: true
    ),
    .ofFuriousCopilot: .init(
      fillsFirstPageOnly: true, showsTopCaptionPane: true, showsReadingDisambiguation: true,
      prefersVertical: false, prefersSingleLine: true, allowsContextMenu: false
    ),
    .ofCassetteQuickSet: .init(
      fillsFirstPageOnly: false, showsTopCaptionPane: false, showsReadingDisambiguation: true,
      prefersVertical: false, prefersSingleLine: true, allowsContextMenu: false
    ),
    .ofSymbolMenu: .init(
      fillsFirstPageOnly: false, showsTopCaptionPane: false, showsReadingDisambiguation: false,
      prefersVertical: false, prefersSingleLine: false, allowsContextMenu: false
    ),
    .ofServiceMenu: .init(
      fillsFirstPageOnly: false, showsTopCaptionPane: false, showsReadingDisambiguation: false,
      prefersVertical: true, prefersSingleLine: true, allowsContextMenu: false
    ),
    .ofAssociates: .init(
      fillsFirstPageOnly: false, showsTopCaptionPane: false, showsReadingDisambiguation: true,
      prefersVertical: false, prefersSingleLine: false, allowsContextMenu: false
    ),
  ]

  private static let expectedTooltipStyles: [
    CandidatePanelRole: (plain: CandidatePanelRole.TooltipStyle, cassette: CandidatePanelRole.TooltipStyle)
  ] = [
    .ofNone: (.none, .none),
    .ofCandidates: (.none, .cassette),
    .ofFuriousCopilot: (.furiousCopilot, .furiousCopilot),
    .ofCassetteQuickSet: (.quickCandidates, .quickCandidates),
    .ofSymbolMenu: (.none, .cassette),
    .ofServiceMenu: (.serviceMenu, .cassette),
    .ofAssociates: (.associates, .associates),
  ]
}
