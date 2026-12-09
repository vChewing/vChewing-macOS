// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit
import Testing

@testable import AppKitCrafted

// MARK: - AKAquaChromeTests

/// 10.9 Aqua 外觀之迴歸測試：數值全部取自 CoreUI 之美術（`ArtFile.bin` 之
/// `pushbutton.*` 與 `groupbox.*` rendition），並以離屏描繪比對，避免日後改壞。
@Suite(.serialized)
final class AKAquaChromeTests {
  // MARK: Internal

  @Test
  func testButtonHeightsMatchTheMavericksCellMetrics() {
    defer { AKButton.styleOverride = nil }
    AKButton.styleOverride = .aqua
    let regular = AKButton(frame: NSRect(x: 0, y: 0, width: 120, height: 22))
    #expect(regular.intrinsicContentSize.height == 22)
    let small = AKButton(frame: NSRect(x: 0, y: 0, width: 120, height: 19))
    small.cell?.controlSize = .small
    #expect(small.intrinsicContentSize.height == 19)
    let mini = AKButton(frame: NSRect(x: 0, y: 0, width: 120, height: 16))
    mini.cell?.controlSize = .mini
    #expect(mini.intrinsicContentSize.height == 16)
  }

  @Test
  func testAquaButtonFaceFollowsTheCoreUIArtwork() throws {
    defer { AKButton.styleOverride = nil; AKButton.previewBackingScale = nil }
    AKButton.styleOverride = .aqua
    AKButton.previewBackingScale = 1
    let button = AKButton(frame: NSRect(x: 0, y: 0, width: 120, height: 22))
    button.title = ""
    let pixels = try render(button, backdropWhite: 236.0 / 255)
    // 逐列取樣（1x，x = 8 避開標題）：上緣邊框、白頂、#ECECEC 平台、下緣邊框、陰影列。
    let column = (0 ..< 22).map { pixels.gray(x: 8, y: $0) }
    #expect((140 ... 165).contains(column[0]), "上緣邊框（1 裝置像素）：\(column[0])")
    #expect(column[1] == 255, "鈕面之首列應為純白")
    #expect(abs(column[12] - 236) <= 2, "鈕面平台應為 #ECECEC：\(column[12])")
    #expect((140 ... 165).contains(column[20]), "下緣邊框（1 裝置像素）：\(column[20])")
    #expect((215 ... 232).contains(column[21]), "陰影列：\(column[21])")
    // 逐列單調：白 → 平台不得回頭變亮。
    #expect(column[1] >= column[6] && column[6] >= column[12])
  }

  @Test
  func testAquaButtonDisabledIsTheSameArtworkAtHalfOpacity() throws {
    defer { AKButton.styleOverride = nil; AKButton.previewBackingScale = nil }
    AKButton.styleOverride = .aqua
    AKButton.previewBackingScale = 1
    let button = AKButton(frame: NSRect(x: 0, y: 0, width: 120, height: 22))
    button.title = ""
    button.isEnabled = false
    let pixels = try render(button, backdropWhite: 236.0 / 255)
    let face = pixels.gray(x: 8, y: 1)
    // 停用態＝白面 50% 疊在底色上（236 → 245.5），明顯比正常態淡。
    #expect((240 ... 250).contains(face), "停用態鈕面：\(face)")
    let border = pixels.gray(x: 8, y: 0)
    #expect((188 ... 208).contains(border), "停用態邊框（1 裝置像素、半透明）：\(border)")
  }

  @Test
  func testAquaDefaultButtonKeepsTheBlueBorder() throws {
    defer { AKButton.styleOverride = nil; AKButton.previewBackingScale = nil }
    AKButton.styleOverride = .aqua
    AKButton.previewBackingScale = 1
    let button = AKButton(frame: NSRect(x: 0, y: 0, width: 120, height: 22))
    button.title = ""
    button.keyEquivalent = "\r"
    let pixels = try render(button, backdropWhite: 236.0 / 255)
    // 預設鈕之外框取自美術之藍紫（#4249A6→#393B5A）——「外框減淡為灰」不適用於預設鈕。
    let border = pixels.rgb(x: 8, y: 0)
    #expect(border.2 > border.0 + 20, "預設鈕邊框應為藍紫：\(border)")
    // 面仍是 10.9 之藍（上緣 #E4FAFF）。
    let face = pixels.rgb(x: 8, y: 3)
    #expect(face.2 > face.0 + 10, "預設鈕之面應為藍：\(face)")
  }

