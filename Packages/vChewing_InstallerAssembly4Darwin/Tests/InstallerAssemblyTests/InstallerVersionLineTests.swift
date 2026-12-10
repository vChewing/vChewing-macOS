// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit
import Testing

@testable import InstallerAssembly4Darwin

// MARK: - InstallerVersionLineTests

/// 釘住安裝器所顯示之版本行：取**內嵌 IME** 之版號與簽署／修改時間，格式與設定窗左下角同制。
@Suite(.serialized)
struct InstallerVersionLineTests {
  // MARK: Internal

  @Test
  func testVersionLineReadsTheGivenBundle() throws {
    let bundleURL = try Self.makeSyntheticAppBundle(name: "FakeIME", version: "9.9.9", build: "999")
    let bundle = try #require(Bundle(url: bundleURL))
    let parts = makeDynamicVersionComponents(for: bundle, fallbackShortVersion: "1.0", fallbackBuild: "1")
    #expect(parts.main == "v9.9.9 Build 999", "應取該 bundle 之版號，實得 \(parts.main)")
    // 未簽署、且無可執行檔 ⇒ 只能標 `Unsigned`。
    #expect(parts.signed.hasSuffix("Unsigned"), "實得 \(parts.signed)")
  }

  @Test
  func testVersionLineFallsBackWhenTheBundleHasNoVersion() throws {
    let bundleURL = try Self.makeSyntheticAppBundle(name: "EmptyIME", version: nil, build: nil)
    let bundle = try #require(Bundle(url: bundleURL))
    let parts = makeDynamicVersionComponents(for: bundle, fallbackShortVersion: "5.1.4", fallbackBuild: "5140")
    #expect(parts.main == "v5.1.4 Build 5140", "無版號資訊時應退回安裝器自身者，實得 \(parts.main)")
  }

  @Test
  func testDateTagFollowsTheSharedFormat() throws {
    var components = DateComponents()
    components.year = 2_026
    components.month = 12
    components.day = 11
    components.hour = 2
    components.minute = 57
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(secondsFromGMT: 28_800))
    let date = try #require(calendar.date(from: components))
    #expect(installerDateTag(date) == "20261211.0257")
  }

  // MARK: Private

  /// 於暫存目錄造一個只帶 `Info.plist` 的 `.app`（足以讓 `Bundle(url:)` 讀到版號）。
  private static func makeSyntheticAppBundle(
    name: String,
    version: String?,
    build: String?
  )
    throws -> URL {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("vChewingInstallerTests-\(UUID().uuidString)")
      .appendingPathComponent("\(name).app")
      .appendingPathComponent("Contents")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    var info: [String: Any] = [
      "CFBundleIdentifier": "test.\(name)",
      "CFBundleName": name,
      "CFBundlePackageType": "APPL",
    ]
    if let version { info["CFBundleShortVersionString"] = version }
    if let build { info[kCFBundleVersionKey as String] = build }
    let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
    try data.write(to: directory.appendingPathComponent("Info.plist"))
    return directory.deletingLastPathComponent() // …/<name>.app
  }
}

// MARK: - MeshSignedDateViewTests

/// 左下角時戳之繪製契約：白字、且**畫得出黑色陰影**（先前用 `.shadow` 屬性時，陰影被
/// `NSTextField` 之邊界裁掉，實機看不到）。
@Suite(.serialized)
struct MeshSignedDateViewTests {
  // MARK: Internal

  @Test
  func testSignedDateViewDrawsABlackShadowBehindTheWhiteText() throws {
    let view = MeshSignedDateView()
    view.text = "20261211.0345 Unsigned"
    view.frame = NSRect(origin: .zero, size: view.intrinsicContentSize)
    let pixels = try Self.render(view, backdropWhite: 0.55)

    var whitePixels = 0
    var blackPixels = 0
    for y in 0 ..< pixels.height {
      for x in 0 ..< pixels.width {
        let rgb = try #require(pixels.colorAt(x: x, y: y))
        if rgb.r > 0.9, rgb.g > 0.9, rgb.b > 0.9 { whitePixels += 1 }
        if rgb.r < 0.15, rgb.g < 0.15, rgb.b < 0.15 { blackPixels += 1 }
      }
    }
    #expect(whitePixels > 20, "應畫出白字，實得 \(whitePixels) 個白像素")
    #expect(blackPixels > 10, "應畫出黑色陰影，實得 \(blackPixels) 個黑像素")
  }

  // MARK: Private

  private struct Pixels {
    let rep: NSBitmapImageRep

    var width: Int { rep.pixelsWide }
    var height: Int { rep.pixelsHigh }

    func colorAt(x: Int, y: Int) -> (r: CGFloat, g: CGFloat, b: CGFloat)? {
      guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return nil }
      return (color.redComponent, color.greenComponent, color.blueComponent)
    }
  }

  private static func render(_ view: NSView, backdropWhite: CGFloat) throws -> Pixels {
    let width = Int(view.bounds.width)
    let height = Int(view.bounds.height)
    let rep = try #require(
      NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: width,
        pixelsHigh: height,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: width * 4,
        bitsPerPixel: 32
      )
    )
    rep.size = view.bounds.size
    let context = try #require(NSGraphicsContext(bitmapImageRep: rep))
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = context
    NSColor(deviceWhite: backdropWhite, alpha: 1).setFill()
    NSRect(origin: .zero, size: view.bounds.size).fill()
    view.displayIgnoringOpacity(view.bounds, in: context)
    return Pixels(rep: rep)
  }
}
