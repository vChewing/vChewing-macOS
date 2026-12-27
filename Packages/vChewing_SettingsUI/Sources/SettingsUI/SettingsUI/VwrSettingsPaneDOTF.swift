// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

// 本檔為 SwiftUI 專屬，legacy 倉庫（＝本倉的「子集 ＋ Swift 5.10 Dialect」，砍掉了 SwiftUI）無對位模組可繼承；
// 依「SwiftUI 之任何內容不得裸露於 5.10 可編的路徑上」整段圈進 compiler condition，<6.2 分支不提供替代實作。
#if compiler(>=6.2)

  import SwiftUI
  import UniformTypeIdentifiers

  // MARK: - VwrSettingsPaneDOTF

  @available(macOS 14, *)
  public struct VwrSettingsPaneDOTF: View {
    // MARK: Lifecycle

    public init() {}

    // MARK: Public

    public var body: some View {
      Form {
        Section {
          VStack(alignment: .leading) {
            Text(
              "\u{2022} " + "i18n:settings.externalReranker.about.whatIsDOTF".i18n
                + "\n\u{2022} " + "i18n:settings.externalReranker.about.thisPage".i18n
                + "\n\u{2022} " + "i18n:settings.externalReranker.about.privacyModel".i18n
            )
            .settingsDescription()
          }
        }

        Section {
          UserDef.kUseExternalReranker.renderUI {
            RerankSettingsSupport.rerankerPreferenceDidChange()
          }
          UserDef.kExternalRerankerEffectivenessRate.renderUI()
          UserDef.kExternalRerankerChineseModeBehavior.renderUI()
        }

        Section {
          VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
              HStack(spacing: 6) {
                rerankerManifestImportButton
                rerankerModelImportButton
                rerankerOpenAppSupportButton
              }
              VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                  rerankerManifestImportButton
                  rerankerModelImportButton
                }
                rerankerOpenAppSupportButton
              }
            }
            .fileImporter(
              isPresented: $isShowingRerankerManifestImporter,
              allowedContentTypes: [.json],
              allowsMultipleSelection: false
            ) { result in
              if case let .success(urls) = result, let url = urls.first {
                importRerankerManifest(from: url)
              }
            }
            .fileImporter(
              isPresented: $isShowingRerankerModelImporter,
              allowedContentTypes: [.data],
              allowsMultipleSelection: false
            ) { result in
              if case let .success(urls) = result, let url = urls.first {
                importRerankerModel(from: url)
              }
            }
            Text(
              RerankSettingsSupport.manifestValidationMessage(
                for: RerankSettingsSupport.displayedManifestPath(externalRerankerManifestPath)
              )
            )
            .id(rerankerValidationRevision)
            .settingsDescription()
            Text("i18n:settings.externalReranker.import.hint".i18n)
              .settingsDescription()
          }
        }

        Section {
          Button("i18n:settings.externalReranker.diagnostics.open".i18n) {
            RerankSettingsSupport.showDOTFDiagnosticsPalette()
          }
        }

        Section {
          VStack(alignment: .leading, spacing: 6) {
            Text("i18n:UserDef.kExternalRerankerDisabledClients.description".i18n)
              .settingsDescription()
            ForEach(externalRerankerDisabledClients, id: \.self) { client in
              HStack {
                Text(client)
                Spacer()
                Button("i18n:settings.externalReranker.disabledClients.remove".i18n) {
                  externalRerankerDisabledClients.removeAll { $0 == client }
                  PrefMgr.shared.externalRerankerDisabledClients = externalRerankerDisabledClients
                }
              }
            }
            HStack {
              Button("i18n:settings.externalReranker.disabledClients.add".i18n) {
                isShowingRerankerClientImporter = true
              }
              .fileImporter(
                isPresented: $isShowingRerankerClientImporter,
                allowedContentTypes: [.applicationBundle, .unixExecutable],
                allowsMultipleSelection: true
              ) { result in
                if case let .success(urls) = result {
                  externalRerankerDisabledClients = RerankSettingsSupport.addingDisabledClients(
                    from: urls,
                    to: externalRerankerDisabledClients
                  )
                  PrefMgr.shared.externalRerankerDisabledClients = externalRerankerDisabledClients
                }
              }
              Button("i18n:settings.externalReranker.reset".i18n) {
                RerankSettingsSupport.resetExternalRerankerPreferences()
                externalRerankerManifestPath = ""
                externalRerankerDisabledClients = []
              }
            }
          }
        }
      }.formStyled()
        .frame(
          minWidth: CtlSettingsUI.formWidth,
          maxHeight: CtlSettingsUI.contentMaxHeight
        )
        .alert(
          importAlertTitle,
          isPresented: $isShowingImportAlert
        ) {
          Button("i18n:Common.OK".i18n, role: .cancel) {}
        } message: {
          if let msg = importAlertMessage {
            Text(msg)
          }
        }
        .onAppear {
          RerankSettingsSupport.adoptDefaultImportedManifestIfNeeded()
          if externalRerankerManifestPath.isEmpty {
            externalRerankerManifestPath = PrefMgr.shared.externalRerankerManifestPath
          }
          externalRerankerDisabledClients = PrefMgr.shared.externalRerankerDisabledClients
          rerankerValidationRevision &+= 1
        }
        .onChange(of: externalRerankerManifestPath) { newPath in
          RerankSettingsSupport.manifestPathDidChange(newPath)
        }
    }

    // MARK: Private

    @State
    private var isShowingRerankerClientImporter = false
    @State
    private var isShowingRerankerManifestImporter = false
    @State
    private var isShowingRerankerModelImporter = false
    @State
    private var rerankerValidationRevision = 0
    @State
    private var externalRerankerDisabledClients: [String] =
      UserDef.kExternalRerankerDisabledClients.dataType.defaultValue as? [String] ?? []
    @State
    private var isShowingImportAlert = false
    @State
    private var importAlertTitle: String = ""
    @State
    private var importAlertMessage: String?
    @AppStorage(wrappedValue: "", UserDef.kExternalRerankerManifestPath.rawValue)
    private var externalRerankerManifestPath: String

    private var rerankerManifestImportButton: some View {
      Button("i18n:settings.externalReranker.manifest.import".i18n) {
        isShowingRerankerManifestImporter = true
      }
      .onDrop(of: [.fileURL], isTargeted: nil) { providers in
        handleRerankerDrop(providers: providers, isModel: false)
      }
    }

    private var rerankerModelImportButton: some View {
      Button("i18n:settings.externalReranker.model.import".i18n) {
        isShowingRerankerModelImporter = true
      }
      .onDrop(of: [.fileURL], isTargeted: nil) { providers in
        handleRerankerDrop(providers: providers, isModel: true)
      }
    }

    private var rerankerOpenAppSupportButton: some View {
      Button("i18n:settings.externalReranker.openAppSupport".i18n) {
        RerankSettingsSupport.openApplicationSupportFolder()
      }
    }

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

    private func handleRerankerDrop(providers: [NSItemProvider], isModel: Bool) -> Bool {
      let acceptableProviders = providers.filter {
        $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
      }
      guard let provider = acceptableProviders.first else { return false }
      provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
        guard let droppedURL = Self.parseFileURL(from: item) else { return }
        DispatchQueue.main.async {
          if isModel {
            importRerankerModel(from: droppedURL)
          } else {
            importRerankerManifest(from: droppedURL)
          }
        }
      }
      return true
    }

    private func importRerankerManifest(from url: URL) {
      do {
        let manifestURL = try RerankSettingsSupport.importManifest(from: url)
        applyImportedRerankerManifest(manifestURL)
        DispatchQueue.main.async {
          isShowingRerankerModelImporter = true
        }
      } catch {
        presentRerankerImportError(error)
      }
    }

    private func importRerankerModel(from url: URL) {
      do {
        let manifestURL = try RerankSettingsSupport.importModel(from: url)
        applyImportedRerankerManifest(manifestURL)
      } catch {
        presentRerankerImportError(error)
      }
    }

    private func applyImportedRerankerManifest(_ manifestURL: URL) {
      PrefMgr.shared.externalRerankerManifestPath = manifestURL.path
      externalRerankerManifestPath = manifestURL.path
      RerankSettingsSupport.manifestPathDidChange(manifestURL.path)
      rerankerValidationRevision &+= 1
    }

    private func presentRerankerImportError(_ error: Error) {
      IMEApp.buzz()
      importAlertTitle = "i18n:settings.externalReranker.importError.title".i18n
      importAlertMessage = error.localizedDescription
      isShowingImportAlert = true
    }
  }

  // MARK: - VwrSettingsPaneDOTF_Previews

  @available(macOS 14, *)
  struct VwrSettingsPaneDOTF_Previews: PreviewProvider {
    static var previews: some View {
      VwrSettingsPaneDOTF()
    }
  }

#endif
