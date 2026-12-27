// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import Homa
import Shared

extension LXAssembly.RerankSession {
  /// 純背景計算入口：不碰組字器、不 apply；所有失敗都收斂為 `.failed`。
  nonisolated static func makeComputation(
    snapshot: LXAssembly.RerankRequestSnapshot,
    holder: BackendHolder,
    factory: @escaping BackendFactory,
    textConverter: LXAssembly.RerankTextConverter = .identity
  )
    -> LXAssembly.RerankComputation {
    LXAssembly.RerankComputationContext(
      snapshot: snapshot,
      holder: holder,
      factory: factory,
      textConverter: textConverter
    ).makeComputation()
  }

  /// 將背景計算或 apply 階段的錯誤映射為對外的失敗分類。
  nonisolated static func failure(for error: Error) -> LXAssembly.RerankFailure {
    if let error = error as? LXAssembly.RerankBackendError {
      return switch error {
      case .notPrepared: .notPrepared
      case .disabled: .unavailable
      case .timeout: .timeout
      case .generationMismatch: .staleGeneration
      case .invalidOutput, .syllableCountOutOfRange, .tooManyCandidates: .invalidOutput
      case .processExited, .processFailedToStart, .signatureInvalid: .unavailable
      }
    }
    if error is Homa.RerankValidationError {
      return .rejected
    }
    if let error = error as? Homa.RerankApplyError {
      return switch error {
      case .staleGeneration: .staleGeneration
      case .candidateNotInWindow, .ineligiblePath: .rejected
      }
    }
    return .other(String(describing: error))
  }
}

// MARK: - LXAssembly.RerankComputationContext

extension LXAssembly {
  private struct RerankComputationContext {
    enum TaskResult {
      case completed(
        diagnostics: RerankSegmentDiagnostics,
        task: RerankTaskComputation,
        selected: Int,
        replacement: Homa.CandidatePath?
      )
      case failed(failure: RerankFailure, diagnostics: RerankSegmentDiagnostics)
    }

    nonisolated let snapshot: RerankRequestSnapshot
    nonisolated let holder: RerankSession.BackendHolder
    nonisolated let factory: RerankSession.BackendFactory
    nonisolated let textConverter: LXAssembly.RerankTextConverter

    nonisolated static func replacingText(of gram: Homa.Gram, with text: String) -> Homa.Gram {
      Homa.Gram(
        keyArray: gram.keyArray,
        current: text,
        previous: gram.previous,
        anterior: gram.anterior,
        probability: gram.probability,
        backoff: gram.backoff,
        id: gram.id,
        isFromUserDictionary: gram.isFromUserDictionary
      )
    }

    nonisolated func make(
      _ result: RerankComputationResult,
      tasks: [RerankTaskComputation] = [],
      diagnostics: [RerankSegmentDiagnostics] = []
    )
      -> RerankComputation {
      RerankComputation(
        generation: snapshot.generation,
        epoch: snapshot.epoch,
        tasks: tasks,
        result: result,
        diagnostics: diagnostics
      )
    }

