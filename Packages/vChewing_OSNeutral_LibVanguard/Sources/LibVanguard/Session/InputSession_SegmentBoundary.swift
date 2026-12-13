// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Homa

extension SessionProtocol {
  /// P403：目前組字器的切點。只讀，不觸發 `assemble()`，也不改任何節點。
  public var currentSegmentBoundary: Homa.SegmentBoundary? {
    guard let inputHandler else { return nil }
    return .resolve(config: inputHandler.assembler.config)
  }
}
