// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Homa
import Shared

extension LXAssembly {
  /// 把「取候選 → 模型排序 → apply」串成一條；`isEnabled` 預設 false，
  /// 由 P406 的偏好接上。任何一步失敗都不改組字器。
  public final class RerankSession {
    // MARK: Lifecycle

    public init(
      backend: RerankBackend,
      prefs: any PrefMgrProtocol = PrefMgr.sharedSansDidSetOps
    ) {
      self.backend = backend
      self.prefs = prefs
    }

    // MARK: Public

    public let backend: RerankBackend

    /// 直接對位 `UserDef.UseExternalReranker`；預設關。
    public var isEnabled: Bool {
      get { prefs.useExternalReranker }
      set { prefs.useExternalReranker = newValue }
    }

    /// 回傳是否真的套用了模型排序。`false` 代表未啟用、無 eligible 候選、或模型回空排序。
    @discardableResult
    public func rerank(_ assembler: Homa.Assembler, context: String) throws -> Bool {
      guard isEnabled else { return false }
      guard let candidates = assembler.eligibleRerankCandidates(), !candidates.isEmpty else {
        return false
      }
      let generation = assembler.rerankGeneration
      let readingChain = candidates[0].readingKeys.flatMap { $0 }
      let request = Homa.RerankRequest(
        context: context,
        readingChain: readingChain,
        candidates: candidates
      )
      let job = try backend.take(request, generation: generation)
      let result = try backend.run(job)
      let order = try backend.apply(result, to: job)
      guard let first = order.first, candidates.indices.contains(first) else { return false }
      _ = try assembler.apply(path: candidates[first], generation: generation)
      return true
    }

    public func free() {
      backend.free()
    }

    // MARK: Private

    private var prefs: any PrefMgrProtocol
  }
}
