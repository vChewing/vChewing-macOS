// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit
import Arimitsu
import UniformTypeIdentifiers

// MARK: - DualpinSchemaEditorCocoa

/// 雙拼方案編輯器（AppKit 版）。
///
/// 以 sheet 呈現：本類只負責可捲動之內容本體，底部操作列與 sheet 窗由
/// `DualpinSchemaEditorSheetCocoa` 管理；素材全取自引擎之公開面與
/// `DualpinSchemaStore` 之序列化，界面不自算任何檢證結論。
///
/// - Attention: 檔案對話框一律遵守唯音之全域約定：**macOS 10.13 之前不開
///   `NSOpenPanel`／`NSSavePanel`**（ComDlg32 不可用，呼出即死桌面），匯出改走
///   `~/Library/Application Support/fileDump/` 之傾印。
public final class DualpinSchemaEditorCocoa: NSView, NSTextFieldDelegate {
  // MARK: Lifecycle

  public init(
    width: CGFloat,
    onValidationChange: ((DualpinValidationReport) -> ())? = nil,
    onStatusChange: ((String?) -> ())? = nil,
    onSaveSuccess: (() -> ())? = nil,
    onChange: (() -> ())? = nil
  ) {
    self.contentWidth = width
    self.onValidationChange = onValidationChange
    self.onStatusChange = onStatusChange
    self.onSaveSuccess = onSaveSuccess
    self.onChange = onChange
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    configureControls()
    addSubview(bodyStack)
    _ = makeSimpleConstraint(.width, relation: .equal, value: width)
    let heightConstraint = NSLayoutConstraint(
      item: self,
      attribute: .height,
      relatedBy: .equal,
      toItem: nil,
      attribute: .notAnAttribute,
      multiplier: 1,
      constant: 0
    )
    addConstraint(heightConstraint)
    self.bodyHeightConstraint = heightConstraint
    loadFromPreferences()
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) is not supported.")
  }

  // MARK: Public

  override public func layout() {
    super.layout()
    bodyStack.frame = bounds
    layoutManualHierarchy(bodyStack)
  }

  public func controlTextDidChange(_ obj: Notification) {
    guard let field = obj.object as? NSTextField else { return }
    switch field {
    case nameField:
      draft.updateTitle(String(nameField.stringValue.prefix(32)))
    case rawIDField:
      draft.updateRawID(rawIDField.stringValue)
    case keyInterceptionKeysField:
      explicitKeyInterceptionKeys = field.stringValue
      draft.updateKeyInterception(.explicit(Set(field.stringValue)))
    default:
      return
    }
    refreshUI()
  }

  // MARK: Internal

  var onValidationChange: ((DualpinValidationReport) -> ())?
  var onStatusChange: ((String?) -> ())?
  var onSaveSuccess: (() -> ())?
  var onChange: (() -> ())?

  // MARK: 起稿與動作

  /// 由外部重新載入現行偏好（sheet 接上回呼後、或還原時呼叫）。
  func reloadFromPreferences() {
    loadFromPreferences()
  }

  func revertDraft() {
    loadFromPreferences()
  }

  func saveDraft() {
    let outcome = DualpinSchemaStore.save(draft.parser, schemaURLString: draft.schemaURLString)
    guard case .success = outcome else {
      setStatus(DualpinEditorText.statusText(outcome))
      return
    }
    if let saved = DualpinSchemaStore.currentParser {
      draft = DualpinSchemaDraft(
        parser: saved,
        schemaURLString: DualpinSchemaStore.currentSchemaURLString
      )
      appliedTemplate = .current
      fixedNullOnsetKey = draft.nullOnset.fixedKeyCharacter ?? fixedNullOnsetKey
      if case let .explicit(table) = draft.nullOnset {
        explicitNullOnsetTable = table
      } else {
        explicitNullOnsetTable = [:]
      }
      if case let .explicit(keys) = draft.keyInterception {
        explicitKeyInterceptionKeys = String(keys.sorted())
      } else {
        explicitKeyInterceptionKeys = ""
      }
      syncEditorsFromDraft()
    }
    refreshUI()
    layoutContent()
    setStatus(DualpinEditorText.statusText(outcome))
    onChange?()
    onSaveSuccess?()
  }

  // MARK: 匯出

  func exportSchema() {
    guard let text = DualpinSchemaStore.serialize(
      draft.parser,
      schemaURLString: draft.schemaURLString
    )
    else {
      setStatus(DualpinEditorText.exportFailedText(reason: ""))
      return
    }
    guard #available(macOS 10.13, *) else {
      // macOS 10.12 與更早版本（ComDlg32 不可用）：不開面板，改走路徑傾印。
      exportSchemaToFileDump(text)
      return
    }
    let dlgSave = NSSavePanel()
    dlgSave.title = DualpinEditorText.export
    dlgSave.nameFieldStringValue = DualpinEditorText.suggestedFileName(rawTitle: draft.rawTitle)
    if #unavailable(macOS 11) {
      dlgSave.allowedFileTypes = ["json"]
    } else {
      dlgSave.allowedContentTypes = [.json]
    }
    let targetWindow = window ?? CtlSettingsCocoa.shared?.window
    dlgSave.beginSheetModal(at: targetWindow) { [weak self] result in
      guard let self else { return }
      guard result == .OK, let url = dlgSave.url else { return }
      do {
        try text.write(to: url, atomically: true, encoding: .utf8)
        setStatus(DualpinEditorText.exportSucceededText(destination: url.path))
      } catch {
        setStatus(DualpinEditorText.exportFailedText(reason: error.localizedDescription))
      }
    }
  }

  // MARK: Private

  // MARK: 版面

  private struct ManualItem {
    let view: NSView
    let size: NSSize
    let flexible: Bool
  }

  /// 指派列標題列之第一欄寬（對齊「聲母」「尾綴」兩列之表名）。
  private static let assignmentTableLabelWidth: CGFloat = 64

  private static let cardMargin: CGFloat = 10

  private let contentWidth: CGFloat
  private let bodyStack = AKManualStackView(.vertical, spacing: 10)
  private var bodyHeightConstraint: NSLayoutConstraint?
  private var draft: DualpinSchemaDraft = .init(
    rawID: DualpinSchemaDraft.autoRawID(forTitle: ""),
    rawTitle: "",
    initials: [:],
    finals: [:],
    nullOnset: .fixedKey("o"),
    isRawIDAutoGenerated: true
  )
  private var appliedTemplate: DualpinSchemaTemplate = .blank
  private var fixedNullOnsetKey: Character = "o"
  private var explicitNullOnsetTable: [String: String] = [:]
  private var explicitKeyInterceptionKeys = ""
  private var selectedInitialSyllable = ""
  private var selectedFinalSyllable = ""

  private let nameField = AKTextField()
  private let rawIDField = AKTextField()
  private let templatePopup = AKPopUpButton()
  private let nullOnsetModePopup = AKPopUpButton()
  private let nullOnsetKeyPopup = AKPopUpButton()
  private let keyInterceptionModePopup = AKPopUpButton()
  private let keyInterceptionKeysField = AKTextField()
  private let keyInterceptionHintLabel = NSAttributedString(string: "").makeNSLabel()
  private let autochopPolicyPopup = AKPopUpButton()
  private let initialSyllablePopup = AKPopUpButton()
  private let finalSyllablePopup = AKPopUpButton()
  private let initialKeyPopup = AKPopUpButton()
  private let finalKeyPopup = AKPopUpButton()
  private let initialHintLabel = NSAttributedString(string: "").makeNSLabel()
  private let finalHintLabel = NSAttributedString(string: "").makeNSLabel()
  private let keyboardGrid = DualpinEditorKeyboardGridCocoa()
  private let summaryLabel = NSAttributedString(string: "").makeNSLabel()
  private let codableLabel = NSAttributedString(string: "").makeNSLabel()
  /// 校驗明細鈕。明細改以 sheet 呈現（原本之展開盒見 `showValidationDetails(_:)` 之註解）。
  private lazy var detailsButton = AKButton(
    verbatim: DualpinEditorText.validationDetails + "…",
    target: self,
    action: #selector(showValidationDetails(_:))
  )
  /// 最近一次校驗之報告：供「校驗明細」鈕以 sheet 呈現。
  private var lastValidationReport: DualpinValidationReport?

  /// 「零聲母鍵」整列隨零聲母政策之固定鍵與否整列收放。
  private lazy var nullOnsetKeyRow: NSView = makeManualControlRow(
    label: DualpinEditorText.nullOnsetKey,
    control: nullOnsetKeyPopup
  )
  private lazy var nullOnsetModeRow: NSView = makeManualControlRow(
    label: DualpinEditorText.nullOnsetMode,
    control: nullOnsetModePopup
  )

  private lazy var localizedTitleEditor = DualpinEntryListCocoa(
    width: innerWidth,
    hasValue: true,
    keyTitle: DualpinEditorText.localeCode,
    valueTitle: DualpinEditorText.localizedTitleText
  ) { [weak self] entries, structuralChange in
    guard let self else { return }
    var result: [String: String] = [:]
    for entry in entries where !entry.0.isEmpty {
      result[entry.0] = entry.1
    }
    draft.localizedTitle = result
    refreshUI()
    if structuralChange { layoutContent() }
  }

  private lazy var explicitNullOnsetEditor = DualpinEntryListCocoa(
    width: innerWidth,
    hasValue: true,
    keyTitle: DualpinEditorText.explicitNullOnsetSyllable,
    valueTitle: DualpinEditorText.explicitNullOnsetCode
  ) { [weak self] entries, structuralChange in
    guard let self, case .explicit = draft.nullOnset else { return }
    var result: [String: String] = [:]
    for entry in entries where !entry.0.isEmpty {
      result[entry.0] = entry.1
    }
    draft.nullOnset = .explicit(result)
    explicitNullOnsetTable = result
    refreshUI()
    if structuralChange { layoutContent() }
  }

  private lazy var overridesEditor = DualpinEntryListCocoa(
    width: innerWidth,
    hasValue: true,
    keyTitle: DualpinEditorText.stemColumn,
    valueTitle: DualpinEditorText.codeColumn
  ) { [weak self] entries, structuralChange in
    guard let self else { return }
    var result: [String: String] = [:]
    for entry in entries where !entry.0.isEmpty {
      result[entry.0] = entry.1
    }
    draft.overrides = result
    refreshUI()
    if structuralChange { layoutContent() }
  }

  private lazy var aliasesEditor = DualpinEntryListCocoa(
    width: innerWidth,
    hasValue: true,
    keyTitle: DualpinEditorText.codeColumn,
    valueTitle: DualpinEditorText.stemColumn
  ) { [weak self] entries, structuralChange in
    guard let self else { return }
    var result: [String: String] = [:]
    for entry in entries where !entry.0.isEmpty {
      result[entry.0] = entry.1
    }
    draft.aliases = result
    refreshUI()
    if structuralChange { layoutContent() }
  }

  private lazy var acknowledgedUnreachableEditor = DualpinEntryListCocoa(
    width: innerWidth,
    hasValue: false,
    keyTitle: DualpinEditorText.stemColumn,
    valueTitle: nil
  ) { [weak self] entries, structuralChange in
    guard let self else { return }
    draft.acknowledgedUnreachable = Set(entries.compactMap { $0.0.isEmpty ? nil : $0.0 })
    refreshUI()
    if structuralChange { layoutContent() }
  }

  private lazy var keyInterceptionModeRow: NSView = makeManualControlRow(
    label: DualpinEditorText.keyInterceptionMode,
    control: keyInterceptionModePopup
  )

  private lazy var keyInterceptionKeysRow: NSView = makeManualControlRow(
    label: DualpinEditorText.keyInterceptionKeys,
    control: keyInterceptionKeysField,
    controlWidth: innerWidth * 0.35
  )

  private var innerWidth: CGFloat { contentWidth - Self.cardMargin * 2 }

  private var labelColor: NSColor {
    if #available(macOS 10.10, *) { return .labelColor }
    return .textColor
  }

  private var secondaryLabelColor: NSColor {
    if #available(macOS 10.10, *) { return .secondaryLabelColor }
    return .gray
  }

  // MARK: 控制項之組態

  private func configureControls() {
    // 兩欄文字欄一律靠右對齊（比照 SwiftUI 版之 `.multilineTextAlignment(.trailing)`），
    // 寬度由 `identityRows()` 依容器寬配發。
    // `NSTextField.placeholderString` 係 10.10+，故經 cell 設定（比照
    // `SettingsCocoa/VwrSettingsPaneCocoaPhrases.swift` 之作法）。
    (nameField.cell as? NSTextFieldCell)?.placeholderString = DualpinEditorText.namePlaceholder
    nameField.alignment = .right
    nameField.delegate = self
    nameField.target = self
    nameField.action = #selector(nameFieldCommitted(_:))

    rawIDField.alignment = .right
    rawIDField.delegate = self
    rawIDField.target = self
    rawIDField.action = #selector(rawIDFieldCommitted(_:))
    rawIDField.font = NSFont.userFixedPitchFont(ofSize: NSFont.smallSystemFontSize)

    templatePopup.target = self
    templatePopup.action = #selector(templateChanged(_:))
    templatePopup.removeAllItems()
    templatePopup.addItems(withTitles: DualpinSchemaTemplate.allCases.map(DualpinEditorText.templateName))

    nullOnsetModePopup.target = self
    nullOnsetModePopup.action = #selector(nullOnsetModeChanged(_:))
    nullOnsetModePopup.removeAllItems()
    nullOnsetModePopup.addItems(
      withTitles: DualpinNullOnsetMode.allCases.map(DualpinEditorText.nullOnsetModeName)
    )

    nullOnsetKeyPopup.target = self
    nullOnsetKeyPopup.action = #selector(nullOnsetKeyChanged(_:))
    nullOnsetKeyPopup.removeAllItems()
    nullOnsetKeyPopup.addItems(withTitles: DualpinEditorKeyboard.assignableKeys.map(DualpinEditorText.keyLabel))

    keyInterceptionModePopup.target = self
    keyInterceptionModePopup.action = #selector(keyInterceptionModeChanged(_:))
    keyInterceptionModePopup.removeAllItems()
    keyInterceptionModePopup.addItems(
      withTitles: DualpinKeyInterceptionMode.allCases.map(DualpinEditorText.keyInterceptionModeName)
    )
    keyInterceptionKeysField.delegate = self
    keyInterceptionKeysField.font = NSFont.userFixedPitchFont(ofSize: NSFont.smallSystemFontSize)
    keyInterceptionKeysField.fixedHeight = 22
    keyInterceptionHintLabel.preferredMaxLayoutWidth = innerWidth

    autochopPolicyPopup.target = self
    autochopPolicyPopup.action = #selector(autochopPolicyChanged(_:))
    autochopPolicyPopup.removeAllItems()
    autochopPolicyPopup.addItems(
      withTitles: DualpinParser.AutochopPolicy.allCases.map(DualpinEditorText.autochopPolicyName)
    )

    [initialSyllablePopup, finalSyllablePopup].forEach {
      $0.target = self
      $0.removeAllItems()
    }
    initialSyllablePopup.action = #selector(initialSyllableChanged(_:))
    finalSyllablePopup.action = #selector(finalSyllableChanged(_:))

    [initialKeyPopup, finalKeyPopup].forEach {
      $0.target = self
      $0.removeAllItems()
    }
    initialKeyPopup.action = #selector(initialKeyChanged(_:))
    finalKeyPopup.action = #selector(finalKeyChanged(_:))

    [initialHintLabel, finalHintLabel, summaryLabel, codableLabel].forEach {
      $0.preferredMaxLayoutWidth = innerWidth
    }
    codableLabel.textColor = secondaryLabelColor
  }

  private func makeLabel(
    _ text: String,
    width: CGFloat,
    descriptive: Bool = false,
    alignment: NSTextAlignment = .left
  )
    -> AKLabelView {
    let label = text.makeNSLabel(descriptive: descriptive, fixWidth: width)
    if alignment != .left {
      let attr = NSMutableAttributedString(attributedString: label.attributedStringValue)
      let paragraph = NSMutableParagraphStyle()
      paragraph.alignment = alignment
      paragraph.lineBreakMode = .byTruncatingTail
      attr.addAttribute(
        .paragraphStyle,
        value: paragraph,
        range: NSRange(location: 0, length: attr.length)
      )
      label.attributedStringValue = attr
    }
    let height = ceil(max(label.intrinsicContentSize.height, 1))
    label.frame = NSRect(x: 0, y: 0, width: width, height: height)
    return label
  }

  private func makeSeparator() -> NSView {
    let divider = NSView(frame: NSRect(x: 0, y: 0, width: innerWidth, height: 1))
    divider.wantsLayer = true
    divider.layer?.backgroundColor = NSColor.gray.withAlphaComponent(0.2).cgColor
    return divider
  }

  private func makeManualColumn(
    _ rows: [(NSView, CGFloat)],
    spacing: CGFloat = 4,
    width: CGFloat? = nil
  )
    -> AKManualStackView {
    let resolvedWidth = width ?? innerWidth
    let stack = AKManualStackView(.vertical, spacing: spacing)
    stack.crossAlignment = .leading
    for (view, height) in rows {
      stack.addArrangedSubview(view, size: NSSize(width: resolvedWidth, height: height))
    }
    let height = rows.reduce(0) { $0 + $1.1 } + spacing * CGFloat(max(rows.count - 1, 0))
    stack.frame = NSRect(x: 0, y: 0, width: resolvedWidth, height: height)
    return stack
  }

  private func makeManualRow(
    _ items: [ManualItem],
    spacing: CGFloat = 4,
    width: CGFloat? = nil,
    height: CGFloat? = nil,
    alignment: AKManualStackView.CrossAlignment = .center
  )
    -> AKManualStackView {
    let row = AKManualStackView(.horizontal, spacing: spacing)
    row.crossAlignment = alignment
    for item in items {
      row.addArrangedSubview(item.view, size: item.size, flexible: item.flexible)
    }
    let resolvedWidth = width ?? innerWidth
    let resolvedHeight = height ?? max(items.filter { !$0.flexible }.map(\.size.height).max() ?? 0, 1)
    row.frame = NSRect(x: 0, y: 0, width: resolvedWidth, height: resolvedHeight)
    return row
  }

  private func popupWidth(_ popup: AKPopUpButton) -> CGFloat {
    let font = NSFont.systemFont(ofSize: 12)
    let titleWidth = popup.itemArray.map {
      ($0.title as NSString).size(withAttributes: [.font: font]).width
    }.max() ?? 0
    return ceil(max(titleWidth + 30, popup.intrinsicContentSize.width, 1))
  }

  private func makeManualControlRow(
    label text: String,
    labelWidth: CGFloat? = nil,
    control: NSView,
    controlWidth: CGFloat? = nil,
    height: CGFloat? = nil
  )
    -> AKManualStackView {
    let rowSpacing: CGFloat = 6
    let resolvedLabelWidth = labelWidth ?? innerWidth * 0.6
    let label = makeLabel(text, width: resolvedLabelWidth)
    let controlIntrinsic = control.intrinsicContentSize
    let proposedControlWidth = ceil(
      max(
        controlWidth ?? ((control as? AKPopUpButton).map(popupWidth) ?? controlIntrinsic.width),
        1
      )
    )
    // 標籤、彈性空白與控件之間共兩道間距；控件寬不得超出行寬，
    // 否則長選項之 `AKPopUpButton`（如 nullOnset 模式）會擊穿卡片右緣。
    let maxControlWidth = max(1, innerWidth - resolvedLabelWidth - rowSpacing * 2)
    let resolvedControlWidth = min(proposedControlWidth, maxControlWidth)
    let resolvedControlHeight = ceil(max(controlIntrinsic.height, 1))
    let rowHeight = max(height ?? 0, label.frame.height, resolvedControlHeight, 22)
    let spacer = NSView(frame: NSRect(x: 0, y: 0, width: 0, height: 1))
    return makeManualRow(
      [
        ManualItem(view: label, size: label.frame.size, flexible: false),
        ManualItem(view: spacer, size: NSSize(width: 0, height: 1), flexible: true),
        ManualItem(
          view: control,
          size: NSSize(width: resolvedControlWidth, height: resolvedControlHeight),
          flexible: false
        ),
      ],
      spacing: rowSpacing,
      height: rowHeight
    )
  }

  private func makeRightAlignedColumn(
    _ control: NSView,
    width: CGFloat,
    height: CGFloat,
    controlSize: NSSize
  )
    -> AKManualStackView {
    let spacer = NSView(frame: NSRect(x: 0, y: 0, width: 0, height: 1))
    return makeManualRow(
      [
        ManualItem(view: spacer, size: NSSize(width: 0, height: 1), flexible: true),
        ManualItem(view: control, size: controlSize, flexible: false),
      ],
      spacing: 0,
      width: width,
      height: height
    )
  }

  private func makeRightAlignedLabel(
    _ text: String,
    width: CGFloat,
    descriptive: Bool = true
  )
    -> AKLabelView {
    makeLabel(text, width: width, descriptive: descriptive, alignment: .right)
  }

  private func identityRows() -> NSView {
    let labelWidth = innerWidth * 0.4
    let fieldWidth = innerWidth - labelWidth - 12
    // 欄位高度明示鎖定：`rawIDField` 用 11pt 等寬字，若不鎖高會隨 intrinsic 坍縮而裁字。
    nameField.fixedHeight = 22
    rawIDField.fixedHeight = 22
    let nameRow = makeManualControlRow(
      label: DualpinEditorText.name,
      labelWidth: labelWidth,
      control: nameField,
      controlWidth: fieldWidth
    )
    let rawIDRow = makeManualControlRow(
      label: DualpinEditorText.rawID,
      labelWidth: labelWidth,
      control: rawIDField,
      controlWidth: fieldWidth
    )
    let helpLabel = makeLabel(DualpinEditorText.rawIDHelp, width: innerWidth, descriptive: true)
    return makeManualColumn(
      [
        (nameRow, nameRow.frame.height),
        (makeSeparator(), 1),
        (rawIDRow, rawIDRow.frame.height),
        (helpLabel, helpLabel.frame.height),
      ],
      spacing: 4
    )
  }

  private func templateRow() -> NSView {
    makeManualControlRow(label: DualpinEditorText.template, control: templatePopup)
  }

  private func localizedTitleContent() -> NSView {
    localizedTitleEditor
  }

  private func makeExplicitNullOnsetSection() -> NSView {
    let editor = explicitNullOnsetEditor
    return makeManualColumn(
      [
        (makeSeparator(), 1),
        (editor, editor.intrinsicContentSize.height),
      ],
      spacing: 4
    )
  }

  private func makeKeyInterceptionExplicitSection() -> NSView {
    keyInterceptionHintLabel.preferredMaxLayoutWidth = innerWidth
    let hintHeight = ceil(max(keyInterceptionHintLabel.intrinsicContentSize.height, 1))
    let keysRow = keyInterceptionKeysRow
    return makeManualColumn(
      [
        (makeSeparator(), 1),
        (keysRow, keysRow.frame.height),
        (keyInterceptionHintLabel, hintHeight),
      ],
      spacing: 4
    )
  }

  private func nullOnsetSection(mode: DualpinNullOnsetMode) -> NSView {
    var rows: [(NSView, CGFloat)] = [(nullOnsetModeRow, nullOnsetModeRow.frame.height)]
    switch mode {
    case .fixedKey:
      rows.append((makeSeparator(), 1))
      rows.append((nullOnsetKeyRow, nullOnsetKeyRow.frame.height))
    case .explicit:
      let section = makeExplicitNullOnsetSection()
      rows.append((section, section.frame.height))
    case .finalInitial, .finalInitialOrVerbatimDigraph:
      break
    }
    return makeManualColumn(rows, spacing: 4)
  }

  private func advancedBaseSection(keyInterceptionMode: DualpinKeyInterceptionMode) -> NSView {
    var keyInterceptionRows: [(NSView, CGFloat)] = [
      (keyInterceptionModeRow, keyInterceptionModeRow.frame.height),
    ]
    if keyInterceptionMode == .explicit {
      let section = makeKeyInterceptionExplicitSection()
      keyInterceptionRows.append((section, section.frame.height))
    }
    let keyInterceptionSection = makeManualColumn(keyInterceptionRows, spacing: 4)
    let autoChopRow = autochopPolicyRow()
    return makeManualColumn(
      [
        (keyInterceptionSection, keyInterceptionSection.frame.height),
        (makeSeparator(), 1),
        (autoChopRow, autoChopRow.frame.height),
      ],
      spacing: 4
    )
  }

  private func autochopPolicyRow() -> NSView {
    makeManualControlRow(label: DualpinEditorText.autochopPolicyMode, control: autochopPolicyPopup)
  }

  private func syncEditorsFromDraft() {
    localizedTitleEditor.load(
      entries: draft.localizedTitle.keys.sorted().map { ($0, draft.localizedTitle[$0] ?? "") }
    )
    explicitNullOnsetEditor.load(
      entries: draft.nullOnsetExplicitTable.keys.sorted().map {
        ($0, draft.nullOnsetExplicitTable[$0] ?? "")
      }
    )
    overridesEditor.load(
      entries: draft.overrides.keys.sorted().map { ($0, draft.overrides[$0] ?? "") }
    )
    aliasesEditor.load(
      entries: draft.aliases.keys.sorted().map { ($0, draft.aliases[$0] ?? "") }
    )
    acknowledgedUnreachableEditor.load(
      entries: draft.acknowledgedUnreachable.sorted().map { ($0, "") }
    )
  }

  private func keyboardPreview() -> NSView {
    let gridSize = keyboardGrid.intrinsicContentSize
    let side = floor(max(0, (innerWidth - gridSize.width) / 2))
    let rightSide = max(0, innerWidth - gridSize.width - side)
    let leftSpacer = NSView(frame: NSRect(x: 0, y: 0, width: side, height: gridSize.height))
    let rightSpacer = NSView(frame: NSRect(x: 0, y: 0, width: rightSide, height: gridSize.height))
    return makeManualRow(
      [
        ManualItem(view: leftSpacer, size: NSSize(width: side, height: gridSize.height), flexible: false),
        ManualItem(view: keyboardGrid, size: gridSize, flexible: false),
        ManualItem(
          view: rightSpacer,
          size: NSSize(width: rightSide, height: gridSize.height),
          flexible: false
        ),
      ],
      spacing: 0,
      height: gridSize.height
    )
  }

  private func assignments() -> NSView {
    let tableLabelWidth = Self.assignmentTableLabelWidth
    let columnSpacing: CGFloat = 4
    let syllableColumnWidth = innerWidth * 0.22
    let keyColumnWidth = innerWidth * 0.22
    let hintColumnWidth =
      innerWidth - tableLabelWidth - syllableColumnWidth - keyColumnWidth - columnSpacing * 3
    let tableSpacer = NSView(frame: NSRect(x: 0, y: 0, width: tableLabelWidth, height: 1))
    let syllableHeader = makeRightAlignedLabel(
      DualpinEditorText.assignmentSyllable,
      width: syllableColumnWidth
    )
    let keyHeader = makeRightAlignedLabel(
      DualpinEditorText.assignmentKey,
      width: keyColumnWidth
    )
    let hintSpacer = NSView(frame: NSRect(x: 0, y: 0, width: hintColumnWidth, height: 1))
    let headerHeight = max(syllableHeader.frame.height, keyHeader.frame.height, 1)
    let headerRow = makeManualRow(
      [
        ManualItem(view: tableSpacer, size: NSSize(width: tableLabelWidth, height: 1), flexible: false),
        ManualItem(
          view: syllableHeader,
          size: NSSize(width: syllableColumnWidth, height: syllableHeader.frame.height),
          flexible: false
        ),
        ManualItem(
          view: keyHeader,
          size: NSSize(width: keyColumnWidth, height: keyHeader.frame.height),
          flexible: false
        ),
        ManualItem(view: hintSpacer, size: NSSize(width: hintColumnWidth, height: 1), flexible: false),
      ],
      spacing: columnSpacing,
      height: headerHeight
    )
    let rows: [(NSView, CGFloat)] = [
      (headerRow, headerRow.frame.height),
      (
        assignmentRow(
          table: .initials,
          syllablePopup: initialSyllablePopup,
          keyPopup: initialKeyPopup,
          hintLabel: initialHintLabel,
          widths: (tableLabelWidth, syllableColumnWidth, keyColumnWidth, hintColumnWidth),
          spacing: columnSpacing
        ),
        22
      ),
      (
        assignmentRow(
          table: .finals,
          syllablePopup: finalSyllablePopup,
          keyPopup: finalKeyPopup,
          hintLabel: finalHintLabel,
          widths: (tableLabelWidth, syllableColumnWidth, keyColumnWidth, hintColumnWidth),
          spacing: columnSpacing
        ),
        22
      ),
    ]
    return makeManualColumn(rows, spacing: 4)
  }

  private func assignmentRow(
    table: DualpinEditorTable,
    syllablePopup: AKPopUpButton,
    keyPopup: AKPopUpButton,
    hintLabel: NSLabelView,
    widths: (table: CGFloat, syllable: CGFloat, key: CGFloat, hint: CGFloat),
    spacing: CGFloat
  )
    -> NSView {
    let tableLabel = makeLabel(DualpinEditorText.tableName(table), width: widths.table)
    let syllableIntrinsic = syllablePopup.intrinsicContentSize
    let syllableWidth = min(widths.syllable, max(popupWidth(syllablePopup), 1))
    let syllableSize = NSSize(width: syllableWidth, height: ceil(max(syllableIntrinsic.height, 22)))
    let syllableColumn = makeRightAlignedColumn(
      syllablePopup,
      width: widths.syllable,
      height: 22,
      controlSize: syllableSize
    )
    let arrowLabel = NSAttributedString(string: "→").makeNSLabel()
    let arrowSize = arrowLabel.intrinsicContentSize
    let arrowHeight = ceil(max(arrowSize.height, 1))
    arrowLabel.frame = NSRect(x: 0, y: 0, width: ceil(arrowSize.width), height: arrowHeight)
    let arrowWidth = ceil(arrowSize.width)
    let keyIntrinsic = keyPopup.intrinsicContentSize
    let keyWidth = min(
      max(widths.key - arrowWidth - 4, 1),
      max(ceil(keyIntrinsic.width), 42)
    )
    let keySize = NSSize(width: keyWidth, height: ceil(max(keyIntrinsic.height, 22)))
    let keySpacer = NSView(frame: NSRect(x: 0, y: 0, width: 0, height: 1))
    let keyColumn = makeManualRow(
      [
        ManualItem(view: keySpacer, size: NSSize(width: 0, height: 1), flexible: true),
        ManualItem(
          view: arrowLabel,
          size: NSSize(width: arrowWidth, height: arrowHeight),
          flexible: false
        ),
        ManualItem(view: keyPopup, size: keySize, flexible: false),
      ],
      spacing: 4,
      width: widths.key,
      height: 22
    )
    hintLabel.preferredMaxLayoutWidth = widths.hint
    let hintHeight = ceil(max(hintLabel.intrinsicContentSize.height, 1))
    return makeManualRow(
      [
        ManualItem(view: tableLabel, size: tableLabel.frame.size, flexible: false),
        ManualItem(
          view: syllableColumn,
          size: NSSize(width: widths.syllable, height: 22),
          flexible: false
        ),
        ManualItem(view: keyColumn, size: NSSize(width: widths.key, height: 22), flexible: false),
        ManualItem(
          view: hintLabel,
          size: NSSize(width: widths.hint, height: hintHeight),
          flexible: false
        ),
      ],
      spacing: spacing,
      height: 22
    )
  }

  private func validation() -> NSView {
    let detailsWidth = ceil(max(detailsButton.intrinsicContentSize.width, 1))
    let textWidth = max(innerWidth - detailsWidth - 8, 1)
    summaryLabel.preferredMaxLayoutWidth = textWidth
    codableLabel.preferredMaxLayoutWidth = textWidth
    let summaryHeight = ceil(max(summaryLabel.intrinsicContentSize.height, 1))
    let codableHeight = ceil(max(codableLabel.intrinsicContentSize.height, 1))
    let textColumn = makeManualColumn(
      [
        (summaryLabel, summaryHeight),
        (codableLabel, codableHeight),
      ],
      spacing: 2,
      width: textWidth
    )
    let rowHeight = max(22, textColumn.frame.height)
    return makeManualRow(
      [
        ManualItem(
          view: detailsButton,
          size: NSSize(width: detailsWidth, height: 22),
          flexible: false
        ),
        ManualItem(
          view: textColumn,
          size: NSSize(width: textWidth, height: textColumn.frame.height),
          flexible: false
        ),
      ],
      spacing: 8,
      height: rowHeight,
      alignment: .leading
    )
  }

  /// 手排堆疊為 frame 排版：10.9 上 `layoutSubtreeIfNeeded()` 不一定會叫到重建後之新視圖，
  /// 故結構變動後由父到子顯式叫 `layout()`。
  private func layoutManualHierarchy(_ view: NSView) {
    if view is AKManualStackView || view is AKBox || view is DualpinEntryListCocoa {
      view.layout()
    }
    view.subviews.forEach { layoutManualHierarchy($0) }
  }

  /// 以 `AKBox` 模擬 group-styled form：每張卡片含 10pt 內距，可選之分節標題列於卡外。
  private func makeFormSection(title: String?, content: NSView) -> NSView {
    let box = AKBox()
    box.contentViewMargins = NSSize(width: Self.cardMargin, height: Self.cardMargin)
    let contentHeight = max(content.frame.height, content.intrinsicContentSize.height)
    content.frame = NSRect(x: 0, y: 0, width: innerWidth, height: contentHeight)
    let boxHeight = contentHeight + Self.cardMargin * 2
    box.frame = NSRect(x: 0, y: 0, width: contentWidth, height: boxHeight)
    box.contentView = content
    box.needsLayout = true
    guard let title else { return box }
    let header = makeLabel(title, width: innerWidth, descriptive: true)
    return makeManualColumn(
      [
        (header, header.frame.height),
        (box, boxHeight),
      ],
      spacing: 4,
      width: contentWidth
    )
  }

  /// 依現行內容手動重排整體文件高度（sheet 之捲動文件以 Auto Layout 釘齊本視圖）。
  private func layoutContent() {
    bodyStack.removeAllArrangedSubviews()
    let nullMode = DualpinNullOnsetMode(draft.nullOnset)
    let keyMode = DualpinKeyInterceptionMode(draft.keyInterception)
    let identity = identityRows()
    let template = templateRow()
    let basicContent = makeManualColumn(
      [
        (identity, identity.frame.height),
        (makeSeparator(), 1),
        (template, template.frame.height),
      ],
      spacing: 4
    )
    let sections: [NSView] = [
      makeFormSection(title: nil, content: basicContent),
      makeFormSection(
        title: DualpinEditorText.localizedTitleSection,
        content: localizedTitleContent()
      ),
      makeFormSection(title: nil, content: nullOnsetSection(mode: nullMode)),
      makeFormSection(title: DualpinEditorText.keyboardPreview, content: keyboardPreview()),
      makeFormSection(title: nil, content: assignments()),
      makeFormSection(
        title: DualpinEditorText.advancedSection,
        content: advancedBaseSection(keyInterceptionMode: keyMode)
      ),
      makeFormSection(title: DualpinEditorText.overridesSection, content: overridesEditor),
      makeFormSection(title: DualpinEditorText.aliasesSection, content: aliasesEditor),
      makeFormSection(
        title: DualpinEditorText.unreachableSection,
        content: acknowledgedUnreachableEditor
      ),
      makeFormSection(title: nil, content: validation()),
    ]
    for section in sections {
      bodyStack.addArrangedSubview(
        section,
        size: NSSize(width: contentWidth, height: max(section.frame.height, 1))
      )
    }
    let spacing = bodyStack.spacing
    let totalHeight = sections.reduce(0) { $0 + max($1.frame.height, 1) }
      + spacing * CGFloat(max(sections.count - 1, 0))
    bodyStack.frame = NSRect(x: 0, y: 0, width: contentWidth, height: totalHeight)
    bodyStack.needsLayout = true
    bodyHeightConstraint?.constant = totalHeight
    needsLayout = true
    invalidateIntrinsicContentSize()
    layoutManualHierarchy(bodyStack)
  }

  // MARK: 重繪

  private func refreshUI() {
    let report = draft.validateReport()
    if nameField.stringValue != draft.rawTitle { nameField.stringValue = draft.rawTitle }
    if rawIDField.stringValue != draft.rawID { rawIDField.stringValue = draft.rawID }

    let initialSyllables = draft.syllables(in: .initials)
    let finalSyllables = draft.syllables(in: .finals)
    if !initialSyllables.contains(selectedInitialSyllable) {
      selectedInitialSyllable = initialSyllables.first ?? ""
    }
    if !finalSyllables.contains(selectedFinalSyllable) {
      selectedFinalSyllable = finalSyllables.first ?? ""
    }

    fill(popup: initialSyllablePopup, titles: initialSyllables, selecting: selectedInitialSyllable)
    fill(popup: finalSyllablePopup, titles: finalSyllables, selecting: selectedFinalSyllable)
    refreshKeyPopup(
      popup: initialKeyPopup, table: .initials, syllable: selectedInitialSyllable
    )
    refreshKeyPopup(popup: finalKeyPopup, table: .finals, syllable: selectedFinalSyllable)
    initialHintLabel.attributedStringValue = .init(
      string: occupiedHint(table: .initials, syllable: selectedInitialSyllable)
    )
    finalHintLabel.attributedStringValue = .init(
      string: occupiedHint(table: .finals, syllable: selectedFinalSyllable)
    )
    initialHintLabel.textColor = secondaryLabelColor
    finalHintLabel.textColor = secondaryLabelColor

    let mode = DualpinNullOnsetMode(draft.nullOnset)
    nullOnsetModePopup.selectItem(at: DualpinNullOnsetMode.allCases.firstIndex(of: mode) ?? 0)
    fixedNullOnsetKey = draft.nullOnset.fixedKeyCharacter ?? fixedNullOnsetKey
    if case let .explicit(table) = draft.nullOnset {
      explicitNullOnsetTable = table
    }
    if let index = DualpinEditorKeyboard.assignableKeys.firstIndex(of: fixedNullOnsetKey) {
      nullOnsetKeyPopup.selectItem(at: index)
    }

    let keyInterceptionMode = DualpinKeyInterceptionMode(draft.keyInterception)
    keyInterceptionModePopup.selectItem(
      at: DualpinKeyInterceptionMode.allCases.firstIndex(of: keyInterceptionMode) ?? 0
    )
    if keyInterceptionKeysField.stringValue != explicitKeyInterceptionKeys {
      keyInterceptionKeysField.stringValue = explicitKeyInterceptionKeys
    }
    keyInterceptionHintLabel.attributedStringValue = .init(
      string: DualpinEditorText.keyInterceptionHint
    )
    keyInterceptionHintLabel.textColor = secondaryLabelColor
    if let index = DualpinParser.AutochopPolicy.allCases.firstIndex(of: draft.autochopPolicy) {
      autochopPolicyPopup.selectItem(at: index)
    }

    templatePopup.selectItem(at: DualpinSchemaTemplate.allCases.firstIndex(of: appliedTemplate) ?? 0)
    keyboardGrid.annotations = draft.keyAnnotations(report: report)
    refreshValidation(report)
  }

  private func refreshValidation(_ report: DualpinValidationReport) {
    lastValidationReport = report
    summaryLabel.attributedStringValue = .init(string: DualpinEditorText.validationSummary(report))
    summaryLabel.textColor = report.isUsable ? labelColor : .red
    codableLabel.attributedStringValue = .init(string: DualpinEditorText.codableSummary(report))
    onValidationChange?(report)
  }

  private func fill(popup: AKPopUpButton, titles: [String], selecting title: String?) {
    popup.removeAllItems()
    popup.addItems(withTitles: titles)
    guard let title, let index = titles.firstIndex(of: title) else { return }
    popup.selectItem(at: index)
  }

  private func refreshKeyPopup(popup: AKPopUpButton, table: DualpinEditorTable, syllable: String) {
    let titles = DualpinEditorKeyboard.assignableKeys.map { key in
      let occupied = draft.syllables(atKey: key, in: table).filter { $0 != syllable }
      guard !occupied.isEmpty else { return DualpinEditorText.keyLabel(key) }
      return DualpinEditorText.keyLabel(key) + "　" + String(
        format: "i18n:Settings.DualpinEditor.Assignment.KeyTaken:%@".i18n,
        arguments: [occupied.joined(separator: "／")]
      )
    }
    fill(popup: popup, titles: titles, selecting: nil)
    guard let key = draft.key(ofSyllable: syllable, in: table),
          let index = DualpinEditorKeyboard.assignableKeys.firstIndex(of: key)
    else { return }
    popup.selectItem(at: index)
  }

  private func occupiedHint(table: DualpinEditorTable, syllable: String) -> String {
    guard let key = draft.key(ofSyllable: syllable, in: table) else { return "" }
    let others = draft.syllables(atKey: key, in: table).filter { $0 != syllable }
    guard !others.isEmpty else { return "" }
    return String(
      format: "i18n:Settings.DualpinEditor.Assignment.KeyTaken:%@".i18n,
      arguments: [others.joined(separator: "／")]
    )
  }

  private func setStatus(_ text: String) {
    onStatusChange?(text.isEmpty ? nil : text)
  }

  private func loadFromPreferences() {
    let schemaURL = DualpinSchemaStore.currentSchemaURLString
      ?? DualpinSchemaStore.canonicalSchemaURLString
    if let current = DualpinSchemaStore.currentParser {
      draft = DualpinSchemaDraft(parser: current, schemaURLString: schemaURL)
      appliedTemplate = .current
    } else {
      draft = DualpinSchemaDraft.make(template: .blank, current: nil, schemaURLString: schemaURL)
      appliedTemplate = .blank
    }
    fixedNullOnsetKey = draft.nullOnset.fixedKeyCharacter ?? "o"
    if case let .explicit(table) = draft.nullOnset {
      explicitNullOnsetTable = table
    } else {
      explicitNullOnsetTable = [:]
    }
    if case let .explicit(keys) = draft.keyInterception {
      explicitKeyInterceptionKeys = String(keys.sorted())
    } else {
      explicitKeyInterceptionKeys = ""
    }
    selectedInitialSyllable = draft.syllables(in: .initials).first ?? ""
    selectedFinalSyllable = draft.syllables(in: .finals).first ?? ""
    syncEditorsFromDraft()
    setStatus("")
    refreshUI()
    layoutContent()
  }

  private func applyTemplate(_ template: DualpinSchemaTemplate) {
    let schemaURL = DualpinSchemaStore.currentSchemaURLString
      ?? DualpinSchemaStore.canonicalSchemaURLString
    draft = DualpinSchemaDraft.make(
      template: template,
      current: DualpinSchemaStore.currentParser,
      schemaURLString: schemaURL
    )
    appliedTemplate = template
    selectedInitialSyllable = ""
    selectedFinalSyllable = ""
    fixedNullOnsetKey = draft.nullOnset.fixedKeyCharacter ?? fixedNullOnsetKey
    if case let .explicit(table) = draft.nullOnset {
      explicitNullOnsetTable = table
    } else {
      explicitNullOnsetTable = [:]
    }
    if case let .explicit(keys) = draft.keyInterception {
      explicitKeyInterceptionKeys = String(keys.sorted())
    } else {
      explicitKeyInterceptionKeys = ""
    }
    syncEditorsFromDraft()
    setStatus("")
    refreshUI()
    layoutContent()
  }

  /// 切換範本之確認：明確告知會覆蓋目前草稿，且尚未存檔之變更將遺失。
  private func confirmTemplate(_ template: DualpinSchemaTemplate) {
    let alert = NSAlert()
    alert.messageText = DualpinEditorText.templateApplyTitle(template)
    alert.informativeText = DualpinEditorText.templateApplyMessage
    alert.addButton(withTitle: DualpinEditorText.templateApplyButton)
    alert.addButton(withTitle: "i18n:Common.Cancel".i18n)
    alert.beginSheetModal(at: window ?? CtlSettingsCocoa.shared?.window) { [weak self] response in
      guard let self else { return }
      guard response == .alertFirstButtonReturn else {
        // 取消：把範本 popup 還原為目前實際套用之範本，草稿不動。
        refreshUI()
        return
      }
      applyTemplate(template)
    }
  }

  /// 以 sheet 顯示最近一次校驗之全文（明細諸行與 DIPE 註記）。
  ///
  /// 原本的「進階」展開盒是 `NSBox` ＋ `isHidden`：`boxed()` 在**建立**該盒時即量測 `fittingSize`，
  /// 而彼時明細尚未填入，故高度下限趨近於零；之後才填進去的明細並不會把盒撐開，
  /// 盒遂在 macOS 10.9 上恆坍縮成一條線。改以 sheet 呈現，避開此一依賴 AppKit 版面時機的寫法。
  /// 明細行數不定（錯誤＋警告），故用可捲動之 accessory view，不塞 `informativeText`。
  @objc
  private func showValidationDetails(_: AKButton) {
    let report = lastValidationReport ?? draft.validateReport()
    let lines = [DualpinEditorText.validationSummary(report), DualpinEditorText.codableSummary(report)]
      + (report.errors + report.warnings).map(DualpinEditorText.issueLine)
      + [DualpinEditorText.validationDIPENote]
    let alert = NSAlert()
    alert.messageText = DualpinEditorText.validationDetails
    alert.addButton(withTitle: "i18n:Common.OK".i18n)
    alert.accessoryView = makeValidationDetailsView(text: lines.joined(separator: "\n"))
    alert.beginSheetModal(at: window ?? CtlSettingsCocoa.shared?.window)
  }

  /// 校驗明細之可捲動唯讀文字區。
  ///
  /// 內容寬須**自行扣掉右側垂直捲動條所佔的寬度**：`NSScrollView.contentSize` 在 overlay 捲動條樣式
  /// （macOS 10.13 以後的預設）下並不預留捲動條的寬度，浮動捲動條會壓在文字右緣；而若把文字視圖
  /// 設成與 scroll view 等寬、且允許橫向捲動，則 `NSClipView` 一旦橫向偏移，左緣就會被裁掉
  /// （事主 m07059 之截圖）。故固定以扣除捲動條寬度後的寬度令文字換行，並只允許縱向捲動。
  private func makeValidationDetailsView(text: String) -> NSView {
    let scrollView = NSScrollView(frame: .init(x: 0, y: 0, width: 440, height: 210))
    scrollView.borderType = .bezelBorder
    scrollView.hasVerticalScroller = true
    scrollView.hasHorizontalScroller = false
    scrollView.autohidesScrollers = false
    let scrollerRoom = NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)
    let contentSize = NSSize(
      width: max(80, scrollView.contentSize.width - scrollerRoom),
      height: scrollView.contentSize.height
    )
    let textView = NSTextView(frame: .init(origin: .zero, size: contentSize))
    textView.string = text
    textView.isEditable = false
    textView.isSelectable = true
    textView.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
    textView.textContainerInset = NSSize(width: 4, height: 6)
    textView.minSize = .zero
    textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    textView.isVerticallyResizable = true
    textView.isHorizontallyResizable = false
    textView.autoresizingMask = [.width]
    textView.textContainer?.widthTracksTextView = true
    textView.textContainer?.containerSize = NSSize(width: contentSize.width, height: CGFloat.greatestFiniteMagnitude)
    scrollView.documentView = textView
    textView.scrollRangeToVisible(NSRange(location: 0, length: 0))
    return scrollView
  }

  @objc
  private func nameFieldCommitted(_ sender: AKTextField) {
    draft.updateTitle(String(sender.stringValue.prefix(32)))
    refreshUI()
  }

  @objc
  private func rawIDFieldCommitted(_ sender: AKTextField) {
    draft.updateRawID(sender.stringValue)
    refreshUI()
  }

  @objc
  private func templateChanged(_ sender: AKPopUpButton) {
    let index = sender.indexOfSelectedItem
    guard DualpinSchemaTemplate.allCases.indices.contains(index) else { return }
    let template = DualpinSchemaTemplate.allCases[index]
    guard template != appliedTemplate else { return }
    confirmTemplate(template)
  }

  @objc
  private func nullOnsetModeChanged(_ sender: AKPopUpButton) {
    let index = sender.indexOfSelectedItem
    guard DualpinNullOnsetMode.allCases.indices.contains(index) else { return }
    let mode = DualpinNullOnsetMode.allCases[index]
    fixedNullOnsetKey = draft.nullOnset.fixedKeyCharacter ?? fixedNullOnsetKey
    if case let .explicit(table) = draft.nullOnset {
      explicitNullOnsetTable = table
    }
    draft.updateNullOnset(
      mode.policy(fixedKey: fixedNullOnsetKey, explicitTable: explicitNullOnsetTable)
    )
    if mode == .explicit {
      explicitNullOnsetEditor.load(
        entries: draft.nullOnsetExplicitTable.keys.sorted().map {
          ($0, draft.nullOnsetExplicitTable[$0] ?? "")
        }
      )
    }
    refreshUI()
    layoutContent()
  }

  @objc
  private func keyInterceptionModeChanged(_ sender: AKPopUpButton) {
    let index = sender.indexOfSelectedItem
    guard DualpinKeyInterceptionMode.allCases.indices.contains(index) else { return }
    let newMode = DualpinKeyInterceptionMode.allCases[index]
    if case let .explicit(keys) = draft.keyInterception {
      explicitKeyInterceptionKeys = String(keys.sorted())
    }
    draft.updateKeyInterception(
      newMode.policy(explicitKeys: Set(explicitKeyInterceptionKeys))
    )
    refreshUI()
    layoutContent()
  }

  @objc
  private func autochopPolicyChanged(_ sender: AKPopUpButton) {
    let index = sender.indexOfSelectedItem
    guard DualpinParser.AutochopPolicy.allCases.indices.contains(index) else { return }
    draft.updateAutochopPolicy(DualpinParser.AutochopPolicy.allCases[index])
    refreshUI()
  }

  @objc
  private func nullOnsetKeyChanged(_ sender: AKPopUpButton) {
    let keys = DualpinEditorKeyboard.assignableKeys
    let index = sender.indexOfSelectedItem
    guard keys.indices.contains(index) else { return }
    fixedNullOnsetKey = keys[index]
    draft.updateNullOnset(.fixedKey(fixedNullOnsetKey))
    refreshUI()
  }

  @objc
  private func initialSyllableChanged(_ sender: AKPopUpButton) {
    let syllables = draft.syllables(in: .initials)
    let index = sender.indexOfSelectedItem
    guard syllables.indices.contains(index) else { return }
    selectedInitialSyllable = syllables[index]
    refreshUI()
  }

  @objc
  private func finalSyllableChanged(_ sender: AKPopUpButton) {
    let syllables = draft.syllables(in: .finals)
    let index = sender.indexOfSelectedItem
    guard syllables.indices.contains(index) else { return }
    selectedFinalSyllable = syllables[index]
    refreshUI()
  }

  @objc
  private func initialKeyChanged(_ sender: AKPopUpButton) {
    let keys = DualpinEditorKeyboard.assignableKeys
    let index = sender.indexOfSelectedItem
    guard keys.indices.contains(index) else { return }
    draft.assign(key: keys[index], toSyllable: selectedInitialSyllable, in: .initials)
    refreshUI()
  }

  @objc
  private func finalKeyChanged(_ sender: AKPopUpButton) {
    let keys = DualpinEditorKeyboard.assignableKeys
    let index = sender.indexOfSelectedItem
    guard keys.indices.contains(index) else { return }
    draft.assign(key: keys[index], toSyllable: selectedFinalSyllable, in: .finals)
    refreshUI()
  }

  private func exportSchemaToFileDump(_ text: String) {
    do {
      let appSupportURL = try FileManager.default.url(
        for: .applicationSupportDirectory,
        in: .userDomainMask,
        appropriateFor: nil,
        create: true
      )
      let dumpDirURL = appSupportURL.appendingPathComponent("fileDump")
      try FileManager.default.createDirectory(
        at: dumpDirURL,
        withIntermediateDirectories: true
      )
      let formatter = DateFormatter()
      formatter.locale = Locale(identifier: "en_US_POSIX")
      formatter.dateFormat = "ddMMyy-HHmmss"
      let destURL = dumpDirURL.appendingPathComponent(
        "vChewing_DualpinSchema_\(formatter.string(from: Date())).json"
      )
      try text.write(to: destURL, atomically: true, encoding: .utf8)
      setStatus(DualpinEditorText.exportDumpedText(destination: destURL.path))
      NSWorkspace.shared.activateFileViewerSelecting([destURL])
    } catch {
      setStatus(DualpinEditorText.exportFailedText(reason: error.localizedDescription))
    }
  }
}

