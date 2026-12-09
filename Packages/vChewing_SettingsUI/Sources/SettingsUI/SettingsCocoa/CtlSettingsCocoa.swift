// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit

private let kSidebarWidth: CGFloat = 170

// MARK: - FlippedClipContainerView

/// 一個座標翻轉的 NSView，作為 NSScrollView.documentView 使用，
/// 確保內容從頂端開始排列。
private final class FlippedClipContainerView: NSView {
  override var isFlipped: Bool { true }
}

// MARK: - CtlSettingsCocoa

// InputMethodServerPreferencesWindowControllerClass 非必需。

public final class CtlSettingsCocoa: NSWindowController, NSWindowDelegate {
  // MARK: Lifecycle

  public init() {
    // 右侧 pane 之 NSScrollView 使用 legacy 捲軸（占寬），若不加此餘裕，clip 會比
    // documentView 窄一級而出現水平捲動。
    let scrollerAllowance = NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)
    let totalWidth = kSidebarWidth + 1 + SettingsPanesCocoa.windowWidth + scrollerAllowance
    super.init(
      window: .init(
        contentRect: CGRect(x: 401, y: 295, width: totalWidth, height: 620),
        styleMask: [.titled, .closable, .miniaturizable],
        backing: .buffered,
        defer: true
      )
    )
    // 面板自 P389 起不在開窗時預建：各分頁於首次造訪時才 `loadView()`（與 SwiftUI 側 P386 同制）。
    // 原 `panes.preload()` 會把十個面板一次建完，實測 620ms 之開窗耗時裡佔約 575ms；
    // 未拜訪之分頁既看不到、也無回報。搜尋所需之 UserDef→分頁映射改由 `SettingsUserDefTabs.appKit` 靜態提供。
  }

  required init?(coder: NSCoder) {
    super.init(coder: coder)
  }

  // `nonisolated deinit` 是 SE-0371（Swift 6.1）語法、5.10 拒收；此處為樸素寫法（`deinit` 本即 nonisolated、
  // 6.2 側語義不變），且不觸及任何 MainActor 狀態，故毋須 `mainSync` 包裹。
  deinit {
    #if DEBUG
      NSLog("[CtlSettingsCocoa] deinit called")
    #endif
  }

  // MARK: Public

  public static var shared: CtlSettingsCocoa?

  override public func close() {
    // 由於我們使用靜態 `shared` 變數保留 window controller，
    // 因此每次關閉都要把它清掉，無論 CPU 架構為何。
    // 另外必須把 contentView 從 window 抽離，
    // 否則它會被 NSWindow 仍然持有，導致記憶體不會即時回收。
    autoreleasepool {
      // 先行斷開 delegate 與內容，避免循環引用
      window?.delegate = nil
      sidebarTableView.delegate = nil
      sidebarTableView.dataSource = nil
      previousView = nil
      // 此舉抽離 contentView。
      window?.contentView = nil
      super.close()
      Self.shared = nil
    }
  }

  override public func windowDidLoad() {
    autoreleasepool {
      super.windowDidLoad()
      window?.setPosition(vertical: .top, horizontal: .right, padding: 20)

      var preferencesTitleName = "i18n:Menu.vChewingSettings".i18n
      preferencesTitleName.removeLast()
      window?.title = preferencesTitleName
      if #available(macOS 10.10, *) {
        window?.titlebarAppearsTransparent = false
      }
      window?.allowsToolTipsWhenApplicationIsInactive = false
      window?.autorecalculatesKeyViewLoop = false
      window?.isRestorable = false
      window?.animationBehavior = .default
      window?.styleMask = [.titled, .closable, .miniaturizable]

      previousView = nil
      setupSplitLayout()
      sidebarTableView.delegate = self
      sidebarTableView.dataSource = self
      sidebarTableView.reloadData()
      selectTab(.tabGeneral)
    }
  }

  @objc
  public static func show() {
    // 避免在先前已關閉視窗的 controller 上誤觸復活；
    // `shared` 會在 `close()` 或下方的 `windowWillClose(_:)`
    // 中被清空。
    autoreleasepool {
      if shared == nil {
        shared = CtlSettingsCocoa()
      }
      guard let shared = shared, let sharedWindow = shared.window else { return }
      sharedWindow.delegate = shared
      if !sharedWindow.isVisible {
        shared.windowDidLoad()
      }
      sharedWindow.setPosition(vertical: .top, horizontal: .right, padding: 20)
      // 單元測試／診斷宿主（pendingUnitTests）下略過「強制置前＋強迫視窗層級」，
      // 避免測試或 Instruments 錄製期間視窗搶焦點。
      if !OSUtils.isRunningUnitTests {
        sharedWindow.orderFrontRegardless() // 逼著視窗往最前方顯示
        sharedWindow.level = .statusBar
      }
      shared.showWindow(shared)
      if !OSUtils.isRunningUnitTests {
        NSApp.popup()
      }
    }
  }

  // MARK: - NSWindowDelegate helpers

  public func windowWillClose(_ notification: Notification) {
    // 使用者按紅色關閉按鈕或 ⌘W 時走的是這條路徑，
    // 不會觸發 NSWindowController.close() override，
    // 因此必須在此處做同等的清理。
    window?.delegate = nil
    sidebarTableView.delegate = nil
    sidebarTableView.dataSource = nil
    previousView = nil
    window?.contentView = nil
    Self.shared = nil
  }

  // MARK: Internal

  let panes = SettingsPanesCocoa()
  var previousView: NSView?

  // per-tab UserDef collection map.
  var userDefMap: [PrefUITabs: Set<UserDef>] = [:]

  // Sidebar search field.
  private(set) lazy var searchField: NSSearchField = {
    let sf = NSSearchField()
    sf.translatesAutoresizingMaskIntoConstraints = false
    // 這三支（連同 `maximumRecents`）皆自 macOS 10.10 起才有；10.9 退回 `NSSearchFieldCell` 的舊介面
    // ——形制與 legacy 倉的 `CtlSettingsCocoa.swift` 相同。
    if #available(macOS 10.10, *) {
      sf.placeholderString = "i18n:Menu.SearchPreferences".i18n
      sf.sendsWholeSearchString = false
      sf.sendsSearchStringImmediately = true
      sf.maximumRecents = 0
    } else {
      (sf.cell as? NSSearchFieldCell)?.placeholderString = "i18n:Menu.SearchPreferences".i18n
    }
    sf.target = self
    sf.action = #selector(searchFieldDidChange(_:))
    return sf
  }()

  func registerUserDef(_ userDef: UserDef, in tab: PrefUITabs) {
    userDefMap[tab, default: []].insert(userDef)
  }

  @objc
  func openHomepage(_: Any?) {
    if let url = URL(string: "https://vchewing.github.io") {
      NSWorkspace.shared.open(url)
    }
  }

  @objc
  func focusSearchField() {
    Self.show()
    window?.makeFirstResponder(searchField)
  }

  // MARK: Private

  private var selectedTab: PrefUITabs = .tabGeneral

  private lazy var searchPopover: NSPopover = {
    let p = NSPopover()
    p.behavior = .transient
    p.animates = false
    return p
  }()

  private lazy var searchResultsTableView: NSTableView = {
    let tv = NSTableView()
    let col = NSTableColumn()
    col.resizingMask = .autoresizingMask
    tv.addTableColumn(col)
    tv.headerView = nil
    tv.focusRingType = .none
    tv.intercellSpacing = NSSize(width: 0, height: 2)
    tv.rowHeight = 24
    tv.delegate = self
    tv.dataSource = self
    tv.target = self
    tv.doubleAction = #selector(searchResultDoubleClicked(_:))
    return tv
  }()

  private var currentSearchResults: [(title: String, tab: PrefUITabs)] = []

  private lazy var sidebarTableView: NSTableView = {
    let tv = NSTableView()
    let column = NSTableColumn()
    column.resizingMask = .autoresizingMask
    tv.addTableColumn(column)
    tv.headerView = nil
    if #available(macOS 11.0, *) {
      tv.style = .sourceList
    } else {
      tv.selectionHighlightStyle = .sourceList
    }
    if #available(macOS 10.14, *) {
      tv.backgroundColor = .clear
    }
    tv.focusRingType = .none
    tv.intercellSpacing = NSSize(width: 0, height: 2)
    tv.backgroundColor = .clear
    tv.rowHeight = 28
    return tv
  }()

  private lazy var contentContainerView: NSView = {
    let v = NSView()
    v.wantsLayer = true
    v.layer?.masksToBounds = true
    return v
  }()

  /// 搜尋用之 UserDef→分頁映射：靜態表（涵蓋未曾拜訪、因而尚未渲染之分頁）＋執行期登記（表外者）。
  /// 分頁自 P389 起惰性建立，故 `userDefMap` 單獨不再足以支撐搜尋。
  private var searchableUserDefTabs: [UserDef: Set<PrefUITabs>] {
    var result = SettingsUserDefTabs.appKit
    for (tab, userDefs) in userDefMap {
      for userDef in userDefs {
        result[userDef, default: []].insert(tab)
      }
    }
    return result
  }

  @objc
  private func searchFieldDidChange(_ sender: NSSearchField) {
    let query = sender.stringValue
    guard !query.isEmpty else {
      searchPopover.close()
      return
    }
    performSearch(query)
  }

  private func performSearch(_ query: String) {
    currentSearchResults.removeAll()
    let tabMap = searchableUserDefTabs
    // 逐 `UserDef.allCases` 走訪、分頁按 `PrefUITabs.allCases` 之序展開：同名結果之次序才不會隨
    // 字典迭代序浮動（`UserDef` 與分頁皆是小 enum，逐一比對的成本可忽略）。
    for userDef in UserDef.allCases {
      guard let tabs = tabMap[userDef], !tabs.isEmpty, let meta = userDef.metaData else { continue }
      let title = meta.shortTitle?.i18n ?? ""
      let desc = meta.description?.i18n ?? ""
      // `localizedStandardContains(_:)` 起於 macOS 10.11；10.10 走 `vChewing-OSX-Legacy` 同款的
      // `range(of:options:)` 對位寫法（§5.1(g)），兩分支皆寫滿（§5.5 第 2 條）。
      let match: Bool
      if #unavailable(macOS 10.11) {
        match = title.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
          || desc.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
      } else {
        match = title.localizedStandardContains(query) || desc.localizedStandardContains(query)
      }
      guard match else { continue }
      for tab in PrefUITabs.allCases where tabs.contains(tab) {
        currentSearchResults.append((title: title.isEmpty ? userDef.rawValue : title, tab: tab))
      }
    }
    currentSearchResults.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    searchResultsTableView.reloadData()
    if !currentSearchResults.isEmpty {
      showSearchPopover()
    } else {
      searchPopover.close()
    }
  }

  private func showSearchPopover() {
    let rowCount = min(currentSearchResults.count, 10)
    let tableHeight = CGFloat(rowCount) * searchResultsTableView.rowHeight
      + searchResultsTableView.intercellSpacing.height * CGFloat(max(rowCount - 1, 0)) + 12
    let height = max(tableHeight, 60)
    let controller = NSViewController()
    let scrollView = NSScrollView()
    scrollView.hasVerticalScroller = true
    scrollView.hasHorizontalScroller = false
    scrollView.borderType = .noBorder
    scrollView.documentView = searchResultsTableView
    scrollView.frame.size = NSSize(width: 280, height: height)
    controller.view = scrollView
    searchPopover.contentViewController = controller
    searchPopover.contentSize = NSSize(width: 280, height: height)
    searchPopover.show(relativeTo: searchField.bounds, of: searchField, preferredEdge: .maxY)
  }

  @objc
  private func searchResultDoubleClicked(_ sender: NSTableView) {
    let row = sender.clickedRow
    guard row >= 0, row < currentSearchResults.count else { return }
    let tab = currentSearchResults[row].tab
    searchPopover.close()
    searchField.stringValue = ""
    selectTab(tab)
  }
}

