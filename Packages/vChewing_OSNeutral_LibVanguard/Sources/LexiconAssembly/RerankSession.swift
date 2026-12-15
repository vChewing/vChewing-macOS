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
    /// 沒有 eligible 的窗內 unigram 路徑，或候選不足。
    case noEligibleCandidates
    /// 統計首選分差已達 manifest 之 `tau`，未呼叫模型（維持統計首選）。
    case skippedByTau
    /// 已套用；`selected` 是宿主融合模型分數後選定的候選索引。
    case applied(selected: Int)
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

    /// 指定用戶端是否允許啟用外部 reranker。
    /// - Parameter bundleIdentifier: 客體 app 的 bundle identifier；`nil` 或空字串視為未知用戶端。
    public func isEnabled(forClientBundleIdentifier bundleIdentifier: String?) -> Bool {
      guard isEnabled else { return false }
      guard let bundleIdentifier, !bundleIdentifier.isEmpty else { return true }
      return !prefs.externalRerankerDisabledClients.contains(bundleIdentifier)
    }

    /// 回傳本次是否真的改動了組字，以及沒有改動的原因。
    ///
    @discardableResult
    public func rerank(
      _ assembler: Homa.Assembler,
      context: String
    )
      -> RerankOutcome {
      guard isEnabled else { return .disabled }
      guard let candidates = assembler.eligibleRerankCandidates(), !candidates.isEmpty else {
        return .noEligibleCandidates
      }
      let generation = assembler.rerankGeneration
      let request = Homa.RerankRequest(
        context: context,
        readingChain: candidates[0].readingKeys.flatMap { $0 },
        candidates: candidates
      )
      let pending = Self.runBackend(
        holder: holder,
        factory: backendFactory,
        request: request,
        generation: generation
      )
      return Self.finish(
        pending,
        assembler: assembler,
        candidates: candidates,
        generation: generation
      )
    }

    /// 非同步版本：候選快照在主執行緒取得，backend 的阻塞工作交給 GCD，
    /// 結果回到主執行緒驗 generation 後才 `apply`。`completion` 必在主執行緒觸發。
    public func rerank(
      _ assembler: Homa.Assembler,
      context: String,
      completion: @escaping (RerankOutcome) -> ()
    ) {
      guard isEnabled else { completion(.disabled); return }
      guard let candidates = assembler.eligibleRerankCandidates(), !candidates.isEmpty else {
        completion(.noEligibleCandidates)
        return
      }
      let generation = assembler.rerankGeneration
      let request = Homa.RerankRequest(
        context: context,
        readingChain: candidates[0].readingKeys.flatMap { $0 },
        candidates: candidates
      )
      let holder = holder
      let factory = backendFactory
      let box = AssemblerBox(assembler)
      let completionBox = CompletionBox(completion)
      workQueue.async {
        let pending = Self.runBackend(
          holder: holder,
          factory: factory,
          request: request,
          generation: generation
        )
        DispatchQueue.main.async {
          mainSync {
            let outcome = Self.finish(
              pending,
              assembler: box.value,
              candidates: candidates,
              generation: generation
            )
            completionBox.value(outcome)
          }
        }
      }
    }

    public func free() {
      holder.clear()
    }

    // MARK: Private

    private enum PendingOutcome {
      case skippedByTau
      case applied(selected: Int)
      case failed(RerankFailure)
    }

    private final class CompletionBox: @unchecked Sendable {
      // MARK: Lifecycle

      nonisolated init(_ value: @escaping (RerankOutcome) -> ()) {
        self.value = value
      }

      // MARK: Internal

      nonisolated(unsafe) let value: (RerankOutcome) -> ()
    }

    private final class AssemblerBox: @unchecked Sendable {
      // MARK: Lifecycle

      nonisolated init(_ value: Homa.Assembler) {
        self.value = value
      }

      // MARK: Internal

      nonisolated(unsafe) let value: Homa.Assembler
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
        storage?.free()
        storage = nil
        isPreparedStorage = false
      }

      // MARK: Private

      nonisolated(unsafe) private var storage: RerankBackend?
      nonisolated(unsafe) private var isPreparedStorage = false
      private let lock = NSLock()
    }

    private let backendFactory: BackendFactory
    private let holder = BackendHolder()
    private let workQueue = DispatchQueue(label: "org.vchewing.rerank.session")
    private var prefs: any PrefMgrProtocol

    nonisolated private static func runBackend(
      holder: BackendHolder,
      factory: BackendFactory,
      request: Homa.RerankRequest,
      generation: Int
    )
      -> PendingOutcome {
      do {
        let policy = try holder.backend(factory: factory).policy
        let hostScores = request.candidates.map(\.score)
        if policy.shouldSkipByTau(hostScores: hostScores) {
          return .skippedByTau
        }
        let backend = try holder.preparedBackend(factory: factory)
        let job = try backend.take(request, generation: generation)
        let result = try backend.run(job)
        let scores = try request.validatedScores(try backend.apply(result, to: job))
        guard let selected = policy.selectedIndex(
          hostScores: hostScores,
          modelScores: scores
        )
        else {
          return .failed(.rejected)
        }
        return .applied(selected: selected)
      } catch {
        return .failed(failure(for: error))
      }
    }

    nonisolated private static func finish(
      _ pending: PendingOutcome,
      assembler: Homa.Assembler,
      candidates: [Homa.CandidatePath],
      generation: Int
    )
      -> RerankOutcome {
      switch pending {
      case .skippedByTau:
        return .skippedByTau
      case let .applied(selected):
        guard candidates.indices.contains(selected) else { return .failed(.invalidOutput) }
        do {
          _ = try assembler.apply(path: candidates[selected], generation: generation)
          return .applied(selected: selected)
        } catch {
          return .failed(failure(for: error))
        }
      case let .failed(failure):
        return .failed(failure)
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
