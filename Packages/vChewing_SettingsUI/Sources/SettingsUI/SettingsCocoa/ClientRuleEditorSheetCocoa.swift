// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit
import Arimitsu

// MARK: - ClientRuleSheetWindow

/// 客體相容規則編輯 sheet 之視窗：Esc 走 `cancelOperation`，由控制器統一收束。
private final class ClientRuleSheetWindow: NSWindow {
  var onCancel: (() -> ())?

  override func cancelOperation(_: Any?) {
    onCancel?()
  }
}

// MARK: - ClientRuleEditorSheetCocoa

/// 客體相容規則之編輯 sheet（AppKit 版）。
///
/// 形制比照 `DualpinSchemaEditorSheetCocoa`：以獨立 sheet 承載編輯內容，內容以
/// `AKManualStackView` 依固定尺寸手排、底部固定操作列（左側檢核訊息、右側「取消」「好」）。
/// 不以 `NSAlert` 之 `accessoryView` 呈現：10.9 上該路徑會令整張表單坍成空白。
internal final class ClientRuleEditorSheetCocoa: NSWindowController, NSWindowDelegate,
  NSTextFieldDelegate {
  // MARK: Lifecycle

  init(draft: ClientTraitRule?, onCommit: @escaping (ClientTraitRule) -> ()) {
    self.isEditing = draft != nil
    self.onCommit = onCommit
    let sheet = ClientRuleSheetWindow(
      contentRect: NSRect(x: 0, y: 0, width: Self.sheetWidth, height: Self.sheetHeight),
      styleMask: [.titled, .closable],
      backing: .buffered,
      defer: false
    )
    super.init(window: sheet)
    sheet.title = (
      draft == nil
        ? "i18n:ClientManager.AddClient"
        : "i18n:ClientManager.EditClient"
    ).i18n
    sheet.isReleasedWhenClosed = false
    sheet.delegate = self
    sheet.onCancel = { [weak self] in self?.dismissSheet() }
    configureFields(draft: draft)
    configureSheet()
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) is not supported.")
  }

  // MARK: Internal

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

  func controlTextDidChange(_: Notification) {
    setStatus(nil)
  }

  // MARK: Private

  private struct ManualItem {
    let view: NSView
    let size: NSSize
    let flexible: Bool
  }

  private static let sheetWidth: CGFloat = 600
  private static let sheetHeight: CGFloat = 332
  private static let contentHorizontalPadding: CGFloat = 20
  private static let contentVerticalPadding: CGFloat = 16
  private static let labelColumnWidth: CGFloat = 170
  private static let rowSpacing: CGFloat = 8
  private static let rowVerticalSpacing: CGFloat = 10
  private static let fieldHeight: CGFloat = 22
  private static let switchTrackSize = NSSize(width: 34, height: 18)
  private static let footerHeight: CGFloat = 45

  private let isEditing: Bool
  private let onCommit: (ClientTraitRule) -> ()
  private let bundleField = AKTextField()
  private let minField = AKTextField()
  private let maxField = AKTextField()
  private let forcePCBBox = AKSwitch()
  private let retainMarkedTextBox = AKSwitch()
  private let disableSegmentedThickUnderlineBox = AKSwitch()
  private let useASCIIUnderscorePlaceholderBox = AKSwitch()
  private let disableCandidateContextMenuBox = AKSwitch()
  private let statusLabel = NSAttributedString(string: "").makeNSLabel()
  private lazy var cancelButton = AKButton(
    verbatim: "i18n:Common.Cancel".i18n,
    target: self,
    action: #selector(cancelClicked(_:))
  )
  private lazy var okButton = AKButton(
    verbatim: "i18n:Common.OK".i18n,
    target: self,
    action: #selector(okClicked(_:))
  )
  private var onFinish: (() -> ())?

  private var innerWidth: CGFloat {
    Self.sheetWidth - Self.contentHorizontalPadding * 2
  }

  private var secondaryLabelColor: NSColor {
    if #available(macOS 10.10, *) { return .secondaryLabelColor }
    return .gray
  }

  private func configureFields(draft: ClientTraitRule?) {
    func configureField(_ field: AKTextField, initial: String, editable: Bool) {
      field.stringValue = initial
      field.isEditable = editable
      field.isSelectable = true
      field.fixedHeight = Self.fieldHeight
      field.font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
      field.delegate = self
    }
    configureField(
      bundleField,
      initial: draft?.bundleIdentifier ?? "",
      editable: !isEditing
    )
    bundleField.font = NSFont.narrowedFont(size: NSFont.systemFontSize)
    configureField(minField, initial: draft?.minimumVersion ?? "", editable: true)
    configureField(maxField, initial: draft?.maximumVersion ?? "", editable: true)
    configureSwitch(
      forcePCBBox,
      key: "i18n:ClientManager.Trait.ForcePCB",
      on: draft?.traits.forcePopupCompositionBuffer ?? false
    )
    configureSwitch(
      retainMarkedTextBox,
      key: "i18n:ClientManager.Trait.RetainMarkedTextOnIntermediateCommit",
      on: draft?.traits.retainMarkedTextOnIntermediateCommit ?? false
    )
    configureSwitch(
      disableSegmentedThickUnderlineBox,
      key: "i18n:ClientManager.Trait.DisableSegmentedThickUnderline",
      on: draft?.traits.disableSegmentedThickUnderline ?? false
    )
    configureSwitch(
      useASCIIUnderscorePlaceholderBox,
      key: "i18n:ClientManager.Trait.UseASCIIUnderscorePlaceholder",
      on: draft?.traits.useASCIIUnderscorePlaceholder ?? false
    )
    configureSwitch(
      disableCandidateContextMenuBox,
      key: "i18n:ClientManager.Trait.DisableCandidateContextMenu",
      on: draft?.traits.disableCandidateContextMenu ?? false
    )
  }

  private func configureSwitch(_ toggle: AKSwitch, key: String, on: Bool) {
    toggle.trackSize = Self.switchTrackSize
    toggle.isOn = on
    toggle.accessibilityLabelText = key.i18n
  }

  private func configureSheet() {
    guard let sheet = window else { return }
    let bodyStack = buildBody()
    let bodySize = bodyStack.intrinsicContentSize
    let contentHeight = Self.contentVerticalPadding * 2 + bodySize.height
    let totalHeight = Self.footerHeight + contentHeight
    sheet.setContentSize(NSSize(width: Self.sheetWidth, height: totalHeight))
    let root = NSView(
      frame: NSRect(x: 0, y: 0, width: Self.sheetWidth, height: totalHeight)
    )
    root.autoresizesSubviews = false
    bodyStack.frame = NSRect(
      x: Self.contentHorizontalPadding,
      y: Self.footerHeight + Self.contentVerticalPadding,
      width: innerWidth,
      height: bodySize.height
    )
    root.addSubview(bodyStack)
    let footer = buildFooter()
    footer.frame = NSRect(x: 0, y: 0, width: Self.sheetWidth, height: Self.footerHeight)
    root.addSubview(footer)
    sheet.contentView = root
    bodyStack.layoutSubtreeIfNeeded()
    footer.layoutSubtreeIfNeeded()
    okButton.keyEquivalent = "\r"
    cancelButton.keyEquivalent = "\u{1b}"
    sheet.initialFirstResponder = isEditing ? minField : bundleField
  }

  // MARK: 版面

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

  private func makeManualRow(
    _ items: [ManualItem],
    spacing: CGFloat = 8,
    width: CGFloat? = nil,
    height: CGFloat? = nil
  )
    -> AKManualStackView {
    let row = AKManualStackView(.horizontal, spacing: spacing)
    row.crossAlignment = .center
    for item in items {
      row.addArrangedSubview(item.view, size: item.size, flexible: item.flexible)
    }
    let resolvedWidth = width ?? innerWidth
    let resolvedHeight = height
      ?? max(items.filter { !$0.flexible }.map(\.size.height).max() ?? 0, 1)
    row.frame = NSRect(x: 0, y: 0, width: resolvedWidth, height: resolvedHeight)
    return row
  }

  private func makeFieldRow(labelKey: String, field: AKTextField) -> AKManualStackView {
    let label = makeLabel(labelKey.i18n, width: Self.labelColumnWidth)
    let fieldWidth = innerWidth - Self.labelColumnWidth - Self.rowSpacing
    let rowHeight = max(label.frame.height, Self.fieldHeight)
    return makeManualRow(
      [
        ManualItem(view: label, size: label.frame.size, flexible: false),
        ManualItem(
          view: field,
          size: NSSize(width: fieldWidth, height: Self.fieldHeight),
          flexible: false
        ),
      ],
      spacing: Self.rowSpacing,
      width: innerWidth,
      height: rowHeight
    )
  }

  private func makeSwitchRow(labelKey: String, toggle: AKSwitch) -> AKManualStackView {
    let labelWidth = innerWidth - Self.rowSpacing - Self.switchTrackSize.width
    let label = makeLabel(labelKey.i18n, width: labelWidth)
    let rowHeight = max(label.frame.height, Self.switchTrackSize.height)
    return makeManualRow(
      [
        ManualItem(view: label, size: label.frame.size, flexible: false),
        ManualItem(view: toggle, size: Self.switchTrackSize, flexible: false),
      ],
      spacing: Self.rowSpacing,
      width: innerWidth,
      height: rowHeight
    )
  }

  private func buildBody() -> AKManualStackView {
    let body = AKManualStackView(.vertical, spacing: Self.rowVerticalSpacing)
    body.crossAlignment = .leading
    func append(_ view: NSView, height: CGFloat) {
      body.addArrangedSubview(view, size: NSSize(width: innerWidth, height: height))
    }
    let titleLabel = makeLabel(
      (
        isEditing
          ? "i18n:ClientManager.EditClient"
          : "i18n:ClientManager.AddClient"
      ).i18n,
      width: innerWidth
    )
    titleLabel.font = NSFont.boldSystemFont(ofSize: NSFont.systemFontSize)
    let titleHeight = ceil(max(titleLabel.intrinsicContentSize.height, 1))
    titleLabel.frame = NSRect(x: 0, y: 0, width: innerWidth, height: titleHeight)
    append(titleLabel, height: titleHeight)
    let bundleRow = makeFieldRow(
      labelKey: "i18n:ClientManager.BundleIdentifier",
      field: bundleField
    )
    append(bundleRow, height: bundleRow.frame.height)
    let minRow = makeFieldRow(
      labelKey: "i18n:ClientManager.MinimumVersion",
      field: minField
    )
    append(minRow, height: minRow.frame.height)
    let maxRow = makeFieldRow(
      labelKey: "i18n:ClientManager.MaximumVersion",
      field: maxField
    )
    append(maxRow, height: maxRow.frame.height)
    let hint = makeLabel(
      "i18n:ClientManager.VersionOptionalHint".i18n,
      width: innerWidth,
      descriptive: true
    )
    append(hint, height: hint.frame.height)
    let traitsHeader = makeLabel(
      "i18n:ClientManager.Traits".i18n,
      width: innerWidth,
      descriptive: true
    )
    append(traitsHeader, height: traitsHeader.frame.height)
    let forcePCBRow = makeSwitchRow(
      labelKey: "i18n:ClientManager.Trait.ForcePCB",
      toggle: forcePCBBox
    )
    append(forcePCBRow, height: forcePCBRow.frame.height)
    let retainMarkedTextRow = makeSwitchRow(
      labelKey: "i18n:ClientManager.Trait.RetainMarkedTextOnIntermediateCommit",
      toggle: retainMarkedTextBox
    )
    append(retainMarkedTextRow, height: retainMarkedTextRow.frame.height)
    let disableSegmentedThickUnderlineRow = makeSwitchRow(
      labelKey: "i18n:ClientManager.Trait.DisableSegmentedThickUnderline",
      toggle: disableSegmentedThickUnderlineBox
    )
    append(disableSegmentedThickUnderlineRow, height: disableSegmentedThickUnderlineRow.frame.height)
    let useASCIIUnderscorePlaceholderRow = makeSwitchRow(
      labelKey: "i18n:ClientManager.Trait.UseASCIIUnderscorePlaceholder",
      toggle: useASCIIUnderscorePlaceholderBox
    )
    append(
      useASCIIUnderscorePlaceholderRow,
      height: useASCIIUnderscorePlaceholderRow.frame.height
    )
    let disableCandidateContextMenuRow = makeSwitchRow(
      labelKey: "i18n:ClientManager.Trait.DisableCandidateContextMenu",
      toggle: disableCandidateContextMenuBox
    )
    append(
      disableCandidateContextMenuRow,
      height: disableCandidateContextMenuRow.frame.height
    )
    let bodyHeight = body.intrinsicContentSize.height
    body.frame = NSRect(x: 0, y: 0, width: innerWidth, height: bodyHeight)
    return body
  }

  private func buildFooter() -> AKManualStackView {
    let divider = NSView(frame: NSRect(x: 0, y: 0, width: Self.sheetWidth, height: 1))
    divider.wantsLayer = true
    divider.layer?.backgroundColor = NSColor.gray.withAlphaComponent(0.2).cgColor

    let row = AKManualStackView(
      .horizontal,
      spacing: Self.rowSpacing,
      insets: .new(
        all: 0,
        left: Self.contentHorizontalPadding,
        right: Self.contentHorizontalPadding
      )
    )
    row.crossAlignment = .center
    row.addArrangedSubview(
      statusLabel,
      size: NSSize(width: 0, height: 16),
      flexible: true
    )
    [cancelButton, okButton].forEach { button in
      let size = button.intrinsicContentSize
      row.addArrangedSubview(
        button,
        size: NSSize(width: ceil(max(size.width, 1)), height: 22)
      )
    }
    let rowHeight = Self.footerHeight - 1
    row.frame = NSRect(x: 0, y: 0, width: Self.sheetWidth, height: rowHeight)

    let footer = AKManualStackView(.vertical, spacing: 0)
    footer.crossAlignment = .fill
    footer.addArrangedSubview(
      divider,
      size: NSSize(width: Self.sheetWidth, height: 1)
    )
    footer.addArrangedSubview(
      row,
      size: NSSize(width: Self.sheetWidth, height: rowHeight)
    )
    footer.frame = NSRect(x: 0, y: 0, width: Self.sheetWidth, height: Self.footerHeight)
    return footer
  }

  // MARK: 動作

  private func setStatus(_ text: String?) {
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineBreakMode = .byTruncatingTail
    let attr = NSMutableAttributedString(string: text ?? "")
    attr.addAttribute(
      .paragraphStyle,
      value: paragraph,
      range: NSRange(location: 0, length: attr.length)
    )
    statusLabel.attributedStringValue = attr
    statusLabel.textColor = (text?.isEmpty ?? true) ? secondaryLabelColor : .red
    statusLabel.needsDisplay = true
  }

  @objc
  private func cancelClicked(_: Any?) {
    dismissSheet()
  }

  @objc
  private func okClicked(_: Any?) {
    let rule = ClientTraitRule(
      bundleIdentifier: bundleField.stringValue.trimmingCharacters(
        in: .whitespacesAndNewlines
      ),
      minimumVersion: ClientManagerSupport.normalizedOptionalVersion(minField.stringValue),
      maximumVersion: ClientManagerSupport.normalizedOptionalVersion(maxField.stringValue),
      traits: ClientTraits(
        retainMarkedTextOnIntermediateCommit: retainMarkedTextBox.isOn,
        forcePopupCompositionBuffer: forcePCBBox.isOn,
        disableSegmentedThickUnderline: disableSegmentedThickUnderlineBox.isOn,
        useASCIIUnderscorePlaceholder: useASCIIUnderscorePlaceholderBox.isOn,
        disableCandidateContextMenu: disableCandidateContextMenuBox.isOn
      )
    )
    if let error = rule.validationError {
      setStatus(ClientManagerSupport.localizedValidationMessage(for: error))
      return
    }
    onCommit(rule)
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