    nonisolated func makeComputation() -> RerankComputation {
      guard holder.epoch == snapshot.epoch else {
        return failAllTasks(.staleGeneration)
      }
      let policy: RerankPolicy
      do {
        policy = try holder.backend(factory: factory).policy
          .applyingEffectivenessRate(snapshot.effectivenessRate)
      } catch {
        return failAllTasks(RerankSession.failure(for: error))
      }
      guard policy.isValid else {
        return failAllTasks(.rejected)
      }
      var entries = zip(snapshot.baseline.steps, snapshot.baseline.grams).map { item in
        (position: item.0.position, gram: item.1)
      }
      var taskComputations = [RerankTaskComputation]()
      var selectedIndices = [Int]()
      var diagnostics = [RerankSegmentDiagnostics]()
      for task in snapshot.tasks {
        guard holder.epoch == snapshot.epoch else {
          diagnostics.append(failureDiagnostic(for: task, failure: .staleGeneration))
          return make(.failed(.staleGeneration), tasks: taskComputations, diagnostics: diagnostics)
        }
        switch computeTask(task, policy: policy, entries: entries) {
        case let .completed(segmentDiagnostics, taskComputation, selected, replacement):
          diagnostics.append(segmentDiagnostics)
          taskComputations.append(taskComputation)
          selectedIndices.append(selected)
          if let replacement {
            entries = replacingEntries(
              entries,
              in: task.segment.keyRange,
              with: replacement
            )
          }
        case let .failed(failure, segmentDiagnostics):
          diagnostics.append(segmentDiagnostics)
          return make(.failed(failure), tasks: taskComputations, diagnostics: diagnostics)
        }
      }
      let result: RerankComputationResult
      if taskComputations.allSatisfy({ $0.skippedByTau }) {
        result = .skippedByTau
      } else if taskComputations.count == 1 {
        result = .selected(selectedIndices[0])
      } else {
        result = .selectedBatch(selectedIndices)
      }
      return make(result, tasks: taskComputations, diagnostics: diagnostics)
    }

    nonisolated func failAllTasks(_ failure: RerankFailure) -> RerankComputation {
      let diagnostics = snapshot.tasks.map {
        failureDiagnostic(for: $0, failure: failure)
      }
      return make(.failed(failure), diagnostics: diagnostics)
    }

    nonisolated func failureDiagnostic(
      for task: RerankSegmentRequest,
      failure: RerankFailure,
      modelScores: [Double]? = nil,
      fusedScores: [Double]? = nil,
      fusedGap: Double? = nil
    )
      -> RerankSegmentDiagnostics {
      let hostScores = task.candidates.map(\.score)
      let baselineText = task.candidates.first?.text ?? ""
      return RerankSegmentDiagnostics(
        keyRange: task.segment.keyRange,
        candidateCount: task.candidates.count,
        baselineText: baselineText,
        dpScores: hostScores,
        modelScores: modelScores,
        fusedScores: fusedScores,
        fusedGap: fusedGap,
        selectedIndex: 0,
        selectedText: baselineText,
        skippedByTau: false,
        skipReason: .none,
        failure: failure
      )
    }

    nonisolated func failureResult(
      for task: RerankSegmentRequest,
      failure: RerankFailure,
      modelScores: [Double]? = nil,
      fusedScores: [Double]? = nil
    )
      -> TaskResult {
      let diagnostics = failureDiagnostic(
        for: task,
        failure: failure,
        modelScores: modelScores,
        fusedScores: fusedScores
      )
      return .failed(failure: failure, diagnostics: diagnostics)
    }

    nonisolated func skippedResult(
      for task: RerankSegmentRequest,
      hostScores: [Double],
      baselineText: String,
      skippedByTau: Bool,
      skipReason: RerankSkipReason,
      modelScores: [Double]? = nil,
      fusedScores: [Double]? = nil,
      fusedGap: Double? = nil
    )
      -> TaskResult {
      let diagnostics = RerankSegmentDiagnostics(
        keyRange: task.segment.keyRange,
        candidateCount: task.candidates.count,
        baselineText: baselineText,
        dpScores: hostScores,
        modelScores: modelScores,
        fusedScores: fusedScores,
        fusedGap: fusedGap,
        selectedIndex: 0,
        selectedText: baselineText,
        skippedByTau: skippedByTau,
        skipReason: skipReason
      )
      let taskComputation = RerankTaskComputation(
        segment: task.segment,
        candidates: task.candidates,
        selectedIndex: 0,
        skippedByTau: skippedByTau,
        diagnostics: diagnostics
      )
      return .completed(
        diagnostics: diagnostics,
        task: taskComputation,
        selected: 0,
        replacement: nil
      )
    }

