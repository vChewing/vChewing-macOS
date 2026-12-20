// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit
import Foundation
import Testing

@testable import SettingsUI

// MARK: - SidebarArtworkTests

/// 釘住 P391 之三項側欄美術與視窗層級：
/// 1. 10.13 及以前之側欄底色為 `#E3E6EC → #D1D8E0` 之垂直漸層，且第一色確在**頂端**。
/// 2. 分頁圖示：macOS 11 起為純白樣板圖（`isTemplate`，著色交繪製層）；10.10 及以前為填 `#6A7382`
///    之點陣。兩者皆帶 1x／2x 兩顆 rep，且 2x 那顆係由來源之 2x 落筆（P391 之前 `lockFocus` 只落
///    一顆 1x rep，故為「恆為 1x 素材」）。
/// 3. 設定窗與安裝程式窗皆留在 `.normal` 層級——能浮於 Spotlight 與選單內嵌搜尋欄之上者只有「面板」。
@Suite(.serialized)
struct SidebarArtworkTests {
  // MARK: Internal

  @Test
  func testSidebarGradientColorsAreTheSpecifiedAquaValues() throws {
    let top = try #require(AquaSidebarBackgroundView.topColor.usingColorSpace(.sRGB))
    let bottom = try #require(AquaSidebarBackgroundView.bottomColor.usingColorSpace(.sRGB))
    #expect(abs(top.redComponent - 227.0 / 255.0) < 0.001)
    #expect(abs(top.greenComponent - 230.0 / 255.0) < 0.001)
    #expect(abs(top.blueComponent - 236.0 / 255.0) < 0.001)
    #expect(abs(bottom.redComponent - 209.0 / 255.0) < 0.001)
    #expect(abs(bottom.greenComponent - 216.0 / 255.0) < 0.001)
    #expect(abs(bottom.blueComponent - 224.0 / 255.0) < 0.001)
  }

  @Test
  func testSidebarBackgroundDrawsTopColorAtTheTop() throws {
    let pointSize = NSSize(width: 40, height: 200)
    let rep = try #require(Self.makeBitmapRep(pointSize: pointSize, scale: 1))
    let view = AquaSidebarBackgroundView(frame: NSRect(origin: .zero, size: pointSize))
    // 繪製座標係「左下為原點」、而 `NSBitmapImageRep.colorAt(x:y:)` 之列序係「自頂往下」
    // （已以紅矩形實測：於 y = 100…200 填紅，`colorAt(y: 10)` 得紅）——故 y = 0 即頂邊。
    let context = try #require(NSGraphicsContext(bitmapImageRep: rep))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    view.draw(view.bounds)
    NSGraphicsContext.restoreGraphicsState()

    let top = try #require(rep.colorAt(x: 20, y: 0)?.usingColorSpace(.sRGB))
    let bottom = try #require(rep.colorAt(x: 20, y: 199)?.usingColorSpace(.sRGB))
    #expect(abs(top.redComponent - 227.0 / 255.0) < 0.02, "頂端應為 #E3E6EC")
    #expect(abs(top.greenComponent - 230.0 / 255.0) < 0.02)
    #expect(abs(top.blueComponent - 236.0 / 255.0) < 0.02)
    #expect(abs(bottom.redComponent - 209.0 / 255.0) < 0.02, "底端應為 #D1D8E0")
    #expect(abs(bottom.greenComponent - 216.0 / 255.0) < 0.02)
    #expect(abs(bottom.blueComponent - 224.0 / 255.0) < 0.02)
  }

  @Test
  func testFilledIconCarriesBothOneAndTwoXReps() throws {
    let pointSize = NSSize(width: 32, height: 32)
    let source = NSImage(size: pointSize)
    // 1x 只畫左半、2x 只畫右半：填色之後由「字形落於哪一半」即可斷定繪製時挑的是哪一顆 rep。
    let halves: [(CGFloat, NSRect)] = [
      (1, NSRect(x: 0, y: 0, width: 16, height: 32)),
      (2, NSRect(x: 16, y: 0, width: 16, height: 32)),
    ]
    for (scale, rect) in halves {
      let rep = try #require(Self.makeBitmapRep(pointSize: pointSize, scale: scale))
      let context = try #require(NSGraphicsContext(bitmapImageRep: rep))
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current = context
      NSColor.white.setFill()
      NSBezierPath(rect: rect).fill()
      NSGraphicsContext.restoreGraphicsState()
      source.addRepresentation(rep)
    }

    let fill = NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)
    let result = PrefUITabs.makeFilledImage(from: source, fill: fill)
    #expect(result.size == pointSize)
    #expect(result.representations.count == 2, "1x 與 2x 各一顆 rep")
    let oneX = try #require(result.representations.first { $0.pixelsWide == 32 } as? NSBitmapImageRep)
    let twoX = try #require(result.representations.first { $0.pixelsWide == 64 } as? NSBitmapImageRep)
    #expect(oneX.size == pointSize)
    #expect(twoX.size == pointSize)

