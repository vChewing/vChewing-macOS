// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit
import UniformTypeIdentifiers

// MARK: - SettingsPanesCocoa.DOTF

extension SettingsPanesCocoa {
  public final class DOTF: NSViewController {
    // MARK: Public

    override public func loadView() {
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
      updateRerankerControls()
    }

    // MARK: Internal

    let lblRerankerStatus: NSTextField = .init()
    let stackRerankerDisabledClients: NSStackView = .init()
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

    lazy var btnRerankerOpenAppSupport: AKButton = {
      AKButton(
        "i18n:settings.externalReranker.openAppSupport",
        target: self,
        action: #selector(self.openApplicationSupportFolder(_:))
      )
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
        NSStackView.buildSection(width: contentWidth, withDividers: false) {
          var strNotice = "\u{2022} "
          strNotice += "i18n:settings.externalReranker.about.whatIsDOTF".i18n
          strNotice += "\n\u{2022} "
          strNotice += "i18n:settings.externalReranker.about.thisPage".i18n
          strNotice += "\n\u{2022} "
          strNotice += "i18n:settings.externalReranker.about.privacyModel".i18n
          strNotice.makeNSLabel(descriptive: true, fixWidth: contentWidth)
        }?.boxed()
        NSStackView.buildSection(width: contentWidth) {
          UserDef.kUseExternalReranker.renderCocoa(
            fixWidth: contentWidth,
            prefUITab: .tabDOTF
          ) { renderable in
            renderable.currentControl?.target = self
            renderable.currentControl?.action = #selector(self.rerankerPreferenceDidChange(_:))
          }
          UserDef.kExternalRerankerEffectivenessRate.renderCocoa(
            fixWidth: contentWidth,
            prefUITab: .tabDOTF
          )
          UserDef.kExternalRerankerChineseModeBehavior.renderCocoa(
            fixWidth: contentWidth,
            prefUITab: .tabDOTF
          )
        }?.boxed()
        NSStackView.buildSection(width: contentWidth) {
          self.rerankerImportButtonsRow()
          "i18n:settings.externalReranker.import.hint"
            .makeNSLabel(descriptive: true, fixWidth: contentWidth)
          self.lblRerankerStatus
        }?.boxed()
        NSStackView.buildSection(width: contentWidth) {
          AKButton(
            "i18n:settings.externalReranker.diagnostics.open",
            target: self,
            action: #selector(self.showDOTFDiagnostics(_:))
          )
        }?.boxed()
        NSStackView.buildSection(width: contentWidth) {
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
        NSView().makeSimpleConstraint(.height, relation: .equal, value: NSFont.systemFontSize)
      }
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

    func rerankerImportButtonsRow() -> NSView? {
      let buttons: [NSView] = [btnRerankerManifest, btnRerankerModel, btnRerankerOpenAppSupport]
      let widths = buttons.map { button -> CGFloat in
        let intrinsicWidth = button.intrinsicContentSize.width
        return intrinsicWidth > 0 ? intrinsicWidth : button.fittingSize.width
      }
      let rows = RerankSettingsSupport.wrappedButtonRowIndices(
        buttonWidths: widths,
        maxWidth: contentWidth - 8,
        spacing: 6
      )
      let rowViews = rows.compactMap { indices -> NSStackView? in
        indices.map { buttons[$0] }.stack(.horizontal, spacing: 6)
      }
      if rowViews.count <= 1 { return rowViews.first }
      let container = rowViews.map { $0 as NSView }.stack(.vertical, spacing: 6)
      container?.alignment = .leading
      return container
    }

    @IBAction
    func rerankerPreferenceDidChange(_: NSControl) {
      RerankSettingsSupport.rerankerPreferenceDidChange()
      updateRerankerControls()
    }

    @IBAction
    func openApplicationSupportFolder(_: Any) {
      RerankSettingsSupport.openApplicationSupportFolder()
    }

    @IBAction
    func showDOTFDiagnostics(_: Any) {
      RerankSettingsSupport.showDOTFDiagnosticsPalette()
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

    // MARK: Private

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
  }
}

// `#Preview` 是 SwiftUI 的巨集，展開需要 6.2 以上的巨集外掛（`@available` 擋不住展開）；
// 5.10 側編不到它，故整段圈進 compiler condition。
#if compiler(>=6.2)
  @available(macOS 14.0, *)
  #Preview(traits: .fixedLayout(width: 600, height: 768)) {
    SettingsPanesCocoa.DOTF()
  }
#endif
