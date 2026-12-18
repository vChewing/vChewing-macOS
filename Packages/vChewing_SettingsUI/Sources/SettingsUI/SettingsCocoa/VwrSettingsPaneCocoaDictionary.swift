// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit
import UniformTypeIdentifiers

// MARK: - SettingsPanesCocoa.Dictionary

extension SettingsPanesCocoa {
  public final class Dictionary: NSViewController {
    // MARK: Public

    override public func loadView() {
      prepareUserDictionaryFolderPathControl(pctUserDictionaryFolder)
      RerankSettingsSupport.adoptDefaultImportedManifestIfNeeded()
      lblRerankerStatus.isEditable = false
      lblRerankerStatus.isBordered = false
      lblRerankerStatus.drawsBackground = false
      lblRerankerStatus.cell?.wraps = true
      lblRerankerStatus.cell?.isScrollable = false
      if #available(macOS 10.10, *) {
        lblRerankerStatus.lineBreakMode = .byWordWrapping
      }
      lblRerankerStatus.font = NSFont(name: "Arial Narrow", size: NSFont.smallSystemFontSize)
        ?? NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
      if #available(macOS 10.10, *) {
        lblRerankerStatus.textColor = .secondaryLabelColor
      } else {
        lblRerankerStatus.textColor = .gray
      }
      lblRerankerStatus.preferredMaxLayoutWidth = contentWidth
      stackRerankerDisabledClients.orientation = .vertical
      stackRerankerDisabledClients.alignment = .leading
      stackRerankerDisabledClients.spacing = 4
      view = body ?? .init()
      (view as? NSStackView)?.alignment = .centerX
      _ = view.makeSimpleConstraint(.width, relation: .equal, value: windowWidth)
      prepareUserDictionaryFolderPathControl(pctUserDictionaryFolder) // 需要這第二次。
      updateRerankerControls()
    }

    // MARK: Internal

    let pctUserDictionaryFolder: NSPathControl = .init()
    let lblRerankerStatus: NSTextField = .init()
    let stackRerankerDisabledClients: NSStackView = .init()
    let dragRetrieverKimo: AKFileDragRetrieverButton = .init()
    lazy var btnRerankerManifest: AKFileDragRetrieverButton = {
      let button = AKFileDragRetrieverButton(
        "i18n:settings.externalReranker.manifest.import",
        target: self,
        action: #selector(self.chooseRerankerManifest(_:))
      )
      button.allowedTypes = ["json"]
      button.allowsDirectories = true
      button.postDragHandler = { [weak self] url in
        self?.acceptRerankerManifestURL(url)
      }
      return button
    }()

    lazy var btnRerankerModel: AKFileDragRetrieverButton = {
      let button = AKFileDragRetrieverButton(
        "i18n:settings.externalReranker.model.import",
        target: self,
        action: #selector(self.chooseRerankerModel(_:))
      )
      button.allowsAnyFile = true
      button.postDragHandler = { [weak self] url in
        self?.acceptRerankerModelURL(url)
      }
      return button
    }()

    lazy var btnRerankerAddClient: AKFileDragRetrieverButton = {
      let button = AKFileDragRetrieverButton(
        "i18n:settings.externalReranker.disabledClients.add",
        target: self,
        action: #selector(self.addDisabledRerankerClients(_:))
      )
      button.allowedTypes = ["app"]
      button.allowsExecutableFiles = true
      button.postDragHandler = { [weak self] url in
        self?.addDisabledRerankerClients(from: [url])
      }
      return button
    }()

    var windowWidth: CGFloat { SettingsPanesCocoa.windowWidth }
    var contentWidth: CGFloat { SettingsPanesCocoa.contentWidth }
    var innerContentWidth: CGFloat { SettingsPanesCocoa.innerContentWidth }
    var tabContainerWidth: CGFloat { SettingsPanesCocoa.tabContainerWidth }
    var contentHalfWidth: CGFloat { SettingsPanesCocoa.contentHalfWidth }
    var body: NSView? {
      NSStackView.build(.vertical, insets: .new(all: 14)) {
        NSStackView.buildSection(width: contentWidth) {
          UserDef.kUserDataFolderSpecified
            .renderCocoa(
              fixWidth: contentWidth,
              prefUITab: .tabDictionary
            ) { renderable in
              renderable.currentControl = self.pctUserDictionaryFolder
              renderable.mainViewOverride = self.pathControlMainView
            }
          NSStackView.build(.vertical) {
            UserDef.kShouldAutoReloadUserDataFiles.renderCocoa(
              fixWidth: contentWidth,
              prefUITab: .tabDictionary
            ) { renderable in
              renderable.currentControl?.target = self
              renderable.currentControl?.action = #selector(self.lxmgrInitUserLMsWhenShould(_:))
            }
            "i18n:InfoMessage.SecurityConcernsNoShellScript".i18n
              .makeNSLabel(descriptive: true, fixWidth: contentWidth)
          }
        }?.boxed()
        NSStackView.buildSection(width: contentWidth) {
          UserDef.kEnforceETenDOSCandidateSequence
            .renderCocoa(
              fixWidth: contentWidth,
              prefUITab: .tabDictionary
            ) { renderable in
              renderable.currentControl?.target = self
              renderable.currentControl?.action = #selector(self.lxmgrSyncLMPrefs(_:))
            }
          UserDef.kUseAftermarketCoreLexicon
            .renderCocoa(
              fixWidth: contentWidth,
              prefUITab: .tabDictionary
            ) { renderable in
              renderable.currentControl?.target = self
              renderable.currentControl?.action = #selector(self.lxmgrReloadAftermarketCoreLexicon(_:))
            }
          UserDef.kFilterNonCNSReadingsForCHTInput
            .renderCocoa(
              fixWidth: contentWidth,
              prefUITab: .tabDictionary
            ) { renderable in
              renderable.currentControl?.target = self
              renderable.currentControl?.action = #selector(self.lxmgrSyncLMPrefs(_:))
            }
          UserDef.kFilterFactoryKanjisOfNonCurrentInputMode
            .renderCocoa(
              fixWidth: contentWidth,
              prefUITab: .tabDictionary
            ) { renderable in
              renderable.currentControl?.target = self
              renderable.currentControl?.action = #selector(self.lxmgrSyncLMPrefs(_:))
            }
          UserDef.kCNS11643Enabled
            .renderCocoa(
              fixWidth: contentWidth,
              prefUITab: .tabDictionary
            ) { renderable in
              renderable.currentControl?.target = self
              renderable.currentControl?.action = #selector(self.lxmgrSyncLMPrefs(_:))
            }
          UserDef.kSymbolInputEnabled
            .renderCocoa(
              fixWidth: contentWidth,
              prefUITab: .tabDictionary
            ) { renderable in
              renderable.currentControl?.target = self
              renderable.currentControl?.action = #selector(self.lxmgrSyncLMPrefs(_:))
            }
          UserDef.kReplaceSymbolMenuNodeWithUserSuppliedData.renderCocoa(
            fixWidth: contentWidth,
            prefUITab: .tabDictionary
          )
          UserDef.kPhraseReplacementEnabled
            .renderCocoa(
              fixWidth: contentWidth,
              prefUITab: .tabDictionary
            ) { renderable in
              renderable.currentControl?.target = self
              renderable.currentControl?
                .action = #selector(self.lxmgrSyncLMPrefsWithReplacementTable(_:))
            }
          UserDef.kSuppressFactoryUnigramsOfKanaSyllables.renderCocoa(
            fixWidth: contentWidth,
            prefUITab: .tabDictionary
          )
        }?.boxed()
        NSStackView.buildSection(width: contentWidth) {
          UserDef.kFetchSuggestionsFromPerceptionOverrideModel.renderCocoa(
            fixWidth: contentWidth,
            prefUITab: .tabDictionary
          )
          UserDef.kReducePOMLifetimeToNoMoreThan12Hours.renderCocoa(
            fixWidth: contentWidth,
            prefUITab: .tabDictionary
          )
        }?.boxed()
        // 載入方式與記憶體策略：與「辭典資料來源」各段分離，故自成一節。
        NSStackView.buildSection(width: contentWidth) {
          UserDef.kCoreLexiconMMAPEnabled
            .renderCocoa(
              fixWidth: contentWidth,
              prefUITab: .tabDictionary
            ) { renderable in
              renderable.currentControl?.target = self
              renderable.currentControl?.action = #selector(self.lxmgrConnectCoreDB(_:))
            }
        }?.boxed()
        self.rerankerSettingsSection
        NSStackView.buildSection(width: contentWidth) {
          NSStackView.build(.vertical) {
            NSStackView.build(.horizontal) {
              "i18n:settings.importFromKimoTxt.label".makeNSLabel(fixWidth: contentWidth)
              NSView()
              NSStackView.build(.horizontal, spacing: 4) {
                importKimoDragButton()
                AKButton(
                  "i18n:settings.importFromKimoTxt.DirectlyImport",
                  target: self,
                  action: #selector(importKeyKeyUserPhraseSQLiteDBAction(_:))
                )
              }
            }
            "i18n:settings.importFromKimoTxt.description"
              .makeNSLabel(descriptive: true, fixWidth: contentWidth)
          }
        }?.boxed()
        NSView().makeSimpleConstraint(.height, relation: .equal, value: NSFont.systemFontSize)
      }
    }

    func importKimoDragButton() -> AKFileDragRetrieverButton {
      dragRetrieverKimo.postDragHandler = { [weak self] url in
        self?.task4ImportingKeyKeyUserDict(url)
      }
      dragRetrieverKimo.title = "i18n:fileDragImportButton.DragFileToHere".i18n
      dragRetrieverKimo.target = self
      dragRetrieverKimo.allowedTypes = ["txt", "db"]
      dragRetrieverKimo.action = #selector(importKeyKeyUserDictionaryDataAction(_:))
      return dragRetrieverKimo
    }

    func pathControlMainView() -> NSView? {
      NSStackView.build(.horizontal) {
        self.pctUserDictionaryFolder
        AKButton(
          verbatim: "...",
          target: self,
          action: #selector(chooseUserDataFolderToSpecify(_:))
        )
        AKButton(verbatim: "↻", target: self, action: #selector(resetSpecifiedUserDataFolder(_:)))
      }
    }

    func prepareUserDictionaryFolderPathControl(_ pathCtl: NSPathControl) {
      pathCtl.delegate = self
      if let cell = pathCtl.cell as? NSPathCell {
        cell.lineBreakMode = .byTruncatingTail
        cell.truncatesLastVisibleLine = true
      }
      pathCtl.allowsExpansionToolTips = true
      pathCtl.translatesAutoresizingMaskIntoConstraints = false
      pathCtl.font = NSFont(name: "Arial Narrow", size: NSFont.smallSystemFontSize)
        ?? NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
      pathCtl.cell?.controlSize = .small
      pathCtl.backgroundColor = .controlBackgroundColor
      pathCtl.target = self
      pathCtl.doubleAction = #selector(pathControlDoubleAction(_:))
      pathCtl.setContentHuggingPriority(.defaultLow, for: .horizontal)
      pathCtl.setContentHuggingPriority(.defaultHigh, for: .vertical)
      pathCtl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
      _ = pathCtl.makeSimpleConstraint(.height, relation: .equal, value: NSFont.smallSystemFontSize * 2)
      // 寬度若由 windowWidth 反推（=contentWidth−80），會比「兩按鈕＋間距」實耗（≥84）少 4pt 而觸發衝突；改以 contentWidth 為底並留緩衝。
      _ = pathCtl.makeSimpleConstraint(.width, relation: .equal, value: contentWidth - 90)
      pathCtl.url = URL(fileURLWithPath: SettingsUIHost.shared.dataFolderPath(false))
      pathCtl.toolTip = "i18n:ClientManager.DragTargetInstruction".i18n
    }

    func updateRerankerControls() {
      let manifestPath = RerankSettingsSupport.displayedManifestPath(
        PrefMgr.shared.externalRerankerManifestPath
      )
      lblRerankerStatus.stringValue = RerankSettingsSupport.manifestValidationMessage(
        for: manifestPath
      )
      rebuildRerankerDisabledClientRows()
    }

    func rebuildRerankerDisabledClientRows() {
      stackRerankerDisabledClients.views.forEach {
        $0.removeFromSuperview()
      }
      for client in PrefMgr.shared.externalRerankerDisabledClients {
        let label = client.makeNSLabel(fixWidth: contentWidth - 40)
        let removeButton = AKButton(
          verbatim: "−",
          target: self,
          action: #selector(removeDisabledRerankerClient(_:))
        )
        removeButton.identifier = NSUserInterfaceItemIdentifier(client)
        let row = NSStackView.build(.horizontal) {
          label
          NSView()
          removeButton
        } ?? NSStackView()
        stackRerankerDisabledClients.addView(row, in: .top)
      }
    }

    @IBAction
    func rerankerPreferenceDidChange(_: NSControl) {
      RerankSettingsSupport.rerankerPreferenceDidChange()
      updateRerankerControls()
    }

    @IBAction
    func chooseRerankerManifest(_: Any) {
      // macOS 10.12 與更早版本（ComDlg32 不可用）：不開面板，改由按鈕接受拖曳。
      guard #available(macOS 10.13, *) else {
        SettingsPanesCocoa.warnAboutComDlg32Inavailability()
        return
      }
      let panel = NSOpenPanel()
      panel.title = "i18n:settings.externalReranker.manifest.choose".i18n
      panel.showsResizeIndicator = true
      panel.showsHiddenFiles = true
      panel.canChooseFiles = true
      panel.canChooseDirectories = true
      panel.allowsMultipleSelection = false
      if #available(macOS 11, *) {
        panel.allowedContentTypes = [.json]
      } else {
        panel.allowedFileTypes = ["json"]
      }
      panel.beginSheetModal(at: CtlSettingsCocoa.shared?.window) { [weak self] result in
        guard result == NSApplication.ModalResponse.OK, let url = panel.url else { return }
        self?.acceptRerankerManifestURL(url)
      }
    }

    @IBAction
    func chooseRerankerModel(_: Any) {
      // macOS 10.12 與更早版本（ComDlg32 不可用）：不開面板，改由按鈕接受拖曳。
      guard #available(macOS 10.13, *) else {
        SettingsPanesCocoa.warnAboutComDlg32Inavailability()
        return
      }
      let panel = NSOpenPanel()
      panel.title = "i18n:settings.externalReranker.model.choose".i18n
      panel.showsResizeIndicator = true
      panel.showsHiddenFiles = true
      panel.canChooseFiles = true
      panel.canChooseDirectories = false
      panel.allowsMultipleSelection = false
      panel.beginSheetModal(at: CtlSettingsCocoa.shared?.window) { [weak self] result in
        guard result == NSApplication.ModalResponse.OK, let url = panel.url else { return }
        self?.acceptRerankerModelURL(url)
      }
    }

    @IBAction
    func addDisabledRerankerClients(_: Any) {
      // macOS 10.12 與更早版本（ComDlg32 不可用）：不開面板，改由按鈕接受拖曳。
      guard #available(macOS 10.13, *) else {
        SettingsPanesCocoa.warnAboutComDlg32Inavailability()
        return
      }
      let panel = NSOpenPanel()
      panel.title = "i18n:settings.externalReranker.disabledClients.add".i18n
      panel.showsResizeIndicator = true
      panel.showsHiddenFiles = true
      panel.canChooseFiles = true
      panel.canChooseDirectories = false
      panel.allowsMultipleSelection = true
      if #available(macOS 11, *) {
        panel.allowedContentTypes = [.applicationBundle, .unixExecutable]
      }
      // Before macOS 11 there is no UTType for an arbitrary executable. Leave
      // the panel unfiltered and let addingDisabledClients validate the bundle ID.
      panel.beginSheetModal(at: CtlSettingsCocoa.shared?.window) { [weak self] result in
        guard result == NSApplication.ModalResponse.OK else { return }
        self?.addDisabledRerankerClients(from: panel.urls)
      }
    }

    @IBAction
    func removeDisabledRerankerClient(_ sender: NSButton) {
      guard let identifier = sender.identifier?.rawValue else { return }
      PrefMgr.shared.externalRerankerDisabledClients =
        PrefMgr.shared.externalRerankerDisabledClients.filter { $0 != identifier }
      updateRerankerControls()
    }

    @IBAction
    func resetExternalRerankerSettings(_: Any) {
      RerankSettingsSupport.resetExternalRerankerPreferences()
      updateRerankerControls()
    }

    @IBAction
    func lxmgrInitUserLMsWhenShould(_: NSControl) {
      if PrefMgr.shared.shouldAutoReloadUserDataFiles {
        SettingsUIHost.shared.initUserLexicons()
      }
    }

    @IBAction
    func lxmgrConnectCoreDB(_: NSControl) {
      SettingsUIHost.shared.connectCoreDB()
    }

    @IBAction
    func lxmgrReloadAftermarketCoreLexicon(_: NSControl) {
      SettingsUIHost.shared.reloadAftermarketCoreLexicon()
    }

    @IBAction
    func lxmgrSyncLMPrefs(_: NSControl) {
      SettingsUIHost.shared.syncLMPrefs()
    }

    @IBAction
    func lxmgrSyncLMPrefsWithReplacementTable(_: NSControl) {
      SettingsUIHost.shared.syncLMPrefs()
      if PrefMgr.shared.phraseReplacementEnabled {
        SettingsUIHost.shared.loadUserPhraseReplacement()
      }
    }

    @IBAction
    func importKeyKeyUserPhraseSQLiteDBAction(_: NSButton) {
      task4ImportingKeyKeyUserDict()
    }

    @IBAction
    func importKeyKeyUserDictionaryDataAction(_: NSButton) {
      guard #available(macOS 10.13, *) else {
        SettingsPanesCocoa.warnAboutComDlg32Inavailability()
        return
      }
      let dlgOpenFile = NSOpenPanel()
      dlgOpenFile.title = "i18n:settings.importFromKimoTxt.label".i18n + ":"
      dlgOpenFile.showsResizeIndicator = true
      dlgOpenFile.showsHiddenFiles = true
      dlgOpenFile.canChooseFiles = true
      dlgOpenFile.allowsMultipleSelection = false
      dlgOpenFile.canChooseDirectories = false
      let allowedExtensions: [String] = ["txt", "db"]
      if #unavailable(macOS 11) {
        dlgOpenFile.allowedFileTypes = allowedExtensions
      } else {
        dlgOpenFile.allowedContentTypes = allowedExtensions.compactMap {
          .init(filenameExtension: $0)
        }
      }

      let window = CtlSettingsCocoa.shared?.window
      dlgOpenFile.beginSheetModal(at: window) { [weak self] result in
        if result == NSApplication.ModalResponse.OK {
          guard let url = dlgOpenFile.url else { return }
          self?.task4ImportingKeyKeyUserDict(url)
        }
      }
    }

    // MARK: Private

    private var rerankerSettingsSection: NSView? {
      if #unavailable(macOS 12.0) { return nil }
      return NSStackView.buildSection(width: contentWidth) {
        UserDef.kUseExternalReranker.renderCocoa(
          fixWidth: contentWidth,
          prefUITab: .tabDictionary
        ) { renderable in
          renderable.currentControl?.target = self
          renderable.currentControl?.action = #selector(self.rerankerPreferenceDidChange(_:))
        }
        NSStackView.build(.horizontal) {
          self.btnRerankerManifest
          self.btnRerankerModel
        }
        "i18n:settings.externalReranker.import.hint"
          .makeNSLabel(descriptive: true, fixWidth: contentWidth)
        self.lblRerankerStatus
        NSStackView.build(.vertical) {
          "i18n:UserDef.kExternalRerankerDisabledClients.description"
            .makeNSLabel(descriptive: true, fixWidth: contentWidth)
          self.stackRerankerDisabledClients
        }
        NSStackView.build(.horizontal, spacing: 4) {
          self.btnRerankerAddClient
          AKButton(
            "i18n:settings.externalReranker.reset",
            target: self,
            action: #selector(self.resetExternalRerankerSettings(_:))
          )
        }
      }?.boxed()
    }

    private func acceptRerankerManifestURL(_ url: URL) {
      do {
        let manifestURL = try RerankSettingsSupport.importManifest(from: url)
        acceptRerankerManifest(manifestURL)
        if #available(macOS 10.13, *) {
          chooseRerankerModel(url)
        }
      } catch {
        presentRerankerImportError(error)
      }
    }

    private func acceptRerankerModelURL(_ url: URL) {
      do {
        let manifestURL = try RerankSettingsSupport.importModel(from: url)
        acceptRerankerManifest(manifestURL)
      } catch {
        presentRerankerImportError(error)
      }
    }

    private func acceptRerankerManifest(_ manifestURL: URL) {
      PrefMgr.shared.externalRerankerManifestPath = manifestURL.path
      RerankSettingsSupport.manifestPathDidChange(manifestURL.path)
      updateRerankerControls()
    }

    private func presentRerankerImportError(_ error: Error) {
      IMEApp.buzz()
      CtlSettingsCocoa.shared?.window.callAlert(
        title: "i18n:settings.externalReranker.importError.title".i18n,
        text: error.localizedDescription
      )
    }

    private func addDisabledRerankerClients(from urls: [URL]) {
      PrefMgr.shared.externalRerankerDisabledClients = RerankSettingsSupport.addingDisabledClients(
        from: urls,
        to: PrefMgr.shared.externalRerankerDisabledClients
      )
      updateRerankerControls()
    }

    private func task4ImportingKeyKeyUserDict(_ url: URL? = nil) {
      do {
        let countResult = try SettingsUIHost.shared.importYahooKeyKeyUserDictionary(url)
        let allImported = countResult.importedCount == countResult.totalFound
        let postOpsNotice: String? = allImported
          ? nil
          : "i18n:settings.importFromKimoTxt.postOpsNotice".i18n
        CtlSettingsCocoa.shared?.window.callAlert(
          title: String(
            format: "i18n:settings.importFromKimoTxt.finishedCount:%@%@".i18n,
            countResult.totalFound.description,
            countResult.importedCount.description
          ),
          text: postOpsNotice
        )
      } catch {
        let error = NSAlert(error: error)
        error.beginSheetModal(at: CtlSettingsCocoa.shared?.window)
      }
    }
  }
}

