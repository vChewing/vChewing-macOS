// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import Homa
import Shared
import SwiftExtension

extension LXAssembly.RerankSession {
  /// 指定用戶端是否允許啟用外部 reranker。
  /// - Parameter bundleIdentifier: 客體 app 的 bundle identifier；`nil` 或空字串視為未知用戶端。
  public func isEnabled(forClientBundleIdentifier bundleIdentifier: String?) -> Bool {
    guard isEnabled else { return false }
    guard let bundleIdentifier, !bundleIdentifier.isEmpty else { return true }
    return !prefs.externalRerankerDisabledClients.contains(bundleIdentifier)
  }

  /// 清除 backend 因連續失敗留下的停用狀態；下一個合格的 rerank 會重新嘗試。
  public func resetFailureState() {
    holder.resetFailureState()
  }

  /// 主執行緒的準備階段：驗證開關、取得候選與 generation，但完全不碰 backend。
  public func prepare(
    _ assembler: Homa.Assembler,
    context: String,
    clientBundleIdentifier: String? = nil,
    inputMode: Shared.InputMode = .imeModeNULL
  )
    -> LXAssembly.RerankPreparation {
    guard isEnabled(forClientBundleIdentifier: clientBundleIdentifier) else {
      return .skip(.disabled)
    }
    // SCPC（逐字選字）與 CIN（磁帶）模式不使用 DOTF。
    guard !prefs.useSCPCTypingMode, !prefs.cassetteEnabled else {
      return .skip(.disabled)
    }
    // 繁簡模式閘門與轉換方向一律在主執行緒依呼叫端之輸入模式定案，寫入快照。
    let behavior = UserDef.RerankBehaviorWithChineseMode(
      rawValue: prefs.externalRerankerChineseModeBehavior
    ) ?? .notLimited
    guard behavior.allows(inputMode) else {
      return .skip(.disabled)
    }
    let textConversion = behavior.textConversion(for: inputMode)
    // DOTF 以語言段為重排單位；少於兩個語言鍵的段不重排。
    let segments = assembler.rerankSegments()
    guard !segments.isEmpty,
          let baseline = assembler.nBest(limit: 1).first
    else {
      return .skip(.noEligibleCandidates)
    }
    var tasks = [LXAssembly.RerankSegmentRequest]()
    for segment in segments {
      guard let candidates = assembler.eligibleRerankCandidates(
        for: segment,
        limit: candidateLimit
      ),
        !candidates.isEmpty
      else { continue }
      let requestCandidates = candidates.compactMap {
        assembler.rerankSegmentPath(of: $0, in: segment)
      }
      guard requestCandidates.count == candidates.count else { continue }
      tasks.append(LXAssembly.RerankSegmentRequest(
        segment: segment,
        candidates: candidates,
        requestCandidates: requestCandidates,
        readingChain: requestCandidates[0].readingKeys.flatMap { $0 }
      ))
    }
    guard !tasks.isEmpty else { return .skip(.noEligibleCandidates) }
    let snapshot = LXAssembly.RerankRequestSnapshot(
      generation: assembler.rerankGeneration,
      epoch: holder.epoch,
      baseline: baseline,
      context: context,
      tasks: tasks,
      effectivenessRate: prefs.externalRerankerEffectivenessRate,
      textConversion: textConversion
    )
    return .ready(snapshot)
  }

  /// 背景暖機：在首次 rerank 前先建立 backend 並 `prepare`（啟動子行程、載入模型）。
  ///
  /// 偏好關閉時不建立 backend、不啟動子行程；已 prepare 時不重複準備。
  /// 暖機失敗不拋出、不影響後續 rerank；下一次合格 rerank 仍照原路徑重試。
  public func prewarm() {
    guard isEnabled else { return }
    let holder = holder
    let factory = backendFactory
    let epoch = holder.epoch
    workQueue.async {
      _ = try? holder.preparedBackend(factory: factory, expectedEpoch: epoch)
    }
  }