// MARK: - Split Layout Setup

extension CtlSettingsCocoa {
  fileprivate func setupSplitLayout() {
    guard let window = window else { return }

    let mainContainer = NSView()
    mainContainer.translatesAutoresizingMaskIntoConstraints = false

    // Sidebar.
    let sidebarView = makeSidebar()
    sidebarView.translatesAutoresizingMaskIntoConstraints = false

    // Divider line.
    let dividerView = NSView()
    dividerView.translatesAutoresizingMaskIntoConstraints = false
    dividerView.wantsLayer = true
    dividerView.layer?.backgroundColor = NSColor.gray.withAlphaComponent(0.3).cgColor

    // Content container (right panel).
    contentContainerView.translatesAutoresizingMaskIntoConstraints = false

    mainContainer.addSubview(sidebarView)
    mainContainer.addSubview(dividerView)
    mainContainer.addSubview(contentContainerView)

    window.contentView = mainContainer

    // AutoLayout constraints.
    mainContainer.addConstraints([
      // Sidebar: left, top, bottom, fixed width.
      NSLayoutConstraint(
        item: sidebarView, attribute: .leading, relatedBy: .equal,
        toItem: mainContainer, attribute: .leading, multiplier: 1, constant: 0
      ),
      NSLayoutConstraint(
        item: sidebarView, attribute: .top, relatedBy: .equal,
        toItem: mainContainer, attribute: .top, multiplier: 1, constant: 0
      ),
      NSLayoutConstraint(
        item: sidebarView, attribute: .bottom, relatedBy: .equal,
        toItem: mainContainer, attribute: .bottom, multiplier: 1, constant: 0
      ),
      NSLayoutConstraint(
        item: sidebarView, attribute: .width, relatedBy: .equal,
        toItem: nil, attribute: .notAnAttribute, multiplier: 1, constant: kSidebarWidth
      ),
      // Divider: 1px between sidebar and content.
      NSLayoutConstraint(
        item: dividerView, attribute: .leading, relatedBy: .equal,
        toItem: sidebarView, attribute: .trailing, multiplier: 1, constant: 0
      ),
      NSLayoutConstraint(
        item: dividerView, attribute: .top, relatedBy: .equal,
        toItem: mainContainer, attribute: .top, multiplier: 1, constant: 0
      ),
      NSLayoutConstraint(
        item: dividerView, attribute: .bottom, relatedBy: .equal,
        toItem: mainContainer, attribute: .bottom, multiplier: 1, constant: 0
      ),
      NSLayoutConstraint(
        item: dividerView, attribute: .width, relatedBy: .equal,
        toItem: nil, attribute: .notAnAttribute, multiplier: 1, constant: 1
      ),
      // Content container: fills remaining space.
      NSLayoutConstraint(
        item: contentContainerView, attribute: .leading, relatedBy: .equal,
        toItem: dividerView, attribute: .trailing, multiplier: 1, constant: 0
      ),
      NSLayoutConstraint(
        item: contentContainerView, attribute: .top, relatedBy: .equal,
        toItem: mainContainer, attribute: .top, multiplier: 1, constant: 0
      ),
      NSLayoutConstraint(
        item: contentContainerView, attribute: .bottom, relatedBy: .equal,
        toItem: mainContainer, attribute: .bottom, multiplier: 1, constant: 0
      ),
      NSLayoutConstraint(
        item: contentContainerView, attribute: .trailing, relatedBy: .equal,
        toItem: mainContainer, attribute: .trailing, multiplier: 1, constant: 0
      ),
    ])
  }

