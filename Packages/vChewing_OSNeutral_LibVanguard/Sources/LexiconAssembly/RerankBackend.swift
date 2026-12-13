// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Homa

extension LXAssembly {
  /// P402 的無模型轉接殼：只證明「接了 rerank 但沒有模型」時，順序與 P401 完全相同。
  ///
  /// 真正的 `RerankBackend` 生命週期（prepare／take／run／apply／free）留待 P405；
  /// 此處不引入 process、不讀前文、不改任何組字器狀態。
  public final class NullRerankBackend: Homa.Reranker {
    // MARK: Lifecycle

    public init() {}

    // MARK: Public

    /// 回 identity permutation；不做任何評分。
    public nonisolated func rank(_ request: Homa.RerankRequest) throws -> [Int] {
      Array(request.candidates.indices)
    }
  }
}
