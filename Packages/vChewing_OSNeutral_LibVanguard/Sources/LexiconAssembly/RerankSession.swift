// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import Homa
import Shared
import SwiftExtension

extension LXAssembly {
  /// 一次 rerank 的結果。呼叫端不需要處理錯誤：所有失敗都已收斂成 `failed`。
  public enum RerankOutcome: Equatable, Sendable {
    /// 偏好關閉；沒有建立 backend，也沒有讀取候選。
    case disabled
    /// 沒有 eligible 的候選路徑，或候選不足。
    case noEligibleCandidates
    /// 統計首選分差已達 manifest 之 `tau`，未呼叫模型（維持統計首選）。
    case skippedByTau
    /// 已套用；`selected` 是宿主融合模型分數後選定的候選索引。
    case applied(selected: Int)
    /// 診斷模式：模型已選定候選，但依 P416 只記錄結果、不改動組字器。
    case diagnosed(selected: Int)
    /// 任何一步失敗；組字器維持原狀。
    case failed(RerankFailure)
  }

  public enum RerankFailure: Equatable, Sendable {
    case unavailable
    case notPrepared
    case timeout
    case invalidOutput
    case staleGeneration
    case rejected
    case other(String)
  }

  /// 主執行緒取得的唯讀 rerank 輸入快照；背景 compute 只讀此值，不碰組字器。
  public struct RerankRequestSnapshot: Sendable {
    // MARK: Lifecycle

    nonisolated public init(
      generation: Int,
      epoch: Int,
      candidates: [Homa.CandidatePath],
      request: Homa.RerankRequest
    ) {
      self.generation = generation
      self.epoch = epoch
      self.candidates = candidates
      self.request = request
    }

    // MARK: Public

    nonisolated public let generation: Int
    nonisolated public let epoch: Int
    nonisolated public let candidates: [Homa.CandidatePath]
    nonisolated public let request: Homa.RerankRequest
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
    case failed(RerankFailure)
  }

  /// 背景 compute 回傳的不可變結果；只有主執行緒的 `apply` 可以把它寫入組字器。
  public struct RerankComputation: Sendable {
    // MARK: Lifecycle

    nonisolated public init(
      generation: Int,
      epoch: Int,
      candidates: [Homa.CandidatePath],
      result: RerankComputationResult
    ) {
      self.generation = generation
      self.epoch = epoch
      self.candidates = candidates
      self.result = result
    }

    // MARK: Public

    nonisolated public let generation: Int
    nonisolated public let epoch: Int
    nonisolated public let candidates: [Homa.CandidatePath]
    nonisolated public let result: RerankComputationResult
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
      clientBundleIdentifier: String? = nil
    )
      -> RerankPreparation {
      guard isEnabled(forClientBundleIdentifier: clientBundleIdentifier) else {
        return .skip(.disabled)
      }
      // P434：SCPC（逐字選字）與 CIN（磁帶）模式不使用 DOTF。
      guard !prefs.useSCPCTypingMode, !prefs.cassetteEnabled else {
        return .skip(.disabled)
      }
      guard let candidates = assembler.eligibleRerankCandidates(limit: candidateLimit),
            !candidates.isEmpty
      else {
        return .skip(.noEligibleCandidates)
      }
      let generation = assembler.rerankGeneration
      let request = Homa.RerankRequest(
        context: context,
        readingChain: candidates[0].readingKeys.flatMap { $0 },
        candidates: candidates
      )
      let snapshot = RerankRequestSnapshot(
        generation: generation,
        epoch: holder.epoch,
        candidates: candidates,
        request: request
      )
      return .ready(snapshot)
    }

    /// 純背景 compute（同步回傳供測試與呼叫端自行排程）。不碰組字器、不 apply。
    nonisolated public func compute(_ snapshot: RerankRequestSnapshot) -> RerankComputation {
      Self.makeComputation(snapshot: snapshot, holder: holder, factory: backendFactory)
    }

    /// 非同步 compute：只跑 backend，completion 在背景佇列上觸發；apply 由呼叫端回主執行緒做。
    public func compute(
      _ snapshot: RerankRequestSnapshot,
      completion: @escaping (RerankComputation) -> ()
    ) {
      let holder = holder
      let factory = backendFactory
      let completionBox = ComputationBox(completion)
      workQueue.async {
        let computation = Self.makeComputation(
          snapshot: snapshot,
          holder: holder,
          factory: factory
        )
        completionBox.value(computation)
      }
    }

