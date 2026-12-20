// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit

// MARK: - AKActionCell

/// 供自繪 `NSControl` 子類承載 `target`／`action` 的儲存格。
///
/// macOS 10.9 的 `NSControl` 將 `target`、`action`、`font` 等存取轉寄給其 `cell`；
/// 若自訂 `NSControl` 子類不建立 cell，上述屬性的寫入會落到 `nil` 而靜默失效，
/// 連帶使 target/action 代理與 Cocoa Bindings 都無法寫回偏好。
final class AKActionCell: NSActionCell {
  override init() {
    super.init()
  }

  required init(coder: NSCoder) {
    super.init(coder: coder)
  }
}
