// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit
import SwiftUI

// MARK: - PrefUITabs

public enum PrefUITabs: String, CaseIterable, Identifiable, Hashable {
  case tabAbout = "About"
  case tabGeneral = "General"
  case tabCandidates = "Candidates"
  case tabBehavior = "Behavior"
  case tabOutput = "Output"
  case tabDictionary = "Dictionary"
  case tabDOTF = "DOTF"
  case tabPhrases = "Phrases"
  case tabCassette = "Cassette"
  case tabKeyboard = "Keyboard"
  case tabClients = "Clients"
  case tabServices = "Services"
  case tabDevZone = "DevZone"

  // MARK: Public

  public var id: String { rawValue }
}

extension PrefUITabs {
  private static let i18nTable: [String: (Hans: String, Hant: String, Ja: String)] = [
    "About": (Hans: "关于唯音", Hant: "關於唯音", Ja: "アプリ情報"),
    "General": (Hans: "一般设定", Hant: "一般設定", Ja: "一般設定"),
    "Candidates": (Hans: "选字设定", Hant: "選字設定", Ja: "候補設定"),
    "Behavior": (Hans: "行为设定", Hant: "行為設定", Ja: "作動設定"),
    "Output": (Hans: "输出设定", Hant: "輸出設定", Ja: "出力設定"),
    "Dictionary": (Hans: "辞典设定", Hant: "辭典設定", Ja: "辞書設定"),
    "DOTF": (Hans: "DOTF 设定", Hant: "DOTF 設定", Ja: "DOTF 設定"),
    "Phrases": (Hans: "语汇编辑", Hant: "語彙編輯", Ja: "辞書編集"),
    "Cassette": (Hans: "磁带设定", Hant: "磁帶設定", Ja: "カセット設定"),
    "Keyboard": (Hans: "键盘设定", Hant: "鍵盤設定", Ja: "配列設定"),
    "Clients": (Hans: "客体设定", Hant: "客體設定", Ja: "客体設定"),
    "Services": (Hans: "服务设定", Hant: "服務設定", Ja: "サービス設定"),
    "DevZone": (Hans: "开发道场", Hant: "開發道場", Ja: "開発道場"),
  ]

  public var cocoaTag: Int {
    switch self {
    case .tabAbout: return 0
    case .tabGeneral: return 10
    case .tabCandidates: return 20
    case .tabBehavior: return 30
    case .tabOutput: return 40
    case .tabDictionary: return 50
    case .tabDOTF: return 60
    case .tabPhrases: return 70
    case .tabCassette: return 80
    case .tabKeyboard: return 90
    case .tabClients: return 100
    case .tabServices: return 110
    case .tabDevZone: return 120
    }
  }

  public static func fromInt(_ int: Int) -> Self? {
    Self.allCases.first { $0.cocoaTag == int }
  }

  // `suiView` 是 SwiftUI 專屬（回傳 `some View`、且逐一引用 6.2+ 專屬的 SwiftUI 面板）；
  // 依「SwiftUI 之任何內容不得裸露於 5.10 可編的路徑上」圈進 compiler condition，<6.2 分支不提供替代實作。
  // 其餘成員（`cocoaTag`／`i18nTitle`／`icon` 等）為 AppKit 側所用，於兩代皆須可編。
  #if compiler(>=6.2)

    @available(macOS 14, *)
    @ViewBuilder
    public var suiView: some View {
      switch self {
      case .tabAbout: VwrSettingsPaneAbout()
      case .tabGeneral: VwrSettingsPaneGeneral()
      case .tabCandidates: VwrSettingsPaneCandidates()
      case .tabBehavior: VwrSettingsPaneBehavior()
      case .tabOutput: VwrSettingsPaneOutput()
      case .tabDictionary: VwrSettingsPaneDictionary()
      case .tabDOTF: VwrSettingsPaneDOTF()
      case .tabPhrases: VwrSettingsPanePhrases()
      case .tabCassette: VwrSettingsPaneCassette()
      case .tabKeyboard: VwrSettingsPaneKeyboard()
      case .tabClients: VwrSettingsPaneClients()
      case .tabServices: VwrSettingsPaneServices()
      case .tabDevZone: VwrSettingsPaneDevZone()
      }
    }

