// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit

// MARK: - SettingsPanesCocoa.Clients

extension SettingsPanesCocoa {
  public final class Clients: NSViewController {
    // MARK: Public

    override public func loadView() {
      configureContextMenu()
      reloadList()
      view = body ?? .init()
      (view as? NSStackView)?.alignment = .centerX
      _ = view.makeSimpleConstraint(.width, relation: .equal, value: windowWidth)
      btnRemoveClient.keyEquivalent = .init(NSEvent.SpecialKey.delete.unicodeScalar)
      updateButtonStates()
    }

    // MARK: Internal

    let buttonWidth: CGFloat = 150
    let tableHeight: CGFloat = 340

    lazy var tblClients: SettingsCocoaContextTableView = .init()
    lazy var btnAddClient = AKButton(
      "i18n:ClientManager.AddClient",
      target: self,
      action: #selector(btnAddClientClicked(_:))
    ).controlSize(.small).withNarrowedFont(size: NSFont.smallSystemFontSize)
    lazy var btnEditClient = AKButton(
      "i18n:ClientManager.EditClient",
      target: self,
      action: #selector(btnEditClientClicked(_:))
    ).controlSize(.small).withNarrowedFont(size: NSFont.smallSystemFontSize)
    lazy var btnPickApps = AKButton(
      "i18n:Common.JustSelect",
      target: self,
      action: #selector(btnPickAppsClicked(_:))
    ).controlSize(.small).withNarrowedFont(size: NSFont.smallSystemFontSize)
    lazy var btnBuiltInRules = AKButton(
      verbatim: "i18n:ClientManager.BuiltInRules".i18n + "…",
      target: self,
      action: #selector(btnBuiltInRulesClicked(_:))
    ).controlSize(.small).withNarrowedFont(size: NSFont.smallSystemFontSize)
    lazy var btnRemoveClient = AKButton(
      "i18n:Common.RemoveSelected",
      target: self,
      action: #selector(btnRemoveClientClicked(_:))
    ).controlSize(.small).withNarrowedFont(size: NSFont.smallSystemFontSize)
    lazy var btnCopyList = AKButton(
      "i18n:ClientManager.CopyListToClipboard",
      target: self,
      action: #selector(btnCopyListClicked(_:))
    ).controlSize(.small).withNarrowedFont(size: NSFont.smallSystemFontSize)
    lazy var btnImportList = AKButton(
      "i18n:ClientManager.ImportListFromClipboard",
      target: self,
      action: #selector(btnImportListClicked(_:))
    ).controlSize(.small).withNarrowedFont(size: NSFont.smallSystemFontSize)
    lazy var tableColumn1Cell = NSTextFieldCell()
    lazy var tableColumn1 = NSTableColumn()
    lazy var tableColumn2Cell = NSTextFieldCell()
    lazy var tableColumn2 = NSTableColumn()
    lazy var tableColumn3Cell = NSTextFieldCell()
    lazy var tableColumn3 = NSTableColumn()
    var rules: [ClientTraitRule] = []

    var windowWidth: CGFloat { SettingsPanesCocoa.windowWidth }
    var contentWidth: CGFloat { SettingsPanesCocoa.contentWidth }
    var innerContentWidth: CGFloat { SettingsPanesCocoa.innerContentWidth }
    var tabContainerWidth: CGFloat { SettingsPanesCocoa.tabContainerWidth }
    var contentHalfWidth: CGFloat { SettingsPanesCocoa.contentHalfWidth }

    var body: NSView? {
      NSStackView.build(.vertical, insets: .new(all: 14)) {
        NSStackView.build(.vertical) {
          NSStackView.build(.horizontal, spacing: 6) {
            btnAddClient
            btnEditClient
            btnPickApps
            btnBuiltInRules
            NSView()
            btnRemoveClient
          }
          makeScrollableTable()
            .makeSimpleConstraint(.height, relation: .equal, value: tableHeight)
          NSStackView.build(.horizontal) {
            let descriptionWidth = contentWidth
            NSStackView.build(.vertical) {
              let strDescription =
                "i18n:ClientManager.ManageClientsDescription"
              strDescription.makeNSLabel(descriptive: true, fixWidth: descriptionWidth)
                .makeSimpleConstraint(.width, relation: .greaterThanOrEqual, value: descriptionWidth)
              NSView()
            }
          }?.boxed()
          NSStackView.build(.horizontal, spacing: 6) {
            btnCopyList
            btnImportList
            NSView()
          }
        }?.boxed()
        NSView().makeSimpleConstraint(.height, relation: .equal, value: NSFont.systemFontSize)
      }
    }

