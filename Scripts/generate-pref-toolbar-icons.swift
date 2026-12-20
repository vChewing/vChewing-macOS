#!/usr/bin/env swift
import AppKit
import Foundation

// 以 SF Symbols 重新產生 SettingsUI 之分頁圖示資產。
//
// 何以要「先產資產」而不是執行期直接畫符號：符號之繪製與其快取會拉進偏好設定行程，
// P385（`ae9decc2`）量得約 1MB malloc 之差；改為離線產 PNG 之後，執行期只讀點陣，
// 既留得住 P385 之節省，又拿回 SF Symbols 之字形。
//
// 產物：`Packages/vChewing_SettingsUI/Sources/SettingsUI/Resources/PrefToolbar-<分頁>.png`
// （1x，16×16 像素）與 `…@2x.png`（32×32 像素）。設計尺寸 16pt＝側欄之圖位；字形為純白、
// 背景透明，故 `isTemplate = true` 之後由系統／`SidebarIconView` 上色；10.9 沒有樣板上色，
// 由 `PrefUITabs` 填 `#6A7382`。
//
// 用法：於倉根 `Scripts/generate-pref-toolbar-icons.sh`（先 `swiftc` 再跑——`swift` 之 JIT
// 對 AppKit 之符號無能為力）。
// 產物屬版控資產：換 SF Symbols 版本或改動字形之後，重跑並檢視 diff 再提交。

let tabs: [(name: String, symbol: String)] = [
  ("About", "info.circle.fill"),
  ("General", "wrench.and.screwdriver.fill"),
  ("Candidates", "filemenu.and.selection"),
  ("Behavior", "switch.2"),
  ("Output", "text.append"),
  ("Dictionary", "text.book.closed.fill"),
  ("DOTF", "point.3.connected.trianglepath.dotted"),
  ("Phrases", "tablecells.badge.ellipsis"),
  ("Cassette", "externaldrive.fill.badge.plus"),
  ("Keyboard", "keyboard.macwindow"),
  ("Clients", "square.and.pencil"),
  ("Services", "gearshape.fill"),
  ("DevZone", "pc"),
]

let designSize = NSSize(width: 16, height: 16)
let resources = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
  .appendingPathComponent("Packages/vChewing_SettingsUI/Sources/SettingsUI/Resources")

guard #available(macOS 11.0, *) else {
  FileHandle.standardError.write(Data("此腳本需 macOS 11 以上之 SF Symbols。\n".utf8))
  exit(1)
}

guard FileManager.default.fileExists(atPath: resources.path) else {
  FileHandle.standardError.write(Data("找不到資源目錄：\(resources.path)\n".utf8))
  exit(1)
}

/// 把符號繪成一張純白、透明底之點陣，並回傳其 PNG 資料。
func renderPNG(_ symbol: NSImage, scale: CGFloat) -> Data? {
  let pixelsWide = Int(designSize.width * scale)
  let pixelsHigh = Int(designSize.height * scale)
  guard let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: pixelsWide,
    pixelsHigh: pixelsHigh,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
  ) else { return nil }
  rep.size = designSize
  guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = context
  // 符號之自然尺寸隨其外形而異（pointSize 16 時實測 18–25pt、且多數非正方形），直接畫進
  // 正方形之畫布會**非等比拉伸**——實機即見鍵盤、磁帶等圖示被壓扁或拉寬。故取等比縮放
  // （`min`）並置中：字形不變形，長邊恰好貼齊畫布。
  let natural = symbol.size
  guard natural.width > 0, natural.height > 0 else { return nil }
  let scale = min(designSize.width / natural.width, designSize.height / natural.height)
  let drawSize = NSSize(width: natural.width * scale, height: natural.height * scale)
  let rect = NSRect(
    x: (designSize.width - drawSize.width) / 2,
    y: (designSize.height - drawSize.height) / 2,
    width: drawSize.width,
    height: drawSize.height
  )
  let canvas = NSRect(origin: .zero, size: designSize)
  symbol.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
  // 符號本身為黑色樣板：以 `.sourceAtop` 覆寫為純白，只動已落筆之字形。
  NSGraphicsContext.current?.compositingOperation = .sourceAtop
  NSColor.white.setFill()
  NSBezierPath(rect: canvas).fill()
  NSGraphicsContext.restoreGraphicsState()
  return rep.representation(using: .png, properties: [:])
}

var written = 0
for tab in tabs {
  guard let base = NSImage(systemSymbolName: tab.symbol, accessibilityDescription: nil)?
    .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: designSize.height, weight: .regular))
  else {
    FileHandle.standardError.write(Data("SF Symbol 取不到：\(tab.symbol)\n".utf8))
    exit(1)
  }
  for (scale, suffix) in [(CGFloat(1), ""), (CGFloat(2), "@2x")] {
    guard let data = renderPNG(base, scale: scale) else {
      FileHandle.standardError.write(Data("繪製失敗：\(tab.symbol) @\(scale)x\n".utf8))
      exit(1)
    }
    let url = resources.appendingPathComponent("PrefToolbar-\(tab.name)\(suffix).png")
    do {
      try data.write(to: url)
      written += 1
    } catch {
      FileHandle.standardError.write(Data("寫入失敗：\(url.path)：\(error)\n".utf8))
      exit(1)
    }
  }
}

print("已產生 \(written) 份圖示資產於 \(resources.path)")
