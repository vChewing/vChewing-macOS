// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import SwiftExtension

// MARK: - ClientMarkedRangeProbeResult

private enum ClientMarkedRangeProbeResult {
  case matches
  case mismatch
  case unavailable
}

// MARK: - 狀態調度 (State Handling)

extension SessionProtocol {
  /// 覆寫 SessionCoreProtocol 的 debugLogCondition，
  /// 使用 Session 自身的 prefs 來判斷是否啟用 debug log。
  var debugLogCondition: Bool {
    prefs.isDebugModeEnabled
  }

  public func updateCompositionBufferDisplay() {
    let display: Bool? = switch state.type {
    case .ofDeactivated: nil // macOS 不處理這個狀態。
    case .ofAbortion, .ofCommitting, .ofEmpty: false
    case .ofInputting: true
    case .ofMarking: true
    case .ofAssociates, .ofCandidates, .ofSymbolTable: true
    }
    guard let display else { return }
    if display {
      setInlineDisplayWithCursor()
    } else {
      clearInlineDisplay()
    }
    updatePopupDisplayWithCursor()
  }

  /// 浮動組字窗當下是否應顯示。此亦為「該視窗是否應對『收合所有面板』之請求免疫」之
  /// 唯一判準：該請求為一過性、且其落地得經數拍延遲，不得收掉當下仍要求顯示之視窗。
  /// 非現行 Session 者不主張顯示——切換客體時殘骸須能被收掉。
  public var isPopupCompositionBufferDesired: Bool {
    isCurrentSession && state.hasComposition && clientMitigationLevel >= 2
  }

  /// 將上述判準同步給浮動組字窗。狀態若逕行歸零（不經 `switchState`，如啟用路徑），
  /// 便不會有 `updateCompositionBufferDisplay()` 之呼叫，須由歸零之處手動同步。
  public func syncPopupCompositionBufferRetention() {
    ui?.pcb?.isRetainedOnCloseRequest = isPopupCompositionBufferDesired
  }

  /// 浮動組字窗的顯示判定
  public func updatePopupDisplayWithCursor() {
    guard isCurrentSession else { return }
    let isPCBDesired = isPopupCompositionBufferDesired
    syncPopupCompositionBufferRetention()
    if isPCBDesired {
      updateVerticalTypingStatus()
      // 浮動組字窗（PCB）顯示時，若打字模式提示（statusUI）仍在顯示則將其收起：
      // 提示為一過性、組字開始時任務已完成；PCB 於 activation 之後才出現、顯示當下的
      // 抬升避讓鞭長莫及，直接收起可避免提示窗擋住 PCB（含 PCB 字級放大之場合）。
      if ui?.statusUI?.isShown == true {
        ui?.statusUI?.hide()
      }
      ui?.pcb?.isTypingDirectionVertical = isVerticalTyping
      ui?.pcb?.sync(
        accent: clientAccentColor,
        locale: localeForFontFallbacks
      )
      ui?.pcb?.show(
        state: state, at: lineHeightRect(zeroCursor: true).origin
      )
    } else {
      ui?.pcb?.hide()
    }
  }

  /// 如果當前狀態含有「組字結果內容」、或者有選字窗內容、或者存在正在輸入的字根/讀音，則在組字區內顯示游標。
  /// 非 PCB 內文組字區是否禁用分段式粗型下劃線。
  public func shouldDisableSegmentedThickUnderlineForInlineDisplay() -> Bool {
    guard clientMitigationLevel < 2 else { return false }
    return effectiveClientTraits.disableSegmentedThickUnderline
  }