  fileprivate func makeSidebar() -> NSView {
    // 在支援的 macOS 版本上使用 NSVisualEffectView 作為側邊欄背景。
    let sidebarContainer: NSView
    if #available(macOS 10.14, *) {
      let effectView = NSVisualEffectView()
      effectView.material = .sidebar
      effectView.blendingMode = .behindWindow
      effectView.state = .followsWindowActiveState
      sidebarContainer = effectView
    } else {
      let plainView = NSView()
      plainView.wantsLayer = true
      plainView.layer?.backgroundColor = CGColor(red: 0.75, green: 0.87, blue: 1.00, alpha: 1.00)
      sidebarContainer = plainView
    }

    // App icon at the top.
    let iconView = NSImageView()
    iconView.translatesAutoresizingMaskIntoConstraints = false
    if let appIcon = NSImage(named: "PrefBanner") {
      iconView.image = appIcon
    }

    // Search field below icon.
    sidebarContainer.addSubview(searchField)

    // Hidden button for ⌘F keyboard shortcut.
    let searchShortcutButton = AKButton()
    searchShortcutButton.title = ""
    searchShortcutButton.isTransparent = true
    searchShortcutButton.keyEquivalent = "f"
    searchShortcutButton.keyEquivalentModifierMask = .command
    searchShortcutButton.target = self
    searchShortcutButton.action = #selector(focusSearchField)
    sidebarContainer.addSubview(searchShortcutButton)

