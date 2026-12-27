// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import LexiconAssembly

// MARK: - InputSession + Rerank

extension InputSession {
  // MARK: Public

  /// activation／deactivation 與關閉時取消待排程與在途算圖。
  public func resetRerankScheduling() {
    rerankCoordinator?.cancel()
  }

  /// 乾淨 `.ofInputting` 的 Enter 在 triage 前做一次 0.15 秒上限的等待。
  ///
  /// 選字窗、修飾鍵組合與其他狀態一律不等模型；逾時由 coordinator fail-open。
  /// 狂打模式不在 commit 當拍等待或套用 rerank，只遞交使用者當下所見；
  /// 進入此處時直接取消待辦／在途工作。
  public func rerankPrepareForEnter(_ event: KBEvent) {
    guard event.type == .keyDown, event.isEnter else { return }
    if let inputHandler, inputHandler.isFuriousCopilotEligible {
      rerankCoordinator?.cancel()
      return
    }
    guard !event.isHoldingAny([.control, .option, .command, .shift]) else { return }
    guard state.type == .ofInputting, !state.isCandidateContainer, state.hasComposition else { return }
    guard isRerankGateOpen, let inputHandler, let coordinator = rerankCoordinator else { return }
    coordinator.clientBundleIdentifier = clientBundleIdentifier
    _ = coordinator.commitBarrier(inputHandler.assembler)
  }

  /// 按鍵 triage 成功後排程一次 rerank；預設做交易式可見套用，診斷模式可顯式開啟。
  /// 狂打模式改以停手後的 idle debounce 排程，且只作用於 main assembler。
  public func rerankScheduleAfterTriage() {
    guard let inputHandler else { return }
    let furious = inputHandler.isFuriousCopilotEligible
    // 狂打之未完成前方讀音尚未進入 main assembler；此時的 rerank 只會看到較短的前綴，
    // 在讀音固化後即已過期。取消待辦／在途工作並延後到前方讀音結算後再排程。
    if !inputHandler.isFuriousFrontReadingSettledForRerank {
      rerankCoordinator?.cancel()
      return
    }
    guard isRerankGateOpen,
          state.hasComposition
    else { return }
    let generation = inputHandler.assembler.rerankGeneration
    if !furious {
      guard !inputHandler.assembler.isRerankOverlayActive else { return }
    } else if inputHandler.assembler.isRerankOverlayActive,
              rerankCoordinator?.lastEvaluatedGeneration == generation {
      return
    }
    let coordinator = rerankCoordinator ?? makeRerankCoordinator()
    coordinator.clientBundleIdentifier = clientBundleIdentifier
    let furiousIdleNanoseconds: UInt64? = furious
      ? Self.furiousRerankIdleNanoseconds
      : nil
    coordinator.schedule(
      inputHandler.assembler,
      context: rerankContextForScheduling(),
      debounceNanoseconds: furiousIdleNanoseconds,
      inputMode: inputMode
    )
  }

  /// 狂打模式停手重排之 idle 等待（期間任一新鍵皆重新計時）。
  static let furiousRerankIdleNanoseconds: UInt64 = 250_000_000

  // MARK: Internal

  /// 挑選本次 rerank 的 context；優先讀客體，讀不到才回自記緩衝。
  ///
  /// 前文不切在標點或換行；整段前文原樣保留（上限 256），由模型端視窗決定截法。
  /// PCB 溢出尚未結算時直接用自記緩衝，避免與客體已含的同一段前文重複。
  func rerankContextForScheduling() -> String {
    guard !hasPendingRerankCompositionText else { return rerankContext }
    guard let proxy = clientProxy,
          proxy.hasClient(),
          proxy.clientMarkedRange().location != NSNotFound
    else { return rerankContext }
    let anchor = proxy.clientMarkedRange().location
    guard anchor > 0 else { return "" }
    let length = min(anchor, 512)
    let range = NSRange(location: anchor - length, length: length)
    guard let attributed = proxy.clientAttributedSubstring(fromRange: range),
          !attributed.string.isEmpty
    else { return rerankContext }
    return Self.rerankContextSuffix(attributed.string, limit: 256)
  }

  // MARK: Private

  /// 所有 rerank 的共同硬閘門；關閉、per-app、Secure Input 與無組字一律不排程。
  /// 狂打模式改由 Session 的 idle 排程與 copilot overlay 保留機制處理，不再整模式排除。
  /// SCPC（逐字選字）與 CIN（磁帶）模式不使用 DOTF。
  /// 至少要有一個可重排語言段。
  /// 依偏好之繁簡行為，只在允許之繁簡輸入模式啟用 DOTF（含原模型跨腳本模式）。
  private var isRerankGateOpen: Bool {
    guard prefs.useExternalReranker else { return false }
    guard rerankCoordinator?.isCircuitOpen != true else { return false }
    guard !prefs.useSCPCTypingMode, !prefs.cassetteEnabled else { return false }
    let behavior = UserDef.RerankBehaviorWithChineseMode(
      rawValue: prefs.externalRerankerChineseModeBehavior
    ) ?? .notLimited
    guard behavior.allows(inputMode) else { return false }
    guard isActivated else { return false }
    guard !isSecureEventInputEnabledProvider() else { return false }
    guard let proxy = clientProxy, proxy.hasClient() else { return false }
    guard let inputHandler else { return false }
    guard inputHandler.isFuriousFrontReadingSettledForRerank else { return false }
    guard !inputHandler.assembler.rerankSegments().isEmpty else { return false }
    guard !clientBundleIdentifier.isEmpty else { return false }
    guard !prefs.externalRerankerDisabledClients.contains(clientBundleIdentifier) else { return false }
    return true
  }