    static func clientTableRowHeight(for font: NSFont) -> CGFloat {
      max(20, ceil(font.ascender - font.descender + font.leading) + 4)
    }

    func makeScrollableTable() -> NSScrollView {
      let scrollContainer = NSScrollView()
      scrollContainer.scrollerStyle = .legacy
      scrollContainer.autohidesScrollers = true
      scrollContainer.documentView = tblClients
      scrollContainer.hasVerticalScroller = true
      scrollContainer.hasHorizontalScroller = true

      if #available(macOS 26, *) {
        scrollContainer.borderType = .lineBorder
      }

      let narrowSysFont = NSFont.narrowedFont(size: 14)

      if #available(macOS 11.0, *) {
        tblClients.style = .inset
      }
      configureColumn(
        tableColumn1,
        cell: tableColumn1Cell,
        id: "colBundle",
        width: 230,
        font: narrowSysFont
      )
      configureColumn(
        tableColumn2,
        cell: tableColumn2Cell,
        id: "colRange",
        width: 110,
        font: narrowSysFont
      )
      configureColumn(
        tableColumn3,
        cell: tableColumn3Cell,
        id: "colTraits",
        width: 250,
        font: narrowSysFont
      )
      tblClients.addTableColumn(tableColumn1)
      tblClients.addTableColumn(tableColumn2)
      tblClients.addTableColumn(tableColumn3)
      tblClients.headerView = nil
      tblClients.delegate = self
      tblClients.dataSource = self
      tblClients.allowsExpansionToolTips = true
      tblClients.allowsMultipleSelection = true
      tblClients.autoresizingMask = [.width, .height]
      tblClients.autosaveTableColumns = false
      tblClients.backgroundColor = NSColor.controlBackgroundColor
      tblClients.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
      tblClients.frame = CGRect(x: 0, y: 0, width: contentWidth - 20, height: tableHeight)
      tblClients.gridColor = NSColor.clear
      tblClients.intercellSpacing = CGSize(width: 12, height: 0)
      tblClients.rowHeight = Self.clientTableRowHeight(for: narrowSysFont)
      tblClients.setContentHuggingPriority(.defaultHigh, for: .vertical)
      tblClients.registerForDraggedTypes([.kUTTypeFileURL])
      tblClients.target = self
      tblClients.doubleAction = #selector(tblClientsDoubleClicked(_:))
      if #available(macOS 11.0, *) { tblClients.style = .fullWidth }