    // Table view wrapped in scroll view.
    let tableScrollView = NSScrollView()
    tableScrollView.translatesAutoresizingMaskIntoConstraints = false
    tableScrollView.hasVerticalScroller = false
    tableScrollView.hasHorizontalScroller = false
    tableScrollView.borderType = .noBorder
    tableScrollView.drawsBackground = false
    tableScrollView.autohidesScrollers = true
    tableScrollView.documentView = sidebarTableView

    // Version label at the bottom.
    let versionString = "v\(IMEApp.appMainVersionLabel.joined(separator: " Build "))\n\(IMEApp.appSignedDateLabel)"
    let versionLabel = NSLabelView()
    versionLabel.translatesAutoresizingMaskIntoConstraints = false
    versionLabel.attributedStringValue = NSAttributedString(string: versionString)
    versionLabel.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
    if #available(macOS 10.10, *) {
      versionLabel.textColor = .secondaryLabelColor
    } else {
      versionLabel.textColor = .gray
    }

    // Homepage & Donation link button.
    let linkButton = AKButton()
    linkButton.translatesAutoresizingMaskIntoConstraints = false
    linkButton.title = "i18n:settings.button.hpAndDonation".i18n
    if #available(macOS 10.14, *) {
      linkButton.contentTintColor = .linkColor
      linkButton.bezelStyle = .inline
      linkButton.isBordered = false
    }
    linkButton.cell?.controlSize = .small
    linkButton.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
    linkButton.target = self
    linkButton.action = #selector(openHomepage(_:))

    sidebarContainer.addSubview(iconView)
    sidebarContainer.addSubview(tableScrollView)
    sidebarContainer.addSubview(versionLabel)
    sidebarContainer.addSubview(linkButton)

    sidebarContainer.addConstraints([
      // Icon: top leading, 48×48.
      NSLayoutConstraint(
        item: iconView, attribute: .top, relatedBy: .equal,
        toItem: sidebarContainer, attribute: .top, multiplier: 1, constant: 12
      ),
      NSLayoutConstraint(
        item: iconView, attribute: .leading, relatedBy: .equal,
        toItem: sidebarContainer, attribute: .leading, multiplier: 1, constant: 12
      ),
      NSLayoutConstraint(
        item: iconView, attribute: .width, relatedBy: .equal,
        toItem: nil, attribute: .notAnAttribute, multiplier: 1, constant: 144
      ),
      NSLayoutConstraint(
        item: iconView, attribute: .height, relatedBy: .equal,
        toItem: nil, attribute: .notAnAttribute, multiplier: 1, constant: 49
      ),
      // Search field below icon.
      NSLayoutConstraint(
        item: searchField, attribute: .top, relatedBy: .equal,
        toItem: iconView, attribute: .bottom, multiplier: 1, constant: 6
      ),
      NSLayoutConstraint(
        item: searchField, attribute: .leading, relatedBy: .equal,
        toItem: sidebarContainer, attribute: .leading, multiplier: 1, constant: 12
      ),
      NSLayoutConstraint(
        item: searchField, attribute: .trailing, relatedBy: .equal,
        toItem: sidebarContainer, attribute: .trailing, multiplier: 1, constant: -12
      ),
      // Table: between icon and version label, full width.
      NSLayoutConstraint(
        item: tableScrollView, attribute: .top, relatedBy: .equal,
        toItem: searchField, attribute: .bottom, multiplier: 1, constant: 6
      ),
      NSLayoutConstraint(
        item: tableScrollView, attribute: .leading, relatedBy: .equal,
        toItem: sidebarContainer, attribute: .leading, multiplier: 1, constant: 0
      ),
      NSLayoutConstraint(
        item: tableScrollView, attribute: .trailing, relatedBy: .equal,
        toItem: sidebarContainer, attribute: .trailing, multiplier: 1, constant: 0
      ),
      NSLayoutConstraint(
        item: tableScrollView, attribute: .bottom, relatedBy: .equal,
        toItem: versionLabel, attribute: .top, multiplier: 1, constant: -8
      ),
      // Version label: above link button.
      NSLayoutConstraint(
        item: versionLabel, attribute: .leading, relatedBy: .equal,
        toItem: sidebarContainer, attribute: .leading, multiplier: 1, constant: 12
      ),
      NSLayoutConstraint(
        item: versionLabel, attribute: .trailing, relatedBy: .equal,
        toItem: sidebarContainer, attribute: .trailing, multiplier: 1, constant: -8
      ),
      NSLayoutConstraint(
        item: versionLabel, attribute: .bottom, relatedBy: .equal,
        toItem: linkButton, attribute: .top, multiplier: 1, constant: -4
      ),
      // Link button: bottom, with padding.
      NSLayoutConstraint(
        item: linkButton, attribute: .leading, relatedBy: .equal,
        toItem: sidebarContainer, attribute: .leading, multiplier: 1, constant: 10
      ),
      NSLayoutConstraint(
        item: linkButton, attribute: .trailing, relatedBy: .lessThanOrEqual,
        toItem: sidebarContainer, attribute: .trailing, multiplier: 1, constant: -8
      ),
      NSLayoutConstraint(
        item: linkButton, attribute: .bottom, relatedBy: .equal,
        toItem: sidebarContainer, attribute: .bottom, multiplier: 1, constant: -8
      ),
    ])

    return sidebarContainer
  }
}