  public func setInlineDisplayWithCursor() {
    var attrStr: NSAttributedString = attributedStringSecured.value
    // 防禦：當狀態處於組字中（hasComposition）但內文組字區內容為空時，
    // 使用 guarded placeholder 填補，避免 inline display 為空導致
    // IMK 誤判 composition 已結束、將 keyboard event 洩漏給客體應用。
    // doSetMarkedText 的快取機制會確保相同 placeholder 不會觸發重複的 setMarkedText 呼叫。
    if attrStr.string.isEmpty, state.hasComposition {
      attrStr = IMEStateParsed(state).attributedStringPlaceholder
    }
    // 包括早期版本的騰訊 QQNT 在內，有些客體的 client.setMarkedText() 無法正常處理 .thick 下劃線。
    mitigation: if clientMitigationLevel < 2 {
      guard state.type == .ofMarking || state.isCandidateContainer else { break mitigation }
      guard shouldDisableSegmentedThickUnderlineForInlineDisplay() else { break mitigation }
      let neo = NSMutableAttributedString(attributedString: attributedStringSecured.value)
      let rangeNeo = NSRange(location: 0, length: neo.string.utf16.count)
      // 不能用 .thick，否則會看不到游標；setAttributes 會替換掉既有的 attributes。
      neo.setAttributes(IMEStateParsed.AttrStrULStyle.single.getDict(), range: rangeNeo)
      attrStr = neo
    }
    doSetMarkedText(attrStr)
  }

  /// 在處理某些「沒有組字區內容顯示」且「不需要攔截某些按鍵處理」的狀態時使用的函式，會清空螢幕上顯示的組字區。
  public func clearInlineDisplay(forceAsync: Bool = false) {
    doSetMarkedText(NSAttributedString(string: ""), forceAsync: forceAsync)
  }

  /// 遞交組字區內容。
  /// 注意：必須在 IMK 的 commitComposition 函式當中也間接或者直接執行這個處理。
  public func commit(text: String, clearDisplayBeforeCommit: Bool) {
    performCommit(
      text: text,
      clearDisplayBeforeCommit: clearDisplayBeforeCommit,
      isIntermediate: false
    )
  }

  public func commitIntermediate(text: String) {
    performCommit(
      text: text,
      clearDisplayBeforeCommit: !effectiveClientTraits.retainMarkedTextOnIntermediateCommit,
      isIntermediate: true
    )
  }

  private func performCommit(
    text: String,
    clearDisplayBeforeCommit: Bool,
    isIntermediate: Bool
  ) {
    guard !text.isEmpty else {
      if !isIntermediate { recordRerankCommittedText("", isIntermediate: false) }
      return
    }
    // WeChat 相容所需。
    if clearDisplayBeforeCommit {
      clearInlineDisplay()
    }
    let phE = prefs.phraseReplacementEnabled && text.count > 1
    var text = text.trimmingCharacters(in: .newlines)
    var replaced = false
    if phE, let queried = inputHandler?.currentLM.lxQuerier.replacementValue(for: text) {
      replaced = true
      text = queried
    }
    var buffer = host.kanjiConversionIfRequired(text)
    if phE, !replaced, let queried = inputHandler?.currentLM.lxQuerier.replacementValue(for: buffer) {
      buffer = host.kanjiConversionIfRequired(queried)
    }

    func doCommit(_ theBuffer: String) {
      if let ctl = clientProxy {
        ctl.clientTextInsertion(with: theBuffer, replacementRange: replacementRange())
      }
    }

    recordRerankCommittedText(buffer, isIntermediate: isIntermediate)
    asyncOnMain(bypassAsync: !isServingIMEItself || OSUtils.isRunningUnitTests) {
      doCommit(buffer)
    }
  }

  /// IMK 有如下限制：
  /// 1. 內文組字區要想顯示游標的話，所有下劃線的粗細必須相等。
  /// 2. 如果所有線段粗細相等的話，給 client().setMarkedText() 塞入的 selectionRange 的長度必須得是 0。
  /// 不然的話，游標會頑固地出現在內文組字區的正前方（文字輸入順序上的前方）。
  /// 3. 從 macOS 14 開始，粗細相等的相鄰下劃線會顯示成一整個線段。該行為改變恐怕是 macOS 故意所為。
  ///
  /// 於是乎，此處特地針對 .ofInputtingState 專門將內文組字區的 marker 設定到 cursor 的位置。
  /// 這是一招隔山打牛的方法，讓此時的 selectionRange 的長度必定是 0。
  public func getMitigatedState(_ givenState: State) -> State {
    var givenState = givenState
    if givenState.type == .ofInputting, clientMitigationLevel < 2 {
      givenState.data.marker = givenState.data.cursor
    }
    return givenState
  }

