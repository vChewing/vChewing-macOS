// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit
import Arimitsu

// MARK: - BuiltInRulesSheetWindow

/// 內建相容規則 sheet 之視窗：Esc 走 `cancelOperation`，由控制器統一收束。
private final class BuiltInRulesSheetWindow: NSWindow {
  var onCancel: (() -> ())?

  override func cancelOperation(_: Any?) {
    onCancel?()
  }
}

// MARK: - BuiltInRuleTextCellView

private final class BuiltInRuleTextCellView: NSTableCellView {
  // MARK: Lifecycle

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    label.isEditable = false
    label.isSelectable = true
    label.isBordered = false
    label.isBezeled = false
    label.drawsBackground = false
    label.cell?.lineBreakMode = .byTruncatingTail
    textField = label
    addSubview(label)
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) is not supported.")
  }

  // MARK: Internal

  let label = NSTextField(frame: .zero)

  override func layout() {
    super.layout()
    let width = max(bounds.width - 8, 0)
    let height = min(Self.requiredHeight(for: label, width: width), bounds.height)
    label.frame = NSRect(
      x: 4,
      y: (bounds.height - height) / 2,
      width: width,
      height: height
    )
  }

  override func setFrameSize(_ newSize: NSSize) {
    super.setFrameSize(newSize)
    layout()
  }

  func configure(text: String, font: NSFont, color: NSColor) {
    label.stringValue = text
    label.font = font
    label.textColor = color
    label.toolTip = text
    layout()
  }

  // MARK: Private

  private static func requiredHeight(for label: NSTextField, width: CGFloat) -> CGFloat {
    let measured = (label.cell as? NSTextFieldCell)?.cellSize(
      forBounds: NSRect(x: 0, y: 0, width: max(width, 1), height: .greatestFiniteMagnitude)
    ).height ?? 16
    let fontHeight = (label.font?.ascender ?? 0) - (label.font?.descender ?? 0)
      + (label.font?.leading ?? 0)
    return ceil(max(measured, fontHeight)) + 2
  }
}

// MARK: - BuiltInRuleIDCellView

private final class BuiltInRuleIDCellView: NSTableCellView {
  // MARK: Lifecycle

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    [idLabel, bundleIDLabel].forEach { label in
      label.isEditable = false
      label.isSelectable = true
      label.isBordered = false
      label.isBezeled = false
      label.drawsBackground = false
      label.cell?.lineBreakMode = .byTruncatingTail
      addSubview(label)
    }
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) is not supported.")
  }

  // MARK: Internal

  let idLabel = NSTextField(frame: .zero)
  let bundleIDLabel = NSTextField(frame: .zero)

  override func layout() {
    super.layout()
    let width = max(bounds.width - 8, 0)
    let idHeight = Self.requiredHeight(for: idLabel, width: width)
    let bundleHeight = Self.requiredHeight(for: bundleIDLabel, width: width)
    let spacing: CGFloat = 1
    let totalHeight = idHeight + bundleHeight + spacing
    let bottomY = max((bounds.height - totalHeight) / 2, 0)
    bundleIDLabel.frame = NSRect(x: 4, y: bottomY, width: width, height: bundleHeight)
    idLabel.frame = NSRect(x: 4, y: bottomY + bundleHeight + spacing, width: width, height: idHeight)
  }

  override func setFrameSize(_ newSize: NSSize) {
    super.setFrameSize(newSize)
    layout()
  }

  func configure(
    ruleID: String,
    bundleID: String,
    font: NSFont,
    bundleIDFont: NSFont,
    color: NSColor,
    secondaryColor: NSColor
  ) {
    idLabel.stringValue = ruleID
    idLabel.font = font
    idLabel.textColor = color
    idLabel.toolTip = ruleID
    bundleIDLabel.stringValue = bundleID
    bundleIDLabel.font = bundleIDFont
    bundleIDLabel.textColor = secondaryColor
    bundleIDLabel.toolTip = bundleID
    layout()
  }

  // MARK: Private

  private static func requiredHeight(for label: NSTextField, width: CGFloat) -> CGFloat {
    let measured = (label.cell as? NSTextFieldCell)?.cellSize(
      forBounds: NSRect(x: 0, y: 0, width: max(width, 1), height: .greatestFiniteMagnitude)
    ).height ?? 16
    let fontHeight = (label.font?.ascender ?? 0) - (label.font?.descender ?? 0)
      + (label.font?.leading ?? 0)
    return ceil(max(measured, fontHeight)) + 2
  }
}

// MARK: - BuiltInRuleSwitchCellView

