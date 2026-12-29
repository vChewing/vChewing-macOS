// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit
import BookmarkManager
#if canImport(UserNotifications)
  import UserNotifications
#endif

// MARK: - AppDelegate + UNUserNotificationCenterDelegate

@available(macOS 10.14, *)
extension AppDelegate: UNUserNotificationCenterDelegate {}

// MARK: - AppDelegate + NSUserNotificationCenterDelegate

@available(macOS, deprecated: 10.14)
extension AppDelegate: NSUserNotificationCenterDelegate {
  public func userNotificationCenter(
    _: NSUserNotificationCenter,
    shouldPresent _: NSUserNotification
  )
    -> Bool {
    true
  }
}

// MARK: - AppDelegate

@objc(AppDelegate)
public final class AppDelegate: NSObject, NSApplicationDelegate {
  // MARK: Public

  public static let shared = AppDelegate()

  public static var updateInfoSourceURL: URL? {
    let key = Self.shared.isLegacyDistro ? "UpdateInfoEndpointLegacy" : "UpdateInfoEndpoint"
    guard let urlText = Bundle.main.infoDictionary?[key] as? String else {
      vCLog(
        forced: true,
        "vChewingDebug: Fatal error: Info.plist wrecked. It needs to have correct '\(key)' value."
      )
      return nil
    }
    return .init(string: urlText)
  }

  /// 由 `MainSputnik4IME.runNSApp(isLegacyDistro:)` 明示填入；此處僅為合法初值。
  public var isLegacyDistro = false

  /// 由 `MainSputnik4IME` 解析 `--show-settings [分頁]` 時登錄；於 `applicationDidFinishLaunching`
  /// 開啟設定窗並切至該分頁。非命令列路徑為 `nil`。
  public var pendingSettingsTab: PrefUITabs?

  public func checkUpdate(forced: Bool, shouldBypass: @escaping () -> Bool) {
    guard let url = Self.updateInfoSourceURL else { return }
    UpdateSputnik.shared.checkForUpdate(forced: forced, url: url) { shouldBypass() }
  }

  // MARK: Private

  private static var folderMonitor = NSMutex<FolderMonitor>(
    FolderMonitor(
      url: URL(fileURLWithPath: LXMgr.dataFolderPath(isDefaultFolder: false))
    )
  )
}

// MARK: - Private Functions

extension AppDelegate {
  private static func reloadOnFolderChangeHappens(forced: Bool = true) {
    // 拖 100ms 再重載，畢竟有些有特殊需求的使用者可能會想使用巨型自訂語彙檔案。
    asyncOnMain(after: 0.1) {
      // forced 用於剛剛切換了辭典檔案目錄的場合。
      // 先執行 initUserLexicons() 可以在目標辭典檔案不存在的情況下先行生成空白範本檔案。
      vCLog("[FolderMonitor] User Dictionary data changes detected.")
      if PrefMgr.shared.shouldAutoReloadUserDataFiles || forced { LXMgr.initUserLexicons() }
      asyncOnMain(after: 0.1) {
        if PrefMgr.shared.phraseEditorAutoReloadExternalModifications {
          Broadcaster.shared.postEventForReloadingPhraseEditor()
        }
      }
    }
  }

  /// 在指定時間內暫時忽略使用者資料夾的檔案事件。
  func suppressUserDataMonitor(for interval: TimeInterval) {
    Self.folderMonitor.value.suppressEvents(for: interval)
  }

  /// 把資源可用狀態寫進診斷日誌。
  ///
  /// 原廠標點語料與 BPMFVS 注音標記表皆隨庫以資源 bundle 出貨；缺席時不再崩潰，但功能會靜默
  /// 退化（標點只剩原廠核心辭典所供者），故每輪起動記一行——成功路徑亦須留下身分，否則
  /// 「資源沒載到」與「程式沒走到這裡」在事後無從分辨。
  private static func logResourceAvailability() {
    let report = ResourceProvision.availabilityReport()
      .sorted { $0.key < $1.key }
      .map { "\($0.key)=\($0.value)" }
      .joined(separator: ", ")
    vCLog(forced: true, "ResourceProvision: \(report)")
  }
}