    nonisolated func computeTask(
      _ task: RerankSegmentRequest,
      policy: RerankPolicy,
      entries: [(position: Int, gram: Homa.GramInPath)]
    )
      -> TaskResult {
      let hostScores = task.candidates.map(\.score)
      let baselineText = task.candidates.first?.text ?? ""
      if task.candidates.count < policy.minCandidates {
        return skippedResult(
          for: task,
          hostScores: hostScores,
          baselineText: baselineText,
          skippedByTau: false,
          skipReason: .insufficientCandidates(count: task.candidates.count)
        )
      }
      if policy.shouldSkipByTau(hostScores: hostScores) {
        let gap = hostScores.count >= 2 ? hostScores[0] - hostScores[1] : 0
        return skippedResult(
          for: task,
          hostScores: hostScores,
          baselineText: baselineText,
          skippedByTau: true,
          skipReason: .tau(gap: gap, threshold: policy.tau)
        )
      }
      do {
        return try evaluateModelTask(
          task,
          policy: policy,
          hostScores: hostScores,
          baselineText: baselineText,
          entries: entries
        )
      } catch let error as RerankBackendError {
        switch error {
        case .syllableCountOutOfRange, .tooManyCandidates:
          let reason: RerankSkipReason = switch error {
          case .syllableCountOutOfRange: .syllableCountOutOfRange
          default: .tooManyCandidates
          }
          return skippedResult(
            for: task,
            hostScores: hostScores,
            baselineText: baselineText,
            skippedByTau: true,
            skipReason: reason
          )
        default:
          return failureResult(
            for: task,
            failure: RerankSession.failure(for: error)
          )
        }
      } catch {
        return failureResult(for: task, failure: RerankSession.failure(for: error))
      }
    }

    nonisolated func evaluateModelTask(
      _ task: RerankSegmentRequest,
      policy: RerankPolicy,
      hostScores: [Double],
      baselineText: String,
      entries: [(position: Int, gram: Homa.GramInPath)]
    )
      throws
      -> TaskResult {
      let before = renderContextBefore(task.segment.keyRange.lowerBound, entries: entries)
      // 轉換對象是最終送模型的整串前文與每個候選完整 text；不逐 gram 轉換，也不改動
      // 宿主的 CandidatePath、readingChain、readingKeys、診斷與顯示文字。此處先於
      // `ProcessRerankBackend.take` 的 `contextRunes` 截尾執行。
      let rawContext = snapshot.context + before
      let requestContext: String
      let requestCandidates: [Homa.CandidatePath]
      if snapshot.textConversion == .none {
        requestContext = rawContext
        requestCandidates = task.requestCandidates
      } else {
        guard let convertedContext = textConverter.convert(
          rawContext,
          using: snapshot.textConversion
        ),
          let convertedCandidates = convertedCandidates(
            task.requestCandidates,
            using: snapshot.textConversion
          )
        else {
          return failureResult(for: task, failure: .conversionUnavailable)
        }
        requestContext = convertedContext
        requestCandidates = convertedCandidates
      }
      let request = Homa.RerankRequest(
        context: requestContext,
        readingChain: task.readingChain,
        candidates: requestCandidates
      )
      let backend = try holder.preparedBackend(factory: factory)
      let job = try backend.take(request, generation: snapshot.generation)
      let result = try backend.run(job)
      let scores = try request.validatedScores(try backend.apply(result, to: job))
      guard let fused = policy.fusedScores(hostScores: hostScores, modelScores: scores),
            fused.allSatisfy(\.isFinite)
      else {
        return failureResult(for: task, failure: .rejected, modelScores: scores)
      }
      if policy.isModelScoreDistributionDegenerate(scores) {
        let finiteScores = scores.filter(\.isFinite)
        let spread = (finiteScores.max() ?? 0) - (finiteScores.min() ?? 0)
        return skippedResult(
          for: task,
          hostScores: hostScores,
          baselineText: baselineText,
          skippedByTau: false,
          skipReason: .degenerateModelScores(spread: spread),
          modelScores: scores,
          fusedScores: fused,
          fusedGap: 0
        )
      }
      guard let selected = policy.selectedIndex(hostScores: hostScores, modelScores: scores) else {
        return failureResult(
          for: task,
          failure: .rejected,
          modelScores: scores,
          fusedScores: fused
        )
      }
      return selectedResult(
        for: task,
        policy: policy,
        hostScores: hostScores,
        baselineText: baselineText,
        modelScores: scores,
        fusedScores: fused,
        selected: selected
      )
    }