// MARK: - Tab Selection & Content Switching

extension CtlSettingsCocoa {
  public func selectTab(_ tab: PrefUITabs) {
    selectedTab = tab
    if let index = PrefUITabs.allCases.firstIndex(of: tab) {
      sidebarTableView.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
    }
    showContentForTab(tab)
  }

  private func showContentForTab(_ tab: PrefUITabs) {
    let paneView = viewForTab(tab)
    guard paneView !== previousView else { return }
    previousView = paneView

    contentContainerView.subviews.forEach { $0.removeFromSuperview() }

    paneView.layoutSubtreeIfNeeded()

    // 以 NSScrollView 包覆可捲動內容（此用法經實測與 macOS 10.9 相容）。
    let scrollView = NSScrollView()
    scrollView.translatesAutoresizingMaskIntoConstraints = false
    scrollView.hasVerticalScroller = true
    scrollView.hasHorizontalScroller = false
    scrollView.autohidesScrollers = true
    scrollView.drawsBackground = false
    scrollView.borderType = .noBorder
    scrollView.scrollerStyle = .legacy

    let docView = FlippedClipContainerView()
    docView.translatesAutoresizingMaskIntoConstraints = false
    docView.addSubview(paneView)

    // 將 paneView 四邊釘齊 documentView，使分頁切換時
    // intrinsicContentSize 的變化能自動傳播至 docView，
    // 讓 NSScrollView 正確更新可捲動範圍。
    paneView.translatesAutoresizingMaskIntoConstraints = false
    docView.addConstraints([
      NSLayoutConstraint(
        item: paneView, attribute: .top, relatedBy: .equal,
        toItem: docView, attribute: .top, multiplier: 1, constant: 0
      ),
      NSLayoutConstraint(
        item: paneView, attribute: .leading, relatedBy: .equal,
        toItem: docView, attribute: .leading, multiplier: 1, constant: 0
      ),
      NSLayoutConstraint(
        item: paneView, attribute: .trailing, relatedBy: .equal,
        toItem: docView, attribute: .trailing, multiplier: 1, constant: 0
      ),
      NSLayoutConstraint(
        item: paneView, attribute: .bottom, relatedBy: .equal,
        toItem: docView, attribute: .bottom, multiplier: 1, constant: 0
      ),
    ])

    scrollView.documentView = docView
    contentContainerView.addSubview(scrollView)
    scrollView.pinEdges(to: contentContainerView)

    // Scroll to top.
    scrollView.contentView.scroll(to: .zero)
    scrollView.reflectScrolledClipView(scrollView.contentView)
  }