  #endif

  public var i18nTitle: String {
    let lang = PrefMgr.shared.effectiveAppleLanguage
    switch lang {
    case "ja": return Self.i18nTable[rawValue]?.Ja ?? rawValue
    default:
      if lang.contains("zh-Hans") {
        return Self.i18nTable[rawValue]?.Hans ?? rawValue
      } else if lang.contains("zh-Hant") {
        return Self.i18nTable[rawValue]?.Hant ?? rawValue
      }
      return rawValue
    }
  }

  /// 側欄圖示。資產係以 SF Symbols 離線產生之純白字形（見
  /// `Scripts/generate-pref-toolbar-icons.swift`）：11 以上留白、以 `isTemplate` 交由繪製層上色；
  /// 10.9 則填 `#6A7382`（事主指定），因其下之標籤層不替樣板圖上色、白字形在淺灰漸層上等於隱形。
  public var icon: NSImage {
    cachedIcon(kind: .normal)
  }

  /// 選取列用之變體：10.9 沒有樣板上色，故另備一顆填白之點陣；其餘系統即同一顆樣板
  /// （上色由 `SidebarIconView` 依標籤色處理）。
  var selectedIcon: NSImage {
    cachedIcon(kind: .selected)
  }

  /// 10.9 之選取列：字形之下另墊一道同形之暗影（與標題之字影同色、同位移）。
  var shadowIcon: NSImage {
    cachedIcon(kind: .shadow)
  }

  /// 10.9 之點陣圖示填色（P391 指定）。10.9 之標籤層不替樣板圖上色，白色字形在淺灰漸層上
  /// 等於隱形，故以 `#6A7382` 落色；選取態另備填白之變體（見 `selectedIcon`）。
  static let aquaSidebarIconColor = NSColor(
    srgbRed: 106.0 / 255.0,
    green: 115.0 / 255.0,
    blue: 130.0 / 255.0,
    alpha: 1
  )

  /// 10.9 之選取列所用的字影色（標題與圖示共用）。
  static let iconShadowColor = NSColor.black.withAlphaComponent(0.45)

  /// 10.9 沒有樣板上色之可言，須自行填色。
  static var usesAquaIconFill: Bool {
    if #unavailable(macOS 10.10) { return true }
    return false
  }

  /// 由資產造出當下可用之圖示：`legacyAqua` 為真時填色（非樣板；選取態填白）；
  /// 否則原樣留白、標為樣板，由 `SidebarIconView`／SwiftUI 依外觀上色。
  static func makeIcon(from source: NSImage, legacyAqua: Bool, selected: Bool = false) -> NSImage {
    guard legacyAqua else {
      source.isTemplate = true
      return source
    }
    return makeFilledImage(from: source, fill: selected ? .white : aquaSidebarIconColor)
  }

  // MARK: Private

  private enum IconKind {
    case normal
    case selected
    case shadow
  }

  private func cachedIcon(kind: IconKind) -> NSImage {
    // 圖示係靜態資產；十三顆各校一次約 13ms，而側欄每次 `reloadData()` 都會重取一輪，故快取（P389）。
    if let cached = Self.cache[kind]?[self] { return cached }
    let note = "\(rawValue) Preferences" + " \(i18nTitle)"
    let legacyName = "PrefToolbar-\(rawValue)"
    // 資產住 SettingsUI 套件資源 bundle；找不到時才退回 app 自身之 asset catalogue。
    let matchedImage = Self.iconBundle?.image(forResource: NSImage.Name(legacyName))
      ?? NSImage(named: legacyName)
      ?? NSImage()
    // 取不到圖時（例如資源 bundle 缺席之宿主）不可 `lockFocus`：零尺寸會拋
    // `NSImageCacheException`，整個測試行程就此中止。
    guard matchedImage.size != .zero else { return NSImage(size: NSSize(width: 16, height: 16)) }
    let image: NSImage = switch kind {
    case .normal:
      Self.makeIcon(from: matchedImage, legacyAqua: Self.usesAquaIconFill)
    case .selected:
      Self.makeIcon(from: matchedImage, legacyAqua: Self.usesAquaIconFill, selected: true)
    case .shadow:
      Self.makeFilledImage(from: matchedImage, fill: Self.iconShadowColor)
    }
    image.accessibilityDescription = note
    Self.cache[kind, default: [:]][self] = image
    return image
  }