    nonisolated func selectedResult(
      for task: RerankSegmentRequest,
      policy: RerankPolicy,
      hostScores: [Double],
      baselineText: String,
      modelScores: [Double],
      fusedScores: [Double],
      selected: Int
    )
      -> TaskResult {
      let fusedGap = fusedScores[selected] - fusedScores[0]
      let selectedText = task.candidates[selected].text
      var skipReason: RerankSkipReason = .none
      if selected == 0, policy.modelMargin > 0,
         let modelBest = modelScores.indices.max(by: { modelScores[$0] < modelScores[$1] }),
         modelBest != 0 {
        let gap = modelScores[modelBest] - modelScores[0]
        if gap <= policy.modelMargin {
          skipReason = .modelMarginNotMet(gap: gap, threshold: policy.modelMargin)
        }
      }
      let diagnostics = RerankSegmentDiagnostics(
        keyRange: task.segment.keyRange,
        candidateCount: task.candidates.count,
        baselineText: baselineText,
        dpScores: hostScores,
        modelScores: modelScores,
        fusedScores: fusedScores,
        fusedGap: fusedGap,
        selectedIndex: selected,
        selectedText: selectedText,
        skippedByTau: false,
        skipReason: skipReason
      )
      let taskComputation = RerankTaskComputation(
        segment: task.segment,
        candidates: task.candidates,
        selectedIndex: selected,
        skippedByTau: false,
        diagnostics: diagnostics
      )
      return .completed(
        diagnostics: diagnostics,
        task: taskComputation,
        selected: selected,
        replacement: task.candidates[selected]
      )
    }

    /// 逐候選以「完整 text」呼叫轉換器一次；保留原候選順序、分數、steps 與
    /// 逐 gram 的 readingKeys。wire 契約只讀完整 `text` 與 `readingKeys`，故將轉換後
    /// 全文置於首 gram、其餘 gram 文字留空，避免逐 gram 轉換改變詞界。
    nonisolated func convertedCandidates(
      _ candidates: [Homa.CandidatePath],
      using conversion: UserDef.RerankTextConversion
    )
      -> [Homa.CandidatePath]? {
      var result = [Homa.CandidatePath]()
      result.reserveCapacity(candidates.count)
      for path in candidates {
        guard let convertedText = textConverter.convert(path.text, using: conversion) else {
          return nil
        }
        guard convertedText != path.text, let first = path.grams.first else {
          result.append(path)
          continue
        }
        var grams = path.grams
        grams[0] = Homa.GramInPath(
          gram: Self.replacingText(of: first.gram, with: convertedText),
          isExplicit: first.isExplicit
        )
        for index in grams.indices.dropFirst() {
          let gram = grams[index]
          grams[index] = Homa.GramInPath(
            gram: Self.replacingText(of: gram.gram, with: ""),
            isExplicit: gram.isExplicit
          )
        }
        result.append(Homa.CandidatePath(steps: path.steps, grams: grams, score: path.score))
      }
      return result
    }

    nonisolated func renderContextBefore(
      _ lowerBound: Int,
      entries: [(position: Int, gram: Homa.GramInPath)]
    )
      -> String {
      entries.filter { $0.position < lowerBound }.map { $0.gram.value }.joined()
    }

    nonisolated func replacingEntries(
      _ entries: [(position: Int, gram: Homa.GramInPath)],
      in range: Range<Int>,
      with path: Homa.CandidatePath
    )
      -> [(position: Int, gram: Homa.GramInPath)] {
      var result = entries.filter {
        $0.position < range.lowerBound || $0.position >= range.upperBound
      }
      for (step, gram) in zip(path.steps, path.grams) {
        let end = step.position + step.segLength
        guard step.position >= range.lowerBound, end <= range.upperBound else { continue }
        result.append((position: step.position, gram: gram))
      }
      result.sort { $0.position < $1.position }
      return result
    }
  }
}