  private func viewForTab(_ tab: PrefUITabs) -> NSView {
    // 取 `.view` 即於首次造訪時觸發 `loadView()`（P389）；面板物件本身在 `SettingsPanesCocoa` 內常駐，
    // 故切頁不重建、其控制項狀態與語彙編輯器之未存檔內容皆不隨切頁遺失。
    panes.pane(for: tab).view
  }
}

// MARK: NSTableViewDelegate, NSTableViewDataSource

extension CtlSettingsCocoa: NSTableViewDelegate, NSTableViewDataSource {
  public func numberOfRows(in tableView: NSTableView) -> Int {
    if tableView === sidebarTableView {
      return PrefUITabs.allCases.count
    }
    return currentSearchResults.count
  }

  public func tableView(
    _ tableView: NSTableView,
    viewFor _: NSTableColumn?,
    row: Int
  )
    -> NSView? {
    // search results rows.
    if tableView === sidebarTableView {
      return sidebarRowView(for: row)
    }
    return searchResultRowView(for: row)
  }

  public func tableView(_ tableView: NSTableView, rowViewForRow _: Int) -> NSTableRowView? {
    guard tableView === sidebarTableView else { return nil }
    return SidebarRowView()
  }

  public func tableViewSelectionDidChange(_ notification: Notification) {
    guard let tableView = notification.object as? NSTableView, tableView === sidebarTableView else { return }
    let row = tableView.selectedRow
    guard row >= 0, row < PrefUITabs.allCases.count else { return }
    let tab = PrefUITabs.allCases[row]
    guard tab != selectedTab else { return }
    selectedTab = tab
    showContentForTab(tab)
  }

