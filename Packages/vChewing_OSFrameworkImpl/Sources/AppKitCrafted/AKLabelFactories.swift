// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit
import SwiftExtension

// MARK: - Make NSAttributedString into Label

extension NSAttributedString {
  /// 把 `NSAttributedString` 轉成 `AKLabelView`。
  ///
  /// 何以仍用 `NSKeyedArchiver`：`NSAttributedString` 與 `AKLabelView` 皆在 MainActor 上，
  /// 但這裡的擴充得在非隔離脈絡被呼叫；把字串歸檔成 `Data`、再於 MainActor 解回新實例，
  /// 可避開跨隔離的賦值問題，且不必在呼叫端加 `@MainActor`（會破壞 10.14- 之可編性）。
  ///
  /// `requiringSecureCoding:` 與 `unarchivedObject(ofClass:from:)` 皆起於 macOS 10.13，
  /// 故低於該版本時改用舊名（`archivedData(withRootObject:)` 與 `unarchiveObject(with:)`）。
  public func makeNSLabel(fixWidth: CGFloat? = nil) -> AKLabelView {
    let archivedData: Data
    if #unavailable(macOS 10.13) {
      archivedData = NSKeyedArchiver.archivedData(withRootObject: self)
    } else {
      archivedData = (try? NSKeyedArchiver.archivedData(
        withRootObject: self,
        requiringSecureCoding: false
      )) ?? .init([])
    }
    return mainSync {
      let label = AKLabelView()
      if let fixWidth = fixWidth {
        label.preferredMaxLayoutWidth = fixWidth
      }
      let decodedString: NSAttributedString?
      if #unavailable(macOS 10.13) {
        decodedString = NSKeyedUnarchiver.unarchiveObject(with: archivedData) as? NSAttributedString
      } else {
        decodedString = try? NSKeyedUnarchiver.unarchivedObject(
          ofClass: NSAttributedString.self,
          from: archivedData
        )
      }
      if let decodedString = decodedString {
        label.attributedStringValue = decodedString
      }
      return label
    }
  }
}

// MARK: - Make String into Label

extension String {
  /// 把字串轉成 `AKLabelView`；`descriptive` 者以次要文字色與小號字型呈現。
  public func makeNSLabel(
    descriptive: Bool = false,
    localized: Bool = true,
    fixWidth: CGFloat? = nil
  )
    -> AKLabelView {
    let rawAttributedString = NSMutableAttributedString(string: localized ? i18n : self)
    rawAttributedString.addAttributes(
      [.kern: 0],
      range: .init(location: 0, length: rawAttributedString.length)
    )
    let label = rawAttributedString.makeNSLabel(fixWidth: fixWidth)
    mainSync {
      if descriptive {
        if #unavailable(macOS 10.10) {
          label.textColor = .textColor.withAlphaComponent(0.55)
        } else {
          label.textColor = .secondaryLabelColor
        }
        label.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
      }
    }
    return label
  }
}