// MARK: - Public Functions

extension AppDelegate {
  public func applicationWillFinishLaunching(_: Notification) {
    if #available(macOS 10.14, *) {
      UNUserNotificationCenter.current().delegate = self
      UNUserNotificationCenter.current().requestAuthorization(
        options: [.alert, .sound, .badge],
        completionHandler: { _, _ in }
      )
    } else {
      NSUserNotificationCenter.default.delegate = self
    }

    // 偏好糾偏與舊鍵遷移必須早於下方之辭典載入（`connectCoreDB`）：
    // `aftermarketCoreLexiconPath()` 依賴 `useAftermarketCoreLexicon`，舊鍵未搬移即誤判為關閉。
    // 本函式含 `migrateDeprecatedSettings()` 且冪等；此處跑完後，辭典載入之入口另有一道
    // `fixOddPreferencesCore()` 之保險（見 `LXMgr.connectCoreDB`）。
    PrefMgr.shared.fixOddPreferences()

    // 外部重排模型的 manifest 所在資料夾也是 security-scoped bookmark；
    // 在此統一還原，避免重開 App 後 runtime 首次讀 manifest 時被沙盒擋下。
    BookmarkManager.shared.loadBookmarks()

    // 先註冊允許的 selector 白名單，再啟用最終完整性檢查。
    // （檔案層級的 private let 惰性初期化技巧無法在 Swift 中自動觸發。）
    CandidateTextService.registerAllowedSelectors
    CandidateTextService.enableFinalSanityCheck()

    // 將不需要阻塞啟動流程的初期化工作延後至下一個 RunLoop 迭代。
    asyncOnMain {
      // 安全代理檢查（行程掃描）與語音引擎預熱無需在啟動瞬間完成。
      // 掃描計時器之部署本身即含首輪掃描，故此處不得再另行 fire——否則每輪起動會掃兩趟。
      SecurityAgentHelper.shared.deployTimer()
      SpeechSputnik.shared.refreshStatus() // 根據現狀條件決定是否初期化語音引擎。
    }