  // MARK: Search result row

  private func searchResultRowView(for row: Int) -> NSView? {
    guard row >= 0, row < currentSearchResults.count else { return nil }
    let result = currentSearchResults[row]
    let rowView = NSView()
    let textField = NSLabelView()
    textField.translatesAutoresizingMaskIntoConstraints = false
    // `secondaryLabelColor` 自 macOS 10.10 起才有；10.9 退回 `.gray`（與同檔上方 versionLabel 同形）。
    let secondaryTextColor: NSColor = {
      if #available(macOS 10.10, *) { return .secondaryLabelColor }
      return .gray
    }()
    let paragraphStyle = NSMutableParagraphStyle()
    paragraphStyle.lineBreakMode = .byTruncatingTail
    let attrStr = NSMutableAttributedString(
      string: result.title,
      attributes: [.paragraphStyle: paragraphStyle, .font: NSFont.systemFont(ofSize: 12)]
    )
    attrStr.append(NSAttributedString(
      string: "  → \(result.tab.i18nTitle)",
      attributes: [
        .paragraphStyle: paragraphStyle,
        .font: NSFont.systemFont(ofSize: 11),
        .foregroundColor: secondaryTextColor,
      ]
    ))
    textField.attributedStringValue = attrStr
    rowView.addSubview(textField)
    rowView.addConstraints([
      NSLayoutConstraint(
        item: textField,
        attribute: .leading,
        relatedBy: .equal,
        toItem: rowView,
        attribute: .leading,
        multiplier: 1,
        constant: 8
      ),
      NSLayoutConstraint(
        item: textField,
        attribute: .centerY,
        relatedBy: .equal,
        toItem: rowView,
        attribute: .centerY,
        multiplier: 1,
        constant: 0
      ),
      NSLayoutConstraint(
        item: textField,
        attribute: .trailing,
        relatedBy: .equal,
        toItem: rowView,
        attribute: .trailing,
        multiplier: 1,
        constant: -8
      ),
    ])
    return rowView
  }

  // MARK: Sidebar row

