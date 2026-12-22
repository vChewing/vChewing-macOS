// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

// 本檔為雙拼方案編輯器之 SwiftUI 版（macOS 14+）。
// 依「SwiftUI 之任何內容不得裸露於 5.10 可編的路徑上」整段圈進 compiler condition；
// 5.10 路徑之對位實作為 `SettingsCocoa/DualpinSchemaEditorCocoa.swift`。
#if compiler(>=6.2)

  import Arimitsu
  import SwiftUI
  import UniformTypeIdentifiers

  // MARK: - DualpinSchemaDocument

  /// 匯出方案檔用之 `FileDocument` 包裝。
  @available(macOS 14, *)
  internal struct DualpinSchemaDocument: FileDocument {
    // MARK: Lifecycle

    internal init(text: String) {
      self.text = text
    }

    internal init(configuration: ReadConfiguration) throws {
      guard let data = configuration.file.regularFileContents,
            let text = String(data: data, encoding: .utf8)
      else { throw CocoaError(.fileReadCorruptFile) }
      self.text = text
    }

    // MARK: Internal

    internal static var readableContentTypes: [UTType] { [.json] }

    internal var text: String

    internal func fileWrapper(configuration _: WriteConfiguration) throws -> FileWrapper {
      guard let data = text.data(using: .utf8) else {
        throw CocoaError(.fileWriteInapplicableStringEncoding)
      }
      return FileWrapper(regularFileWithContents: data)
    }
  }

  // MARK: - VwrDualpinSchemaEditor

  /// 雙拼方案編輯器（SwiftUI 版）。
  ///
  /// 以 sheet 呈現：上方為 group-styled `Form`、下方固定 pane 放「存檔」「匯出方案檔…」「還原」「關閉」四鈕；
  /// 只消費引擎之公開面（解碼、校驗、標題）與 `DualpinSchemaStore` 之序列化，不自行實作檢證邏輯。
  @available(macOS 14, *)
  public struct VwrDualpinSchemaEditor: View {
    // MARK: Lifecycle

    public init() {}

    // MARK: Public

    public var body: some View {
      // 校驗成本為整份詞幹表，故每輪重繪只算一次、逐區傳遞。
      let report = draft.validateReport()
      return VStack(spacing: 0) {
        HStack {
          Text(DualpinEditorText.sheetTitle)
            .font(.headline)
          Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 8)
        Divider()
        Form {
          Section {
            identityRows
            templateRow
          }
          Section(header: Text(DualpinEditorText.localizedTitleSection)) {
            localizedTitleRows
          }
          Section {
            nullOnsetRows
          }
          Section(header: Text(DualpinEditorText.keyboardPreview)) {
            keyboardGrid(report)
          }
          Section {
            assignmentRows
          }
          Section(header: Text(DualpinEditorText.advancedSection)) {
            keyInterceptionRows
            autochopPolicyRow
          }
          Section(header: Text(DualpinEditorText.overridesSection)) {
            overridesRows
          }
          Section(header: Text(DualpinEditorText.aliasesSection)) {
            aliasesRows
          }
          Section(header: Text(DualpinEditorText.unreachableSection)) {
            acknowledgedUnreachableRows
          }
          Section {
            validationRows(report)
          }
        }
        .formStyled()
        Divider()
        footer(report)
      }
      .frame(width: 700, height: 560)
      .onAppear(perform: loadDraftFromPreferences)
      .onChange(of: isConfirmingTemplate) { _, isPresented in
        guard !isPresented, pendingTemplate != nil else { return }
        cancelTemplateSwitch()
      }
      .confirmationDialog(
        DualpinEditorText.templateApplyTitle(pendingTemplate ?? selectedTemplate),
        isPresented: $isConfirmingTemplate,
        titleVisibility: .visible,
        presenting: pendingTemplate
      ) { template in
        Button(DualpinEditorText.templateApplyButton) { applyTemplate(template) }
        Button("i18n:Common.Cancel".i18n, role: .cancel) {
          cancelTemplateSwitch()
        }
      } message: { _ in
        Text(DualpinEditorText.templateApplyMessage)
      }
      .fileExporter(
        isPresented: $isShowingExporter,
        document: DualpinSchemaDocument(text: exportedText),
        contentType: .json,
        defaultFilename: DualpinEditorText.suggestedFileName(rawTitle: draft.rawTitle)
      ) { result in
        switch result {
        case let .success(url):
          statusText = DualpinEditorText.exportSucceededText(destination: url.path)
        case let .failure(error):
          statusText = DualpinEditorText.exportFailedText(reason: error.localizedDescription)
        }
      }
    }

    // MARK: Private

    @Environment(\.dismiss)
    private var dismiss

    @AppStorage(
      wrappedValue: UserDef.kDualpinSchemaJSON.stringDefaultValue,
      UserDef.kDualpinSchemaJSON.rawValue
    )
    private var dualpinSchemaJSON: String

    @State
    private var draft = DualpinSchemaDraft.make(template: .blank, current: nil)
    @State
    private var fixedNullOnsetKey: Character = "o"
    @State
    private var explicitNullOnsetTable: [String: String] = [:]
    @State
    private var explicitKeyInterceptionKeys = ""
    @State
    private var newLocalizedLocale = ""
    @State
    private var newLocalizedTitle = ""
    @State
    private var newNullOnsetSyllable = ""
    @State
    private var newNullOnsetCode = ""
    @State
    private var newOverrideStem = ""
    @State
    private var newOverrideCode = ""
    @State
    private var newAliasCode = ""
    @State
    private var newAliasStem = ""
    @State
    private var newUnreachableStem = ""
    @State
    private var appliedTemplate: DualpinSchemaTemplate = .blank
    @State
    private var selectedTemplate: DualpinSchemaTemplate = .blank
    @State
    private var pendingTemplate: DualpinSchemaTemplate?
    @State
    private var isConfirmingTemplate = false
    @State
    private var selectedInitialSyllable = ""
    @State
    private var selectedFinalSyllable = ""
    @State
    private var statusText: String?
    @State
    private var isShowingValidationDetails = false
    @State
    private var isShowingExporter = false
    @State
    private var exportedText = ""
  }

  // MARK: - 版面

  @available(macOS 14, *)
  extension VwrDualpinSchemaEditor {
    @ViewBuilder
    private var identityRows: some View {
      HStack(alignment: .firstTextBaseline) {
        Text(DualpinEditorText.name)
          .containerRelativeFrame(.horizontal, alignment: .leading) { value, _ in
            value * 0.4
          }
        TextField(
          "".description,
          text: Binding(
            get: { draft.rawTitle },
            set: { draft.updateTitle(String($0.prefix(32))) }
          ),
          prompt: Text(verbatim: DualpinEditorText.namePlaceholder)
        )
        .multilineTextAlignment(.trailing)
        .textFieldStyle(.roundedBorder)
        .labelsHidden()
      }
      HStack(alignment: .firstTextBaseline) {
        Text(DualpinEditorText.rawID)
          .containerRelativeFrame(.horizontal, alignment: .leading) { value, _ in
            value * 0.4
          }
        TextField(
          "dualPin.User.Custom",
          text: Binding(get: { draft.rawID }, set: { draft.updateRawID($0) })
        )
        .multilineTextAlignment(.trailing)
        .textFieldStyle(.roundedBorder)
        .font(.body.monospaced())
        .labelsHidden()
      }
      Text(DualpinEditorText.rawIDHelp)
        .font(.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var templateRow: some View {
      HStack(alignment: .firstTextBaseline) {
        Text(DualpinEditorText.template)
          .containerRelativeFrame(.horizontal, alignment: .leading) { value, _ in
            value * 0.6
          }
        Picker("".description, selection: $selectedTemplate) {
          ForEach(DualpinSchemaTemplate.allCases, id: \.self) { template in
            Text(DualpinEditorText.templateName(template)).tag(template)
          }
        }
        .labelsHidden()
        .onChange(of: selectedTemplate) { _, newValue in
          guard newValue != appliedTemplate else { return }
          pendingTemplate = newValue
          isConfirmingTemplate = true
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
      }
    }

    @ViewBuilder
    private var localizedTitleRows: some View {
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 4) {
          Text(DualpinEditorText.localeCode)
            .font(.caption)
            .frame(minWidth: 90, alignment: .leading)
          Text(DualpinEditorText.localizedTitleText)
            .font(.caption)
          Spacer(minLength: 0)
        }
        ForEach(draft.localizedTitle.keys.sorted(), id: \.self) { locale in
          HStack(spacing: 4) {
            Text(locale)
              .font(.caption.monospaced())
              .frame(minWidth: 90, alignment: .leading)
            TextField(
              "",
              text: Binding(
                get: { draft.localizedTitle[locale] ?? "" },
                set: { draft.setLocalizedTitle($0, forLocale: locale) }
              )
            )
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            Button(DualpinEditorText.removeEntry) {
              draft.removeLocalizedTitle(forLocale: locale)
            }
            .controlSize(.small)
          }
        }
        HStack(spacing: 4) {
          TextField("zh-Hant", text: $newLocalizedLocale)
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .frame(width: 90)
          TextField("", text: $newLocalizedTitle)
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
          Button(DualpinEditorText.addEntry) {
            let locale = newLocalizedLocale.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !locale.isEmpty else { return }
            draft.setLocalizedTitle(newLocalizedTitle, forLocale: locale)
            newLocalizedLocale = ""
            newLocalizedTitle = ""
          }
          .controlSize(.small)
          .disabled(newLocalizedLocale.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }
    }

    @ViewBuilder
    private var nullOnsetRows: some View {
      HStack(alignment: .firstTextBaseline) {
        Text(DualpinEditorText.nullOnsetMode)
          .containerRelativeFrame(.horizontal, alignment: .leading) { value, _ in
            value * 0.6
          }
        Picker("".description, selection: nullOnsetModeBinding) {
          ForEach(DualpinNullOnsetMode.allCases, id: \.self) { mode in
            Text(DualpinEditorText.nullOnsetModeName(mode)).tag(mode)
          }
        }
        .labelsHidden()
        .frame(maxWidth: .infinity, alignment: .trailing)
      }
      if draft.nullOnset.fixedKeyCharacter != nil {
        HStack(alignment: .firstTextBaseline) {
          Text(DualpinEditorText.nullOnsetKey)
            .containerRelativeFrame(.horizontal, alignment: .leading) { value, _ in
              value * 0.6
            }
          Picker("".description, selection: nullOnsetKeyBinding) {
            ForEach(DualpinEditorKeyboard.assignableKeys, id: \.self) { key in
              Text(DualpinEditorText.keyLabel(key)).tag(key)
            }
          }
          .labelsHidden()
          .frame(maxWidth: .infinity, alignment: .trailing)
        }
      }
      if case let .explicit(table) = draft.nullOnset {
        VStack(alignment: .leading, spacing: 4) {
          HStack(spacing: 4) {
            Text(DualpinEditorText.explicitNullOnsetSyllable)
              .font(.caption)
              .frame(minWidth: 90, alignment: .leading)
            Text(DualpinEditorText.explicitNullOnsetCode)
              .font(.caption)
            Spacer(minLength: 0)
          }
          ForEach(table.keys.sorted(), id: \.self) { syllable in
            HStack(spacing: 4) {
              Text(syllable)
                .font(.caption.monospaced())
                .frame(minWidth: 90, alignment: .leading)
              TextField(
                "",
                text: Binding(
                  get: { draft.nullOnsetExplicitTable[syllable] ?? "" },
                  set: { draft.setNullOnsetExplicitCode($0, forSyllable: syllable) }
                )
              )
              .labelsHidden()
              .textFieldStyle(.roundedBorder)
              .font(.body.monospaced())
              .frame(width: 110)
              Button(DualpinEditorText.removeEntry) {
                draft.removeNullOnsetExplicitEntry(forSyllable: syllable)
              }
              .controlSize(.small)
              Spacer(minLength: 0)
            }
          }
          HStack(spacing: 4) {
            TextField("", text: $newNullOnsetSyllable)
              .labelsHidden()
              .textFieldStyle(.roundedBorder)
              .frame(width: 90)
            TextField("", text: $newNullOnsetCode)
              .labelsHidden()
              .textFieldStyle(.roundedBorder)
              .font(.body.monospaced())
              .frame(width: 110)
            Button(DualpinEditorText.addEntry) {
              draft.setNullOnsetExplicitCode(newNullOnsetCode, forSyllable: newNullOnsetSyllable)
              newNullOnsetSyllable = ""
              newNullOnsetCode = ""
            }
            .controlSize(.small)
            .disabled(
              newNullOnsetSyllable.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || newNullOnsetCode.isEmpty
            )
            Spacer(minLength: 0)
          }
        }
      }
    }

    @ViewBuilder
    private func keyboardGrid(_ report: DualpinValidationReport) -> some View {
      let annotations = Dictionary(
        uniqueKeysWithValues: draft.keyAnnotations(report: report).map { ($0.key, $0) }
      )
      VStack(alignment: .center, spacing: 2) {
        ForEach(0 ..< DualpinEditorKeyboard.rows.count, id: \.self) { rowIndex in
          HStack(spacing: 2) {
            ForEach(DualpinEditorKeyboard.rows[rowIndex], id: \.self) { key in
              if let annotation = annotations[key] {
                DualpinKeyCell(annotation: annotation)
              }
            }
          }
        }
      }
      .padding(.vertical, 2)
      .frame(maxWidth: .infinity, alignment: .center)
    }

    @ViewBuilder
    private var assignmentRows: some View {
      Grid {
        GridRow {
          Text("".description)
            .font(.caption)
          Text(DualpinEditorText.assignmentSyllable)
            .font(.caption)
            .containerRelativeFrame(.horizontal, alignment: .trailing) { value, _ in
              value * 0.2
            }
          Text(DualpinEditorText.assignmentKey)
            .font(.caption)
            .containerRelativeFrame(.horizontal, alignment: .trailing) { value, _ in
              value * 0.2
            }
          Text("".description)
            .font(.caption)
            .containerRelativeFrame(.horizontal, alignment: .leading) { value, _ in
              value * 0.3
            }
        }
        ForEach(DualpinEditorTable.allCases, id: \.self) { table in
          GridRow {
            Text(DualpinEditorText.tableName(table))
            Picker(DualpinEditorText.assignmentSyllable, selection: syllableBinding(table)) {
              ForEach(draft.syllables(in: table), id: \.self) { syllable in
                Text(syllable).tag(syllable)
              }
            }
            .labelsHidden()
            .frame(maxWidth: .infinity, alignment: .trailing)
            HStack {
              Image(systemName: "arrow.right")
              Picker(DualpinEditorText.assignmentKey, selection: keyBinding(table)) {
                ForEach(DualpinEditorKeyboard.assignableKeys, id: \.self) { key in
                  Text(DualpinEditorText.keyLabel(key)).tag(key)
                }
              }
              .labelsHidden()
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            let occupiedHintStr = occupiedHint(table)
            if !occupiedHintStr.isEmpty {
              Text(occupiedHintStr)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
            } else {
              Text("".description)
            }
          }
        }
      }
    }

    @ViewBuilder
    private var keyInterceptionRows: some View {
      VStack(alignment: .leading, spacing: 4) {
        HStack(alignment: .firstTextBaseline) {
          Text(DualpinEditorText.keyInterceptionMode)
            .containerRelativeFrame(.horizontal, alignment: .leading) { value, _ in
              value * 0.6
            }
          Picker("".description, selection: keyInterceptionModeBinding) {
            ForEach(DualpinKeyInterceptionMode.allCases, id: \.self) { mode in
              Text(DualpinEditorText.keyInterceptionModeName(mode)).tag(mode)
            }
          }
          .labelsHidden()
          .frame(maxWidth: .infinity, alignment: .trailing)
        }
        if case .explicit = draft.keyInterception {
          HStack(alignment: .firstTextBaseline) {
            Text(DualpinEditorText.keyInterceptionKeys)
              .containerRelativeFrame(.horizontal, alignment: .leading) { value, _ in
                value * 0.6
              }
            TextField("", text: keyInterceptionKeysBinding)
              .labelsHidden()
              .textFieldStyle(.roundedBorder)
              .font(.body.monospaced())
              .frame(maxWidth: .infinity, alignment: .trailing)
          }
          Text(DualpinEditorText.keyInterceptionHint)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
    }

    @ViewBuilder
    private var autochopPolicyRow: some View {
      HStack(alignment: .firstTextBaseline) {
        Text(DualpinEditorText.autochopPolicyMode)
          .containerRelativeFrame(.horizontal, alignment: .leading) { value, _ in
            value * 0.6
          }
        Picker("".description, selection: autochopPolicyBinding) {
          ForEach(DualpinParser.AutochopPolicy.allCases, id: \.self) { policy in
            Text(DualpinEditorText.autochopPolicyName(policy)).tag(policy)
          }
        }
        .labelsHidden()
        .frame(maxWidth: .infinity, alignment: .trailing)
      }
    }

    @ViewBuilder
    private var overridesRows: some View {
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 4) {
          Text(DualpinEditorText.stemColumn).font(.caption).frame(minWidth: 90, alignment: .leading)
          Text(DualpinEditorText.codeColumn).font(.caption)
          Spacer(minLength: 0)
        }
        ForEach(draft.overrides.keys.sorted(), id: \.self) { stem in
          HStack(spacing: 4) {
            Text(stem)
              .font(.caption.monospaced())
              .frame(minWidth: 90, alignment: .leading)
            TextField(
              "",
              text: Binding(
                get: { draft.overrides[stem] ?? "" },
                set: { draft.setOverride($0, forStem: stem) }
              )
            )
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .font(.body.monospaced())
            .frame(width: 110)
            Button(DualpinEditorText.removeEntry) {
              draft.removeOverride(forStem: stem)
            }
            .controlSize(.small)
            Spacer(minLength: 0)
          }
        }
        HStack(spacing: 4) {
          TextField("", text: $newOverrideStem)
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .frame(width: 90)
          TextField("", text: $newOverrideCode)
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .font(.body.monospaced())
            .frame(width: 110)
          Button(DualpinEditorText.addEntry) {
            draft.setOverride(newOverrideCode, forStem: newOverrideStem)
            newOverrideStem = ""
            newOverrideCode = ""
          }
          .controlSize(.small)
          .disabled(newOverrideStem.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          Spacer(minLength: 0)
        }
      }
    }

    @ViewBuilder
    private var aliasesRows: some View {
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 4) {
          Text(DualpinEditorText.codeColumn).font(.caption).frame(minWidth: 90, alignment: .leading)
          Text(DualpinEditorText.stemColumn).font(.caption)
          Spacer(minLength: 0)
        }
        ForEach(draft.aliases.keys.sorted(), id: \.self) { code in
          HStack(spacing: 4) {
            Text(code)
              .font(.caption.monospaced())
              .frame(minWidth: 90, alignment: .leading)
            TextField(
              "",
              text: Binding(
                get: { draft.aliases[code] ?? "" },
                set: { draft.setAlias($0, forCode: code) }
              )
            )
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            Button(DualpinEditorText.removeEntry) {
              draft.removeAlias(forCode: code)
            }
            .controlSize(.small)
          }
        }
        HStack(spacing: 4) {
          TextField("", text: $newAliasCode)
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .font(.body.monospaced())
            .frame(width: 90)
          TextField("", text: $newAliasStem)
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
          Button(DualpinEditorText.addEntry) {
            draft.setAlias(newAliasStem, forCode: newAliasCode)
            newAliasCode = ""
            newAliasStem = ""
          }
          .controlSize(.small)
          .disabled(newAliasCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }
    }

    @ViewBuilder
    private var acknowledgedUnreachableRows: some View {
      VStack(alignment: .leading, spacing: 4) {
        ForEach(draft.acknowledgedUnreachable.sorted(), id: \.self) { stem in
          HStack(spacing: 4) {
            Text(stem)
              .font(.caption.monospaced())
              .frame(minWidth: 90, alignment: .leading)
            Button(DualpinEditorText.removeEntry) {
              draft.removeAcknowledgedUnreachable(stem)
            }
            .controlSize(.small)
            Spacer(minLength: 0)
          }
        }
        HStack(spacing: 4) {
          TextField("", text: $newUnreachableStem)
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
          Button(DualpinEditorText.addEntry) {
            draft.addAcknowledgedUnreachable(newUnreachableStem)
            newUnreachableStem = ""
          }
          .controlSize(.small)
          .disabled(newUnreachableStem.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }
    }

    @ViewBuilder
    private func validationRows(_ report: DualpinValidationReport) -> some View {
      VStack(alignment: .leading, spacing: 4) {
        HStack(alignment: .top) {
          // 採顯式按鈕風格：整顆按鈕皆為點擊區，不以裸三角形作唯一熱區。
          Button {
            isShowingValidationDetails.toggle()
          } label: {
            Label(
              DualpinEditorText.validationAdvanced,
              systemImage: isShowingValidationDetails ? "chevron.down" : "chevron.right"
            )
          }
          .buttonStyle(.bordered)
          VStack(alignment: .leading, spacing: 2) {
            Text(DualpinEditorText.validationSummary(report))
              .foregroundStyle(report.isUsable ? Color.secondary : Color.red)
              .fixedSize(horizontal: false, vertical: true)
            Text(DualpinEditorText.codableSummary(report))
              .font(.caption)
              .foregroundStyle(.secondary)
              .fixedSize(horizontal: false, vertical: true)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        if isShowingValidationDetails {
          GroupBox(label: Text(DualpinEditorText.validationDetails).font(.caption)) {
            VStack(alignment: .leading, spacing: 2) {
              ForEach(report.errors + report.warnings, id: \.self) { issue in
                Text(DualpinEditorText.issueLine(issue))
                  .font(.caption.monospaced())
                  .foregroundStyle(issue.level == .error ? Color.red : Color.secondary)
                  .fixedSize(horizontal: false, vertical: true)
              }
              Text(DualpinEditorText.validationDIPENote)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 2)
          }
          // 明細盒一律填滿本編輯器之容器寬。
          .frame(maxWidth: .infinity, alignment: .leading)
        }
      }
    }

    @ViewBuilder
    private func footer(_ report: DualpinValidationReport) -> some View {
      HStack(spacing: 8) {
        if let statusText {
          Text(statusText)
            .font(.callout)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        Spacer(minLength: 0)
        Button(DualpinEditorText.save) { saveDraft() }
          .disabled(!report.isUsable)
          .keyboardShortcut(.defaultAction)
        Button(DualpinEditorText.export) { exportDraft() }
          .disabled(!report.isUsable)
        Button(DualpinEditorText.revert) { loadDraftFromPreferences() }
        Button(DualpinEditorText.close) { dismissSheet() }
          .keyboardShortcut(.cancelAction)
      }
      .padding(.horizontal, 20)
      .frame(height: 52)
    }

    private func dismissSheet() {
      dismiss()
    }
  }

  // MARK: - 綁定與動作

  @available(macOS 14, *)
  extension VwrDualpinSchemaEditor {
    private var nullOnsetModeBinding: Binding<DualpinNullOnsetMode> {
      Binding(
        get: { DualpinNullOnsetMode(draft.nullOnset) },
        set: { newMode in
          if case let .fixedKey(key) = draft.nullOnset { fixedNullOnsetKey = key }
          if case let .explicit(table) = draft.nullOnset { explicitNullOnsetTable = table }
          draft.updateNullOnset(
            newMode.policy(fixedKey: fixedNullOnsetKey, explicitTable: explicitNullOnsetTable)
          )
        }
      )
    }

    private var keyInterceptionModeBinding: Binding<DualpinKeyInterceptionMode> {
      Binding(
        get: { DualpinKeyInterceptionMode(draft.keyInterception) },
        set: { newMode in
          if case let .explicit(keys) = draft.keyInterception {
            explicitKeyInterceptionKeys = String(keys.sorted())
          }
          draft.updateKeyInterception(
            newMode.policy(explicitKeys: Set(explicitKeyInterceptionKeys))
          )
        }
      )
    }

    private var keyInterceptionKeysBinding: Binding<String> {
      Binding(
        get: { explicitKeyInterceptionKeys },
        set: { newValue in
          explicitKeyInterceptionKeys = newValue
          draft.updateKeyInterception(.explicit(Set(newValue)))
        }
      )
    }

    private var autochopPolicyBinding: Binding<DualpinParser.AutochopPolicy> {
      Binding(
        get: { draft.autochopPolicy },
        set: { draft.updateAutochopPolicy($0) }
      )
    }

    private var nullOnsetKeyBinding: Binding<Character> {
      Binding(
        get: { draft.nullOnset.fixedKeyCharacter ?? fixedNullOnsetKey },
        set: { newKey in
          fixedNullOnsetKey = newKey
          draft.updateNullOnset(.fixedKey(newKey))
        }
      )
    }

    private func syllableBinding(_ table: DualpinEditorTable) -> Binding<String> {
      Binding(
        get: {
          let stored = table == .initials ? selectedInitialSyllable : selectedFinalSyllable
          if draft.syllables(in: table).contains(stored) { return stored }
          return draft.syllables(in: table).first ?? ""
        },
        set: { newValue in
          if table == .initials {
            selectedInitialSyllable = newValue
          } else {
            selectedFinalSyllable = newValue
          }
        }
      )
    }

    /// 該表當前音節之按鍵。設值即即時改配（與微軟拼音之預覽格同款互動）。
    private func keyBinding(_ table: DualpinEditorTable) -> Binding<Character> {
      Binding(
        get: {
          let syllable = syllableBinding(table).wrappedValue
          return draft.key(ofSyllable: syllable, in: table) ?? "z"
        },
        set: { newKey in
          let syllable = syllableBinding(table).wrappedValue
          draft.assign(key: newKey, toSyllable: syllable, in: table)
        }
      )
    }

    /// 當前所選按鍵之佔用情形；無人共用時為空字串。
    private func occupiedHint(_ table: DualpinEditorTable) -> String {
      let syllable = syllableBinding(table).wrappedValue
      guard let key = draft.key(ofSyllable: syllable, in: table) else { return "" }
      let others = draft.syllables(atKey: key, in: table).filter { $0 != syllable }
      guard !others.isEmpty else { return "" }
      return String(
        format: "i18n:Settings.DualpinEditor.Assignment.KeyTaken:%@".i18n,
        arguments: [others.joined(separator: "／")]
      )
    }

    private func applyTemplate(_ template: DualpinSchemaTemplate) {
      pendingTemplate = nil
      draft = DualpinSchemaDraft.make(
        template: template,
        current: DualpinSchemaStore.currentParser,
        schemaURLString: DualpinSchemaStore.currentSchemaURLString
      )
      appliedTemplate = template
      resetSelection()
      statusText = nil
    }

    private func cancelTemplateSwitch() {
      pendingTemplate = nil
      selectedTemplate = appliedTemplate
    }

    private func loadDraftFromPreferences() {
      let current = DualpinSchemaStore.currentParser
      let template: DualpinSchemaTemplate = current == nil ? .blank : .current
      draft = DualpinSchemaDraft.make(
        template: template,
        current: current,
        schemaURLString: DualpinSchemaStore.currentSchemaURLString
      )
      appliedTemplate = template
      resetSelection()
      statusText = nil
    }

    private func resetSelection() {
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
      selectedInitialSyllable = draft.syllables(in: .initials).first ?? ""
      selectedFinalSyllable = draft.syllables(in: .finals).first ?? ""
      clearEntryDrafts()
      selectedTemplate = appliedTemplate
    }

    /// 清除各清單「新增列」之暫存欄位，免得切換範本／還原／存檔後殘留。
    private func clearEntryDrafts() {
      newLocalizedLocale = ""
      newLocalizedTitle = ""
      newNullOnsetSyllable = ""
      newNullOnsetCode = ""
      newOverrideStem = ""
      newOverrideCode = ""
      newAliasCode = ""
      newAliasStem = ""
      newUnreachableStem = ""
    }

    private func saveDraft() {
      let outcome = DualpinSchemaStore.save(draft.parser, schemaURLString: draft.schemaURLString)
      statusText = DualpinEditorText.statusText(outcome)
      if case .success = outcome, let current = DualpinSchemaStore.currentParser {
        draft = DualpinSchemaDraft(parser: current, schemaURLString: DualpinSchemaStore.currentSchemaURLString)
        appliedTemplate = .current
        resetSelection()
        dismissSheet()
      }
    }

    private func exportDraft() {
      guard let text = DualpinSchemaStore.serialize(
        draft.parser,
        schemaURLString: draft.schemaURLString
      )
      else { return }
      exportedText = text
      isShowingExporter = true
    }
  }

  // MARK: - DualpinKeyCell

  @available(macOS 14, *)
  internal struct DualpinKeyCell: View {
    // MARK: Internal

    internal let annotation: DualpinEditorKeyAnnotation

    internal var body: some View {
      VStack(spacing: 0) {
        ForEach(annotation.initialSyllables, id: \.self) { syllable in
          Text(syllable)
            .font(.system(size: 9, weight: .semibold))
        }
        ForEach(annotation.finalSyllables, id: \.self) { syllable in
          Text(syllable)
            .font(.system(size: 9))
        }
        if annotation.initialSyllables.isEmpty, annotation.finalSyllables.isEmpty {
          Text("—")
            .font(.system(size: 9))
        }
      }
      .frame(width: 46, height: 58)
      .background(background)
      .clipShape(RoundedRectangle(cornerRadius: 3))
      .overlay(RoundedRectangle(cornerRadius: 3).stroke(borderColor, lineWidth: 1))
      .overlay(alignment: .topLeading) {
        Text(DualpinEditorText.keyLabel(annotation.key))
          .font(.system(size: 8))
          .foregroundStyle(.tertiary)
          .padding(.leading, 2)
      }
      .accessibilityLabel(Text(DualpinEditorText.keyLabel(annotation.key)))
    }

    // MARK: Private

    private var background: Color {
      if annotation.isReservedInUse { return Color.red.opacity(0.12) }
      if annotation.isUnusedTableKey { return Color.orange.opacity(0.10) }
      return annotation.isUsedByAnyCode ? Color.secondary.opacity(0.08) : Color.clear
    }

    private var borderColor: Color {
      annotation.isReservedInUse ? .red.opacity(0.6) : .secondary.opacity(0.35)
    }
  }

  // MARK: - VwrSettingsPanePhrases_Previews

  @available(macOS 14, *)
  struct VwrDualpinSchemaEditor_Previews: PreviewProvider {
    static var previews: some View {
      VwrDualpinSchemaEditor()
        .padding()
    }
  }

#endif