      return scrollContainer
    }

    func configureColumn(
      _ column: NSTableColumn, cell: NSTextFieldCell, id: String, width: CGFloat, font: NSFont
    ) {
      column.identifier = NSUserInterfaceItemIdentifier(id)
      column.maxWidth = 1_000
      column.minWidth = 60
      column.resizingMask = [.autoresizingMask, .userResizingMask]
      column.width = width
      column.dataCell = cell
      cell.backgroundColor = NSColor.controlBackgroundColor
      cell.font = font
      cell.isEditable = false
      cell.isSelectable = true
      cell.lineBreakMode = .byTruncatingTail
      cell.stringValue = "Text Cell"
      cell.textColor = NSColor.controlTextColor
    }

    func reloadList() {
      rules = ClientManagerSupport.loadRules()
      tblClients.reloadData()
      updateButtonStates()
    }

    func persist(_ newRules: [ClientTraitRule]) {
      ClientManagerSupport.saveRules(newRules)
      reloadList()
    }

    func updateButtonStates() {
      let selected = tblClients.selectedRow
      let hasSelection = selected >= 0 && selected < rules.count
      btnEditClient.isEnabled = hasSelection
      btnRemoveClient.isEnabled = hasSelection
    }

    func showEditor(for draft: ClientTraitRule?, replacingIndex: Int?) {
      guard clientEditorSheet == nil,
            let window = view.window ?? CtlSettingsCocoa.shared?.window
      else { return }
      let sheet = ClientRuleEditorSheetCocoa(draft: draft) { [weak self] rule in
        guard let self else { return }
        let updated = ClientManagerSupport.upserting(
          rule,
          into: self.rules,
          replacingIndex: replacingIndex
        )
        self.persist(updated)
      }
      clientEditorSheet = sheet
      sheet.present(from: window) { [weak self] in
        self?.clientEditorSheet = nil
      }
    }

    func applyNewRuleForBundle(_ identifier: String, forcePCB: Bool) {
      guard !identifier.isEmpty else { return }
      let rule = ClientManagerSupport.defaultRule(for: identifier, forcePCB: forcePCB)
      guard rule.isValid else { return }
      var updated = rules
      updated.append(rule)
      persist(updated)
    }

    func editRule(at index: Int) {
      guard rules.indices.contains(index) else { return }
      showEditor(for: rules[index], replacingIndex: index)
    }

    func removeRule(at index: Int) {
      guard rules.indices.contains(index) else { return }
      var updated = rules
      updated.remove(at: index)
      persist(updated)
    }

    // MARK: Private

    private var clientEditorSheet: ClientRuleEditorSheetCocoa?
    private var builtInRulesSheet: ClientBuiltInRulesSheetCocoa?
    private let clientsContextMenu = SettingsCocoaContextMenu()

    private func configureContextMenu() {
      tblClients.rowContextMenuProvider = { [weak self] row in
        guard let self, let row, self.rules.indices.contains(row) else { return nil }
        if self.tblClients.selectedRow != row {
          self.tblClients.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        self.clientsContextMenu.setItems([
          SettingsCocoaContextMenu.Item(title: "i18n:Common.Edit".i18n) { [weak self] in
            self?.editRule(at: row)
          },
          SettingsCocoaContextMenu.Item(title: "i18n:Common.Delete".i18n) { [weak self] in
            self?.removeRule(at: row)
          },
        ])
        return self.clientsContextMenu.nsMenu
      }
    }

    /// 檢查傳入的 NSDraggingInfo 當中的 URL 對應的物件是否是 App Bundle。
    private func validatePasteboardForAppBundles(
      neta info: NSDraggingInfo, onError: @escaping () -> (), handler: (([URL]) -> ())? = nil
    ) {
      let board = info.draggingPasteboard
      let type = NSPasteboard.PasteboardType.kUTTypeAppBundle
      let options: [NSPasteboard.ReadingOptionKey: Any] = [
        .urlReadingFileURLsOnly: true,
        .urlReadingContentsConformToTypes: [type],
      ]
      guard let urls = board.readObjects(forClasses: [NSURL.self], options: options) as? [URL],
            !urls.isEmpty
      else {
        onError()
        return
      }
      handler?(urls)
    }
  }
}

// MARK: - IBActions

extension SettingsPanesCocoa.Clients {
  @IBAction
  func btnPickAppsClicked(_: Any!) {
    guard #available(macOS 10.13, *) else {
      SettingsPanesCocoa.warnAboutComDlg32Inavailability()
      return
    }
    let panel = NSOpenPanel()
    panel.title = "i18n:ClientManager.EnterBundleIdentifier".i18n
    panel.showsResizeIndicator = true
    panel.showsHiddenFiles = true
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = true
    if #available(macOS 11.0, *) {
      panel.allowedContentTypes = [.applicationBundle]
    } else {
      panel.allowedFileTypes = ["app"]
    }
    panel.beginSheetModal(at: view.window ?? CtlSettingsCocoa.shared?.window) { [weak self] result in
      guard result == NSApplication.ModalResponse.OK else { return }
      let identifiers = panel.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }
      guard !identifiers.isEmpty else { return }
      self?.promptForPickedApps(identifiers)
    }
  }

  func promptForPickedApps(_ identifiers: [String]) {
    guard let window = view.window ?? CtlSettingsCocoa.shared?.window else { return }
    let alert = NSAlert()
    alert.messageText = "i18n:ClientManager.EnablePopupCompositionBuffer".i18n
    alert.informativeText = identifiers.joined(separator: "\n") + "\n\n"
      + "i18n:ClientManager.CompatibilityNote".i18n
    alert.addButton(withTitle: "i18n:Common.Yes".i18n)
    alert.addButton(withTitle: "i18n:Common.No".i18n)
    alert.beginSheetModal(at: window) { [weak self] response in
      guard let self else { return }
      let forcePCB = response == .alertFirstButtonReturn
      var updated = self.rules
      for identifier in identifiers {
        let rule = ClientManagerSupport.defaultRule(for: identifier, forcePCB: forcePCB)
        if rule.isValid { updated.append(rule) }
      }
      self.persist(updated)
    }
  }

  @IBAction
  func btnBuiltInRulesClicked(_: Any!) {
    guard builtInRulesSheet == nil,
          let window = view.window ?? CtlSettingsCocoa.shared?.window
    else { return }
    let sheet = ClientBuiltInRulesSheetCocoa()
    builtInRulesSheet = sheet
    sheet.present(from: window) { [weak self] in
      self?.builtInRulesSheet = nil
    }
  }

  @IBAction
  func btnAddClientClicked(_: Any!) {
    showEditor(for: nil, replacingIndex: nil)
  }

  @IBAction
  func btnEditClientClicked(_: Any!) {
    let row = tblClients.selectedRow
    guard row >= 0, row < rules.count else { return }
    editRule(at: row)
  }

  @objc
  func tblClientsDoubleClicked(_: Any!) {
    let clicked = tblClients.clickedRow
    let row = clicked >= 0 ? clicked : tblClients.selectedRow
    guard row >= 0, row < rules.count else { return }
    tblClients.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    editRule(at: row)
  }

  @IBAction
  func btnCopyListClicked(_: Any!) {
    ClientManagerSupport.copyRulesToClipboard(rules)
  }

  @IBAction
  func btnImportListClicked(_: Any!) {
    switch ClientManagerSupport.importRulesFromClipboard() {
    case let .success(imported):
      persist(imported)
    case let .failure(error):
      guard let window = view.window ?? CtlSettingsCocoa.shared?.window else { return }
      let alert = NSAlert()
      alert.messageText = "i18n:ClientManager.ImportError.Title".i18n
      alert.informativeText = error.localizedMessage
      alert.addButton(withTitle: "i18n:Common.OK".i18n)
      alert.beginSheetModal(at: window)
    }
  }

  @IBAction
  func btnRemoveClientClicked(_: Any!) {
    let indexes = tblClients.selectedRowIndexes.sorted().reversed()
    guard !indexes.isEmpty else { return }
    var updated = rules
    for index in indexes where updated.indices.contains(index) {
      updated.remove(at: index)
    }
    persist(updated)
  }
}