  private func sidebarRowView(for row: Int) -> NSView? {
    guard row >= 0, row < PrefUITabs.allCases.count else { return nil }
    let tab = PrefUITabs.allCases[row]

    let rowView = NSView()

    let imageView = NSImageView()
    imageView.translatesAutoresizingMaskIntoConstraints = false
    imageView.image = tab.icon
    imageView.wantsLayer = true
    imageView.shadow = {
      let s = NSShadow()
      s.shadowColor = NSColor.black.withAlphaComponent(0.6)
      s.shadowOffset = NSSize(width: 0, height: -0.5)
      s.shadowBlurRadius = 1.5
      return s
    }()

    let textField = NSLabelView()
    textField.translatesAutoresizingMaskIntoConstraints = false
    let paragraphStyle = NSMutableParagraphStyle()
    paragraphStyle.lineBreakMode = .byTruncatingTail
    textField.attributedStringValue = NSAttributedString(
      string: tab.i18nTitle,
      attributes: [.paragraphStyle: paragraphStyle]
    )
    textField.font = NSFont.systemFont(ofSize: 13)

    rowView.addSubview(imageView)
    rowView.addSubview(textField)

    rowView.addConstraints([
      NSLayoutConstraint(
        item: imageView, attribute: .leading, relatedBy: .equal,
        toItem: rowView, attribute: .leading, multiplier: 1, constant: 10
      ),
      NSLayoutConstraint(
        item: imageView, attribute: .centerY, relatedBy: .equal,
        toItem: rowView, attribute: .centerY, multiplier: 1, constant: 0
      ),
      NSLayoutConstraint(
        item: imageView, attribute: .width, relatedBy: .equal,
        toItem: nil, attribute: .notAnAttribute, multiplier: 1, constant: 16
      ),
      NSLayoutConstraint(
        item: imageView, attribute: .height, relatedBy: .equal,
        toItem: nil, attribute: .notAnAttribute, multiplier: 1, constant: 16
      ),
      NSLayoutConstraint(
        item: textField, attribute: .leading, relatedBy: .equal,
        toItem: imageView, attribute: .trailing, multiplier: 1, constant: 6
      ),
      NSLayoutConstraint(
        item: textField, attribute: .centerY, relatedBy: .equal,
        toItem: rowView, attribute: .centerY, multiplier: 1, constant: 0
      ),
      NSLayoutConstraint(
        item: textField, attribute: .trailing, relatedBy: .equal,
        toItem: rowView, attribute: .trailing, multiplier: 1, constant: -8
      ),
    ])

    return rowView
  }
}

// MARK: - UserDef renderCocoa with per-tab collection

extension UserDef {
  /// 帶 prefUITab 的 renderCocoa 在渲染同時將 UserDef 登記至 CtlSettingsCocoa.userDefMap。
  func renderCocoa(
    fixWidth: CGFloat? = nil,
    prefUITab: PrefUITabs?,
    extraOps: ((inout UserDefRenderableCocoa) -> ())? = nil
  )
    -> NSView? {
    var renderable = toCocoaRenderable()
    extraOps?(&renderable)
    if let tab = prefUITab {
      asyncOnMain {
        CtlSettingsCocoa.shared?.registerUserDef(self, in: tab)
      }
    }
    return renderable.render(fixWidth: fixWidth)
  }
}

// MARK: - SidebarRowView

/// 讓標題字色與 NSTableView 實際畫出的選取底色共用同一個 `isEmphasized` 判斷，
/// 避免「底色灰、字卻白」之類的不一致。
private final class SidebarRowView: NSTableRowView {
  // MARK: Internal

  override var isEmphasized: Bool {
    didSet { syncLabelColors() }
  }

  override var isSelected: Bool {
    didSet { syncLabelColors() }
  }

  override func drawSelection(in dirtyRect: NSRect) {
    syncLabelColors()
    super.drawSelection(in: dirtyRect)
  }

  override func didAddSubview(_ subview: NSView) {
    super.didAddSubview(subview)
    syncLabelColors()
  }

  // MARK: Private

  private func syncLabelColors() {
    let defaultColor: NSColor
    if #unavailable(macOS 10.10) {
      defaultColor = .textColor
    } else {
      defaultColor = .labelColor
    }
    let color = (isSelected && isEmphasized) ? NSColor.white : defaultColor
    collectLabels(in: self).forEach { $0.textColor = color }
  }

  private func collectLabels(in view: NSView) -> [NSLabelView] {
    view.subviews.flatMap { subview -> [NSLabelView] in
      if let label = subview as? NSLabelView { return [label] }
      return collectLabels(in: subview)
    }
  }
}