  /// 純背景 compute（同步回傳供測試與呼叫端自行排程）。不碰組字器、不 apply。
  nonisolated public func compute(_ snapshot: LXAssembly.RerankRequestSnapshot) -> LXAssembly.RerankComputation {
    Self.makeComputation(
      snapshot: snapshot,
      holder: holder,
      factory: backendFactory,
      textConverter: textConverterBox.value()
    )
  }

  /// 非同步 compute：只跑 backend，completion 在背景佇列上觸發；apply 由呼叫端回主執行緒做。
  public func compute(
    _ snapshot: LXAssembly.RerankRequestSnapshot,
    completion: @escaping (LXAssembly.RerankComputation) -> ()
  ) {
    let holder = holder
    let factory = backendFactory
    let textConverter = textConverterBox.value()
    let completionBox = ComputationBox(completion)
    workQueue.async {
      let computation = Self.makeComputation(
        snapshot: snapshot,
        holder: holder,
        factory: factory,
        textConverter: textConverter
      )
      completionBox.value(computation)
    }
  }

  /// 主執行緒唯一的寫入點：重驗開關、backend epoch 與 generation 後才把計算結果寫入組字器。
  @discardableResult
  public func apply(
    _ computation: LXAssembly.RerankComputation,
    to assembler: Homa.Assembler,
    expectedGeneration: Int? = nil,
    clientBundleIdentifier: String? = nil,
    precommit: ((Homa.CandidatePath, Int) throws -> ())? = nil
  )
    -> LXAssembly.RerankOutcome {
    guard isEnabled(forClientBundleIdentifier: clientBundleIdentifier) else {
      return .disabled
    }
    guard computation.epoch == holder.epoch,
          assembler.rerankGeneration == computation.generation,
          expectedGeneration == nil || expectedGeneration == computation.generation
    else {
      return .failed(.staleGeneration)
    }
    switch computation.result {
    case .skippedByTau:
      return .skippedByTau
    case let .selected(selected):
      guard computation.tasks.count == 1,
            let task = computation.tasks.first,
            task.candidates.indices.contains(selected)
      else {
        return .failed(.invalidOutput)
      }
      // 既有有效 overlay（例如狂打保留式追加後）不得被 baseline 候選覆寫回 DP。
      if selected == 0, assembler.isRerankOverlayActive {
        return .applied(selected: 0)
      }
      return applySelections(
        [(task.segment, task.candidates[selected])],
        selected: selected,
        generation: computation.generation,
        to: assembler,
        precommit: precommit
      )
    case let .selectedBatch(indices):
      guard indices.count == computation.tasks.count else {
        return .failed(.invalidOutput)
      }
      let overlayActive = assembler.isRerankOverlayActive
      if overlayActive, indices.allSatisfy({ $0 == 0 }) {
        return .applied(selected: 0)
      }
      var selections = [(Homa.RerankSegment, Homa.CandidatePath)]()
      for (task, index) in zip(computation.tasks, indices) {
        guard task.candidates.indices.contains(index) else {
          return .failed(.invalidOutput)
        }
        if overlayActive, index == 0,
           let retained = assembler.retainedRerankOverlayCandidate(for: task.segment) {
          selections.append((task.segment, retained))
        } else {
          selections.append((task.segment, task.candidates[index]))
        }
      }
      return applySelections(
        selections,
        selected: indices.first ?? 0,
        generation: computation.generation,
        to: assembler,
        precommit: precommit
      )
    case let .failed(failure):
      return .failed(failure)
    }
  }

