// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

// 本檔為 SwiftUI 專屬，legacy 倉庫（＝本倉的「子集 ＋ Swift 5.10 Dialect」，砍掉了 SwiftUI）無對位模組可繼承；
// 依「SwiftUI 之任何內容不得裸露於 5.10 可編的路徑上」整段圈進 compiler condition，<6.2 分支不提供替代實作。
#if compiler(>=6.2)

  import SwiftUI
  import UniformTypeIdentifiers

  // MARK: - VwrSettingsPaneClients

  @available(macOS 14, *)
  public struct VwrSettingsPaneClients: View {
    // MARK: Public

    public var body: some View {
      GroupBox {
        VStack(spacing: 10) {
          HStack(spacing: 6) {
            Button {
              editorIndex = nil
              editorDraft = .init()
              isShowingEditor = true
            } label: {
              Label {
                Text("i18n:ClientManager.AddClient".i18n)
                  .fontWidth(.condensed)
              } icon: {
                Image(systemName: "plus")
                  .contentShape(.rect)
                  .frame(height: 12)
              }
              .help("i18n:ClientManager.AddClient".i18n)
            }
            Button {
              guard let selectedIndex else { return }
              beginEditingRule(at: selectedIndex)
            } label: {
              Label {
                Text("i18n:ClientManager.EditClient".i18n)
                  .fontWidth(.condensed)
              } icon: {
                Image(systemName: "pencil")
                  .contentShape(.rect)
                  .frame(height: 12)
              }
              .help("i18n:ClientManager.EditClient".i18n)
            }
            .disabled(selectedIndex == nil)
            Button {
              isShowingAppPicker = true
            } label: {
              Label {
                Text("i18n:Common.JustSelect".i18n + "…")
                  .fontWidth(.condensed)
              } icon: {
                Image(systemName: "app.badge.checkmark")
                  .contentShape(.rect)
                  .frame(height: 12)
              }
              .help("i18n:Common.JustSelect".i18n)
            }
            .fileImporter(
              isPresented: $isShowingAppPicker,
              allowedContentTypes: [.applicationBundle],
              allowsMultipleSelection: true
            ) { result in
              switch result {
              case let .success(urls):
                var identifiers: [String] = []
                for url in urls {
                  guard let bundle = Bundle(url: url),
                        let identifier = bundle.bundleIdentifier else {
                    invalidBundleAlertPath = url.path
                    isShowingInvalidBundleAlert = true
                    continue
                  }
                  identifiers.append(identifier)
                }
                if !identifiers.isEmpty {
                  pendingAppIdentifiers = identifiers
                }
              case .failure: break
              }
            }
            Button {
              isShowingBuiltInRules = true
            } label: {
              Label {
                Text("i18n:ClientManager.BuiltInRules".i18n + "…")
                  .fontWidth(.condensed)
              } icon: {
                Image(systemName: "list.bullet.rectangle")
                  .contentShape(.rect)
                  .frame(height: 12)
              }
              .help("i18n:ClientManager.BuiltInRules".i18n)
            }
            Spacer()
            Button {
              removeSelectedClient()
            } label: {
              Image(systemName: "minus")
                .contentShape(.rect)
                .frame(height: 12)
            }
            .help("i18n:Common.RemoveSelected".i18n)
            .disabled(selectedIndex == nil)
          }
          .controlSize(.small)
          .alert(
            "i18n:ClientManager.EnablePopupCompositionBuffer".i18n,
            isPresented: Binding(
              get: { !pendingAppIdentifiers.isEmpty },
              set: { if !$0 { pendingAppIdentifiers.removeAll() } }
            )
          ) {
            Button("i18n:Common.Yes".i18n) {
              applyPickedApps(forcePCB: true)
            }
            Button("i18n:Common.No".i18n) {
              applyPickedApps(forcePCB: false)
            }
          } message: {
            Text(
              pendingAppIdentifiers.joined(separator: "\n") + "\n\n"
                + "i18n:ClientManager.CompatibilityNote".i18n
            )
          }
          .alert(
            "i18n:ErrorMessage.InvalidAppBundle".i18n,
            isPresented: $isShowingInvalidBundleAlert
          ) {
            Button("i18n:Common.OK".i18n, role: .cancel) {}
          } message: {
            Text((invalidBundleAlertPath ?? "") + "\n\n" + "i18n:Common.PleaseTryAgain".i18n)
          }

          List(selection: $selectedIndex) {
            ForEach(Array(rules.enumerated()), id: \.offset) { index, rule in
              HStack(spacing: 12) {
                Text(rule.bundleIdentifier)
                  .fontWidth(.condensed)
                  .frame(maxWidth: .infinity, alignment: .leading)
                Text(ClientManagerSupport.versionRangeSummary(for: rule))
                  .foregroundStyle(.secondary)
                  .frame(width: 110, alignment: .leading)
                Text(ClientManagerSupport.traitsSummary(for: rule.traits))
                  .foregroundStyle(.secondary)
                  .frame(width: 210, alignment: .leading)
              }
              .frame(maxWidth: .infinity, alignment: .leading)
              .contentShape(Rectangle())
              .simultaneousGesture(
                TapGesture(count: 2).onEnded {
                  beginEditingRule(at: index)
                }
              )
              .contextMenu {
                Button("i18n:Common.Edit".i18n) {
                  beginEditingRule(at: index)
                }
                Button("i18n:Common.Delete".i18n, role: .destructive) {
                  removeRule(at: index)
                }
              }
              .tag(index)
            }
          }
          .frame(minHeight: 200)
          .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            handleClientDrop(providers: providers)
          }
          .onDeleteCommand {
            removeSelectedClient()
          }

          HStack(alignment: .top) {
            VStack(alignment: .leading) {
              Text(
                "i18n:ClientManager.ManageClientsDescription"
                  .i18n
              ).settingsDescription()
            }
            Spacer()
          }
          HStack(spacing: 6) {
            Button("i18n:ClientManager.CopyListToClipboard".i18n) {
              ClientManagerSupport.copyRulesToClipboard(rules)
            }
            Button("i18n:ClientManager.ImportListFromClipboard".i18n) {
              importRulesFromClipboard()
            }
            Spacer()
          }
          .controlSize(.small)
        }
        .padding(4)
      }
      .padding()
      .frame(
        minWidth: CtlSettingsUI.formWidth,
        maxHeight: CtlSettingsUI.contentMaxHeight
      )
      .onAppear { reloadList() }
      .sheet(isPresented: $isShowingEditor) {
        ClientRuleEditorSheet(
          draft: $editorDraft,
          isEditing: editorIndex != nil,
          onCommit: { newRules in
            commitEditorRules(newRules)
          }
        )
      }
      .sheet(isPresented: $isShowingBuiltInRules) {
        BuiltInRulesSheet()
      }
      .alert(
        "i18n:ClientManager.ImportError.Title".i18n,
        isPresented: Binding(
          get: { clipboardImportErrorMessage != nil },
          set: { if !$0 { clipboardImportErrorMessage = nil } }
        )
      ) {
        Button("i18n:Common.OK".i18n, role: .cancel) {}
      } message: {
        Text(clipboardImportErrorMessage ?? "")
      }
    }

    // MARK: Fileprivate

    fileprivate struct ClientRuleDraft {
      // MARK: Lifecycle

      init() {}

      init(rule: ClientTraitRule) {
        self.bundleIdentifier = rule.bundleIdentifier
        self.minimumVersion = rule.minimumVersion ?? ""
        self.maximumVersion = rule.maximumVersion ?? ""
        self.forcePopupCompositionBuffer = rule.traits.forcePopupCompositionBuffer
        self.retainMarkedTextOnIntermediateCommit = rule.traits.retainMarkedTextOnIntermediateCommit
        self.disableSegmentedThickUnderline = rule.traits.disableSegmentedThickUnderline
        self.useASCIIUnderscorePlaceholder = rule.traits.useASCIIUnderscorePlaceholder
        self.disableCandidateContextMenu = rule.traits.disableCandidateContextMenu
      }

      // MARK: Internal

      var bundleIdentifier: String = ""
      var minimumVersion: String = ""
      var maximumVersion: String = ""
      var forcePopupCompositionBuffer = false
      var retainMarkedTextOnIntermediateCommit = false
      var disableSegmentedThickUnderline = false
      var useASCIIUnderscorePlaceholder = false
      var disableCandidateContextMenu = false

      func makeRule(bundleIdentifier overrideBundleID: String? = nil) -> ClientTraitRule {
        ClientTraitRule(
          bundleIdentifier: overrideBundleID ?? bundleIdentifier
            .trimmingCharacters(in: .whitespacesAndNewlines),
          minimumVersion: ClientManagerSupport.normalizedOptionalVersion(minimumVersion),
          maximumVersion: ClientManagerSupport.normalizedOptionalVersion(maximumVersion),
          traits: ClientTraits(
            retainMarkedTextOnIntermediateCommit: retainMarkedTextOnIntermediateCommit,
            forcePopupCompositionBuffer: forcePopupCompositionBuffer,
            disableSegmentedThickUnderline: disableSegmentedThickUnderline,
            useASCIIUnderscorePlaceholder: useASCIIUnderscorePlaceholder,
            disableCandidateContextMenu: disableCandidateContextMenu
          )
        )
      }
    }

    // MARK: Private

    @State
    private var rules: [ClientTraitRule] = []
    @State
    private var selectedIndex: Int?
    @State
    private var editorIndex: Int?
    @State
    private var editorDraft = ClientRuleDraft()
    @State
    private var isShowingEditor = false
    @State
    private var isShowingBuiltInRules = false
    @State
    private var isShowingAppPicker = false
    @State
    private var isShowingInvalidBundleAlert = false
    @State
    private var pendingAppIdentifiers: [String] = []
    @State
    private var invalidBundleAlertPath: String?
    @State
    private var clipboardImportErrorMessage: String?

    nonisolated private static func parseFileURL(from item: NSSecureCoding?) -> URL? {
      if let data = item as? Data {
        return URL(dataRepresentation: data, relativeTo: nil)
      }
      if let url = item as? URL {
        return url
      }
      if let url = item as? NSURL {
        return url as URL
      }
      if let string = item as? String {
        return URL(string: string)
      }
      return nil
    }

    private func reloadList() {
      rules = ClientManagerSupport.loadRules()
      selectedIndex = nil
    }

    private func beginEditingRule(at index: Int) {
      guard rules.indices.contains(index) else { return }
      selectedIndex = index
      editorIndex = index
      editorDraft = .init(rule: rules[index])
      isShowingEditor = true
    }

    private func persist(_ newRules: [ClientTraitRule]) {
      ClientManagerSupport.saveRules(newRules)
      reloadList()
    }

    private func removeSelectedClient() {
      guard let selectedIndex else { return }
      removeRule(at: selectedIndex)
    }

    private func removeRule(at index: Int) {
      guard rules.indices.contains(index) else { return }
      var newRules = rules
      newRules.remove(at: index)
      persist(newRules)
    }

    private func importRulesFromClipboard() {
      switch ClientManagerSupport.importRulesFromClipboard() {
      case let .success(imported):
        persist(imported)
      case let .failure(error):
        clipboardImportErrorMessage = error.localizedMessage
      }
    }

    private func applyPickedApps(forcePCB: Bool) {
      let identifiers = pendingAppIdentifiers
      pendingAppIdentifiers.removeAll()
      var newRules = rules
      for identifier in identifiers {
        let rule = ClientManagerSupport.defaultRule(
          for: identifier, forcePCB: forcePCB
        )
        newRules = ClientManagerSupport.upserting(rule, into: newRules, replacingIndex: nil)
      }
      persist(newRules)
    }

    private func commitEditorRules(_ newRules: [ClientTraitRule]) {
      if let editorIndex, rules.indices.contains(editorIndex) {
        var updated = rules
        updated[editorIndex] = newRules[0]
        persist(updated)
      } else {
        var updated = rules
        updated.append(contentsOf: newRules)
        persist(updated)
      }
      isShowingEditor = false
    }

    private func handleClientDrop(providers: [NSItemProvider]) -> Bool {
      let acceptableProviders = providers.filter {
        $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
      }
      guard !acceptableProviders.isEmpty else { return false }
      acceptableProviders.forEach { provider in
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) {
          item, _ in
          guard let droppedURL = Self.parseFileURL(from: item),
                let bundle = Bundle(url: droppedURL),
                let identifier = bundle.bundleIdentifier else { return }
          DispatchQueue.main.async {
            var newRules = ClientManagerSupport.loadRules()
            newRules.append(ClientManagerSupport.defaultRule(for: identifier, forcePCB: true))
            ClientManagerSupport.saveRules(newRules)
            reloadList()
          }
        }
      }
      return true
    }
  }

  // MARK: - ClientRuleEditorSheet

  @available(macOS 14, *)
  private struct ClientRuleEditorSheet: View {
    // MARK: Lifecycle

    @Environment(\.dismiss)
    private var dismiss

    // MARK: Internal

    @Binding
    var draft: VwrSettingsPaneClients.ClientRuleDraft
    let isEditing: Bool
    let onCommit: ([ClientTraitRule]) -> ()

    var body: some View {
      VStack(alignment: .leading, spacing: 12) {
        Text(
          (
            isEditing
              ? "i18n:ClientManager.EditClient"
              : "i18n:ClientManager.AddClient"
          ).i18n
        )
        .font(.headline)

        fieldRow("i18n:ClientManager.BundleIdentifier") {
          if isEditing {
            Text(draft.bundleIdentifier)
              .fontWidth(.condensed)
              .frame(maxWidth: .infinity, alignment: .leading)
          } else {
            TextEditor(text: $draft.bundleIdentifier)
              .font(.body)
              .fontWidth(.condensed)
              .frame(height: 60)
              .border(Color.secondary.opacity(0.3))
          }
        }
        fieldRow("i18n:ClientManager.MinimumVersion") {
          TextField("", text: $draft.minimumVersion)
            .textFieldStyle(.roundedBorder)
        }
        fieldRow("i18n:ClientManager.MaximumVersion") {
          TextField("", text: $draft.maximumVersion)
            .textFieldStyle(.roundedBorder)
        }
        Text("i18n:ClientManager.VersionOptionalHint".i18n)
          .font(.caption)
          .foregroundStyle(.secondary)

        GroupBox {
          VStack(alignment: .leading, spacing: 6) {
            Text("i18n:ClientManager.Traits".i18n)
              .font(.caption.weight(.semibold))
            Toggle(
              "i18n:ClientManager.Trait.ForcePCB".i18n,
              isOn: $draft.forcePopupCompositionBuffer
            )
            Toggle(
              "i18n:ClientManager.Trait.RetainMarkedTextOnIntermediateCommit".i18n,
              isOn: $draft.retainMarkedTextOnIntermediateCommit
            )
            Toggle(
              "i18n:ClientManager.Trait.DisableSegmentedThickUnderline".i18n,
              isOn: $draft.disableSegmentedThickUnderline
            )
            Toggle(
              "i18n:ClientManager.Trait.UseASCIIUnderscorePlaceholder".i18n,
              isOn: $draft.useASCIIUnderscorePlaceholder
            )
            Toggle(
              "i18n:ClientManager.Trait.DisableCandidateContextMenu".i18n,
              isOn: $draft.disableCandidateContextMenu
            )
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }

        if let errorMessage {
          Text(errorMessage)
            .font(.caption)
            .foregroundStyle(.red)
        }

        HStack {
          Spacer()
          Button("i18n:Common.Cancel".i18n, role: .cancel) { dismiss() }
            .keyboardShortcut(.cancelAction)
          Button("i18n:Common.OK".i18n) {
            if let built = builtRules() {
              onCommit(built)
              dismiss()
            }
          }
          .keyboardShortcut(.defaultAction)
          .disabled(draft.bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }
      .padding()
      .frame(minWidth: 520)
    }

    // MARK: Private

    @State
    private var errorMessage: String?

    private func fieldRow(
      _ label: String, @ViewBuilder content: () -> some View
    )
      -> some View {
      HStack(alignment: .top) {
        Text(label.i18n)
          .frame(width: 150, alignment: .leading)
        content()
      }
    }

    private func builtRules() -> [ClientTraitRule]? {
      let identifiers: [String]
      if isEditing {
        identifiers = [draft.bundleIdentifier]
      } else {
        identifiers = draft.bundleIdentifier
          .components(separatedBy: .newlines)
          .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
          .filter { !$0.isEmpty }
      }
      guard !identifiers.isEmpty else {
        errorMessage = "i18n:ClientManager.Error.EmptyBundleIdentifier".i18n
        return nil
      }
      var result: [ClientTraitRule] = []
      for identifier in identifiers {
        let rule = draft.makeRule(bundleIdentifier: identifier)
        if let error = rule.validationError {
          errorMessage = ClientManagerSupport.localizedValidationMessage(for: error)
          return nil
        }
        result.append(rule)
      }
      return result
    }
  }

  // MARK: - BuiltInRulesSheet

  @available(macOS 14, *)
  private struct BuiltInRulesSheet: View {
    // MARK: Internal

    var body: some View {
      VStack(alignment: .leading, spacing: 12) {
        Text("i18n:ClientManager.BuiltInRules".i18n)
          .font(.headline)
        Table(ClientManagerSupport.builtInEntries()) {
          TableColumn("") { entry in
            Toggle("", isOn: binding(for: entry))
              .labelsHidden()
              .toggleStyle(.switch)
              .controlSize(.small)
              .accessibilityLabel(Text(entry.id))
              .builtInRuleContextMenu(for: entry, alignment: .center)
          }
          .width(min: 40, ideal: 44, max: 44)
          TableColumn("i18n:ClientManager.BuiltInRules.Column.RuleID".i18n) { entry in
            VStack(alignment: .leading, spacing: 1) {
              Text(entry.id)
                .font(.caption)
                .fontWidth(.condensed)
              Text(entry.match.bundleIdentifier)
                .font(.caption2)
                .fontWidth(.condensed)
                .foregroundStyle(.secondary)
            }
            .opacity(isEnabled(entry) ? 1 : 0.55)
            .builtInRuleContextMenu(for: entry)
          }
          .width(min: 180, ideal: 220, max: 340)
          TableColumn("i18n:ClientManager.BuiltInRules.Column.Range".i18n) { entry in
            Text(ClientManagerSupport.versionRangeSummary(for: entry.match))
              .foregroundStyle(.secondary)
              .opacity(isEnabled(entry) ? 1 : 0.55)
              .builtInRuleContextMenu(for: entry)
          }
          .width(min: 72, ideal: 80, max: 140)
          TableColumn("i18n:ClientManager.Traits".i18n) { entry in
            Text(ClientManagerSupport.traitsSummary(for: entry.traits))
              .foregroundStyle(.secondary)
              .opacity(isEnabled(entry) ? 1 : 0.55)
              .builtInRuleContextMenu(for: entry)
          }
        }
        .frame(height: 160)
        Text("i18n:ClientManager.BuiltInRules.Description".i18n)
          .font(.caption)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
        HStack {
          Spacer()
          Button("i18n:Common.Close".i18n) { dismiss() }
            .keyboardShortcut(.cancelAction)
        }
      }
      .padding(20)
      .frame(width: 840)
      .onAppear {
        disabledBuiltInRuleIDs = ClientManagerSupport.disabledBuiltInRuleIDs()
      }
    }

    // MARK: Private

    @Environment(\.dismiss)
    private var dismiss

    @State
    private var disabledBuiltInRuleIDs: Set<String> = []

    private func isEnabled(_ entry: ClientCompatibilityEntry) -> Bool {
      !disabledBuiltInRuleIDs.contains(entry.id)
    }

    private func binding(for entry: ClientCompatibilityEntry) -> Binding<Bool> {
      Binding(
        get: { !disabledBuiltInRuleIDs.contains(entry.id) },
        set: { newValue in
          ClientManagerSupport.setBuiltInRule(entry.id, enabled: newValue)
          disabledBuiltInRuleIDs = ClientManagerSupport.disabledBuiltInRuleIDs()
        }
      )
    }
  }

  @available(macOS 14, *)
  extension View {
    fileprivate func builtInRuleContextMenu(
      for entry: ClientCompatibilityEntry,
      alignment: Alignment = .leading
    )
      -> some View {
      frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
        .contentShape(Rectangle())
        .contextMenu {
          Button("i18n:ClientManager.CopyBundleID".i18n) {
            ClientManagerSupport.copyStringToClipboard(entry.match.bundleIdentifier)
          }
        }
    }
  }

  // MARK: - VwrSettingsPaneClients_Previews

  @available(macOS 14, *)
  struct VwrSettingsPaneClients_Previews: PreviewProvider {
    static var previews: some View {
      VwrSettingsPaneClients()
    }
  }

#endif