// MARK: - SettingsPanesCocoa.Clients + NSTableViewDelegate, NSTableViewDataSource

extension SettingsPanesCocoa.Clients: NSTableViewDelegate, NSTableViewDataSource {
  public func numberOfRows(in _: NSTableView) -> Int {
    rules.count
  }

  public func tableView(_: NSTableView, shouldEdit _: NSTableColumn?, row _: Int) -> Bool {
    false
  }

  public func tableView(_: NSTableView, objectValueFor column: NSTableColumn?, row: Int) -> Any? {
    guard row < rules.count else { return "" }
    guard let column else { return rules[row].bundleIdentifier }
    let rule = rules[row]
    switch column.identifier.rawValue {
    case "colBundle": return rule.bundleIdentifier
    case "colRange": return ClientManagerSupport.versionRangeSummary(for: rule)
    case "colTraits": return ClientManagerSupport.traitsSummary(for: rule.traits)
    default: return ""
    }
  }

  public func tableViewSelectionDidChange(_: Notification) {
    updateButtonStates()
  }

  public func tableView(
    _: NSTableView, validateDrop info: NSDraggingInfo, proposedRow _: Int,
    proposedDropOperation _: NSTableView.DropOperation
  )
    -> NSDragOperation {
    var result = NSDragOperation.copy
    validatePasteboardForAppBundles(
      neta: info, onError: { result = .init(rawValue: 0) } // 對應 NSDragOperationNone。
    )
    return result
  }

  public func tableView(
    _: NSTableView, acceptDrop info: NSDraggingInfo,
    row _: Int, dropOperation _: NSTableView.DropOperation
  )
    -> Bool {
    var result = true
    validatePasteboardForAppBundles(
      neta: info, onError: { result = false } // 對應 NSDragOperationNone。
    ) { theURLs in
      var updated = self.rules
      theURLs.forEach { url in
        guard let bundle = Bundle(url: url), let bundleID = bundle.bundleIdentifier else { return }
        let rule = ClientManagerSupport.defaultRule(for: bundleID, forcePCB: true)
        if rule.isValid { updated.append(rule) }
      }
      self.persist(updated)
    }
    return result
  }
}

// MARK: - Preview.

// `#Preview` 是 SwiftUI 的巨集，展開需要 6.2 以上的巨集外掛（`@available` 擋不住展開）；
// 5.10 側編不到它，故整段圈進 compiler condition。
#if compiler(>=6.2)
  @available(macOS 14.0, *)
  #Preview(traits: .fixedLayout(width: 614, height: 768)) {
    SettingsPanesCocoa.Clients()
  }
#endif