  private func makeRerankCoordinator() -> LXAssembly.RerankCoordinator {
    let runtime = host.rerankRuntime()
    let coordinator = runtime.makeCoordinator(
      clientBundleIdentifier: clientBundleIdentifier
    )
    coordinator.gate = { [weak self] in
      self?.isRerankGateOpen ?? false
    }
    coordinator.visibleApplyHandler = { [weak self] computation, assembler, generation, client in
      guard let self else { return .failed(.unavailable) }
      return applyRerankVisibly(
        runtime: runtime,
        computation: computation,
        assembler: assembler,
        generation: generation,
        clientBundleIdentifier: client
      )
    }
    rerankCoordinator = coordinator
    return coordinator
  }

  /// 在同一主執行緒回合先以 assembler 的交易重建 IMEState，成功後才切換狀態。
  /// 若 IMEState 重建或 overlay 驗證失敗，Homa 會回滾整段交易，這裡不切換狀態。
  private func applyRerankVisibly(
    runtime: LXAssembly.RerankRuntime,
    computation: LXAssembly.RerankComputation,
    assembler: Homa.Assembler,
    generation: Int,
    clientBundleIdentifier: String?
  )
    -> LXAssembly.RerankOutcome {
    guard let inputHandler, inputHandler.assembler === assembler,
          state.type == .ofInputting || state.type == .ofCandidates
    else { return .failed(.staleGeneration) }
    guard inputHandler.isFuriousFrontReadingSettledForRerank else {
      rerankCoordinator?.cancel()
      return .failed(.staleGeneration)
    }
    if state.type == .ofInputting, inputHandler.backupCursor != nil {
      return .failed(.rejected)
    }
    let oldBackupCursor = inputHandler.backupCursor
    let oldFuriousHighlightOverride = inputHandler.furiousHighlightOverride
    var rebuiltState: IMEState?
    let outcome = runtime.apply(
      computation,
      to: assembler,
      expectedGeneration: generation,
      clientBundleIdentifier: clientBundleIdentifier,
      precommit: { [weak self] _, _ in
        guard let self else { throw Homa.RerankApplyError.ineligiblePath }
        rebuiltState = try rebuildVisibleRerankState(
          assembler: assembler,
          generation: generation
        )
      }
    )
    guard case .applied = outcome, let rebuiltState else {
      inputHandler.backupCursor = oldBackupCursor
      inputHandler.furiousHighlightOverride = oldFuriousHighlightOverride
      return outcome
    }
    switchState(rebuiltState)
    return outcome
  }

  private func rebuildVisibleRerankState(
    assembler: Homa.Assembler,
    generation: Int
  )
    throws
    -> IMEState {
    guard let inputHandler, inputHandler.assembler === assembler else {
      throw Homa.RerankApplyError.ineligiblePath
    }
    let oldState = state
    var newState: IMEState
    switch oldState.type {
    case .ofInputting:
      guard inputHandler.backupCursor == nil else {
        throw Homa.RerankApplyError.ineligiblePath
      }
      newState = inputHandler.generateStateOfInputting()
    case .ofCandidates:
      newState = inputHandler.generateStateOfCandidates(dodge: false)
    default:
      throw Homa.RerankApplyError.ineligiblePath
    }
    guard newState.type == oldState.type else {
      throw Homa.RerankApplyError.ineligiblePath
    }
    if oldState.isCandidateContainer, newState.candidates.isEmpty {
      throw Homa.RerankApplyError.ineligiblePath
    }
    guard assembler.rerankOverlay != nil, assembler.overlayGeneration == generation else {
      throw Homa.RerankApplyError.ineligiblePath
    }
    let displayLength = newState.displayedText.count
    newState.cursor = min(max(oldState.cursor, 0), displayLength)
    newState.marker = min(max(oldState.marker, 0), displayLength)
    newState.data.isProvisional = oldState.data.isProvisional
    newState.tooltip = oldState.tooltip
    newState.tooltipDuration = oldState.tooltipDuration
    newState.tooltipBackupForInputting = oldState.tooltipBackupForInputting
    if let oldIndex = oldState.highlightedCandidateIndex,
       oldState.candidates.indices.contains(oldIndex),
       !newState.candidates.isEmpty {
      let oldCandidate = oldState.candidates[oldIndex]
      let mappedIndex = newState.candidates.firstIndex {
        $0.value == oldCandidate.value && $0.keyArray == oldCandidate.keyArray
      } ?? newState.candidates.firstIndex {
        $0.value == oldCandidate.value
      } ?? min(oldIndex, newState.candidates.count - 1)
      newState.highlightedCandidateIndex = mappedIndex
    }
    return newState
  }

  private static func rerankContextSuffix(_ text: String, limit: Int) -> String {
    guard text.count > limit else { return text }
    return String(text.suffix(limit))
  }
}