    // 一旦發現與使用者漸退模組的觀察行為有關的崩潰標記被開啟：
    // 如果有開啟 Debug 模式的話，就將既有的漸退記憶資料檔案更名＋打上當時的時間戳。
    // 如果沒有開啟 Debug 模式的話，則將漸退記憶資料直接清空。
    if PrefMgr.shared.failureFlagForPOMObservation {
      PrefMgr.shared.failureFlagForPOMObservation = false
      asyncOnMain {
        LXMgr.relocateWreckedPOMData()
        if #available(macOS 10.14, *) {
          let msgPackage = UNMutableNotificationContent()
          msgPackage.title = "i18n:Common.VChewing".i18n
          msgPackage
            .body =
            "i18n:InfoMessage.POMDataCleaned".i18n
          msgPackage.sound = .defaultCritical
          UNUserNotificationCenter.current().add(
            .init(identifier: "vChewing.notification.pomCrash", content: msgPackage, trigger: nil),
            withCompletionHandler: nil
          )
        } else {
          let userNotification = NSUserNotification()
          userNotification.title = "i18n:Common.VChewing".i18n
          userNotification
            .informativeText =
            "i18n:InfoMessage.POMDataCleaned".i18n
          userNotification.soundName = NSUserNotificationDefaultSoundName
          NSUserNotificationCenter.default.deliver(userNotification)
        }
      }
    }

    // 核心辭典連線、磁帶載入、使用者語模初期化：
    // 延後至下一個 RunLoop 迭代以避免阻塞 applicationWillFinishLaunching。
    asyncOnMain {
      Self.logResourceAvailability()
      LXMgr.connectCoreDB()
      LXMgr.loadCassetteData()
      LXMgr.initUserLexicons()
      // 已啟用 DOTF 時於背景先行暖機 rerank helper，避免首次組字把冷啟動算進逾時預算。
      LXAssembly.RerankRuntime.shared.prewarmIfNeeded()
      Self.folderMonitor.withLock { lockedMonitor in
        lockedMonitor.folderDidChange = { Self.reloadOnFolderChangeHappens() }
        if LXMgr.userDataFolderExists { lockedMonitor.startMonitoring() }
      }
    }
    // 此處原有第二次 `fixOddPreferences()`；兩次呼叫之間只有「排入 async 區塊」與
    // 清除 POM 崩潰旗標，皆不改變需糾偏之偏好 ⇒ 第二次為冗餘，已撤（P379）。
  }

  public func applicationDidFinishLaunching(_: Notification) {
    guard let tab = pendingSettingsTab else { return }
    pendingSettingsTab = nil
    CtlSettingsCocoa.show()
    CtlSettingsCocoa.shared?.selectTab(tab)
  }

  public func applicationWillTerminate(_: Notification) {
    // 確保應用終止時停止所有已啟動的 security-scoped 資源
    BookmarkManager.shared.stopAllSecurityScopedAccesses()
    // 關閉共享的外部重排子行程，避免行程結束後留下孤兒。
    LXAssembly.RerankRuntime.shared.shutdown()
    // 留下「乾淨結束」之墓碑：否則下一輪起動無從分辨本輪係正常終結抑或死於非命。
    SecurityAgentHelper.shared.recordCleanExit()
    // 系統記錄之寫入係非同步（見 `OSUtils.consoleLog`）：正常終結前端明排空，免得上輪之尾段
    // 診斷無聲消失。此步不倚賴上面那則強制日誌之副作用。
    OSUtils.flushConsoleLog()
  }

  public func updateDirectoryMonitorPath() {
    let newPath = LXMgr.dataFolderPath(isDefaultFolder: false)
    Self.folderMonitor.withLock { lockedMonitor in
      lockedMonitor.stopMonitoring()
      lockedMonitor = FolderMonitor(
        url: URL(fileURLWithPath: newPath)
      )
      lockedMonitor.folderDidChange = { Self.reloadOnFolderChangeHappens() }
      if LXMgr.userDataFolderExists { // 沒有資料夾的話，FolderMonitor 會崩潰。
        lockedMonitor.startMonitoring()
        Self.reloadOnFolderChangeHappens(forced: true)
      }
    }
  }

  public func selfUninstall() {
    let content = String(
      format: "i18n:InfoMessage.UninstallConfirmation".i18n
    )
    let alert = NSAlert()
    alert.messageText = "i18n:Uninstaller.Title".i18n
    alert.informativeText = content
    alert.addButton(withTitle: "i18n:Common.OK".i18n)
    if #available(macOS 11, *) {
      alert.buttons.forEach { button in
        button.hasDestructiveAction = true
      }
    }
    alert.addButton(withTitle: "i18n:Common.NotNow".i18n)
    let result = alert.runModal()
    NSApp.popup()
    guard result == NSApplication.ModalResponse.alertFirstButtonReturn else { return }
    Uninstaller.showUninstallFailureGuidance()
    // Open Finder to reveal the three relevant locations so the user can remove them manually.
    FileOpenMethod.finder.open(url: URL(fileURLWithPath: LXMgr.dataFolderPath(isDefaultFolder: false)))
    FileOpenMethod.finder.open(url: LXMgr.appSupportURL)
    FileOpenMethod.finder.open(url: Bundle.main.bundleURL)
  }

  /// 檢查該程式本身的記憶體佔用量。
  /// - Returns: 記憶體佔用量（MiB）。
  ///
  /// 自 macOS 26（Liquid Glass）起，Activity Monitor 显示的「記憶體」
  /// （`phys_footprint`）在 Apple Silicon 上會納入 WindowServer / GPU
  /// 共享表面等系統渲染開銷，容易在液態玻璃啟用時出現假性偏高。
  /// 因此自盡閥值改以「匿名私有記憶體」（`task_vm_info.internal`）為
  /// 主要指標——該值只含 heap / stack / SQLite private cache 等真正
  /// 由本程序獨佔的記憶體，不會被 graphics / neural engine RAM 欺騙。
  @discardableResult
  public func checkMemoryUsage() -> Double {
    // 先釋放 malloc zone 中未使用的頁面，讓後續讀到的值更貼近
    // 真正佔用的物理記憶體。這對自盡機制至關重要，否則 allocator
    // 可能保留大量空閒區而造成假高值。
    NSApplication.purgeMallocZones()

    func sample() -> Double {
      guard let bytes = NSApplication.memoryFootprintAnonymous else { return 0 }
      return (Double(bytes) / 1_024 / 1_024).rounded(toPlaces: 1)
    }

    let currentMemorySize = sample()
    // 若第一次看起來超標，延遲短暫再測一次，避免因瞬間峰值就發起
    // 自殺。第二次的數值將決定是否發動。
    if currentMemorySize >= 1_536 {
      asyncOnMain(after: 0.25) { [weak self] in
        guard let self = self else { return }
        let secondSample = sample()
        if secondSample >= 1_536 {
          self.memoryExceededNotification(size: secondSample)
        }
      }
    }

    return currentMemorySize
  }

  private func memoryExceededNotification(size: Double) {
    vCLog("WARNING: EXCESSIVE PRIVATE MEMORY (\(size)MB).")
    let title = "i18n:Common.VChewing".i18n
    let body =
      "i18n:InfoMessage.MemoryExcessiveReboot".i18n
    if #available(macOS 10.14, *) {
      let msgPackage = UNMutableNotificationContent()
      msgPackage.title = title
      msgPackage.body = body
      UNUserNotificationCenter.current().add(
        .init(
          identifier: "vChewing.notification.memoryExcessiveUsage",
          content: msgPackage, trigger: nil
        ),
        withCompletionHandler: nil
      )
    } else {
      let userNotification = NSUserNotification()
      userNotification.title = title
      userNotification.informativeText = body
      NSUserNotificationCenter.default.deliver(userNotification)
    }
    asyncOnMain(after: 0.3) {
      NSApp.terminate(self)
    }
  }

  /// 以此取代 `MainMenu.xib`。
  public func buildNSAppMainMenu() -> NSMenu {
    NSMenu(title: "MainMenu").appendItems {
      NSMenu.buildSubMenu(verbatim: "vChewing") {
        NSMenu.Item.separator()
        NSMenu.Item("Close")?
          .act(#selector(NSWindow.performClose(_:)))
          .hotkey("w", mask: [.command])
      }

      NSMenu.buildSubMenu(verbatim: "Edit") {
        NSMenu.Item("Undo")?
          .act(#selector(UndoManager.undo))
          .hotkey("z", mask: [.command])
        NSMenu.Item("Redo")?
          .act(#selector(UndoManager.redo))
          .hotkey("Z", mask: [.command, .shift])
        NSMenu.Item.separator()
        NSMenu.Item("Cut")?
          .act(#selector(NSText.cut(_:)))
          .hotkey("x", mask: [.command])
        NSMenu.Item("Copy")?
          .act(#selector(NSText.copy(_:)))
          .hotkey("c", mask: [.command])
        NSMenu.Item("Paste")?
          .act(#selector(NSText.paste(_:)))
          .hotkey("v", mask: [.command])
        NSMenu.Item("Select All")?
          .act(#selector(NSText.selectAll(_:)))
          .hotkey("a", mask: [.command])
        NSMenu.Item.separator()
      }
    }
  }
}