  /// 把 setMarkedText 包裝一下，按需啟用 GCD。
  /// - Remark: 內文組字區該在哪裡出現，得由客體軟體來作主。
  /// - Parameters:
  ///   - string: 要設定顯示的內容，必須得是 NSAttributedString（否則不顯示下劃線）且手動定義過下劃線。
  ///   警告：replacementRange 不要亂填，否則會在 Microsoft Office 等軟體內出現故障。
  ///   該功能是給某些想設計「重新組字」功能的輸入法設計的，但一字多音的漢語在注音/拼音輸入這方面不適用這個輸入法特性。
  public func doSetMarkedText(
    _ string: NSAttributedString,
    allowAsync: Bool = true,
    forceAsync: Bool = false
  ) {
    let range = attributedStringSecured.range
    let proxy = clientProxy
    let identity = proxy.map { ObjectIdentifier($0 as AnyObject) }
    let cached = recentMarkedText
    let isSameClient = identity != nil && cached.clientIdentity == identity
    let isSameText = cached.text.map { string.isEqual(to: $0) } ?? false
    let isSameSelection = cached.selectionRange == range
    let cachedIsEmpty = cached.text?.string.isEmpty ?? true
    let inheritedReliability: Bool? = if !isSameClient {
      nil
    } else if isSameText {
      cached.clientReportsMarkedRange
    } else {
      cached.clientReportsMarkedRange == true ? true : nil
    }
    var resolvedReplacement: NSRange?
    var verifyClientMarkedRangeAfterDelivery = false

    if string.string.isEmpty, cachedIsEmpty {
      // 啟用／停用等 IMK 伺服器回呼內，客體正在等待本輸入法回覆；此時同步反問其
      // marked range 會令兩邊互等，使客體（如 Logic Pro）卡到逾時（1～3 秒）。
      // 故此期間恢復 5.2.2 之舊制：快取已空即省略；回呼之外仍照舊探測客體。
      guard !isInServerLifecycleCallback else { return }
      // 舊制於「快取亦已為空」時直接 no-op；但仍須確認客體未殘留 marked text。
      if let proxy {
        if isSameClient, cached.clientReportsMarkedRange == false { return }
        switch probeClientMarkedRange(proxy, matching: string) {
        case .matches, .unavailable:
          recentMarkedText = makeMarkedTextSnapshot(
            text: string,
            selectionRange: range,
            replacementRange: replacementRange(),
            clientIdentity: identity,
            clientReportsMarkedRange: inheritedReliability
          )
          return
        case .mismatch:
          break
        }
      } else {
        return
      }
    } else if isSameClient, isSameText, isSameSelection {
      let replacement = replacementRange()
      resolvedReplacement = replacement
      if cached.replacementRange == replacement {
        // 客體無法確認 markedRange 時，維持舊制「只信快取」之省略路徑。
        if cached.clientReportsMarkedRange == false { return }
        if let proxy {
          // 伺服器回呼內不得同步反問客體，改走下方之非同步派送路徑。
          if !isInServerLifecycleCallback {
            switch probeClientMarkedRange(proxy, matching: string) {
            case .matches:
              recentMarkedText.clientReportsMarkedRange = true
              return
            case .unavailable:
              return
            case .mismatch:
              verifyClientMarkedRangeAfterDelivery = true
            }
          }
        } else {
          return
        }
      }
    }

    let replacement = resolvedReplacement ?? replacementRange()
    // 得複製一份，因為 NSAttributedString 不支援 Sendable 特性。
    let newString = string.copy() as? NSAttributedString ?? .init(string: string.string)
    let snapshot = makeMarkedTextSnapshot(
      text: string,
      selectionRange: range,
      replacementRange: replacement,
      clientIdentity: identity,
      clientReportsMarkedRange: inheritedReliability
    )
    let scheduler = (self as? InputSession)?.markedTextAsyncScheduler
    // 伺服器回呼內一律非同步派送：回呼期間不得同步呼叫客體。
    let forceAsyncDelivery = forceAsync || isInServerLifecycleCallback
    var async = allowAsync && (forceAsyncDelivery || scheduler != nil || !OSUtils.isRunningUnitTests)
    if !forceAsyncDelivery {
      async = async && (isServingIMEItself || !isActivated)
    }
    let deliver: () -> () = { [weak self] in
      guard let this = self else { return }
      guard let proxy = this.clientProxy,
            proxy.hasClient(),
            snapshot.clientIdentity == nil
            || snapshot.clientIdentity == ObjectIdentifier(proxy as AnyObject)
      else {
        this.invalidateRecentMarkedText(ifMatching: snapshot)
        return
      }
      guard this.recentMarkedTextMatches(snapshot) else { return }
      var delivered = snapshot
      delivered.clientIdentity = ObjectIdentifier(proxy as AnyObject)
      proxy.clientMarkedTextSetup(
        with: newString,
        selectionRange: range,
        replacementRange: replacement
      )
      this.recentMarkedText = delivered
      if verifyClientMarkedRangeAfterDelivery {
        this.updateClientMarkedRangeReliability(afterDeliveryTo: proxy, matching: string)
      }
    }
    if async {
      recentMarkedText = snapshot
      if let scheduler {
        scheduler(deliver)
      } else {
        asyncOnMain(bypassAsync: false) { deliver() }
      }
      return
    }
    guard let proxy, proxy.hasClient() else { return }
    proxy.clientMarkedTextSetup(
      with: newString,
      selectionRange: range,
      replacementRange: replacement
    )
    recentMarkedText = snapshot
    if verifyClientMarkedRangeAfterDelivery {
      updateClientMarkedRangeReliability(afterDeliveryTo: proxy, matching: string)
    }
  }