    /// 主執行緒唯一的寫入點：重驗開關、backend epoch 與 generation 後才把計算結果寫入組字器。
    @discardableResult
    public func apply(
      _ computation: RerankComputation,
      to assembler: Homa.Assembler,
      expectedGeneration: Int? = nil,
      clientBundleIdentifier: String? = nil,
      precommit: ((Homa.CandidatePath, Int) throws -> ())? = nil
    )
      -> RerankOutcome {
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
        guard computation.candidates.indices.contains(selected) else {
          return .failed(.invalidOutput)
        }
        do {
          _ = try assembler.apply(
            path: computation.candidates[selected],
            generation: computation.generation,
            precommit: precommit
          )
          return .applied(selected: selected)
        } catch {
          return .failed(Self.failure(for: error))
        }
      case let .failed(failure):
        return .failed(failure)
      }
    }

    /// P416 診斷模式：重驗開關、epoch、generation 與候選資格，但不把結果寫入組字器。
    ///
    /// 這是 S4 上線前的第一版接線：主執行緒仍只做快照與套用決策，背景 compute 不碰組字器；
    /// 與 `apply` 的差別只在最後不回寫，因此關閉或閘門關時的行為與未接線完全相同。
    @discardableResult
    public func diagnose(
      _ computation: RerankComputation,
      to assembler: Homa.Assembler,
      expectedGeneration: Int? = nil,
      clientBundleIdentifier: String? = nil
    )
      -> RerankOutcome {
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
        guard computation.candidates.indices.contains(selected) else {
          return .failed(.invalidOutput)
        }
        guard assembler.isEligibleForRerank(computation.candidates[selected]) else {
          return .failed(.rejected)
        }
        return .diagnosed(selected: selected)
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
      -> RerankOutcome {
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
      completion: @escaping (RerankOutcome) -> ()
    ) {
      switch prepare(assembler, context: context) {
      case let .skip(outcome):
        completion(outcome)
      case let .ready(snapshot):
        let holder = holder
        let factory = backendFactory
        let box = AssemblerBox(assembler)
        let completionBox = CompletionBox(completion)
        let sessionBox = SessionBox(self)
        workQueue.async {
          let computation = Self.makeComputation(
            snapshot: snapshot,
            holder: holder,
            factory: factory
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

    // MARK: Private

    private final class ComputationBox: @unchecked Sendable {
      // MARK: Lifecycle

      nonisolated init(_ value: @escaping (RerankComputation) -> ()) {
        self.value = value
      }

      // MARK: Internal

      nonisolated(unsafe) let value: (RerankComputation) -> ()
    }

    private final class CompletionBox: @unchecked Sendable {
      // MARK: Lifecycle

      nonisolated init(_ value: @escaping (RerankOutcome) -> ()) {
        self.value = value
      }

      // MARK: Internal

      nonisolated(unsafe) let value: (RerankOutcome) -> ()
    }

    private final class SessionBox: @unchecked Sendable {
      // MARK: Lifecycle

      nonisolated init(_ value: RerankSession) {
        self.value = value
      }

      // MARK: Internal

      nonisolated let value: RerankSession
    }

    private final class AssemblerBox: @unchecked Sendable {
      // MARK: Lifecycle

      nonisolated init(_ value: Homa.Assembler) {
        self.value = value
      }

      // MARK: Internal

      nonisolated(unsafe) let value: Homa.Assembler
    }

    private final class CandidateLimitBox: @unchecked Sendable {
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

    private final class BackendHolder: @unchecked Sendable {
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

      nonisolated func preparedBackend(factory: @Sendable () throws -> RerankBackend) throws
        -> RerankBackend {
        lock.lock()
        defer { lock.unlock() }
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

    private let backendFactory: BackendFactory
    private let candidateLimitBox = CandidateLimitBox(8)
    private let holder = BackendHolder()
    private let workQueue = DispatchQueue(label: "org.vchewing.rerank.session")
    private var prefs: any PrefMgrProtocol

    nonisolated private static func makeComputation(
      snapshot: RerankRequestSnapshot,
      holder: BackendHolder,
      factory: BackendFactory
    )
      -> RerankComputation {
      func make(_ result: RerankComputationResult) -> RerankComputation {
        RerankComputation(
          generation: snapshot.generation,
          epoch: snapshot.epoch,
          candidates: snapshot.candidates,
          result: result
        )
      }
      guard holder.epoch == snapshot.epoch else {
        return make(.failed(.staleGeneration))
      }
      do {
        let policy = try holder.backend(factory: factory).policy
        let hostScores = snapshot.candidates.map(\.score)
        if policy.shouldSkipByTau(hostScores: hostScores) {
          return make(.skippedByTau)
        }
        let backend = try holder.preparedBackend(factory: factory)
        let job = try backend.take(snapshot.request, generation: snapshot.generation)
        let result = try backend.run(job)
        let scores = try snapshot.request.validatedScores(try backend.apply(result, to: job))
        guard let selected = policy.selectedIndex(
          hostScores: hostScores,
          modelScores: scores
        )
        else {
          return make(.failed(.rejected))
        }
        return make(.selected(selected))
      } catch {
        return make(.failed(failure(for: error)))
      }
    }

    nonisolated private static func failure(for error: Error) -> RerankFailure {
      if let error = error as? RerankBackendError {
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
}