    // 1x：左半有字形（綠）、右半透明。
    let oneXLeft = try #require(oneX.colorAt(x: 8, y: 16)?.usingColorSpace(.sRGB))
    #expect(oneXLeft.greenComponent > 0.9 && oneXLeft.alphaComponent > 0.9, "1x rep 應由 1x 來源落筆")
    #expect(oneX.colorAt(x: 24, y: 16)?.alphaComponent == 0)
    // 2x：右半有字形 ⇒ 落筆的是來源之 2x rep，而非 1x 之放大（否則字形會留在左半）。
    let twoXRight = try #require(twoX.colorAt(x: 48, y: 32)?.usingColorSpace(.sRGB))
    #expect(twoXRight.greenComponent > 0.9 && twoXRight.alphaComponent > 0.9, "2x rep 應由 2x 來源落筆")
    #expect(twoX.colorAt(x: 16, y: 32)?.alphaComponent == 0)
  }

  @Test
  func testSidebarIconViewFillsOnlyTheGlyph() throws {
    let pointSize = NSSize(width: 16, height: 16)
    let glyph = try #require(Self.makeWhiteGlyph(pointSize: pointSize))
    glyph.isTemplate = true

    let view = SidebarIconView(frame: NSRect(origin: .zero, size: pointSize))
    view.image = glyph
    view.fillColor = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
    // 底色不透明：實機之 `draw(_:)` 落在列之 backing store 上（選取底色已畫好），
    // 若填色未包在透明層裡，整個圖位都會被填滿——即「選取列之圖示變成白色方塊」。
    let backdrop = NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)
    let canvas = try #require(Self.render(view, pointSize: pointSize, backdrop: backdrop))

    let filled = try #require(canvas.colorAt(x: 3, y: 8)?.usingColorSpace(.sRGB))
    #expect(filled.redComponent > 0.9, "樣板圖之字形應被 `fillColor` 覆寫")
    #expect(filled.blueComponent < 0.1)
    let untouched = try #require(canvas.colorAt(x: 12, y: 8)?.usingColorSpace(.sRGB))
    #expect(
      untouched.blueComponent > 0.9 && untouched.redComponent < 0.1,
      "字形以外不得被填色（實機之白方塊即此）"
    )
  }

  @Test
  func testSidebarIconViewDrawsTheRasterVariantAsIs() throws {
    let pointSize = NSSize(width: 16, height: 16)
    let glyph = try #require(Self.makeWhiteGlyph(pointSize: pointSize))
    let aqua = try #require(PrefUITabs.aquaSidebarIconColor.usingColorSpace(.sRGB))
    #expect(abs(aqua.redComponent - 106.0 / 255.0) < 0.001)
    #expect(abs(aqua.greenComponent - 115.0 / 255.0) < 0.001)
    #expect(abs(aqua.blueComponent - 130.0 / 255.0) < 0.001)

    // 10.9 之點陣：非樣板、自帶填色，照原色繪製（不經透明層，故 10.9 亦不需 `cgContext`）。
    let view = SidebarIconView(frame: NSRect(origin: .zero, size: pointSize))
    view.image = glyph
    view.fillColor = NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)
    let canvas = try #require(Self.render(view, pointSize: pointSize))
    let kept = try #require(canvas.colorAt(x: 3, y: 8)?.usingColorSpace(.sRGB))
    // 字形仍為白（原色）；若誤用了 `fillColor`（綠），紅與藍會塌下去。
    #expect(kept.redComponent > 0.9 && kept.blueComponent > 0.9, "非樣板之字形應照原色繪製")
    #expect(kept.greenComponent > 0.9, "非樣板之字形不受 `fillColor` 影響")
  }

  @Test
  func testSelectedRowDecorationIsLegacyAquaOnly() throws {
    // 粗體與字影只對 10.9 生效；其餘系統沿用常態字重、無字影（事主指定）。
    let previous = SidebarRowView.usesLegacyAquaDecoration
    defer { SidebarRowView.usesLegacyAquaDecoration = previous }

    func makeRow() -> (SidebarRowView, NSLabelView, SidebarIconView) {
      let row = SidebarRowView(frame: NSRect(x: 0, y: 0, width: 170, height: 28))
      let cell = NSView(frame: row.bounds)
      let label = NSLabelView(frame: NSRect(x: 30, y: 5, width: 120, height: 18))
      label.attributedStringValue = NSAttributedString(string: "關於唯音")
      let icon = SidebarIconView(frame: NSRect(x: 10, y: 6, width: 16, height: 16))
      icon.tab = .tabAbout
      icon.image = PrefUITabs.tabAbout.icon
      cell.addSubview(icon)
      cell.addSubview(label)
      row.addSubview(cell)
      return (row, label, icon)
    }

    SidebarRowView.usesLegacyAquaDecoration = true
    let (legacyRow, legacyLabel, legacyIcon) = makeRow()
    legacyRow.isSelected = true
    legacyRow.isEmphasized = true
    #expect(NSFontManager.shared.traits(of: legacyLabel.font).contains(.boldFontMask), "10.9：選取列應為粗體")
    #expect(
      legacyLabel.dropShadowColor == SidebarRowView.selectedTextShadowColor,
      "10.9：key 視窗內之選取列應帶字影"
    )
    #expect(legacyIcon.shadowImage != nil, "10.9：圖示亦應帶同一道字影")

    SidebarRowView.usesLegacyAquaDecoration = false
    let (modernRow, modernLabel, modernIcon) = makeRow()
    modernRow.isSelected = true
    modernRow.isEmphasized = true
    #expect(
      !NSFontManager.shared.traits(of: modernLabel.font).contains(.boldFontMask),
      "其餘系統不得加粗"
    )
    #expect(modernLabel.dropShadowColor == nil, "其餘系統不得加字影")
    #expect(modernIcon.shadowImage == nil, "其餘系統之圖示不得加字影")
  }

  @Test
  func testSidebarIconViewDrawsTheShadowBelowTheGlyph() throws {
    let pointSize = NSSize(width: 16, height: 16)
    // 字形須留白（置中之方塊）：若字墨貼齊視圖下緣，1pt 之字影會落在視圖外而被裁掉。
    let glyph = try #require(Self.makeCenteredGlyph(pointSize: pointSize))
    let shadow = PrefUITabs.makeFilledImage(
      from: glyph,
      fill: NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
    )

    let view = SidebarIconView(frame: NSRect(origin: .zero, size: pointSize))
    view.image = glyph
    view.shadowImage = shadow
    let canvas = try #require(Self.render(view, pointSize: pointSize))

    var whiteRows: [Int] = []
    var shadowRows: [Int] = []
    for y in 0 ..< canvas.pixelsHigh {
      for x in 0 ..< canvas.pixelsWide {
        guard let color = canvas.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
        if color.redComponent > 0.9, color.greenComponent > 0.9, color.blueComponent > 0.9 {
          whiteRows.append(y)
        } else if color.redComponent > 0.8, color.greenComponent < 0.3 {
          shadowRows.append(y)
        }
      }
    }
    let whiteBottom = try #require(whiteRows.max(), "應量得字形")
    let shadowBottom = try #require(shadowRows.max(), "應量得圖示之字影")
    #expect(shadowBottom > whiteBottom, "圖示之字影應落在字形之下方（列序自頂往下）")
  }

  @Test
  func testSelectedSidebarRowShadowFallsBelowTheGlyph() throws {
    // 真表格列之階層（含 scroll view）。字影由 `AKLabelView` 自己以 flipped 座標位移 1pt 而畫，
    // 故與階層、系統版本皆無關；此測試量「影之最下列須低於字形之最下列」。
    let previous = SidebarRowView.selectedTextShadowColor
    let previousLegacy = SidebarRowView.usesLegacyAquaDecoration
    defer {
      SidebarRowView.selectedTextShadowColor = previous
      SidebarRowView.usesLegacyAquaDecoration = previousLegacy
    }
    SidebarRowView.selectedTextShadowColor = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
    // 字影只在 10.9 之分支上加，故於此強制走該分支（真表格階層仍照實量）。
    SidebarRowView.usesLegacyAquaDecoration = true

    // 刻意不 `wantsLayer`：實機之側欄並不 layer-backed。容器須容得下整列（28pt）——
    // 高度不足時字影會被裁掉，量到的是裁切後的殘影。
    let container = OpaqueBackdropView(frame: NSRect(x: 0, y: 0, width: 140, height: 64))
    let table = NSTableView(frame: container.bounds)
    table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("col")))
    table.headerView = nil
    table.backgroundColor = .clear
    table.rowHeight = 28
    table.intercellSpacing = .zero
    let source = SidebarRowProbe()
    table.dataSource = source
    table.delegate = source
    let scroll = NSScrollView(frame: container.bounds)
    scroll.hasVerticalScroller = false
    scroll.drawsBackground = false
    scroll.documentView = table
    container.addSubview(scroll)

    let window = NSWindow(
      contentRect: container.frame,
      styleMask: [.borderless],
      backing: .buffered,
      defer: false
    )
    window.contentView = container
    table.reloadData()
    table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
    table.rowView(atRow: 0, makeIfNecessary: true)?.isEmphasized = true
    window.displayIfNeeded()

    let rep = try #require(container.bitmapImageRepForCachingDisplay(in: container.bounds))
    container.cacheDisplay(in: container.bounds, to: rep)
    var whiteRows: [Int] = []
    var shadowRows: [Int] = []
    for y in 0 ..< rep.pixelsHigh {
      for x in 0 ..< rep.pixelsWide {
        guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
        if color.redComponent > 0.9, color.greenComponent > 0.9, color.blueComponent > 0.9 {
          whiteRows.append(y)
        } else if color.redComponent > 0.8, color.greenComponent < 0.3 {
          shadowRows.append(y)
        }
      }
    }
    let whiteBottom = try #require(whiteRows.max(), "應量得白色字形")
    let shadowBottom = try #require(shadowRows.max(), "選取列應畫出字影")
    #expect(shadowBottom > whiteBottom, "字影應落在字形之下方（列序自頂往下）")
  }

  @Test
  func testIconAndTextShadowsUseTheSameInk() throws {
    // 兩者共用同一顆常數；此處直接釘住「黑、45% alpha」。不採「各自離屏繪製後比最暗像素」——
    // 那取到的是反鋸齒邊緣之混合值，隨字型與繪製路徑漂移（CI 上即因此誤紅 0.069）。
    #expect(
      SidebarRowView.selectedTextShadowColor == PrefUITabs.iconShadowColor,
      "標題與圖示之字影須為同一顆色"
    )
    var ink = (r: CGFloat(-1), g: CGFloat(-1), b: CGFloat(-1), a: CGFloat(-1))
    let readInk = {
      guard let color = SidebarRowView.selectedTextShadowColor.usingColorSpace(.sRGB) else { return }
      ink = (color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent)
    }
    if #available(macOS 10.14, *), let aqua = NSAppearance(named: .aqua) {
      aqua.performAsCurrentDrawingAppearance(readInk)
    } else {
      readInk()
    }
    #expect(abs(ink.r) < 0.001 && abs(ink.g) < 0.001 && abs(ink.b) < 0.001, "字影須為黑")
    #expect(abs(ink.a - 0.45) < 0.01, "字影之 alpha 應為 45%，實得 \(ink.a)")

    // 圖示之字影係預先填色之點陣：其最不透明之像素應為「黑、45% alpha」。
    let shadow = PrefUITabs.tabServices.shadowIcon
    let rep = try #require(
      shadow.representations.max { $0.pixelsWide < $1.pixelsWide } as? NSBitmapImageRep
    )
    var darkest = (r: CGFloat(-1), g: CGFloat(-1), b: CGFloat(-1), a: CGFloat(-1))
    for y in 0 ..< rep.pixelsHigh {
      for x in 0 ..< rep.pixelsWide {
        guard let color = rep.colorAt(x: x, y: y), color.alphaComponent > darkest.a else { continue }
        let srgb = color.usingColorSpace(.sRGB) ?? color
        darkest = (srgb.redComponent, srgb.greenComponent, srgb.blueComponent, color.alphaComponent)
      }
    }
    #expect(abs(darkest.a - 0.45) < 0.02, "圖示字影之 alpha 應為 45%，實得 \(darkest.a)")
    #expect(
      abs(darkest.r) < 0.02 && abs(darkest.g) < 0.02 && abs(darkest.b) < 0.02,
      "圖示字影應為黑，實得 (\(darkest.r), \(darkest.g), \(darkest.b))"
    )
  }

  @Test
  func testIconGeneratorCoversEveryTab() throws {
    // 圖示資產係由 `Scripts/generate-pref-toolbar-icons.swift` 以 SF Symbols 離線產生；
    // 該表一旦漏項，該分頁就拿不到新資產（退回舊檔或空圖）。
    let script = Self.repoRoot.appendingPathComponent("Scripts/generate-pref-toolbar-icons.swift")
    let source = try String(contentsOf: script, encoding: .utf8)
    let pattern = try NSRegularExpression(pattern: #"\("([A-Za-z]+)", "([a-z0-9.]+)"\)"#)
    let range = NSRange(source.startIndex ..< source.endIndex, in: source)
    let names = pattern.matches(in: source, range: range).compactMap { match -> String? in
      guard let nameRange = Range(match.range(at: 1), in: source) else { return nil }
      return String(source[nameRange])
    }
    #expect(Set(names) == Set(PrefUITabs.allCases.map(\.rawValue)), "產生器之表應恰覆蓋全部分頁")
  }

  @Test
  func testIconAssetsAreWhiteTemplatesWithBothReps() throws {
    for tab in PrefUITabs.allCases {
      let icon = tab.icon
      #expect(icon.size != .zero, "\(tab.rawValue) 之圖示應載入成功")
      guard #available(macOS 10.10, *) else { continue }
      #expect(icon.isTemplate, "\(tab.rawValue) 之圖示應為樣板（純白字形、無陰影）")
      // 畫布為正方形（16pt），字形須以**等比**縮放置中；非等比拉伸會令寬扁之圖示變形。
      #expect(
        abs(icon.size.width - icon.size.height) < 0.01,
        "\(tab.rawValue) 之畫布應為正方形，實得 \(icon.size)"
      )
      // 資產為 16pt 之設計尺寸：1x 16 像素、2x 32 像素。
      let widths = icon.representations.map(\.pixelsWide).sorted()
      #expect(widths == [16, 32], "\(tab.rawValue) 應帶 1x／2x 兩顆 rep，實得 \(widths)")
      for rep in icon.representations {
        guard let bitmap = rep as? NSBitmapImageRep else { continue }
        var opaqueCount = 0
        for y in 0 ..< bitmap.pixelsHigh {
          for x in 0 ..< bitmap.pixelsWide {
            // 細線符號（如 DOTF 之 `point.3.connected.trianglepath.dotted`）於 1x 16px 之最大 alpha
            // 可能僅約 0.83；此處只判「確實有落筆且為純白」，不以近不透明為門檻。
            guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                  color.alphaComponent > 0.5 else { continue }
            opaqueCount += 1
            #expect(
              color.redComponent > 0.99 && color.greenComponent > 0.99 && color.blueComponent > 0.99,
              "\(tab.rawValue) 之字形應為純白（不帶陰影、不帶灰邊）"
            )
          }
        }
        #expect(opaqueCount > 0, "\(tab.rawValue) 之圖示不應為空")
      }
    }
  }

  @Test
  func testIconAssetsKeepTheGlyphAspect() throws {
    // `keyboard.macwindow` 之自然尺寸為 23×18（pointSize 16 實測）：等比縮放後墨跡之寬高比
    // 仍應約 1.28；若被非等比拉伸成正方形，比值會塌到 1.1 以下。
    let ratio = try #require(Self.inkAspectRatio(of: PrefUITabs.tabKeyboard.icon))
    #expect(ratio > 1.15 && ratio < 1.45, "鍵盤圖示之墨跡寬高比應約 1.28，實得 \(ratio)")
    // 圓形之圖示（`info.circle.fill`）則應接近正方形。
    let squareRatio = try #require(Self.inkAspectRatio(of: PrefUITabs.tabAbout.icon))
    #expect(abs(squareRatio - 1) < 0.2, "關於圖示應近正方，實得 \(squareRatio)")
  }

  @Test
  func testLegacyAquaVariantFillsTheGlyph() throws {
    let glyph = try #require(Self.makeWhiteGlyph(pointSize: NSSize(width: 16, height: 16)))
    let legacy = PrefUITabs.makeIcon(from: glyph, legacyAqua: true)
    #expect(!legacy.isTemplate, "10.9 之字形自帶填色，不得標為樣板")
    let rep = try #require(legacy.representations.first as? NSBitmapImageRep)
    let center = try #require(rep.colorAt(x: 4, y: 8)?.usingColorSpace(.sRGB))
    #expect(abs(center.redComponent - 106.0 / 255.0) < 0.01, "10.9 之填色應為 #6A7382")
    #expect(abs(center.greenComponent - 115.0 / 255.0) < 0.01)
    #expect(abs(center.blueComponent - 130.0 / 255.0) < 0.01)

    let legacySelected = PrefUITabs.makeIcon(from: glyph, legacyAqua: true, selected: true)
    #expect(!legacySelected.isTemplate)
    let selectedRep = try #require(legacySelected.representations.first as? NSBitmapImageRep)
    let selectedCenter = try #require(selectedRep.colorAt(x: 4, y: 8)?.usingColorSpace(.sRGB))
    #expect(
      selectedCenter.redComponent > 0.99 && selectedCenter.greenComponent > 0.99
        && selectedCenter.blueComponent > 0.99,
      "10.9 之選取態應填白"
    )

    let modern = PrefUITabs.makeIcon(from: glyph, legacyAqua: false)
    #expect(modern.isTemplate, "其餘系統之下應留白並標為樣板")
  }

  @Test
  func testSettingsAndInstallerWindowsStayAtNormalLevel() throws {
    // 能浮於 Spotlight 與選單內嵌搜尋欄之上者只有「面板」（選字窗、浮動組字窗、注音反查等）；
    // 設定窗與安裝程式窗皆為一般視窗，層級一升即會蓋掉 Spotlight——P391 之前即為 `.statusBar`。
    let packageRoot = Self.packageRoot
    var sources: [(String, URL)] = [
      (
        "CtlSettingsCocoa",
        packageRoot.appendingPathComponent("Sources/SettingsUI/SettingsCocoa/CtlSettingsCocoa.swift")
      ),
      (
        "CtlSettingsUI",
        packageRoot.appendingPathComponent("Sources/SettingsUI/SettingsUI/CtlSettingsUI.swift")
      ),
    ]
    let installer = packageRoot.deletingLastPathComponent().appendingPathComponent(
      "vChewing_InstallerAssembly4Darwin/Sources/InstallerAssembly4Darwin/AppKit/CtlAppInstaller4Cocoa.swift"
    )
    sources.append(("CtlAppInstaller4Cocoa", installer))
    for (name, url) in sources {
      guard let source = try? String(contentsOf: url, encoding: .utf8) else {
        // 安裝程式住另一個套件；此測試被單獨抽出、或該套件不在原位時略過。
        continue
      }
      #expect(source.contains("level = .normal"), "\(name) 應以 `.normal` 呈現視窗")
      #expect(!source.contains("level = .statusBar"), "\(name) 不得抬升視窗層級")
    }
  }

  // MARK: Private

  private static let packageRoot: URL = .init(fileURLWithPath: #filePath)
    .deletingLastPathComponent() // …/Tests/SettingsUITests
    .deletingLastPathComponent() // …/Tests
    .deletingLastPathComponent() // …（套件根）

  private static let repoRoot = packageRoot
    .deletingLastPathComponent() // …/Packages
    .deletingLastPathComponent() // …（倉根）

  private static func makeBitmapRep(pointSize: NSSize, scale: CGFloat) -> NSBitmapImageRep? {
    let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil,
      pixelsWide: max(1, Int((pointSize.width * scale).rounded())),
      pixelsHigh: max(1, Int((pointSize.height * scale).rounded())),
      bitsPerSample: 8,
      samplesPerPixel: 4,
      hasAlpha: true,
      isPlanar: false,
      colorSpaceName: .deviceRGB,
      bytesPerRow: 0,
      bitsPerPixel: 0
    )
    rep?.size = pointSize
    return rep
  }

  /// 16×16 之白方塊（置中 10×10），供圖示字影之測試。
  private static func makeCenteredGlyph(pointSize: NSSize) -> NSImage? {
    guard let rep = makeBitmapRep(pointSize: pointSize, scale: 1),
          let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    NSColor.white.setFill()
    NSBezierPath(rect: NSRect(x: 3, y: 3, width: 10, height: 10)).fill()
    NSGraphicsContext.restoreGraphicsState()
    let image = NSImage(size: pointSize)
    image.addRepresentation(rep)
    return image
  }

  /// 16×16 之白方塊（左半），供圖示視圖之填色測試。
  private static func makeWhiteGlyph(pointSize: NSSize) -> NSImage? {
    guard let rep = makeBitmapRep(pointSize: pointSize, scale: 1),
          let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    NSColor.white.setFill()
    NSBezierPath(rect: NSRect(x: 0, y: 0, width: pointSize.width / 2, height: pointSize.height)).fill()
    NSGraphicsContext.restoreGraphicsState()
    let image = NSImage(size: pointSize)
    image.addRepresentation(rep)
    return image
  }

  private static func render(
    _ view: NSView,
    pointSize: NSSize,
    backdrop: NSColor? = nil
  )
    -> NSBitmapImageRep? {
    guard let rep = makeBitmapRep(pointSize: pointSize, scale: 1),
          let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    if let backdrop {
      backdrop.setFill()
      NSBezierPath(rect: NSRect(origin: .zero, size: pointSize)).fill()
    }
    view.draw(view.bounds)
    NSGraphicsContext.restoreGraphicsState()
    return rep
  }

  /// 取最大級別之 rep，量其不透明像素之外接矩形之寬高比。
  private static func inkAspectRatio(of image: NSImage) -> CGFloat? {
    guard let rep = image.representations.max(by: { $0.pixelsWide < $1.pixelsWide }),
          let bitmap = rep as? NSBitmapImageRep else { return nil }
    var minX = bitmap.pixelsWide, maxX = -1, minY = bitmap.pixelsHigh, maxY = -1
    for y in 0 ..< bitmap.pixelsHigh {
      for x in 0 ..< bitmap.pixelsWide {
        guard let color = bitmap.colorAt(x: x, y: y), color.alphaComponent > 0.15 else { continue }
        minX = min(minX, x)
        maxX = max(maxX, x)
        minY = min(minY, y)
        maxY = max(maxY, y)
      }
    }
    guard maxX >= minX, maxY >= minY, maxY > minY else { return nil }
    return CGFloat(maxX - minX + 1) / CGFloat(maxY - minY + 1)
  }
}

