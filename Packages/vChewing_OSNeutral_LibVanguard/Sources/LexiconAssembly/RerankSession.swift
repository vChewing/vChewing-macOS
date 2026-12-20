// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import Homa
import Shared
import SwiftExtension

extension LXAssembly {
  /// 一次 rerank 的結果。呼叫端不需要處理錯誤：所有失敗都已收斂成 `failed`。
  public enum RerankOutcome: Equatable, Sendable, Codable {
    /// 偏好關閉；沒有建立 backend，也沒有讀取候選。
    case disabled
    /// 沒有 eligible 的候選路徑，或候選不足。
    case noEligibleCandidates
    /// 統計首選分差已達 manifest 之 `tau`，未呼叫模型（維持統計首選）。
    case skippedByTau
    /// 已套用；`selected` 是宿主融合模型分數後選定的候選索引。
    case applied(selected: Int)
    /// 診斷模式：模型已選定候選，但只記錄結果、不改動組字器。
    case diagnosed(selected: Int)
    /// 任何一步失敗；組字器維持原狀。
    case failed(RerankFailure)
  }

  public enum RerankFailure: Equatable, Sendable, Codable {
    case unavailable
    case notPrepared
    case timeout
    case invalidOutput
    case staleGeneration
    case rejected
    case other(String)
  }

  /// 一個語言段的唯讀 rerank 輸入；`candidates` 是完整路徑，`requestCandidates` 只含該段。
  public struct RerankSegmentRequest: Sendable {
    // MARK: Lifecycle

    nonisolated public init(
      segment: Homa.RerankSegment,
      candidates: [Homa.CandidatePath],
      requestCandidates: [Homa.CandidatePath],
      readingChain: [String]
    ) {
      self.segment = segment
      self.candidates = candidates
      self.requestCandidates = requestCandidates
      self.readingChain = readingChain
    }

    // MARK: Public

    nonisolated public let segment: Homa.RerankSegment
    nonisolated public let candidates: [Homa.CandidatePath]
    nonisolated public let requestCandidates: [Homa.CandidatePath]
    nonisolated public let readingChain: [String]
  }

  /// 主執行緒取得的唯讀 rerank 輸入快照；背景 compute 只讀此值，不碰組字器。
  /// 一次快照涵蓋整條組字中所有可重排的語言段。
  public struct RerankRequestSnapshot: Sendable {
    // MARK: Lifecycle

    nonisolated public init(
      generation: Int,
      epoch: Int,
      baseline: Homa.CandidatePath,
      context: String,
      tasks: [RerankSegmentRequest],
      effectivenessRate: Int = 100
    ) {
      self.generation = generation
      self.epoch = epoch
      self.baseline = baseline
      self.context = context
      self.tasks = tasks
      self.effectivenessRate = effectivenessRate
    }

    // MARK: Public

    nonisolated public let generation: Int
    nonisolated public let epoch: Int
    nonisolated public let baseline: Homa.CandidatePath
    nonisolated public let context: String
    nonisolated public let tasks: [RerankSegmentRequest]
    /// 準備此快照時的組句重排模型建議有效度百分比（10…100）。
    nonisolated public let effectivenessRate: Int

    /// 相容舊 API：第一段的完整候選。
    public var candidates: [Homa.CandidatePath] { tasks.first?.candidates ?? [] }
  }

  /// `prepare` 的結果：不合格時直接收斂成 outcome，合格時才進入背景 compute。
  public enum RerankPreparation: Sendable {
    case skip(RerankOutcome)
    case ready(RerankRequestSnapshot)
  }

  /// 背景 compute 的純結果；尚未碰觸組字器。
  public enum RerankComputationResult: Equatable, Sendable {
    case skippedByTau
    case selected(Int)
    case selectedBatch([Int])
    case failed(RerankFailure)
  }

  /// 單一語言段的 compute 結果。
  public struct RerankTaskComputation: Equatable, Sendable {
    // MARK: Lifecycle

    nonisolated public init(
      segment: Homa.RerankSegment,
      candidates: [Homa.CandidatePath],
      selectedIndex: Int,
      skippedByTau: Bool,
      diagnostics: RerankSegmentDiagnostics? = nil
    ) {
      self.segment = segment
      self.candidates = candidates
      self.selectedIndex = selectedIndex
      self.skippedByTau = skippedByTau
      self.diagnostics = diagnostics
    }

    // MARK: Public

    nonisolated public let segment: Homa.RerankSegment
    nonisolated public let candidates: [Homa.CandidatePath]
    nonisolated public let selectedIndex: Int
    nonisolated public let skippedByTau: Bool
    /// 本段的統計／模型／融合分數與跳過原因。
    nonisolated public let diagnostics: RerankSegmentDiagnostics?
  }

  /// 背景 compute 回傳的不可變結果；只有主執行緒的 `apply` 可以把它寫入組字器。
  public struct RerankComputation: Sendable {
    // MARK: Lifecycle

    nonisolated public init(
      generation: Int,
      epoch: Int,
      tasks: [RerankTaskComputation],
      result: RerankComputationResult,
      diagnostics: [RerankSegmentDiagnostics] = []
    ) {
      self.generation = generation
      self.epoch = epoch
      self.tasks = tasks
      self.result = result
      self.diagnostics = diagnostics
    }

    // MARK: Public

    nonisolated public let generation: Int
    nonisolated public let epoch: Int
    nonisolated public let tasks: [RerankTaskComputation]
    nonisolated public let result: RerankComputationResult
    /// 各語言段的統計／模型／融合分數與跳過原因。
    nonisolated public let diagnostics: [RerankSegmentDiagnostics]

    /// 相容舊 API：第一段的完整候選。
    public var candidates: [Homa.CandidatePath] { tasks.first?.candidates ?? [] }
  }