// MARK: - DualpinEditorKeyboardGridCocoa

/// 鍵位預覽格：三列（`QWERTYUIOP`／`ASDFGHJKL;`／`ZXCVBNM`），
/// 每格左上角小字＝鍵名，其下逐行列出該鍵之聲母（半粗體）與尾綴（各佔一行，故不受格寬所限）。
internal final class DualpinEditorKeyboardGridCocoa: NSView {
  // MARK: Internal

  override var isFlipped: Bool { true }

  override var intrinsicContentSize: NSSize {
    let width = CGFloat(DualpinEditorKeyboard.rows.first?.count ?? 0) * (cellWidth + spacing)
    let height = CGFloat(DualpinEditorKeyboard.rows.count) * (cellHeight + spacing)
    return NSSize(width: width, height: height)
  }

  var annotations: [DualpinEditorKeyAnnotation] = [] {
    didSet {
      invalidateIntrinsicContentSize()
      needsDisplay = true
    }
  }

  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)
    let map = Dictionary(
      uniqueKeysWithValues: annotations.map { ($0.key, $0) }
    )
    for (rowIndex, row) in DualpinEditorKeyboard.rows.enumerated() {
      for (columnIndex, key) in row.enumerated() {
        let rect = NSRect(
          x: CGFloat(columnIndex) * (cellWidth + spacing),
          y: CGFloat(rowIndex) * (cellHeight + spacing),
          width: cellWidth,
          height: cellHeight
        )
        drawCell(annotation: map[key], key: key, in: rect)
      }
    }
  }

  // MARK: Private

  private let cellWidth: CGFloat = 46
  private let cellHeight: CGFloat = 58
  private let lineHeight: CGFloat = 11
  private let spacing: CGFloat = 2

  private let syllableFont = NSFont.systemFont(ofSize: 9)

  /// 聲母用半粗體與尾綴區隔；`NSFont.systemFont(ofSize:weight:)` 係 10.11 起才有，故經字型管理員轉換。
  private var initialFont: NSFont {
    NSFontManager.shared.convert(syllableFont, toHaveTrait: .boldFontMask)
  }

  private var labelColor: NSColor {
    if #available(macOS 10.10, *) { return .labelColor }
    return .textColor
  }

  private var secondaryLabelColor: NSColor {
    if #available(macOS 10.10, *) { return .secondaryLabelColor }
    return .gray
  }

  private func drawCell(
    annotation: DualpinEditorKeyAnnotation?,
    key: Character,
    in rect: NSRect
  ) {
    let path = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 3, yRadius: 3)
    background(for: annotation).setFill()
    path.fill()
    NSColor.gray.withAlphaComponent(0.45).setStroke()
    path.lineWidth = 1
    path.stroke()

    draw(
      text: String(key),
      in: NSRect(x: rect.minX + 3, y: rect.minY + 1, width: rect.width - 6, height: 10),
      font: NSFont.systemFont(ofSize: 8),
      color: secondaryLabelColor,
      alignment: .left
    )
    let initials = annotation?.initialSyllables ?? []
    let finals = annotation?.finalSyllables ?? []
    var lines = initials.map { (text: $0, font: initialFont) }
    lines.append(contentsOf: finals.map { (text: $0, font: syllableFont) })
    if lines.isEmpty { lines = [(text: "—", font: syllableFont)] }
    for (index, line) in lines.enumerated() {
      draw(
        text: line.text,
        in: NSRect(
          x: rect.minX + 2,
          y: rect.minY + 11 + CGFloat(index) * lineHeight,
          width: rect.width - 4,
          height: lineHeight
        ),
        font: line.font,
        color: labelColor,
        alignment: .center
      )
    }
  }

  private func draw(
    text: String,
    in rect: NSRect,
    font: NSFont,
    color: NSColor,
    alignment: NSTextAlignment
  ) {
    let paragraphStyle = NSMutableParagraphStyle()
    paragraphStyle.alignment = alignment
    paragraphStyle.lineBreakMode = .byTruncatingTail
    let attributedString = NSAttributedString(
      string: text,
      attributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraphStyle]
    )
    attributedString.draw(in: rect)
  }

  private func background(for annotation: DualpinEditorKeyAnnotation?) -> NSColor {
    guard let annotation else { return .clear }
    if annotation.isReservedInUse { return NSColor.red.withAlphaComponent(0.12) }
    if annotation.isUnusedTableKey { return NSColor.orange.withAlphaComponent(0.10) }
    if annotation.isUsedByAnyCode { return NSColor.gray.withAlphaComponent(0.08) }
    return .clear
  }
}

