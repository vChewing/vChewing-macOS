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
    case .tabPhrases: return 60
    case .tabCassette: return 70
    case .tabKeyboard: return 80
    case .tabClients: return 90
    case .tabServices: return 100
    case .tabDevZone: return 110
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

  public var icon: NSImage {
    // 每顆圖示之 `lockFocus` 重繪約 1ms（12 顆即 12ms），而側欄每次 `reloadData()` 都會重取一輪；
    // 圖示係靜態資產、不隨外觀變化（`isTemplate` 由系統上色），故依分頁快取一份即可（P389）。
    if let cached = Self.iconCache[self] { return cached }
    let note = "\(rawValue) Preferences" + " \(i18nTitle)"
    // 一律用既有之 `PrefToolbar-*` 點陣資產，不再於 macOS 14+ 改用 SF Symbols：後者會把
    // 符號繪製與其快取拉進偏好設定行程，而這些分頁圖示本來就有現成資產。
    // 資產住 SettingsUI 套件資源 bundle；找不到時才退回 app 自身之 asset catalogue。
    let legacyName = "PrefToolbar-\(rawValue)"
    let matchedImage = Self.iconBundle?.image(forResource: NSImage.Name(legacyName))
      ?? NSImage(named: legacyName)
      ?? NSImage()
    // 取不到圖時（例如 `swift test` 之行程裡沒有資源 bundle）不可 `lockFocus`：零尺寸會拋
    // `NSImageCacheException`，整個測試行程就此中止。
    guard matchedImage.size != .zero else { return NSImage(size: NSSize(width: 16, height: 16)) }
    let newImage = NSImage(size: matchedImage.size)
    newImage.lockFocus()
    let imageRect = CGRect(origin: .zero, size: matchedImage.size)
    matchedImage.draw(in: imageRect, from: imageRect, operation: .sourceOver, fraction: 0.85)
    newImage.unlockFocus()
    newImage.isTemplate = true
    newImage.accessibilityDescription = note
    Self.iconCache[self] = newImage
    return newImage
  }

  private static var iconCache: [PrefUITabs: NSImage] = [:]

  /// SettingsUI 之 SwiftPM 資源 bundle：兩個 app 之組裝腳本都把它放進 `Contents/Resources/`；
  /// `swift test` 之類之情境則與執行檔同層。刻意不以 `Bundle.module`——其 accessor 找不到即
  /// `fatalError`，10.9 會直接崩；此處找不到就回 `nil`，退回 app 的 asset catalogue。
  private static let iconBundle: Bundle? = {
    let bundleName = "SettingsUI_SettingsUI"
    let roots: [URL] = [
      Bundle.main.resourceURL,
      Bundle.main.bundleURL,
      Bundle.main.executableURL?.deletingLastPathComponent(),
    ].compactMap { $0 }
    for root in roots {
      let candidate = root.appendingPathComponent("\(bundleName).bundle")
      if let bundle = Bundle(url: candidate) { return bundle }
    }
    return nil
  }()
}
