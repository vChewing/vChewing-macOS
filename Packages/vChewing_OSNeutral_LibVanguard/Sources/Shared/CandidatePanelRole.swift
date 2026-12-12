// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

// MARK: - CandidatePanelRole

/// 選字窗所扮演的角色：即「這扇窗為什麽存在」。
///
/// 選字窗（`TDK4AppKit`／`GSI4AppKit`）只有一個窗體，卻服務六種用途：一般選字、狂打 copilot、
/// 磁帶快選、符號選單、服務選單、關聯詞語。角色由候選之**產生端**寫入 ``IMEStateData``，
/// 窗體只問角色一次（`CtlCandidateDelegate.candidatePanelRole`），其餘頁面契約一律由本型別之
/// 導出表查得——窗體不再自行拼湊 delegate 上那十餘個 bool。
///
/// - Important: 本型別住 `Shared`（OS-neutral 之最低層）而非 `TDK4AppKit`：角色之產生端
///   （`IMEState`／`InputHandler`／`Session`）住 `LibVanguard`，角色若住 GUI 套件即成反向依賴。
/// - Important: 空位之 case 必作 ``ofNone``、不得作 `none`——`CandidatePanelRole.none` 會與
///   `Optional.none` 在 `guard let`／`??` 之推導上互相遮蔽，而本型別恰大量出現於 `Optional`。
/// - Note: 原始值刻意不與 ``StateType`` 之字串相同（`.ofSymbolTable` ≠ ``ofSymbolMenu``）：
///   兩者為不同軸（打字態械 vs 窗的角色），同名會日後被誤當同義。
public enum CandidatePanelRole: String, CaseIterable, Sendable {
  /// 窗不該存在：收窗，或當前語境並非候選容器。
  case ofNone = "None"
  /// 一般選字窗（含未進入狂打之快速候選）。
  case ofCandidates = "Candidates"
  /// 狂打 copilot 窗（含雙拼之待配首鍵）：只灌滿第一頁、頂部帶未完成讀音 pane。
  case ofFuriousCopilot = "FuriousCopilot"
  /// 磁帶快選候選（其 `keyArray` 恆為 `["_"]`）。
  case ofCassetteQuickSet = "CassetteQuickSet"
  /// 符號選單（`CandidateNode` 樹）。
  case ofSymbolMenu = "SymbolMenu"
  /// 服務選單：符號選單之一種，其節點自身帶有候選文句服務。
  case ofServiceMenu = "ServiceMenu"
  /// 關聯詞語。
  case ofAssociates = "Associates"
}

// MARK: - 嵌套型別

extension CandidatePanelRole {
  /// 頁碼樣式：只依角色與「是否截斷」「行數」即可決定。
  public enum PageLabelStyle: Sendable {
    /// 精確頁碼：「3/42」。
    case exact
    /// 以省略號示意仍有更多候選（單行截斷時用，免 `>= n` 擠壓單行版面）。
    case ellipsis
    /// 「>= 6」：多行截斷時示意資料池內僅載入第一頁。
    case atLeast
  }

  /// 底部提示之樣式（見 ``tooltipStyle(cassetteEnabled:)``）。
  public enum TooltipStyle: Sendable {
    case none
    /// 關聯詞語：`⇧`／「按住 Shift 選擇關聯詞語」。
    case associates
    /// 狂打 copilot 窗：`⇧`＋選字鍵就地選字。
    case furiousCopilot
    /// 快速候選：`⚡️`／`⬆️`。
    case quickCandidates
    /// 磁帶：`📼`。
    case cassette
    /// 服務選單：`🌎`。
    case serviceMenu
  }
}

// MARK: - 頁面契約之導出表

extension CandidatePanelRole {
  /// 該角色是否只灌滿第一頁（現行 `CandidatePool4AppKit.isCandidateListTruncated` 之來源）。
  ///
  /// 狂打 copilot 窗之鍵盤可及範圍本就只有第一頁；其餘候選由標準選字窗負責。
  public var fillsFirstPageOnly: Bool { self == .ofFuriousCopilot }