// MARK: - DualpinEntryListCocoa

/// 可增刪、可逐列編輯之鍵值清單。`hasValue == false` 時為單欄清單（詞幹集合）。
///
/// 已加入列之首欄（音節／詞幹／語系代碼）與 SwiftUI 版一致為唯讀身分鍵，只顯示不可就地改寫；
/// 值欄與「新增列」之欄位仍可編輯。以 `AKManualStackView` 手排；僅在新增／移除／外部載入時
/// 重建列，逐鍵編輯只回呼 `onChange`，不重建列，免得輸入途中失去焦點。
private final class DualpinEntryListCocoa: NSView, NSTextFieldDelegate {
  // MARK: Lifecycle

  init(
    width: CGFloat,
    hasValue: Bool,
    keyTitle: String,
    valueTitle: String?,
    onChange: @escaping ([(String, String)], Bool) -> ()
  ) {
    self.width = width
    self.hasValue = hasValue
    self.keyTitle = keyTitle
    self.valueTitle = valueTitle
    self.onChange = onChange
    super.init(frame: .zero)
    configureFields()
    rebuildContent()
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) is not supported.")
  }

  // MARK: Internal

  override var intrinsicContentSize: NSSize {
    NSSize(width: width, height: totalHeight)
  }

  override func layout() {
    super.layout()
    contentStack?.frame = bounds
  }

  func load(entries: [(String, String)]) {
    rows = entries.map { makeRow(key: $0.0, value: $0.1) }
    rebuildContent()
    newKeyField.stringValue = ""
    if hasValue { newValueField.stringValue = "" }
  }

  func controlTextDidChange(_ obj: Notification) {
    guard let field = obj.object as? NSTextField else { return }
    if field === newKeyField || field === newValueField { return }
    guard rows.contains(where: { $0.valueField === field }) else { return }
    emit(structuralChange: false)
  }

  // MARK: Private

  private struct Row {
    let keyLabel: AKLabelView
    let valueField: AKTextField?
    let removeButton: AKButton
  }

  private let width: CGFloat
  private let hasValue: Bool
  private let keyTitle: String
  private let valueTitle: String?
  private let onChange: ([(String, String)], Bool) -> ()
  private let spacing: CGFloat = 4
  private let buttonWidth: CGFloat = 56
  private let fieldHeight: CGFloat = 22

  private var rows: [Row] = []
  private var headerHeight: CGFloat = 15
  private var contentStack: AKManualStackView?
  private let newKeyField = AKTextField()
  private let newValueField = AKTextField()
  private lazy var addButton = AKButton(
    verbatim: DualpinEditorText.addEntry,
    target: self,
    action: #selector(addEntry(_:))
  )

  private var keyFieldWidth: CGFloat {
    if hasValue {
      return max(40, (width - buttonWidth - spacing * 2) * 0.42)
    }
    return max(40, width - buttonWidth - spacing)
  }

  private var valueFieldWidth: CGFloat {
    guard hasValue else { return 0 }
    return max(40, width - buttonWidth - spacing * 2 - keyFieldWidth)
  }

  private var rowsHeight: CGFloat {
    guard !rows.isEmpty else { return 0 }
    return CGFloat(rows.count) * fieldHeight + CGFloat(rows.count - 1) * spacing
  }

  private var totalHeight: CGFloat {
    headerHeight + 4 + rowsHeight + 4 + fieldHeight
  }

  private func configureFields() {
    configureField(newKeyField, monospaced: true)
    if hasValue {
      configureField(newValueField, monospaced: false)
    }
  }

  private func configureField(_ field: AKTextField, monospaced: Bool) {
    field.delegate = self
    field.fixedHeight = fieldHeight
    if monospaced {
      field.font = NSFont.userFixedPitchFont(ofSize: NSFont.smallSystemFontSize)
    }
  }

  private func rebuildContent() {
    if let old = contentStack {
      old.removeAllArrangedSubviews()
      old.removeFromSuperview()
    }
    let headerRow = makeHeaderRow()
    let rowsColumn = AKManualStackView(.vertical, spacing: spacing)
    rowsColumn.crossAlignment = .leading
    for (index, row) in rows.enumerated() {
      row.removeButton.tag = index
      let rowStack = makeRowStack(row)
      rowsColumn.addArrangedSubview(rowStack, size: NSSize(width: width, height: fieldHeight))
    }
    rowsColumn.frame = NSRect(x: 0, y: 0, width: width, height: rowsHeight)
    let addRow = makeAddRow()
    let content = AKManualStackView(.vertical, spacing: 4)
    content.crossAlignment = .leading
    content.addArrangedSubview(headerRow, size: NSSize(width: width, height: headerHeight))
    content.addArrangedSubview(rowsColumn, size: NSSize(width: width, height: rowsHeight))
    content.addArrangedSubview(addRow, size: NSSize(width: width, height: fieldHeight))
    let height = totalHeight
    content.frame = NSRect(x: 0, y: 0, width: width, height: height)
    frame.size = NSSize(width: width, height: height)
    addSubview(content)
    contentStack = content
    needsLayout = true
    invalidateIntrinsicContentSize()
  }

  private func makeHeaderRow() -> AKManualStackView {
    let keyLabel = keyTitle.makeNSLabel(descriptive: true, fixWidth: keyFieldWidth)
    var height = ceil(max(keyLabel.intrinsicContentSize.height, 1))
    var valueLabel: NSLabelView?
    if hasValue, let valueTitle {
      let label = valueTitle.makeNSLabel(descriptive: true, fixWidth: valueFieldWidth)
      valueLabel = label
      height = max(height, ceil(max(label.intrinsicContentSize.height, 1)))
    }
    headerHeight = height
    let row = AKManualStackView(.horizontal, spacing: spacing)
    row.crossAlignment = .center
    row.addArrangedSubview(
      keyLabel,
      size: NSSize(width: keyFieldWidth, height: height)
    )
    if let valueLabel {
      row.addArrangedSubview(
        valueLabel,
        size: NSSize(width: valueFieldWidth, height: height)
      )
    }
    let spacer = NSView(frame: NSRect(x: 0, y: 0, width: buttonWidth, height: height))
    row.addArrangedSubview(spacer, size: NSSize(width: buttonWidth, height: height))
    row.frame = NSRect(x: 0, y: 0, width: width, height: height)
    return row
  }

  private func makeRow(key: String, value: String) -> Row {
    // 已加入之清單項目的首欄（音節／詞幹／語系代碼）係身分鍵，與 SwiftUI 版一致只顯示、
    // 不開放就地改寫；欲改鍵名請移除後重新加入。
    let keyFont = NSFont.userFixedPitchFont(ofSize: NSFont.smallSystemFontSize)
      ?? NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
    let keyLabel = NSAttributedString(string: key, attributes: [.font: keyFont])
      .makeNSLabel(fixWidth: keyFieldWidth)
    var valueField: AKTextField?
    if hasValue {
      let field = AKTextField()
      configureField(field, monospaced: false)
      field.stringValue = value
      valueField = field
    }
    let removeButton = AKButton(
      verbatim: DualpinEditorText.removeEntry,
      target: self,
      action: #selector(removeEntry(_:))
    )
    return Row(keyLabel: keyLabel, valueField: valueField, removeButton: removeButton)
  }

  private func makeRowStack(_ row: Row) -> AKManualStackView {
    let stack = AKManualStackView(.horizontal, spacing: spacing)
    stack.crossAlignment = .center
    let keyHeight = ceil(max(row.keyLabel.intrinsicContentSize.height, 1))
    stack.addArrangedSubview(
      row.keyLabel,
      size: NSSize(width: keyFieldWidth, height: keyHeight)
    )
    if let valueField = row.valueField {
      stack.addArrangedSubview(
        valueField,
        size: NSSize(width: valueFieldWidth, height: fieldHeight)
      )
    }
    stack.addArrangedSubview(
      row.removeButton,
      size: NSSize(width: buttonWidth, height: fieldHeight)
    )
    stack.frame = NSRect(x: 0, y: 0, width: width, height: fieldHeight)
    return stack
  }

  private func makeAddRow() -> AKManualStackView {
    let stack = AKManualStackView(.horizontal, spacing: spacing)
    stack.crossAlignment = .center
    stack.addArrangedSubview(
      newKeyField,
      size: NSSize(width: keyFieldWidth, height: fieldHeight)
    )
    if hasValue {
      stack.addArrangedSubview(
        newValueField,
        size: NSSize(width: valueFieldWidth, height: fieldHeight)
      )
    }
    stack.addArrangedSubview(
      addButton,
      size: NSSize(width: buttonWidth, height: fieldHeight)
    )
    stack.frame = NSRect(x: 0, y: 0, width: width, height: fieldHeight)
    return stack
  }

  private func emit(structuralChange: Bool) {
    let entries = rows.map { row -> (String, String) in
      (row.keyLabel.attributedStringValue.string, row.valueField?.stringValue ?? "")
    }
    onChange(entries, structuralChange)
  }

  @objc
  private func addEntry(_: Any?) {
    let key = newKeyField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !key.isEmpty else { return }
    let value = hasValue ? newValueField.stringValue : ""
    rows.append(makeRow(key: key, value: value))
    newKeyField.stringValue = ""
    if hasValue { newValueField.stringValue = "" }
    rebuildContent()
    emit(structuralChange: true)
  }

  @objc
  private func removeEntry(_ sender: AKButton) {
    let index = sender.tag
    guard rows.indices.contains(index) else { return }
    rows.remove(at: index)
    rebuildContent()
    emit(structuralChange: true)
  }
}
