// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit
import Testing

@testable import InstallerAssembly4Darwin

// MARK: - InstallerCardColorTests

/// 釘住安裝程式卡片之底色：SwiftUI 版之 `GroupBox` 於亮色外觀實測為 `#F9F9F9`（0.975）；
/// 舊制用 `underPageBackgroundColor`，該值在 10.9 係 ~0.66 之中灰（事主回報「亮色下太灰」）。
@Suite(.serialized)
struct InstallerCardColorTests {
  @Test
  func testCardFillFollowsTheSwiftUIGroupBoxInAqua() throws {
    guard #available(macOS 11.0, *) else { return }
    let aqua = try #require(NSAppearance(named: .aqua))
    var light: CGFloat = -1
    aqua.performAsCurrentDrawingAppearance {
      light = InstallerCardView.makeCardFillColor().usingColorSpace(.sRGB)?.redComponent ?? -1
    }
    #expect(abs(light - 0.975) < 0.01, "亮色外觀之卡片底色應為 0.975，實得 \(light)")
  }

  @Test
  func testCardFillStaysDarkInDarkAqua() throws {
    guard #available(macOS 11.0, *) else { return }
    let dark = try #require(NSAppearance(named: .darkAqua))
    var value: CGFloat = -1
    dark.performAsCurrentDrawingAppearance {
      value = InstallerCardView.makeCardFillColor().usingColorSpace(.sRGB)?.redComponent ?? -1
    }
    #expect(value >= 0, "暗色外觀應解析得出顏色")
    #expect(value < 0.25, "暗色外觀之卡片底色應為深色，實得 \(value)")
  }
}