  /// 該角色是否顯示頂部 pane（未完成讀音）。現行僅 copilot 窗有之。
  public var showsTopCaptionPane: Bool { self == .ofFuriousCopilot }

  /// 該角色是否允許讀音 disambiguation。
  ///
  /// 符號選單與服務選單**不顯示**：其候選之 `keyArray` 恆為 `[""]`，而資料池原以
  /// 「`keyArray` 是否以 `_` 開頭」作護欄——該護欄擋得住磁帶快選（`["_"]`）、擋不住符號選單。
  /// 故此處為符號選單新立契約；磁帶快選之「不顯示」則仍由該護欄維持。
  public var showsReadingDisambiguation: Bool {
    switch self {
    case .ofAssociates, .ofCandidates, .ofCassetteQuickSet, .ofFuriousCopilot: return true
    case .ofNone, .ofServiceMenu, .ofSymbolMenu: return false
    }
  }

  /// 該角色是否**不問偏好亦須縱排**。角色之介入方式是「與偏好取或」，不是取代偏好。
  public var prefersVertical: Bool { self == .ofServiceMenu }

  /// 該角色是否**不問偏好亦須單行**。角色之介入方式是「與偏好取或」，不是取代偏好。
  ///
  /// - Note: 磁帶快選亦在列：其狀態為 `.ofInputting`，在角色分立之前與 copilot 窗共用同一條
  ///   「inputting ＋ 候選容器 ⇒ 單行」之取或式。本 phase 不改使用者可見行為，故沿之。
  /// - Note: copilot 那一格是**容後改易之開關**：日後若放開多行，只須動這一格加測試。
  public var prefersSingleLine: Bool {
    switch self {
    case .ofCassetteQuickSet, .ofFuriousCopilot, .ofServiceMenu: return true
    case .ofAssociates, .ofCandidates, .ofNone, .ofSymbolMenu: return false
    }
  }

  /// 該角色是否允許右鍵選單。客體黑名單**不屬角色**（屬客體政策），由會話側另行合取。
  public var allowsContextMenu: Bool { self == .ofCandidates }

  /// 該角色之候選清單是否因「只灌滿第一頁」而被截斷。
  /// - Parameters:
  ///   - candidateCount: 產生端交來之候選總數。
  ///   - firstPageCapacity: 第一頁之容量（＝行容量 × 每頁行數）。
  public func truncatesList(candidateCount: Int, firstPageCapacity: Int) -> Bool {
    fillsFirstPageOnly && candidateCount > firstPageCapacity
  }

  /// 依角色與行數決定頁碼樣式。
  /// - Parameters:
  ///   - isTruncated: 候選清單是否已被截斷（見 ``truncatesList(candidateCount:firstPageCapacity:)``）。
  ///   - lineCount: 資料池內既有之候選行數。
  public func pageLabelStyle(isTruncated: Bool, lineCount: Int) -> PageLabelStyle {
    guard isTruncated else { return .exact }
    return lineCount <= 1 ? .ellipsis : .atLeast
  }

  /// 依角色決定底部提示之樣式。文案本身住 i18n、不屬角色。
  /// - Parameter cassetteEnabled: 磁帶模式是否啟用（磁帶之提示優先於服務選單，沿既有分支序）。
  public func tooltipStyle(cassetteEnabled: Bool) -> TooltipStyle {
    switch self {
    case .ofAssociates: return .associates
    case .ofFuriousCopilot: return .furiousCopilot
    case .ofCassetteQuickSet: return .quickCandidates
    case .ofCandidates, .ofServiceMenu, .ofSymbolMenu:
      // 磁帶之提示分支在既有 else-if 鏈中先於服務選單，故服務選單於磁帶模式下亦取磁帶提示。
      // 本 phase 之驗收係行為等價，故沿之；兩者是否該分家另案處理。
      if cassetteEnabled { return .cassette }
      return self == .ofServiceMenu ? .serviceMenu : .none
    case .ofNone: return .none
    }
  }
}