  @Test
  func testAquaBezelReservesOnePixelTopAndThreePixelBottomAtTwoX() throws {
    defer { AKButton.styleOverride = nil; AKButton.previewBackingScale = nil }
    AKButton.styleOverride = .aqua
    AKButton.previewBackingScale = 2
    let button = AKButton(frame: NSRect(x: 0, y: 0, width: 120, height: 22))
    button.title = ""
    let pixels = try render(button, backdropWhite: 236.0 / 255, scale: 2)
    // 2x：44 裝置像素 = 上 1（投影）+ 40（鈕面）+ 下 3（投影）。
    #expect(pixels.gray(x: 16, y: 0).isBetween(196, 220), "上緣應為環境影：\(pixels.gray(x: 16, y: 0))")
    #expect((140 ... 165).contains(pixels.gray(x: 16, y: 1)), "外框落在第二列")
    #expect(pixels.gray(x: 16, y: 40).isBetween(140, 165), "下緣外框在第 40 列")
    let shadows = (41 ... 43).map { pixels.gray(x: 16, y: $0) }
    #expect(shadows[0].isBetween(170, 192), "投影首列：\(shadows[0])")
    #expect(shadows[1].isBetween(198, 222), "投影次列：\(shadows[1])")
    #expect(shadows[2].isBetween(218, 232), "投影末列：\(shadows[2])")
  }

  @Test
  func testAquaDefaultButtonPulsesBetweenTheTwoRenditions() throws {
    defer {
      AKButton.styleOverride = nil
      AKButton.previewBackingScale = nil
      AKButton.previewPulsePhase = nil
    }
    AKButton.styleOverride = .aqua
    AKButton.previewBackingScale = 1
    let button = AKButton(frame: NSRect(x: 0, y: 0, width: 120, height: 22))
    button.title = ""
    button.keyEquivalent = "\r"
    AKButton.previewPulsePhase = 0
    let base = try render(button, backdropWhite: 236.0 / 255)
    AKButton.previewPulsePhase = 0.5
    let pulsed = try render(button, backdropWhite: 236.0 / 255)
    // 相位 0 為 regular、0.5 為 pulsed：紅與藍都要變暗（美術之差值為 ΔR 27／ΔB 13）。
    let a = base.rgb(x: 8, y: 12)
    let b = pulsed.rgb(x: 8, y: 12)
    #expect(b.0 < a.0 - 15, "脈動半相位之紅通道應更暗：\(a) vs \(b)")
    #expect(b.2 < a.2 - 8, "脈動半相位之藍通道應更暗：\(a) vs \(b)")
    // 相位 0.25 與 0.75 對稱。
    AKButton.previewPulsePhase = 0.25
    let quarter = try render(button, backdropWhite: 236.0 / 255).rgb(x: 8, y: 12)
    AKButton.previewPulsePhase = 0.75
    let threeQuarter = try render(button, backdropWhite: 236.0 / 255).rgb(x: 8, y: 12)
    #expect(abs(quarter.0 - threeQuarter.0) <= 1, "0.25 與 0.75 應對稱：\(quarter) vs \(threeQuarter)")
  }

  @Test
  func testFlatStyleIsUnaffectedByTheAquaWork() throws {
    defer { AKButton.styleOverride = nil }
    AKButton.styleOverride = .flat
    let button = AKButton(frame: NSRect(x: 0, y: 0, width: 120, height: 22))
    button.title = ""
    let pixels = try render(button, backdropWhite: 1)
    // 10.10+ 之面是「半透明灰疊在白底」，頂列與中段同色；aqua 會是純白（255）或帶藍。
    let top = pixels.rgb(x: 8, y: 1)
    let middle = pixels.rgb(x: 8, y: 11)
    #expect(top.0 == middle.0 && top.1 == middle.1 && top.2 == middle.2, "flat 之面應為均勻填色：\(top) vs \(middle)")
    #expect(top.0 < 250, "flat 之面不應為純白：\(top)")
    #expect(abs(top.0 - top.2) < 6, "flat 之面不應帶藍：\(top)")
  }

  @Test
  func testAquaDefaultButtonFadesToGreyWhenTheWindowIsNotKey() throws {
    defer {
      AKButton.styleOverride = nil
      AKButton.previewBackingScale = nil
      AKButton.previewWindowIsKey = nil
    }
    AKButton.styleOverride = .aqua
    AKButton.previewBackingScale = 1
    let button = AKButton(frame: NSRect(x: 0, y: 0, width: 120, height: 22))
    button.title = ""
    button.keyEquivalent = "\r"
    AKButton.previewWindowIsKey = true
    let key = try render(button, backdropWhite: 236.0 / 255)
    AKButton.previewWindowIsKey = false
    let inactive = try render(button, backdropWhite: 236.0 / 255)
    // key：藍面＋藍框；非 key：褪成一般鈕之灰面、灰框（10.9 之行為）。
    let keyFace = key.rgb(x: 8, y: 12)
    let inactiveFace = inactive.rgb(x: 8, y: 12)
    #expect(keyFace.2 > keyFace.0 + 30, "key 視窗之面應為藍：\(keyFace)")
    #expect(abs(inactiveFace.0 - inactiveFace.2) <= 2, "非 key 之面應為灰：\(inactiveFace)")
    let keyBorder = key.rgb(x: 8, y: 0)
    let inactiveBorder = inactive.rgb(x: 8, y: 0)
    #expect(keyBorder.2 > keyBorder.0, "key 之框應偏藍：\(keyBorder)")
    #expect(abs(inactiveBorder.0 - inactiveBorder.2) <= 2, "非 key 之框應為灰：\(inactiveBorder)")
  }