  private func makeMarkedTextSnapshot(
    text: NSAttributedString,
    selectionRange: NSRange,
    replacementRange: NSRange,
    clientIdentity: ObjectIdentifier?,
    clientReportsMarkedRange: Bool?
  )
    -> RecentMarkedTextState {
    markedTextDeliveryGeneration &+= 1
    return RecentMarkedTextState(
      text: text,
      selectionRange: selectionRange,
      replacementRange: replacementRange,
      clientIdentity: clientIdentity,
      clientReportsMarkedRange: clientReportsMarkedRange,
      deliveryGeneration: markedTextDeliveryGeneration
    )
  }

  private func probeClientMarkedRange(
    _ proxy: any SessionClientProxy,
    matching string: NSAttributedString
  )
    -> ClientMarkedRangeProbeResult {
    let marked = proxy.clientMarkedRange()
    if marked.length == NSNotFound { return .unavailable }
    if string.string.isEmpty {
      return marked.location == NSNotFound || marked.length == 0 ? .matches : .mismatch
    }
    return marked.location != NSNotFound
      && marked.length == string.string.utf16.count ? .matches : .mismatch
  }

  private func updateClientMarkedRangeReliability(
    afterDeliveryTo proxy: any SessionClientProxy,
    matching string: NSAttributedString
  ) {
    switch probeClientMarkedRange(proxy, matching: string) {
    case .matches:
      recentMarkedText.clientReportsMarkedRange = true
    case .mismatch:
      if recentMarkedText.clientReportsMarkedRange != true {
        recentMarkedText.clientReportsMarkedRange = false
      }
    case .unavailable:
      break
    }
  }

  private func recentMarkedTextMatches(_ snapshot: RecentMarkedTextState) -> Bool {
    let cached = recentMarkedText
    guard cached.clientIdentity == snapshot.clientIdentity,
          cached.selectionRange == snapshot.selectionRange,
          cached.replacementRange == snapshot.replacementRange,
          cached.deliveryGeneration == snapshot.deliveryGeneration
    else { return false }
    switch (cached.text, snapshot.text) {
    case let (cachedText?, snapshotText?):
      return cachedText.isEqual(to: snapshotText)
    case (nil, nil):
      return true
    case (_, nil), (nil, _):
      return false
    }
  }

  private func invalidateRecentMarkedText(ifMatching snapshot: RecentMarkedTextState) {
    guard recentMarkedTextMatches(snapshot) else { return }
    recentMarkedText = RecentMarkedTextState()
  }
}