  /// 把「取候選 → 模型排序 → apply」串成一條；`isEnabled` 預設 false。
  ///
  /// backend 採惰性建立：偏好關閉時不呼叫 factory、不載入模型、不啟動子行程。
  /// 第一次啟用後的 rerank 才 `prepare`，且只 prepare 一次；`free` 會清掉整個 backend。
  /// 任何一步失敗都不改組字器，並回傳 `RerankOutcome.failed`。
  public final class RerankSession {
    // MARK: Lifecycle

    public init(
      backendFactory: @escaping BackendFactory,
      prefs: any PrefMgrProtocol = PrefMgr.sharedSansDidSetOps
    ) {
      self.backendFactory = backendFactory
      self.prefs = prefs
    }

    public convenience init(
      backend: RerankBackend,
      prefs: any PrefMgrProtocol = PrefMgr.sharedSansDidSetOps
    ) {
      self.init(backendFactory: { backend }, prefs: prefs)
    }

    // MARK: Public

    public typealias BackendFactory = @Sendable () throws -> RerankBackend

    /// 已建立的 backend；未啟用或尚未 rerank 時為 `nil`。
    public var backend: RerankBackend? { holder.backend }

    /// 直接對位 `UserDef.UseExternalReranker`；預設關。
    public var isEnabled: Bool {
      get { prefs.useExternalReranker }
      set { prefs.useExternalReranker = newValue }
    }

    public var isPrepared: Bool { holder.isPrepared }

    /// 單次 rerank 送交模型的候選數上限；由 manifest 的 `max_candidates` 決定，預設 8，範圍 1...16。
    public var candidateLimit: Int {
      get { candidateLimitBox.value }
      set { candidateLimitBox.set(min(max(newValue, 1), 16)) }
    }

    // MARK: Internal

    final class ComputationBox: @unchecked Sendable {
      // MARK: Lifecycle

      nonisolated init(_ value: @escaping (RerankComputation) -> ()) {
        self.value = value
      }

      // MARK: Internal

      nonisolated(unsafe) let value: (RerankComputation) -> ()
    }

    final class CompletionBox: @unchecked Sendable {
      // MARK: Lifecycle

      nonisolated init(_ value: @escaping (RerankOutcome) -> ()) {
        self.value = value
      }

      // MARK: Internal

      nonisolated(unsafe) let value: (RerankOutcome) -> ()
    }

    final class SessionBox: @unchecked Sendable {
      // MARK: Lifecycle

      nonisolated init(_ value: RerankSession) {
        self.value = value
      }

      // MARK: Internal

      nonisolated let value: RerankSession
    }

    final class AssemblerBox: @unchecked Sendable {
      // MARK: Lifecycle

      nonisolated init(_ value: Homa.Assembler) {
        self.value = value
      }

      // MARK: Internal

      nonisolated(unsafe) let value: Homa.Assembler
    }

    final class CandidateLimitBox: @unchecked Sendable {
      // MARK: Lifecycle

      nonisolated init(_ value: Int) {
        self.valueStorage = value
      }

      // MARK: Internal

      nonisolated var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return valueStorage
      }

      nonisolated func set(_ value: Int) {
        lock.lock()
        valueStorage = value
        lock.unlock()
      }

      // MARK: Private

      nonisolated(unsafe) private var valueStorage: Int
      private let lock = NSLock()
    }

    final class BackendHolder: @unchecked Sendable {
      // MARK: Lifecycle

      nonisolated init() {}

      // MARK: Internal

      nonisolated var backend: RerankBackend? {
        lock.lock()
        defer { lock.unlock() }
        return storage
      }

      nonisolated var isPrepared: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isPreparedStorage
      }

      /// 每次 `clear()` 遞增；讓 free 前取得的 compute 結果不能在 free 後 apply。
      nonisolated var epoch: Int {
        lock.lock()
        defer { lock.unlock() }
        return epochStorage
      }

      /// 取得或建立 backend，但尚未 `prepare`；供讀取融合策略與 tau 預跳過。
      nonisolated func backend(factory: @Sendable () throws -> RerankBackend) throws
        -> RerankBackend {
        lock.lock()
        defer { lock.unlock() }
        if let storage { return storage }
        let resolved = try factory()
        storage = resolved
        return resolved
      }

      nonisolated func preparedBackend(
        factory: @Sendable () throws -> RerankBackend,
        expectedEpoch: Int? = nil
      ) throws
        -> RerankBackend {
        lock.lock()
        defer { lock.unlock() }
        if let expectedEpoch, epochStorage != expectedEpoch {
          throw RerankBackendError.disabled
        }
        if let storage {
          if !isPreparedStorage {
            try storage.prepare()
            isPreparedStorage = true
          }
          return storage
        }
        let resolved = try factory()
        try resolved.prepare()
        storage = resolved
        isPreparedStorage = true
        return resolved
      }

      nonisolated func clear() {
        lock.lock()
        defer { lock.unlock() }
        epochStorage &+= 1
        storage?.free()
        storage = nil
        isPreparedStorage = false
      }

      nonisolated func resetFailureState() {
        lock.lock()
        defer { lock.unlock() }
        storage?.resetFailureState()
        isPreparedStorage = false
      }

      // MARK: Private

      nonisolated(unsafe) private var storage: RerankBackend?
      nonisolated(unsafe) private var isPreparedStorage = false
      nonisolated(unsafe) private var epochStorage = 0
      private let lock = NSLock()
    }

    let backendFactory: BackendFactory
    let candidateLimitBox = CandidateLimitBox(8)
    let holder = BackendHolder()
    let workQueue = DispatchQueue(label: "org.vchewing.rerank.session")
    var prefs: any PrefMgrProtocol
  }
}