  /// 以 `fill` 覆寫 `source` 之字形顏色，並逐級（1x／2x）各落一顆 rep。
  ///
  /// 每顆 rep 之點數尺寸皆等於 `source.size`、像素尺寸則按級別放大；`NSGraphicsContext` 建於
  /// `rep.size` 已設定之後，故繪製座標仍以點為單位、由 context 自己換算成像素。`lockFocus`
  /// 只落一顆 1x 點陣（其 cache rep 為 72dpi），交出去之後無論螢幕倍率為何都只能放大那一顆
  /// ——10.9 側欄圖示「恆為 1x 素材」即此（P391）。AppKit 之 `-drawInRect:…` 會依目的 context
  /// 之倍率挑用來源最合適的 rep，2x 那顆因此承載 `PrefToolbar-*@2x.png` 的細節、或該級別之
  /// 符號繪製，而非 1x 之放大。
  ///
  /// 由此函式可見（而非 `private`）係供測試直接驗各 rep 之像素尺寸與內容；對外仍只經 `icon`。
  static func makeFilledImage(from source: NSImage, fill: NSColor) -> NSImage {
    let size = source.size
    let result = NSImage(size: size)
    for scale in [CGFloat(1), 2] {
      let pixelsWide = max(1, Int((size.width * scale).rounded()))
      let pixelsHigh = max(1, Int((size.height * scale).rounded()))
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
      ) else { continue }
      rep.size = size
      guard let context = NSGraphicsContext(bitmapImageRep: rep) else { continue }
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current = context
      let rect = NSRect(origin: .zero, size: size)
      source.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
      // 以 `.sourceIn` 依字形之 alpha 上色：填色本身若帶 alpha（如字影之 45% 黑），
      // 結果之 alpha 即 `fill.alpha × 字形 alpha`。`sourceAtop` 會把 alpha 拉回 1——
      // 那會讓「45% 黑字影」變成「不透明之灰字」（事主所見顏色不一致即此）。
      NSGraphicsContext.current?.compositingOperation = .sourceIn
      fill.setFill()
      NSBezierPath(rect: rect).fill()
      NSGraphicsContext.restoreGraphicsState()
      result.addRepresentation(rep)
    }
    return result
  }

  private static var cache: [IconKind: [PrefUITabs: NSImage]] = [:]

  /// SettingsUI 之 SwiftPM 資源 bundle：兩個 app 之組裝腳本都把它放進 `Contents/Resources/`；
  /// `swift test` 之類之情境則與執行檔同層。刻意不以 `Bundle.module`——其 accessor 找不到即
  /// `fatalError`，10.9 會直接崩；此處找不到就回 `nil`，退回 app 的 asset catalogue。
  ///
  /// 何以除 `Bundle.main` 之外還要問 `Bundle(for:)`：Swift Testing 之宿主不是 app，而是
  /// toolchain 內之 `swift-pm`（實測 `Bundle.main.bundleURL` 即該執行檔），資源 bundle 其實
  /// 躺在測試 bundle 之 `Contents/Resources/`——`Bundle(for:)` 取「定義本類之 bundle」，
  /// 於測試即該測試 bundle、於 app 即主 bundle，兩邊皆對。
  private static let iconBundle: Bundle? = {
    let bundleName = "SettingsUI_SettingsUI"
    let codeBundle = Bundle(for: SettingsUIIconBundleMarker.self)
    let roots: [URL] = [
      Bundle.main.resourceURL,
      codeBundle.resourceURL,
      Bundle.main.bundleURL,
      codeBundle.bundleURL,
      Bundle.main.executableURL?.deletingLastPathComponent(),
    ].compactMap { $0 }
    for root in roots {
      let candidate = root.appendingPathComponent("\(bundleName).bundle")
      if let bundle = Bundle(url: candidate) { return bundle }
    }
    return nil
  }()
}

// MARK: - SettingsUIIconBundleMarker

/// 只為 `Bundle(for:)` 而存在：取「定義 SettingsUI 之 bundle」，於測試宿主與 app 皆能命中。
private final class SettingsUIIconBundleMarker: NSObject {}