// MARK: - SettingsPanesCocoa.Dictionary + NSPathControlDelegate

extension SettingsPanesCocoa.Dictionary: NSPathControlDelegate {
  public func pathControl(_ pathControl: NSPathControl, acceptDrop info: NSDraggingInfo) -> Bool {
    let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self])
    guard let droppedURL = urls?.first as? URL else { return false }
    guard pathControl === pctUserDictionaryFolder else { return false }
    let url = SettingsUIHost.shared.resolveUserSpecifiedURL(droppedURL)
    let bolPreviousFolderValidity = SettingsUIHost.shared.checkIfSpecifiedUserDataFolderValid(
      PrefMgr.shared.userDataFolderSpecified.expandingTildeInPath
    )
    var newPath = url.path
    newPath.ensureTrailingSlash()
    if SettingsUIHost.shared.checkIfSpecifiedUserDataFolderValid(newPath) {
      let oldPath = SettingsUIHost.shared.dataFolderPath(false)
      PrefMgr.shared.userDataFolderSpecified = newPath
      BookmarkManager.shared.saveBookmark(for: url)
      SettingsUIHost.shared.updateDirectoryMonitorPath()
      pathControl.url = url
      maybePromptToMergeUserData(oldPath: oldPath)
      return true
    }
    // On Error:
    IMEApp.buzz()
    if !bolPreviousFolderValidity {
      SettingsUIHost.shared.resetSpecifiedUserDataFolder()
      pathControl.url = URL(fileURLWithPath: SettingsUIHost.shared.dataFolderPath(true))
    }
    return false
  }

  @IBAction
  func resetSpecifiedUserDataFolder(_: Any) {
    let oldPath = SettingsUIHost.shared.dataFolderPath(false)
    SettingsUIHost.shared.resetSpecifiedUserDataFolder()
    pctUserDictionaryFolder.url = URL(fileURLWithPath: SettingsUIHost.shared.dataFolderPath(true))
    SettingsUIHost.shared.updateDirectoryMonitorPath()
    maybePromptToMergeUserData(oldPath: oldPath)
  }

  @IBAction
  func pathControlDoubleAction(_ sender: NSPathControl) {
    guard let url = sender.url else { return }
    NSWorkspace.shared.activateFileViewerSelecting([url])
  }

  @IBAction
  func chooseUserDataFolderToSpecify(_: Any) {
    if NSEvent.keyModifierFlags == .option, let url = pctUserDictionaryFolder.url {
      NSWorkspace.shared.activateFileViewerSelecting([url])
      return
    }
    guard #available(macOS 10.13, *) else {
      SettingsPanesCocoa.warnAboutComDlg32Inavailability()
      return
    }
    let dlgOpenPath = NSOpenPanel()
    dlgOpenPath.title = "i18n:Settings.ChooseUserDataFolder".i18n
    dlgOpenPath.showsResizeIndicator = true
    dlgOpenPath.showsHiddenFiles = true
    dlgOpenPath.canChooseFiles = false
    dlgOpenPath.canChooseDirectories = true
    dlgOpenPath.allowsMultipleSelection = false

    let bolPreviousFolderValidity = SettingsUIHost.shared.checkIfSpecifiedUserDataFolderValid(
      PrefMgr.shared.userDataFolderSpecified.expandingTildeInPath
    )
    let window = CtlSettingsCocoa.shared?.window
    dlgOpenPath.beginSheetModal(at: window) { [weak self] result in
      if result == NSApplication.ModalResponse.OK {
        guard let selectedURL = dlgOpenPath.url else { return }
        let url = SettingsUIHost.shared.resolveUserSpecifiedURL(selectedURL)
        // CommonDialog 讀入的路徑沒有結尾斜槓，這會導致檔案目錄合規性判定失準。
        // 所以要手動補回來。
        var newPath = url.path
        newPath.ensureTrailingSlash()
        if SettingsUIHost.shared.checkIfSpecifiedUserDataFolderValid(newPath) {
          let oldPath = SettingsUIHost.shared.dataFolderPath(false)
          PrefMgr.shared.userDataFolderSpecified = newPath
          BookmarkManager.shared.saveBookmark(for: url)
          SettingsUIHost.shared.updateDirectoryMonitorPath()
          self?.pctUserDictionaryFolder.url = url
          self?.maybePromptToMergeUserData(oldPath: oldPath)
        } else {
          IMEApp.buzz()
          if !bolPreviousFolderValidity {
            SettingsUIHost.shared.resetSpecifiedUserDataFolder()
            self?.pctUserDictionaryFolder
              .url = URL(fileURLWithPath: SettingsUIHost.shared.dataFolderPath(true))
          }
          return
        }
      } else {
        if !bolPreviousFolderValidity {
          SettingsUIHost.shared.resetSpecifiedUserDataFolder()
          self?.pctUserDictionaryFolder
            .url = URL(fileURLWithPath: SettingsUIHost.shared.dataFolderPath(true))
        }
        return
      }
    }
  }

  // MARK: - Merge prompt

  /// 在目錄變更後提示使用者是否合併舊目錄資料至新目錄。
  /// 以 sheet 形式吸附在設定視窗上。
  private func maybePromptToMergeUserData(oldPath: String) {
    let newPath = SettingsUIHost.shared.dataFolderPath(false)
    guard oldPath != newPath,
          FileManager.default.fileExists(atPath: oldPath) else { return }
    // 先確保新目錄的 template 檔案已存在，避免 migrateUserDataFrom 因檔案缺失而靜默跳過。
    for mode in Shared.InputMode.validCases {
      _ = SettingsUIHost.shared.chkUserLMFilesExist(mode)
    }
    let alert = NSAlert()
    alert.messageText = "i18n:settings.dictionary.mergeUserDataToNewTarget.prompt.title".i18n
    alert.informativeText = "i18n:settings.dictionary.mergeUserDataToNewTarget.prompt.body".i18n
    alert.addButton(withTitle: "i18n:settings.dictionary.mergeUserDataToNewTarget.button.merge".i18n)
    alert.addButton(withTitle: "i18n:settings.dictionary.mergeUserDataToNewTarget.button.skip".i18n)
    alert.beginSheetModal(at: CtlSettingsCocoa.shared?.window) { response in
      guard response == .alertFirstButtonReturn else { return }
      let count = SettingsUIHost.shared.migrateUserDataFrom(oldPath, newPath)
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
  }
}

// MARK: - Preview

// `#Preview` 是 SwiftUI 的巨集，展開需要 6.2 以上的巨集外掛（`@available` 擋不住展開）；
// 5.10 側編不到它，故整段圈進 compiler condition。
#if compiler(>=6.2)
  @available(macOS 14.0, *)
  #Preview(traits: .fixedLayout(width: 600, height: 768)) {
    SettingsPanesCocoa.Dictionary()
  }
#endif
