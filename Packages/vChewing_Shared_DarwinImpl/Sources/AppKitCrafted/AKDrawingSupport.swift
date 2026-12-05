// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit

// MARK: - AKDrawingSupport

/// 自繪控制項共用之繪圖輔助：顏色一律走帶版本守衛之解析，以維持 macOS 10.9 之可編性。
enum AKDrawingSupport {
  static var accentColor: NSColor {
    if #available(macOS 10.14, *) {
      return .controlAccentColor
    } else if #available(macOS 10.10, *) {
      return .systemBlue
    } else {
      return .blue
    }
  }

  static var borderColor: NSColor {
    if #available(macOS 10.14, *) {
      return .separatorColor
    } else {
      return .gridColor
    }
  }

  static var secondaryTextColor: NSColor {
    if #available(macOS 10.10, *) {
      return .secondaryLabelColor
    } else {
      return .disabledControlTextColor
    }
  }

  static var bezelBackgroundColor: NSColor {
    .controlBackgroundColor
  }

  /// 通用之焦點環：以目前 `bounds` 之外擴矩形為遮罩。
  static func drawFocusRingMask(in bounds: NSRect, cornerRadius: CGFloat) {
    let path = NSBezierPath(
      roundedRect: bounds.insetBy(dx: -2, dy: -2),
      xRadius: cornerRadius + 2,
      yRadius: cornerRadius + 2
    )
    path.fill()
  }
}

// MARK: - AKAccessibleControl

/// 自繪控制項之無障礙介面：`NSAccessibility.Role` 起於 macOS 10.10，故 10.9 下為 no-op。
protocol AKAccessibleControl: NSView {
  var accessibilityLabelText: String? { get set }
}

extension AKAccessibleControl {
  func applyAccessibilityRole(_ role: NSAccessibility.Role, value: Any?, enabled: Bool) {
    guard #available(macOS 10.10, *) else { return }
    setAccessibilityRole(role)
    if let label = accessibilityLabelText, !label.isEmpty {
      setAccessibilityLabel(label)
    }
    setAccessibilityValue(value)
    setAccessibilityEnabled(enabled)
  }

  func refreshAccessibilityValue(_ value: Any?) {
    guard #available(macOS 10.10, *) else { return }
    setAccessibilityValue(value)
  }
}
