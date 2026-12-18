// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

// 本檔為 SwiftUI 專屬，legacy 倉庫（＝本倉的「子集 ＋ Swift 5.10 Dialect」，砍掉了 SwiftUI）無對位模組可繼承；
// 依「SwiftUI 之任何內容不得裸露於 5.10 可編的路徑上」整段圈進 compiler condition，<6.2 分支不提供替代實作。
#if compiler(>=6.2)

  import SwiftUI
  import UniformTypeIdentifiers

  // MARK: - VwrSettingsPaneDictionary

  @available(macOS 14, *)
  public struct VwrSettingsPaneDictionary: View {
    // MARK: Public

    public var body: some View {
      Form {
        // MARK: - User Data Folder Path Management

        Section {
          Group {
            VStack(alignment: .leading) {
              HStack(spacing: 3) {
                PathControl(pathDroppable: $userDataFolderSpecified) { pathControl in
                  pathControl.allowedTypes = ["public.folder", "public.directory"]
                  pathControl
                    .placeholderString = "i18n:ClientManager.DragTargetInstruction".i18n
                } acceptDrop: { pathControl, info in
                  let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self])
                  guard let droppedURL = urls?.first as? URL else { return false }
                  let url = SettingsUIHost.shared.resolveUserSpecifiedURL(droppedURL)
                  let bolPreviousFolderValidity = SettingsUIHost.shared.checkIfSpecifiedUserDataFolderValid(
                    PrefMgr.shared.userDataFolderSpecified.expandingTildeInPath
                  )
                  var newPath = url.path
                  newPath.ensureTrailingSlash()
                  if SettingsUIHost.shared.checkIfSpecifiedUserDataFolderValid(newPath) {
                    let oldPath = SettingsUIHost.shared.dataFolderPath(false)
                    userDataFolderSpecified = newPath
                    pathControl.url = url
                    BookmarkManager.shared.saveBookmark(for: url)
                    SettingsUIHost.shared.updateDirectoryMonitorPath()
                    maybePromptMergeInSwiftUI(oldPath: oldPath)
                    return true
                  }
                  // On Error:
                  IMEApp.buzz()
                  if !bolPreviousFolderValidity {
                    userDataFolderSpecified = fdrUserDataDefault
                    pathControl.url = URL(fileURLWithPath: fdrUserDataDefault)
                  }
                  return false
                }
                Button {
                  if NSEvent.keyModifierFlags == .option, !userDataFolderSpecified.isEmpty {
                    NSWorkspace.shared.activateFileViewerSelecting(
                      [URL(fileURLWithPath: userDataFolderSpecified)]
                    )
                    return
                  }
                  isShowingFolderImporter = true
                } label: {
                  Text("...")
                }.frame(minWidth: 25)
                Button {
                  let oldPath = SettingsUIHost.shared.dataFolderPath(false)
                  userDataFolderSpecified = fdrUserDataDefault
                  SettingsUIHost.shared.updateDirectoryMonitorPath()
                  maybePromptMergeInSwiftUI(oldPath: oldPath)
                } label: {
                  Text("↻")
                }.frame(minWidth: 25)
              }
              Text(LocalizedStringKey("i18n:UserDef.kUserDataFolderSpecified.description"))
                .settingsDescription()
            }
            VStack(alignment: .leading) {
              UserDef.kShouldAutoReloadUserDataFiles.renderUI {
                if PrefMgr.shared.shouldAutoReloadUserDataFiles {
                  SettingsUIHost.shared.initUserLexicons()
                }
              }
              Text("i18n:InfoMessage.SecurityConcernsNoShellScript".i18n)
                .settingsDescription()
            }
          }
          .fileImporter(
            isPresented: $isShowingFolderImporter,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false
          ) { result in
            let bolPreviousFolderValidity = SettingsUIHost.shared.checkIfSpecifiedUserDataFolderValid(
              userDataFolderSpecified.expandingTildeInPath
            )

            switch result {
            case let .success(urls):
              guard let selectedURL = urls.first else { return }
              let url = SettingsUIHost.shared.resolveUserSpecifiedURL(selectedURL)
              var newPath = url.path
              newPath.ensureTrailingSlash()
              if SettingsUIHost.shared.checkIfSpecifiedUserDataFolderValid(newPath) {
                let oldPath = SettingsUIHost.shared.dataFolderPath(false)
                userDataFolderSpecified = newPath
                BookmarkManager.shared.saveBookmark(for: url)
                SettingsUIHost.shared.updateDirectoryMonitorPath()
                maybePromptMergeInSwiftUI(oldPath: oldPath)
              } else {
                IMEApp.buzz()
                if !bolPreviousFolderValidity {
                  userDataFolderSpecified = fdrUserDataDefault
                }
              }
            case .failure:
              if !bolPreviousFolderValidity {
                userDataFolderSpecified = fdrUserDataDefault
              }
            }
          }
        }

        Section {
          UserDef.kEnforceETenDOSCandidateSequence.renderUI {
            SettingsUIHost.shared.syncLMPrefs()
          }
          UserDef.kUseAftermarketCoreLexicon.renderUI {
            SettingsUIHost.shared.reloadAftermarketCoreLexicon()
          }
          UserDef.kFilterNonCNSReadingsForCHTInput.renderUI {
            SettingsUIHost.shared.connectCoreDB()
          }
          UserDef.kFilterFactoryKanjisOfNonCurrentInputMode.renderUI {
            SettingsUIHost.shared.syncLMPrefs()
          }
          UserDef.kCNS11643Enabled.renderUI {
            SettingsUIHost.shared.syncLMPrefs()
          }
          UserDef.kSymbolInputEnabled.renderUI {
            SettingsUIHost.shared.syncLMPrefs()
          }
          UserDef.kReplaceSymbolMenuNodeWithUserSuppliedData.renderUI()
          UserDef.kPhraseReplacementEnabled.renderUI {
            SettingsUIHost.shared.syncLMPrefs()
            if PrefMgr.shared.phraseReplacementEnabled {
              SettingsUIHost.shared.loadUserPhraseReplacement()
            }
          }
          UserDef.kSuppressFactoryUnigramsOfKanaSyllables.renderUI()
        }

        Section {
          UserDef.kFetchSuggestionsFromPerceptionOverrideModel.renderUI()
          UserDef.kReducePOMLifetimeToNoMoreThan12Hours.renderUI()
        }

        // 載入方式與記憶體策略：與「辭典資料來源」各段分離，故自成一節。
        Section {
          UserDef.kCoreLexiconMMAPEnabled.renderUI {
            // 索引已按舊值建好，故改值後須重新載入（內建主實例與副廠實例一併）。
            SettingsUIHost.shared.connectCoreDB()
          }
        }

        Section {
          UserDef.kUseExternalReranker.renderUI {
            RerankSettingsSupport.rerankerPreferenceDidChange()
          }
          VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
              Button("i18n:settings.externalReranker.manifest.import".i18n) {
                isShowingRerankerManifestImporter = true
              }
              .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                handleRerankerDrop(providers: providers, isModel: false)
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
              Button("i18n:settings.externalReranker.model.import".i18n) {
                isShowingRerankerModelImporter = true
              }
              .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                handleRerankerDrop(providers: providers, isModel: true)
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
        }.onAppear {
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

        Section {
          VStack(alignment: .leading) {
            LabeledContent("i18n:settings.importFromKimoTxt.label") {
              Button("…") {
                isShowingFileImporter = true
              }
              .fileImporter(
                isPresented: $isShowingFileImporter,
                allowedContentTypes: ["txt", "db"].compactMap {
                  .init(filenameExtension: $0)
                },
                allowsMultipleSelection: false
              ) { result in
                keykeyImportButtonDisabled = true
                defer { keykeyImportButtonDisabled = false }

                switch result {
                case let .success(urls):
                  guard let url = urls.first else { return }
                  task4ImportingKeyKeyUserDict(url)
                case .failure:
                  break
                }
              }
              Button("i18n:settings.importFromKimoTxt.DirectlyImport") {
                task4ImportingKeyKeyUserDict()
              }
            }
            .disabled(keykeyImportButtonDisabled)
            .frame(maxWidth: .infinity)
            Text(LocalizedStringKey("i18n:settings.importFromKimoTxt.description"))
              .settingsDescription()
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
        .alert(
          "i18n:settings.dictionary.mergeUserDataToNewTarget.prompt.title".i18n,
          isPresented: $isShowingMergeAlert
        ) {
          Button("i18n:settings.dictionary.mergeUserDataToNewTarget.button.merge".i18n) {
            let newPath = SettingsUIHost.shared.dataFolderPath(false)
            let count = SettingsUIHost.shared.migrateUserDataFrom(pendingMergeOldPath, newPath)
            if count > 0 {
              SettingsUIHost.shared.initUserLexicons()
              SettingsUIHost.shared.notify(String(
                format: "i18n:settings.dictionary.mergeUserDataToNewTarget.notification.filesMerged:%d".i18n,
                count
              ))
            } else {
              SettingsUIHost.shared.notify(
                "i18n:settings.dictionary.mergeUserDataToNewTarget.notification.noFilesMigrated".i18n
              )
            }
          }
          Button("i18n:settings.dictionary.mergeUserDataToNewTarget.button.skip".i18n, role: .cancel) {}
        } message: {
          Text("i18n:settings.dictionary.mergeUserDataToNewTarget.prompt.body".i18n)
        }
    }

    // MARK: Private

    // MARK: - State Variables

    @State
    private var isShowingFolderImporter = false
    @State
    private var isShowingFileImporter = false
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

    // MARK: - Merge prompt state

    @State
    private var isShowingMergeAlert = false
    @State
    private var pendingMergeOldPath: String = ""

    // MARK: - AppStorage Variables（僅保留需經 PathControl 繫結的屬性）

    @AppStorage(wrappedValue: "", UserDef.kUserDataFolderSpecified.rawValue)
    private var userDataFolderSpecified: String
    @AppStorage(wrappedValue: "", UserDef.kExternalRerankerManifestPath.rawValue)
    private var externalRerankerManifestPath: String

    // MARK: - Main View

    @State
    private var keykeyImportButtonDisabled = false

    private var fdrUserDataDefault: String { SettingsUIHost.shared.dataFolderPath(true) }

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

    /// 檢查是否需要顯示合併提示，若是則觸發 SwiftUI alert。
    private func maybePromptMergeInSwiftUI(oldPath: String) {
      let newPath = SettingsUIHost.shared.dataFolderPath(false)
      guard oldPath != newPath,
            FileManager.default.fileExists(atPath: oldPath) else { return }
      // 先確保新目錄的 template 檔案已存在，避免 migrateUserDataFrom 因檔案缺失而靜默跳過。
      for mode in Shared.InputMode.validCases {
        _ = SettingsUIHost.shared.chkUserLMFilesExist(mode)
      }
      pendingMergeOldPath = oldPath
      isShowingMergeAlert = true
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

    private func task4ImportingKeyKeyUserDict(_ url: URL? = nil) {
      do {
        let countResult = try SettingsUIHost.shared.importYahooKeyKeyUserDictionary(url)
        let allImported = countResult.importedCount == countResult.totalFound
        importAlertTitle = String(
          format: "i18n:settings.importFromKimoTxt.finishedCount:%@%@".i18n,
          countResult.totalFound.description,
          countResult.importedCount.description
        )
        importAlertMessage = allImported
          ? nil
          : "i18n:settings.importFromKimoTxt.postOpsNotice".i18n
        isShowingImportAlert = true
      } catch {
        importAlertTitle = error.localizedDescription
        importAlertMessage = nil
        isShowingImportAlert = true
      }
    }
  }

  // MARK: - VwrSettingsPaneDictionary_Previews

  @available(macOS 14, *)
  struct VwrSettingsPaneDictionary_Previews: PreviewProvider {
    static var previews: some View {
      VwrSettingsPaneDictionary()
    }
  }

#endif