// MARK: - SidebarRowProbe

/// 供 `testSelectedSidebarRowShadowFallsBelowTheGlyph` 用之單列表格資料源：
/// 列視圖即 `SidebarRowView`，cell 內只有一顆標籤。
private final class SidebarRowProbe: NSObject, NSTableViewDataSource, NSTableViewDelegate {
  func numberOfRows(in tableView: NSTableView) -> Int { 1 }

  func tableView(_ tableView: NSTableView, rowViewForRow _: Int) -> NSTableRowView? {
    SidebarRowView(frame: NSRect(x: 0, y: 0, width: 140, height: 28))
  }

  func tableView(_ tableView: NSTableView, viewFor _: NSTableColumn?, row _: Int) -> NSView? {
    let cell = NSView(frame: NSRect(x: 0, y: 0, width: 140, height: 28))
    let label = NSLabelView(frame: NSRect(x: 8, y: 5, width: 90, height: 18))
    label.attributedStringValue = NSAttributedString(string: "F")
    cell.addSubview(label)
    return cell
  }
}

// MARK: - OpaqueBackdropView

/// 深色底（供量白字與紅影）；自繪而非拉 layer，以貼近實機側欄之非 layer-backed 階層。
private final class OpaqueBackdropView: NSView {
  // MARK: Lifecycle

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
  }

  convenience init(frame frameRect: NSRect, color: NSColor) {
    self.init(frame: frameRect)
    self.color = color
  }

  required init?(coder: NSCoder) {
    super.init(coder: coder)
  }

  // MARK: Internal

  var color = NSColor(white: 0.2, alpha: 1)

  override func draw(_ dirtyRect: NSRect) {
    color.setFill()
    bounds.fill()
  }
}