  /// 診斷模式：重驗開關、epoch、generation 與候選資格，但不把結果寫入組字器。
  ///
  /// 這是 S4 上線前的第一版接線：主執行緒仍只做快照與套用決策，背景 compute 不碰組字器；
  /// 與 `apply` 的差別只在最後不回寫，因此關閉或閘門關時的行為與未接線完全相同。
  @discardableResult
  public func diagnose(
    _ computation: LXAssembly.RerankComputation,
    to assembler: Homa.Assembler,
    expectedGeneration: Int? = nil,
    clientBundleIdentifier: String? = nil
  )
    -> LXAssembly.RerankOutcome {
    guard isEnabled(forClientBundleIdentifier: clientBundleIdentifier) else {
      return .disabled
    }
    guard computation.epoch == holder.epoch,
          assembler.rerankGeneration == computation.generation,
          expectedGeneration == nil || expectedGeneration == computation.generation
    else {
      return .failed(.staleGeneration)
    }
    switch computation.result {
    case .skippedByTau:
      return .skippedByTau
    case let .selected(selected):
      guard computation.tasks.count == 1,
            let task = computation.tasks.first,
            task.candidates.indices.contains(selected)
      else {
        return .failed(.invalidOutput)
      }
      guard assembler.isEligibleForRerank(task.candidates[selected], for: task.segment) else {
        return .failed(.rejected)
      }
      return .diagnosed(selected: selected)
    case let .selectedBatch(indices):
      guard indices.count == computation.tasks.count else {
        return .failed(.invalidOutput)
      }
      for (task, index) in zip(computation.tasks, indices) {
        guard task.candidates.indices.contains(index) else {
          return .failed(.invalidOutput)
        }
        guard assembler.isEligibleForRerank(task.candidates[index], for: task.segment) else {
          return .failed(.rejected)
        }
      }
      return .diagnosed(selected: indices.first ?? 0)
    case let .failed(failure):
      return .failed(failure)
    }
  }

  /// 回傳本次是否真的改動了組字，以及沒有改動的原因。
  ///
  @discardableResult
  public func rerank(
    _ assembler: Homa.Assembler,
    context: String
  )
    -> LXAssembly.RerankOutcome {
    switch prepare(assembler, context: context) {
    case let .skip(outcome):
      return outcome
    case let .ready(snapshot):
      let computation = compute(snapshot)
      return apply(computation, to: assembler, expectedGeneration: snapshot.generation)
    }
  }

  /// 非同步版本：候選快照在主執行緒取得，backend 的阻塞工作交給 GCD，
  /// 結果回到主執行緒驗 generation 後才 `apply`。`completion` 必在主執行緒觸發。
  public func rerank(
    _ assembler: Homa.Assembler,
    context: String,
    completion: @escaping (LXAssembly.RerankOutcome) -> ()
  ) {
    switch prepare(assembler, context: context) {
    case let .skip(outcome):
      completion(outcome)
    case let .ready(snapshot):
      let holder = holder
      let factory = backendFactory
      let textConverter = textConverterBox.value()
      let box = AssemblerBox(assembler)
      let completionBox = CompletionBox(completion)
      let sessionBox = SessionBox(self)
      workQueue.async {
        let computation = Self.makeComputation(
          snapshot: snapshot,
          holder: holder,
          factory: factory,
          textConverter: textConverter
        )
        DispatchQueue.main.async {
          mainSync {
            let outcome = sessionBox.value.apply(
              computation,
              to: box.value,
              expectedGeneration: snapshot.generation
            )
            completionBox.value(outcome)
          }
        }
      }
    }
  }

  public func free() {
    holder.clear()
  }

  private func applySelections(
    _ selections: [(Homa.RerankSegment, Homa.CandidatePath)],
    selected: Int,
    generation: Int,
    to assembler: Homa.Assembler,
    precommit: ((Homa.CandidatePath, Int) throws -> ())?
  )
    -> LXAssembly.RerankOutcome {
    do {
      _ = try assembler.apply(
        segments: selections.map { $0.0 },
        paths: selections.map { $0.1 },
        generation: generation,
        precommit: precommit
      )
      return .applied(selected: selected)
    } catch {
      return .failed(Self.failure(for: error))
    }
  }
}
