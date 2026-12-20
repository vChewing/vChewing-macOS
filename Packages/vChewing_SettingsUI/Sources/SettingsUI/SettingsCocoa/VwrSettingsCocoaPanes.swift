// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit

// MARK: - SettingsPanesCocoa

public final class SettingsPanesCocoa {
  /// 視窗內容寬度：非中文/日文 UI（即英文 UI）時，因英文文字較長、額外再加寬。
  public static let windowWidth: CGFloat = {
    let isEnglishUI: Bool = {
      guard let lang = UserDefaults.standard.stringArray(forKey: "AppleLanguages")?.first else {
        return true
      }
      return !(lang.hasPrefix("zh") || lang.hasPrefix("ja"))
    }()
    return 634 + (isEnglishUI ? 80 : 0)
  }()

  public static var contentWidth: CGFloat { windowWidth - 65 }
  public static var innerContentWidth: CGFloat { contentWidth - 37 }
  public static var tabContainerWidth: CGFloat { contentWidth + 20 }
  // 兩欄小節之單欄實得寬：扣掉 `buildSection` 之 8pt 內距、1pt 分隔線、分隔線兩側各 13pt 留白。
  // 此值與 `buildSection(.horizontal, width:)` 之算式同源；兩處若不一致，欄內 row 之 == 寬約束
  // 會與欄寬互斥（P389 之 regression 即此：兩欄貼在一起、讀起來像一整條長列）。
  public static var contentHalfWidth: CGFloat {
    (contentWidth - 1 - 2 * NSStackView.sectionColumnGap) / 2
  }

  public let ctlPageAbout = SettingsPanesCocoa.About()
  public let ctlPageGeneral = SettingsPanesCocoa.General()
  public let ctlPageCandidates = SettingsPanesCocoa.Candidates()
  public let ctlPageBehavior = SettingsPanesCocoa.Behavior()
  public let ctlPageOutput = SettingsPanesCocoa.Output()
  public let ctlPageDictionary = SettingsPanesCocoa.Dictionary()
  public let ctlPageDOTF = SettingsPanesCocoa.DOTF()
  public let ctlPagePhrases = SettingsPanesCocoa.Phrases()
  public let ctlPageCassette = SettingsPanesCocoa.Cassette()
  public let ctlPageKeyboard = SettingsPanesCocoa.Keyboard()
  public let ctlPageClients = SettingsPanesCocoa.Clients()
  public let ctlPageServices = SettingsPanesCocoa.Services()
  public let ctlPageDevZone = SettingsPanesCocoa.DevZone()
}

extension SettingsPanesCocoa {
  /// 依分頁取得對應之面板控制器。**不觸發** `loadView()`：面板自 P389 起只在首次造訪時建立，
  /// 與 SwiftUI 側（P386）同制。先前之 `preload()` 會在 `CtlSettingsCocoa.init` 內把十個面板
  /// 一次建完——實測佔開窗耗時九成以上，且未拜訪之分頁毫無回報。
  public func pane(for tab: PrefUITabs) -> NSViewController {
    switch tab {
    case .tabAbout: return ctlPageAbout
    case .tabGeneral: return ctlPageGeneral
    case .tabCandidates: return ctlPageCandidates
    case .tabBehavior: return ctlPageBehavior
    case .tabOutput: return ctlPageOutput
    case .tabDictionary: return ctlPageDictionary
    case .tabDOTF: return ctlPageDOTF
    case .tabPhrases: return ctlPagePhrases
    case .tabCassette: return ctlPageCassette
    case .tabKeyboard: return ctlPageKeyboard
    case .tabClients: return ctlPageClients
    case .tabServices: return ctlPageServices
    case .tabDevZone: return ctlPageDevZone
    }
  }

  /// 已建立（`isViewLoaded`）之分頁集合；供測試釘住「惰性建立」之承諾（故不公開）。
  /// `isViewLoaded` 起於 macOS 10.10（10.9 無對等之唯讀查法，且不得以取 `.view` 代查——那正是要驗之事），
  /// 故 10.9 回 `nil`。
  var loadedTabs: Set<PrefUITabs>? {
    guard #available(macOS 10.10, *) else { return nil }
    return Set(PrefUITabs.allCases.filter { pane(for: $0).isViewLoaded })
  }

  public static func warnAboutComDlg32Inavailability() {
    let title = "i18n:InfoMessage.DragTargetInstruction".i18n
    let message = "i18n:InfoMessage.TechnicalReasonNSOpenPanel".i18n
    CtlSettingsCocoa.shared?.window.callAlert(title: title, text: message)
  }
}

// MARK: - SettingsPreview

final class SettingsPreview: NSViewController {
  let panes = SettingsPanesCocoa()

  override func loadView() {
    // `addChild`（view controller containment）自 macOS 10.10 起才有，10.9 沒有對等 API。這些 pane 已由
    // stored property `panes` 持有，故 10.9 分支逕為 no-op：留存與下方 `NSTabView` 的內容皆不受影響。
    // （legacy 分支的唯一存在意義就是支援 10.9。）
    if #available(macOS 10.10, *) {
      addChild(panes.ctlPageGeneral)
      addChild(panes.ctlPageCandidates)
      addChild(panes.ctlPageBehavior)
      addChild(panes.ctlPageOutput)
      addChild(panes.ctlPageDictionary)
      addChild(panes.ctlPageDOTF)
      addChild(panes.ctlPagePhrases)
      addChild(panes.ctlPageCassette)
      addChild(panes.ctlPageKeyboard)
      addChild(panes.ctlPageDevZone)
    }
    view = NSTabView.build {
      NSTabView.TabPage(title: "GENERAL", view: panes.ctlPageGeneral.view)
      NSTabView.TabPage(title: "CANDIDATES", view: panes.ctlPageCandidates.view)
      NSTabView.TabPage(title: "BEHAVIOR", view: panes.ctlPageBehavior.view)
      NSTabView.TabPage(title: "OUTPUT", view: panes.ctlPageOutput.view)
      NSTabView.TabPage(title: "DICT", view: panes.ctlPageDictionary.view)
      NSTabView.TabPage(title: "DOTF", view: panes.ctlPageDOTF.view)
      NSTabView.TabPage(title: "PHRASES", view: panes.ctlPagePhrases.view)
      NSTabView.TabPage(title: "CASSETTE", view: panes.ctlPageCassette.view)
      NSTabView.TabPage(title: "KEYBOARD", view: panes.ctlPageKeyboard.view)
      NSTabView.TabPage(title: "CLIENTS", view: panes.ctlPageClients.view)
      NSTabView.TabPage(title: "SERVICES", view: panes.ctlPageServices.view)
      NSTabView.TabPage(title: "DEVZONE", view: panes.ctlPageDevZone.view)
    } ?? .init()
  }
}

// `#Preview` 是 SwiftUI 的巨集，展開需要 6.2 以上的巨集外掛（`@available` 擋不住展開）；
// 5.10 側編不到它，故整段圈進 compiler condition。
#if compiler(>=6.2)
  @available(macOS 14.0, *)
  #Preview(traits: .fixedLayout(width: 600, height: 768)) {
    SettingsPreview()
  }
#endif
