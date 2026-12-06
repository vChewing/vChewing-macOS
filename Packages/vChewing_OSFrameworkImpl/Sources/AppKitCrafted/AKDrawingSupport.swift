// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit

// MARK: - AKDrawingSupport

/// 自繪控制項共用之繪圖輔助：顏色一律走帶版本守衛之解析，以維持 macOS 10.9 之可編性。
enum AKDrawingSupport {
  /// 測試與離屏預覽之覆寫；正式路徑不得設定。
  nonisolated(unsafe) static var shapeHintOverride: Bool?

  static var accentColor: NSColor {
    if #unavailable(macOS 10.10) {
      // 10.9 沒有強調色 API；`.blue` 在該系統上看起來過豔，故把飽和度減 0.25。
      var hue: CGFloat = 0
      var saturation: CGFloat = 0
      var brightness: CGFloat = 0
      var alpha: CGFloat = 0
      NSColor.blue.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
      return NSColor(
        calibratedHue: hue,
        saturation: saturation * 0.75,
        brightness: brightness,
        alpha: alpha
      )
    } else if #unavailable(macOS 10.14) {
      return .systemBlue
    } else {
      return .controlAccentColor
    }
  }

  static var borderColor: NSColor {
    if #unavailable(macOS 10.14) {
      return .gridColor
    } else {
      return .separatorColor
    }
  }

  /// 主要文字色：10.10 起用 `labelColor`，10.9 退回 `textColor`。
  static var primaryTextColor: NSColor {
    if #unavailable(macOS 10.10) {
      return .textColor
    } else {
      return .labelColor
    }
  }

  static var secondaryTextColor: NSColor {
    if #unavailable(macOS 10.10) {
      return .disabledControlTextColor
    } else {
      return .secondaryLabelColor
    }
  }

  /// 停用控制項之文字色：10.0+ 即有之 `disabledControlTextColor`（實測 alpha 0.247）。
  static var disabledTextColor: NSColor {
    .disabledControlTextColor
  }

  /// 撥動開關之關閉態軌道色。
  static var switchTrackOffColor: NSColor {
    if #unavailable(macOS 10.10) {
      return NSColor(calibratedWhite: 0.42, alpha: 1)
    } else {
      return NSColor.labelColor.withAlphaComponent(0.12)
    }
  }

  static var bezelBackgroundColor: NSColor {
    .controlBackgroundColor
  }

  /// 是否顯示「不以顏色區分」之形狀提示（macOS 之「輔助使用 → 顯示 → 不以顏色區分」）。
  ///
  /// 僅該設定開啟時才畫「○」／「｜」；其餘時候只留軌道與旋鈕。
  /// 該設定起於 macOS 10.10；10.9 無此設定，故**恆繪製**。
  static var shouldShowShapeHints: Bool {
    if let override = shapeHintOverride { return override }
    if #unavailable(macOS 10.10) {
      return true
    } else {
      return NSWorkspace.shared.accessibilityDisplayShouldDifferentiateWithoutColor
    }
  }

  /// 以倍率調整顏色之飽和度（非 key 視窗之開啟態開關用）。
  static func color(_ color: NSColor, saturationScale: CGFloat) -> NSColor {
    guard let rgb = color.usingColorSpace(.deviceRGB) else { return color }
    var hue: CGFloat = 0
    var saturation: CGFloat = 0
    var brightness: CGFloat = 0
    var alpha: CGFloat = 0
    rgb.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
    return NSColor(
      deviceHue: hue,
      saturation: saturation * saturationScale,
      brightness: brightness,
      alpha: alpha
    )
  }

  /// 10.10+ 純色按鈕之「面」：不是實色，而是疊在底色上的半透明灰（照 macOS 27 之 `NSButton`）。
  ///
  /// 實測（2x）：亮色外觀在 `#FFFFFF` 底上為 正常 `#EBEBEB`、按下 `#D4D4D4`、停用 `#F5F5F5`；
  /// 暗色外觀在 `#1E1E1E` 底上為 `#303030`／`#444444`／`#262626`。兩組換算出的疊加透明度相同
  /// （20/255、43/255、10/255），只是亮色用黑、暗色用白——故按鈕會隨所在底色自動微調，與原生一致。
  static func flatButtonFaceColor(for view: NSView, pressed: Bool, isEnabled: Bool) -> NSColor {
    // 以純白／純黑底實測反推：20/255、43/255、10/255；亮暗兩式同一組透明度。
    let alpha: CGFloat = if !isEnabled {
      10.0 / 255
    } else if pressed {
      43.0 / 255
    } else {
      20.0 / 255
    }
    var isDark = false
    if #unavailable(macOS 10.14) {
      isDark = false
    } else {
      isDark = view.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }
    return (isDark ? NSColor.white : NSColor.black).withAlphaComponent(alpha)
  }

  /// 撥動開關「關閉態」之狀態標記色：取次要標籤色之語義（明暗外觀各半透明），但**不直呼動態色**。
  ///
  /// 何以此處不直接用 `NSColor.secondaryLabelColor`：macOS 26 之每次繪製都會為該動態色
  /// 解析出 vibrance 色，實測每顆控制項約多耗 88K（P387：79 顆開關合計 +7MB）。
  static func stateMarkerColor(for view: NSView) -> NSColor {
    if #unavailable(macOS 10.14) {
      return NSColor(calibratedWhite: 0, alpha: 0.45)
    } else {
      let isDark = view.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
      return NSColor(calibratedWhite: isDark ? 1 : 0, alpha: 0.45)
    }
  }

  /// 通用之焦點環：以目前 `bounds` 之外擴矩形為遮罩。
  /// 「大寫字高置中」之基線位移：`ascender − capHeight / 2`。
  ///
  /// 自繪控制項把文字或欄位框垂直置中時，一律以此為準，不自立常數——換字型、換字級，
  /// 以及 10.9 上 `systemFont` 實際解析到的 LucidaGrande，都會自動對位。
  /// 呼叫端只需接上自己的容器高與自框頂下排之內距：
  /// `origin = 容器高 / 2 − 本值 − 內距`。
  static func capHeightBaselineShift(font: NSFont) -> CGFloat {
    font.ascender - font.capHeight / 2
  }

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
    if #unavailable(macOS 10.10) {
      return
    } else {
      setAccessibilityRole(role)
      if let label = accessibilityLabelText, !label.isEmpty {
        setAccessibilityLabel(label)
      }
      setAccessibilityValue(value)
      setAccessibilityEnabled(enabled)
    }
  }

  func refreshAccessibilityValue(_ value: Any?) {
    if #unavailable(macOS 10.10) {
      return
    } else {
      setAccessibilityValue(value)
    }
  }
}