private final class BuiltInRuleSwitchCellView: NSTableCellView {
  // MARK: Lifecycle

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    addSubview(toggle)
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) is not supported.")
  }

  // MARK: Internal

  let toggle = AKSwitch()

  override func layout() {
    super.layout()
    let size = NSSize(width: 34, height: 18)
    toggle.frame = NSRect(
      x: (bounds.width - size.width) / 2,
      y: (bounds.height - size.height) / 2,
      width: size.width,
      height: size.height
    )
  }

  override func setFrameSize(_ newSize: NSSize) {
    super.setFrameSize(newSize)
    layout()
  }
}

// MARK: - ClientBuiltInRulesSheetCocoa

/// 內建相容規則清單之 sheet（AppKit 版）。
///
/// 以 `NSTableView` 呈現內建規則：第一欄固定寬度，專門放無標題之 `AKSwitch`；
/// 其餘欄位顯示公開規則 ID、版本範圍與 traits 摘要。停用狀態即時寫入
/// `ClientManagerDisabledBuiltInRuleIDs`，關閉 sheet 前後皆已生效。
internal final class ClientBuiltInRulesSheetCocoa: NSWindowController, NSWindowDelegate,
  NSTableViewDataSource, NSTableViewDelegate {
  // MARK: Lifecycle

  init() {
    let sheet = BuiltInRulesSheetWindow(
      contentRect: NSRect(x: 0, y: 0, width: Self.sheetWidth, height: Self.sheetHeight),
      styleMask: [.titled, .closable],
      backing: .buffered,
      defer: false
    )
    super.init(window: sheet)
    sheet.title = "i18n:ClientManager.BuiltInRules".i18n
    sheet.isReleasedWhenClosed = false
    sheet.delegate = self
    sheet.onCancel = { [weak self] in self?.dismissSheet() }
    configureTable()
    configureSheet()
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) is not supported.")
  }

  // MARK: Internal

  let table = SettingsCocoaContextTableView()

  func present(from parent: NSWindow, completion: @escaping () -> () = {}) {
    onFinish = completion
    guard let sheetWindow = window else {
      finish()
      return
    }
    parent.beginSheet(sheetWindow) { [weak self] _ in
      sheetWindow.orderOut(nil)
      self?.finish()
    }
  }

  func windowShouldClose(_: NSWindow) -> Bool {
    dismissSheet()
    return false
  }

  // MARK: NSTableViewDataSource / Delegate

  func numberOfRows(in _: NSTableView) -> Int {
    entries.count
  }

  func tableView(_: NSTableView, shouldSelectRow _: Int) -> Bool {
    false
  }

  func tableView(_: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
    guard entries.indices.contains(row), let tableColumn else { return nil }
    let entry = entries[row]
    let isEnabled = ClientManagerSupport.isBuiltInRuleEnabled(entry.id)
    switch tableColumn.identifier.rawValue {
    case "colBuiltInSwitch":
      let identifier = NSUserInterfaceItemIdentifier("BuiltInSwitchCell")
      let cell = (
        table.makeView(withIdentifier: identifier, owner: self) as? BuiltInRuleSwitchCellView
      ) ?? {
        let view = BuiltInRuleSwitchCellView(frame: .zero)
        view.identifier = identifier
        view.toggle.trackSize = NSSize(width: 34, height: 18)
        view.toggle.target = self
        view.toggle.action = #selector(builtInSwitchToggled(_:))
        return view
      }()
      cell.toggle.isOn = isEnabled
      cell.toggle.tag = row
      cell.toggle.accessibilityLabelText = entry.id
      return cell
    case "colBuiltInID":
      let viewID = NSUserInterfaceItemIdentifier("BuiltInIDCell")
      let cell = (
        table.makeView(withIdentifier: viewID, owner: self) as? BuiltInRuleIDCellView
      ) ?? {
        let view = BuiltInRuleIDCellView(frame: .zero)
        view.identifier = viewID
        return view
      }()
      let narrowFont = NSFont.narrowedFont(size: 12)
      let secondaryFont = NSFont.narrowedFont(size: 11)
      let color = isEnabled ? NSColor.textColor : secondaryLabelColor
      cell.configure(
        ruleID: entry.id,
        bundleID: entry.match.bundleIdentifier,
        font: narrowFont,
        bundleIDFont: secondaryFont,
        color: color,
        secondaryColor: isEnabled ? secondaryLabelColor : color
      )
      return cell
    case "colBuiltInRange":
      return makeTextCell(
        in: table,
        identifier: "BuiltInTextCell",
        text: ClientManagerSupport.versionRangeSummary(for: entry.match),
        isEnabled: isEnabled
      )
    case "colBuiltInTraits":
      return makeTextCell(
        in: table,
        identifier: "BuiltInTextCell",
        text: ClientManagerSupport.traitsSummary(for: entry.traits),
        isEnabled: isEnabled
      )
    default:
      return nil
    }
  }

  // MARK: Private

  private static let sheetWidth: CGFloat = 840
  private static let sheetHeight: CGFloat = 320
  private static let horizontalPadding: CGFloat = 20
  private static let verticalPadding: CGFloat = 16
  private static let footerHeight: CGFloat = 45
  private static let rowHeight: CGFloat = 40
  private static let switchColumnWidth: CGFloat = 44

  private let entries = ClientManagerSupport.builtInEntries()
  private let rowContextMenu = SettingsCocoaContextMenu()
  private lazy var closeButton = AKButton(
    verbatim: "i18n:Common.Close".i18n,
    target: self,
    action: #selector(closeClicked(_:))
  )
  private var onFinish: (() -> ())?

  private var innerWidth: CGFloat {
    Self.sheetWidth - Self.horizontalPadding * 2
  }

  private var secondaryLabelColor: NSColor {
    if #available(macOS 10.10, *) { return .secondaryLabelColor }
    return .textColor.withAlphaComponent(0.55)
  }

  private func configureTable() {
    table.delegate = self
    table.dataSource = self
    table.rowContextMenuProvider = { [weak self] row in
      guard let self, let row, self.entries.indices.contains(row) else { return nil }
      let entry = self.entries[row]
      self.rowContextMenu.setItems([
        SettingsCocoaContextMenu.Item(title: "i18n:ClientManager.CopyBundleID".i18n) {
          ClientManagerSupport.copyStringToClipboard(entry.match.bundleIdentifier)
        },
      ])
      return self.rowContextMenu.nsMenu
    }
    table.headerView = NSTableHeaderView()
    table.rowHeight = Self.rowHeight
    table.intercellSpacing = CGSize(width: 6, height: 0)
    table.allowsMultipleSelection = false
    table.allowsEmptySelection = true
    table.allowsExpansionToolTips = true
    table.autosaveTableColumns = false
    table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
    table.gridStyleMask = []
    table.backgroundColor = NSColor.controlBackgroundColor
    if #available(macOS 11.0, *) {
      table.style = .inset
    }

    let switchColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("colBuiltInSwitch"))
    switchColumn.headerCell = NSTableHeaderCell(textCell: "")
    switchColumn.width = Self.switchColumnWidth
    switchColumn.minWidth = Self.switchColumnWidth
    switchColumn.maxWidth = Self.switchColumnWidth
    switchColumn.resizingMask = []

    let ruleIDColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("colBuiltInID"))
    ruleIDColumn.headerCell = NSTableHeaderCell(
      textCell: "i18n:ClientManager.BuiltInRules.Column.RuleID".i18n
    )
    ruleIDColumn.width = 220
    ruleIDColumn.minWidth = 150
    ruleIDColumn.maxWidth = 340
    ruleIDColumn.resizingMask = .userResizingMask

    let rangeColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("colBuiltInRange"))
    rangeColumn.headerCell = NSTableHeaderCell(
      textCell: "i18n:ClientManager.BuiltInRules.Column.Range".i18n
    )
    rangeColumn.width = 80
    rangeColumn.minWidth = 72
    rangeColumn.maxWidth = 140
    rangeColumn.resizingMask = .userResizingMask

    let traitsColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("colBuiltInTraits"))
    traitsColumn.headerCell = NSTableHeaderCell(
      textCell: "i18n:ClientManager.Traits".i18n
    )
    traitsColumn.minWidth = 160
    traitsColumn.width = innerWidth - Self.switchColumnWidth - ruleIDColumn.width
      - rangeColumn.width - 18
    traitsColumn.resizingMask = [.autoresizingMask, .userResizingMask]

    table.addTableColumn(switchColumn)
    table.addTableColumn(ruleIDColumn)
    table.addTableColumn(rangeColumn)
    table.addTableColumn(traitsColumn)
    table.reloadData()
  }

  private func makeTextCell(
    in tableView: NSTableView,
    identifier: String,
    text: String,
    isEnabled: Bool
  )
    -> NSView {
    let viewID = NSUserInterfaceItemIdentifier(identifier)
    let cell = (
      tableView.makeView(withIdentifier: viewID, owner: self) as? BuiltInRuleTextCellView
    ) ?? {
      let view = BuiltInRuleTextCellView(frame: .zero)
      view.identifier = viewID
      return view
    }()
    let font = NSFont.narrowedFont(size: 12)
    let color = isEnabled ? NSColor.textColor : secondaryLabelColor
    cell.configure(text: text, font: font, color: color)
    return cell
  }

  private func makeLabel(
    _ text: String,
    width: CGFloat,
    descriptive: Bool = false
  )
    -> AKLabelView {
    let label = text.makeNSLabel(descriptive: descriptive, localized: false, fixWidth: width)
    let height = ceil(max(label.intrinsicContentSize.height, 1))
    label.frame = NSRect(x: 0, y: 0, width: width, height: height)
    return label
  }

  private func configureSheet() {
    guard let sheet = window else { return }
    let visibleRows = max(3, min(entries.count, 8))
    let tableHeight = CGFloat(visibleRows) * Self.rowHeight + 28
    let totalTableHeight = CGFloat(max(entries.count, visibleRows)) * Self.rowHeight + 28
    let body = AKManualStackView(.vertical, spacing: 8)
    body.crossAlignment = .leading
    func append(_ view: NSView, height: CGFloat) {
      body.addArrangedSubview(view, size: NSSize(width: innerWidth, height: height))
    }
    let titleLabel = makeLabel(
      "i18n:ClientManager.BuiltInRules".i18n,
      width: innerWidth
    )
    titleLabel.font = NSFont.boldSystemFont(ofSize: NSFont.systemFontSize)
    let titleHeight = ceil(max(titleLabel.intrinsicContentSize.height, 1))
    titleLabel.frame = NSRect(x: 0, y: 0, width: innerWidth, height: titleHeight)
    append(titleLabel, height: titleHeight)
    let descriptionLabel = makeLabel(
      "i18n:ClientManager.BuiltInRules.Description".i18n,
      width: innerWidth,
      descriptive: true
    )
    append(descriptionLabel, height: descriptionLabel.frame.height)
    let scrollView = NSScrollView(
      frame: NSRect(x: 0, y: 0, width: innerWidth, height: tableHeight)
    )
    scrollView.scrollerStyle = .legacy
    scrollView.autohidesScrollers = true
    scrollView.hasVerticalScroller = true
    scrollView.hasHorizontalScroller = false
    scrollView.drawsBackground = false
    scrollView.borderType = .noBorder
    table.frame = NSRect(x: 0, y: 0, width: innerWidth, height: totalTableHeight)
    table.autoresizingMask = [.width]
    scrollView.documentView = table
    table.reloadData()
    append(scrollView, height: tableHeight)
    let bodySize = body.intrinsicContentSize
    body.frame = NSRect(x: 0, y: 0, width: innerWidth, height: bodySize.height)

    let contentHeight = Self.verticalPadding * 2 + bodySize.height
    let totalHeight = Self.footerHeight + contentHeight
    sheet.setContentSize(NSSize(width: Self.sheetWidth, height: totalHeight))
    let root = NSView(frame: NSRect(x: 0, y: 0, width: Self.sheetWidth, height: totalHeight))
    root.autoresizesSubviews = false
    body.frame = NSRect(
      x: Self.horizontalPadding,
      y: Self.footerHeight + Self.verticalPadding,
      width: innerWidth,
      height: bodySize.height
    )
    root.addSubview(body)

    let divider = NSView(frame: NSRect(x: 0, y: 0, width: Self.sheetWidth, height: 1))
    divider.wantsLayer = true
    divider.layer?.backgroundColor = NSColor.gray.withAlphaComponent(0.2).cgColor
    let row = AKManualStackView(
      .horizontal,
      spacing: 8,
      insets: .new(all: 0, left: Self.horizontalPadding, right: Self.horizontalPadding)
    )
    row.crossAlignment = .center
    row.addArrangedSubview(NSView(), size: NSSize(width: 0, height: 1), flexible: true)
    let closeSize = closeButton.intrinsicContentSize
    row.addArrangedSubview(
      closeButton,
      size: NSSize(width: ceil(max(closeSize.width, 1)), height: 22)
    )
    let rowHeight = Self.footerHeight - 1
    row.frame = NSRect(x: 0, y: 0, width: Self.sheetWidth, height: rowHeight)
    let footer = AKManualStackView(.vertical, spacing: 0)
    footer.crossAlignment = .fill
    footer.addArrangedSubview(divider, size: NSSize(width: Self.sheetWidth, height: 1))
    footer.addArrangedSubview(row, size: NSSize(width: Self.sheetWidth, height: rowHeight))
    footer.frame = NSRect(x: 0, y: 0, width: Self.sheetWidth, height: Self.footerHeight)
    root.addSubview(footer)

    sheet.contentView = root
    body.layoutSubtreeIfNeeded()
    footer.layoutSubtreeIfNeeded()
    closeButton.keyEquivalent = "\u{1b}"
  }

  @objc
  private func builtInSwitchToggled(_ sender: AKSwitch) {
    guard entries.indices.contains(sender.tag) else { return }
    let entry = entries[sender.tag]
    ClientManagerSupport.setBuiltInRule(entry.id, enabled: sender.isOn)
    table.reloadData()
  }

  @objc
  private func closeClicked(_: Any?) {
    dismissSheet()
  }

  private func finish() {
    let callback = onFinish
    onFinish = nil
    callback?()
  }

  private func dismissSheet() {
    guard let sheetWindow = window else {
      finish()
      return
    }
    if let parent = sheetWindow.sheetParent {
      parent.endSheet(sheetWindow)
    } else {
      sheetWindow.close()
    }
  }
}