  @Test
  func testAquaSwitchTintsTheTrackWhenOn() throws {
    defer {
      AKSwitch.styleOverride = nil
      AKButton.previewBackingScale = nil
      AKDrawingSupport.shapeHintOverride = nil
    }
    AKButton.previewBackingScale = 1
    AKDrawingSupport.shapeHintOverride = false
    let off = AKSwitch(trackSize: NSSize(width: 34, height: 18))
    off.style = .aqua
    let on = AKSwitch(trackSize: NSSize(width: 34, height: 18))
    on.style = .aqua
    on.isOn = true
    let offPixels = try render(off, backdropWhite: 1)
    let onPixels = try render(on, backdropWhite: 1)
    // 關閉態之軌道為灰（三通道相等）；開啟態帶藍（本專案自行補上之顏色語義）。
    let offTrack = offPixels.rgb(x: 30, y: 9)
    let onTrack = onPixels.rgb(x: 4, y: 9)
    #expect(abs(offTrack.0 - offTrack.2) <= 2, "關閉態軌道應為灰：\(offTrack)")
    #expect(onTrack.2 > onTrack.0 + 30, "開啟態軌道應帶藍：\(onTrack)")
    // 旋鈕位置：關閉在左、開啟在右。
    #expect(offPixels.gray(x: 8, y: 9) > 240, "關閉態旋鈕應在左")
    #expect(onPixels.gray(x: 26, y: 9) > 240, "開啟態旋鈕應在右")
  }

  @Test
  func testAquaBoxFaceIsATranslucentOverlay() throws {
    defer { AKButton.styleOverride = nil }
    AKButton.styleOverride = .aqua
    let box = AKBox(frame: NSRect(x: 0, y: 0, width: 200, height: 120))
    let overWhite = try render(box, backdropWhite: 1)
    let overBlack = try render(box, backdropWhite: 0)
    // 面為黑 9/255：白底上應約 246、黑底上應約 0——也就是「半透明疊層」，不是固定不透明的灰。
    #expect(abs(overWhite.gray(x: 100, y: 60) - 246) <= 3, "白底：\(overWhite.gray(x: 100, y: 60))")
    #expect(overBlack.gray(x: 100, y: 60) <= 4, "黑底：\(overBlack.gray(x: 100, y: 60))")
    // 四緣之內陰影：邊緣須比面深。
    #expect(overWhite.gray(x: 0, y: 60) < overWhite.gray(x: 4, y: 60))
    #expect(overWhite.gray(x: 100, y: 0) < overWhite.gray(x: 100, y: 4))
  }

  // MARK: Private

  private struct Pixels {
    let rep: NSBitmapImageRep

    func gray(x: Int, y: Int) -> Int {
      guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { return -1 }
      return Int((color.redComponent * 255).rounded())
    }

    func rgb(x: Int, y: Int) -> (Int, Int, Int) {
      guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { return (-1, -1, -1) }
      return (
        Int((color.redComponent * 255).rounded()),
        Int((color.greenComponent * 255).rounded()),
        Int((color.blueComponent * 255).rounded())
      )
    }
  }

  private func render(_ view: NSView, backdropWhite: CGFloat, scale: Int = 1) throws -> Pixels {
    let width = Int(view.bounds.width) * scale
    let height = Int(view.bounds.height) * scale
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
    // 動態色（如 `secondarySystemFill`）係依「繪製當下之外觀」解析，而此處之視圖未入窗，
    // `effectiveAppearance` 遂跟隨系統：深色外觀之機器上，flat 鈕面會變成白色疊層、疊在白底上
    // 仍是 255，令 `testFlatStyleIsUnaffectedByTheAquaWork` 誤紅。固定在 Aqua 下繪製，
    // 這些 10.9／flat 美術之斷言才與機器外觀無關。
    if #available(macOS 10.14, *) {
      view.appearance = NSAppearance(named: .aqua)
    }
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

// MARK: - Helpers

extension Int {
  fileprivate func isBetween(_ lower: Int, _ upper: Int) -> Bool {
    (lower ... upper).contains(self)
  }
}
