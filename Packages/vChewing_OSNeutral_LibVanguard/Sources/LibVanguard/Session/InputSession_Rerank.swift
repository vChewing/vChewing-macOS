// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import LexiconAssembly

// MARK: - InputSession + Rerank

extension InputSession {
  // MARK: Public

  /// P416：activation／deactivation 與關閉時取消待排程與在途算圖。
  public func resetRerankScheduling() {
    rerankCoordinator?.cancel()
  }

  /// P416：乾淨 `.ofInputting` 的 Enter 在 triage 前做一次 0.15 秒上限的等待。
  ///
  /// 選字窗、修飾鍵組合與其他狀態一律不等模型；逾時由 coordinator fail-open。
  public func rerankPrepareForEnter(_ event: KBEvent) {
    guard event.type == .keyDown,
          event.isEnter,
          !event.isHoldingAny([.control, .option, .command, .shift])
    else { return }
    guard state.type == .ofInputting, !state.isCandidateContainer, state.hasComposition else { return }
    guard isRerankGateOpen, let inputHandler, let coordinator = rerankCoordinator else { return }
    coordinator.clientBundleIdentifier = clientBundleIdentifier
    _ = coordinator.commitBarrier(inputHandler.assembler)
  }

  /// P416：按鍵 triage 成功後排程一次 rerank；診斷模式只記錄，不改可見組字。
  public func rerankScheduleAfterTriage() {
    guard isRerankGateOpen,
          state.hasComposition,
          let inputHandler
    else { return }
    let coordinator = rerankCoordinator ?? makeRerankCoordinator()
    coordinator.clientBundleIdentifier = clientBundleIdentifier
    coordinator.isDiagnosticMode = true
    coordinator.schedule(
      inputHandler.assembler,
      context: rerankContextForScheduling()
    )
  }

  // MARK: Internal

  /// P416：挑選本次 rerank 的 context；優先讀客體，讀不到才回自記緩衝。
  ///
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

  /// 所有 rerank 的共同硬閘門；關閉、per-app、Secure Input、狂打與無組字一律不排程。
  private var isRerankGateOpen: Bool {
    guard prefs.useExternalReranker else { return false }
    guard isActivated else { return false }
    guard !isSecureEventInputEnabledProvider() else { return false }
    guard let proxy = clientProxy, proxy.hasClient() else { return false }
    guard let inputHandler, !inputHandler.isFuriousCopilotEligible else { return false }
    guard inputHandler.assembler.length > 0 else { return false }
    guard !clientBundleIdentifier.isEmpty else { return false }
    guard !prefs.externalRerankerDisabledClients.contains(clientBundleIdentifier) else { return false }
    return true
  }

  private func makeRerankCoordinator() -> LXAssembly.RerankCoordinator {
    let coordinator = host.rerankRuntime().makeCoordinator(
      clientBundleIdentifier: clientBundleIdentifier
    )
    coordinator.gate = { [weak self] in
      self?.isRerankGateOpen ?? false
    }
    coordinator.isDiagnosticMode = true
    rerankCoordinator = coordinator
    return coordinator
  }

  private static func rerankContextSuffix(_ text: String, limit: Int) -> String {
    guard text.count > limit else { return text }
    return String(text.suffix(limit))
  }
}
