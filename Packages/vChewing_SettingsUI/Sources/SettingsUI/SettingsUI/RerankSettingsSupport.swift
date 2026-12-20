// (c) 2025 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit
import BookmarkManager
import Foundation
import UniformTypeIdentifiers

// MARK: - RerankSettingsSupport

/// Shared helpers for the external reranker settings UI.
enum RerankSettingsSupport {
  // MARK: Internal

  /// 匯入 DOTF 資料時可回報給設定頁的錯誤。
  enum ImportError: LocalizedError, Equatable {
    case manifestNotFound
    case invalidManifest(String)
    case manifestRequired
    case modelNotFound
    case invalidModel(String)
    case destinationUnavailable

    // MARK: Internal

    var errorDescription: String? {
      switch self {
      case .manifestNotFound:
        return "i18n:settings.externalReranker.importError.manifestNotFound".i18n
      case let .invalidManifest(detail):
        return String(
          format: "i18n:settings.externalReranker.importError.invalidManifest:%@".i18n,
          detail
        )
      case .manifestRequired:
        return "i18n:settings.externalReranker.importError.manifestRequired".i18n
      case .modelNotFound:
        return "i18n:settings.externalReranker.importError.modelNotFound".i18n
      case let .invalidModel(detail):
        return String(
          format: "i18n:settings.externalReranker.importError.invalidModel:%@".i18n,
          detail
        )
      case .destinationUnavailable:
        return "i18n:settings.externalReranker.importError.destinationUnavailable".i18n
      }
    }
  }

  /// Returns a localized validation message for the manifest at the given path.
  static func manifestValidationMessage(for path: String) -> String {
    let trimmedPath = path.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedPath.isEmpty else {
      return "i18n:settings.externalReranker.status.unset".i18n
    }
    BookmarkManager.shared.loadBookmarks()
    let url = URL(fileURLWithPath: trimmedPath)
    do {
      let manifest = try LXAssembly.RerankManifest.load(from: url)
      try manifest.validate(rootURL: url.deletingLastPathComponent())
      return String(
        format: "i18n:settings.externalReranker.status.valid:%@:%d".i18n,
        manifest.identifier,
        manifest.maxCandidates
      )
    } catch {
      return String(
        format: "i18n:settings.externalReranker.status.invalid:%@".i18n,
        String(describing: error)
      )
    }
  }

  /// 傳回（必要时建立）固定的 DOTF 匯入目錄。
  static func importedRerankerDirectory(
    baseURL: URL? = nil,
    fileManager: FileManager = .default
  ) throws
    -> URL {
    guard let directoryURL = LXAssembly.RerankRuntime.importedRerankerDirectoryURL(
      baseURL: baseURL,
      fileManager: fileManager
    ) else {
      throw ImportError.destinationUnavailable
    }
    try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
    return directoryURL
  }

  /// 把使用者選取的 manifest（或其所在資料夾）原樣複製到固定匯入目錄。
  ///
  /// 這裡只驗證 manifest 的純量欄位；模型檔由 `importModel` 另外匯入後再驗證。
  static func importManifest(
    from sourceURL: URL,
    destinationBaseURL: URL? = nil,
    fileManager: FileManager = .default
  ) throws
    -> URL {
    let sourceAccess = sourceURL.startAccessingSecurityScopedResource()
    defer { if sourceAccess { sourceURL.stopAccessingSecurityScopedResource() } }

    let importName = LXAssembly.RerankRuntime.importedRerankerManifestName
    let manifestURL = isDirectory(sourceURL)
      ? sourceURL.appendingPathComponent(importName)
      : sourceURL
    guard fileManager.fileExists(atPath: manifestURL.path) else {
      throw ImportError.manifestNotFound
    }
    let manifestAccess = manifestURL.startAccessingSecurityScopedResource()
    defer { if manifestAccess { manifestURL.stopAccessingSecurityScopedResource() } }

    let manifest: LXAssembly.RerankManifest
    do {
      manifest = try LXAssembly.RerankManifest.load(from: manifestURL)
      try manifest.validatePolicy()
    } catch {
      throw ImportError.invalidManifest(String(describing: error))
    }

    let manifestData = try Data(contentsOf: manifestURL)
    let directoryURL = try importedRerankerDirectory(
      baseURL: destinationBaseURL,
      fileManager: fileManager
    )
    let destinationURL = directoryURL.appendingPathComponent(importName)
    try manifestData.write(to: destinationURL, options: .atomic)
    return destinationURL
  }

  /// 把使用者選取的模型檔複製到固定匯入目錄，更新 manifest 的 model 與 CRC，
  /// 並在完整驗證成功後才替換目的地檔案。
  static func importModel(
    from sourceURL: URL,
    destinationBaseURL: URL? = nil,
    fileManager: FileManager = .default
  ) throws
    -> URL {
    guard !isDirectory(sourceURL), fileManager.fileExists(atPath: sourceURL.path) else {
      throw ImportError.modelNotFound
    }
    let sourceAccess = sourceURL.startAccessingSecurityScopedResource()
    defer { if sourceAccess { sourceURL.stopAccessingSecurityScopedResource() } }

    let directoryURL = try importedRerankerDirectory(
      baseURL: destinationBaseURL,
      fileManager: fileManager
    )
    let manifestName = LXAssembly.RerankRuntime.importedRerankerManifestName
    let modelName = LXAssembly.RerankRuntime.importedRerankerModelName
    let destinationManifestURL = directoryURL.appendingPathComponent(manifestName)
    let destinationModelURL = directoryURL.appendingPathComponent(modelName)
    guard fileManager.fileExists(atPath: destinationManifestURL.path) else {
      throw ImportError.manifestRequired
    }
    do {
      let manifest = try LXAssembly.RerankManifest.load(from: destinationManifestURL)
      try manifest.validatePolicy()
    } catch {
      throw ImportError.invalidManifest(String(describing: error))
    }

    let stagingDirectory = directoryURL.appendingPathComponent(
      ".import-\(UUID().uuidString)",
      isDirectory: true
    )
    let backupDirectory = directoryURL.appendingPathComponent(
      ".backup-\(UUID().uuidString)",
      isDirectory: true
    )
    try fileManager.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
    defer { try? fileManager.removeItem(at: stagingDirectory) }
    try fileManager.createDirectory(at: backupDirectory, withIntermediateDirectories: true)
    defer { try? fileManager.removeItem(at: backupDirectory) }

    let stagedModelURL = stagingDirectory.appendingPathComponent(modelName)
    try fileManager.copyItem(at: sourceURL, to: stagedModelURL)
    let modelCRC: String
    do {
      modelCRC = try LXAssembly.RerankManifest.crc32(of: stagedModelURL)
    } catch {
      throw ImportError.invalidModel(String(describing: error))
    }

    let manifestData = try Data(contentsOf: destinationManifestURL)
    guard var manifestObject = try JSONSerialization.jsonObject(with: manifestData) as? [String: Any]
    else {
      throw ImportError.invalidManifest("manifest root is not an object")
    }
    manifestObject["model"] = modelName
    manifestObject["model_crc32"] = modelCRC
    let updatedManifestData = try JSONSerialization.data(
      withJSONObject: manifestObject,
      options: [.prettyPrinted]
    )
    let stagedManifestURL = stagingDirectory.appendingPathComponent(manifestName)
    try updatedManifestData.write(to: stagedManifestURL, options: .atomic)
    do {
      let updatedManifest = try LXAssembly.RerankManifest.load(from: stagedManifestURL)
      try updatedManifest.validate(rootURL: stagingDirectory)
    } catch {
      throw ImportError.invalidModel(String(describing: error))
    }

    let hadModel = fileManager.fileExists(atPath: destinationModelURL.path)
    let hadManifest = fileManager.fileExists(atPath: destinationManifestURL.path)
    let backupModelURL = backupDirectory.appendingPathComponent(modelName)
    let backupManifestURL = backupDirectory.appendingPathComponent(manifestName)
    if hadModel { try fileManager.copyItem(at: destinationModelURL, to: backupModelURL) }
    if hadManifest { try fileManager.copyItem(at: destinationManifestURL, to: backupManifestURL) }

    do {
      if hadModel {
        _ = try fileManager.replaceItemAt(destinationModelURL, withItemAt: stagedModelURL)
      } else {
        try fileManager.moveItem(at: stagedModelURL, to: destinationModelURL)
      }
      if hadManifest {
        _ = try fileManager.replaceItemAt(destinationManifestURL, withItemAt: stagedManifestURL)
      } else {
        try fileManager.moveItem(at: stagedManifestURL, to: destinationManifestURL)
      }
      let installedManifest = try LXAssembly.RerankManifest.load(from: destinationManifestURL)
      try installedManifest.validate(rootURL: directoryURL)
    } catch {
      if hadModel, fileManager.fileExists(atPath: backupModelURL.path) {
        try? fileManager.removeItem(at: destinationModelURL)
        try? fileManager.copyItem(at: backupModelURL, to: destinationModelURL)
      } else if !hadModel {
        try? fileManager.removeItem(at: destinationModelURL)
      }
      if hadManifest, fileManager.fileExists(atPath: backupManifestURL.path) {
        try? fileManager.removeItem(at: destinationManifestURL)
        try? fileManager.copyItem(at: backupManifestURL, to: destinationManifestURL)
      } else if !hadManifest {
        try? fileManager.removeItem(at: destinationManifestURL)
      }
      throw ImportError.invalidModel(String(describing: error))
    }
    return destinationManifestURL
  }

  /// 手動把 manifest 放進固定匯入目錄時，若偏好尚未指定路徑，則採用該 manifest；
  /// 讓手動部署後重啟（或重新開啟設定頁）也能生效。
  static func adoptDefaultImportedManifestIfNeeded() {
    guard PrefMgr.shared.externalRerankerManifestPath.isEmpty,
          let manifestURL = LXAssembly.RerankRuntime.importedRerankerManifestURL(),
          FileManager.default.fileExists(atPath: manifestURL.path)
    else { return }
    PrefMgr.shared.externalRerankerManifestPath = manifestURL.path
    manifestPathDidChange(manifestURL.path)
  }

  /// 回傳目前要顯示的 manifest 路徑；偏好未指定但手動匯入檔存在時使用固定匯入路徑。
  static func displayedManifestPath(_ path: String) -> String {
    guard path.isEmpty,
          let manifestURL = LXAssembly.RerankRuntime.importedRerankerManifestURL(),
          FileManager.default.fileExists(atPath: manifestURL.path)
    else { return path }
    return manifestURL.path
  }

  /// 儲存 manifest 所在資料夾與 manifest 自身的 security-scoped bookmarks。
  ///
  /// App Sandbox 只會授與使用者透過開啟面板選取的項目；manifest 驗證與 rerank
  /// 子行程還需要存取同資料夾的模型檔，因此必須選取資料夾。
  static func saveManifestBookmarks(
    forFolder folderURL: URL,
    saver: (URL) -> () = { BookmarkManager.shared.saveBookmark(for: $0) },
    loader: () -> () = { BookmarkManager.shared.loadBookmarks() }
  )
    -> URL {
    let manifestURL = folderURL.appendingPathComponent("manifest.json")
    saver(folderURL)
    if FileManager.default.fileExists(atPath: manifestURL.path) {
      saver(manifestURL)
    }
    loader()
    return manifestURL
  }

  /// 選擇 manifest.json，或直接選擇 manifest 所在資料夾。
  ///
  /// 選檔時會在第二個面板要求授權 manifest 所在資料夾，讓 App Sandbox 能讀取
  /// 同資料夾的模型檔。取消任一步驟都不會呼叫 completion。
  static func chooseManifest(
    on window: NSWindow? = NSApp.keyWindow,
    completion: @escaping (URL) -> ()
  ) {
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
    begin(panel, on: window) { url in
      if isDirectory(url) {
        completion(saveManifestBookmarks(forFolder: url))
      } else {
        authorizeManifestFolder(for: url, on: window, completion: completion)
      }
    }
  }

  /// 要求使用者授權 manifest 所在資料夾，並保存資料夾與 manifest 的書籤。
  static func authorizeManifestFolder(
    for manifestURL: URL,
    on window: NSWindow? = NSApp.keyWindow,
    completion: @escaping (URL) -> ()
  ) {
    let panel = NSOpenPanel()
    panel.title = "i18n:settings.externalReranker.manifest.authorizeFolder".i18n
    panel.message = "i18n:settings.externalReranker.manifest.authorizeFolderMessage".i18n
    panel.showsResizeIndicator = true
    panel.showsHiddenFiles = true
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.directoryURL = manifestURL.deletingLastPathComponent()
    begin(panel, on: window) { folderURL in
      completion(
        saveManifestBookmarks(forManifest: manifestURL, inFolder: folderURL)
      )
    }
  }

  /// 儲存已選取的 manifest 與使用者另外授權的所在資料夾書籤。
  static func saveManifestBookmarks(
    forManifest manifestURL: URL,
    inFolder folderURL: URL,
    saver: (URL) -> () = { BookmarkManager.shared.saveBookmark(for: $0) },
    loader: () -> () = { BookmarkManager.shared.loadBookmarks() }
  )
    -> URL {
    saver(folderURL)
    saver(manifestURL)
    loader()
    return manifestURL
  }

  /// 檢查 URL 是否為資料夾。
  static func isDirectory(_ url: URL) -> Bool {
    var isDirectory: ObjCBool = false
    return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
      && isDirectory.boolValue
  }

  /// Extracts bundle identifiers from selected app URLs and merges them into the existing list.
  ///
  /// 選擇的項目可以是 `.app`，也可以是該 `.app` 內的執行檔；後者需要沿目錄向上尋找所屬的 app bundle。
  static func addingDisabledClients(from urls: [URL], to existing: [String]) -> [String] {
    var result = Set(existing)
    for url in urls {
      guard let bundleIdentifier = bundleIdentifier(for: url) else { continue }
      result.insert(bundleIdentifier)
    }
    return result.sorted()
  }

  /// 從選取的檔案或 app bundle 取得其所屬 app bundle 的 bundle identifier。
  static func bundleIdentifier(for url: URL) -> String? {
    var currentURL = url.standardizedFileURL
    while currentURL.path != "/" {
      if currentURL.pathExtension.lowercased() == "app",
         let bundleIdentifier = Bundle(url: currentURL)?.bundleIdentifier,
         !bundleIdentifier.isEmpty {
        return bundleIdentifier
      }
      currentURL = currentURL.deletingLastPathComponent()
    }
    return nil
  }

  /// Clears the external reranker preferences without touching any user-supplied files.
  static func resetExternalRerankerPreferences() {
    PrefMgr.shared.useExternalReranker = false
    PrefMgr.shared.externalRerankerEffectivenessRate = 100
    PrefMgr.shared.externalRerankerChineseModeLimit = 0
    PrefMgr.shared.externalRerankerManifestPath = ""
    PrefMgr.shared.externalRerankerDisabledClients = []
    LXAssembly.RerankRuntime.shared.updateManifestPath("")
  }

  /// 開關變更時同步 runtime：關閉即 free 子行程，開啟則重新讀取目前的 manifest 路徑。
  static func rerankerPreferenceDidChange() {
    let runtime = LXAssembly.RerankRuntime.shared
    if PrefMgr.shared.useExternalReranker {
      runtime.reloadManifest()
    } else {
      runtime.free()
    }
  }

  /// manifest 路徑變更時立刻讓舊子行程失效；下一個合格的 rerank 才重建 backend。
  static func manifestPathDidChange(_ path: String) {
    LXAssembly.RerankRuntime.shared.updateManifestPath(path)
  }

  /// 開啟 Application Support 目錄；沿用輸入法選單既有的 Finder 開啟動作（由宿主注入）。
  static func openApplicationSupportFolder() {
    SettingsUIHost.shared.openAppSupportFolder()
  }

  /// 依可用寬度將按鈕分列；回傳各列依序的按鈕索引。
  ///
  /// AppKit 側無法像 SwiftUI 的 `ViewThatFits` 那樣自動換列；英文介面下 DOTF 的三顆按鈕
  /// 可能超出一行，故先量測再分列，避免按鈕被分節邊緣裁切。
  static func wrappedButtonRowIndices(
    buttonWidths: [CGFloat],
    maxWidth: CGFloat,
    spacing: CGFloat
  )
    -> [[Int]] {
    var rows: [[Int]] = []
    var currentRow: [Int] = []
    var currentWidth: CGFloat = 0
    for (index, width) in buttonWidths.enumerated() {
      let proposedWidth = currentRow.isEmpty ? width : currentWidth + spacing + width
      if !currentRow.isEmpty, proposedWidth > maxWidth {
        rows.append(currentRow)
        currentRow = [index]
        currentWidth = width
      } else {
        currentRow.append(index)
        currentWidth = proposedWidth
      }
    }
    if !currentRow.isEmpty { rows.append(currentRow) }
    return rows
  }

  // MARK: Private

  private static func begin(
    _ panel: NSOpenPanel,
    on window: NSWindow?,
    completion: @escaping (URL) -> ()
  ) {
    let handler: (NSApplication.ModalResponse) -> () = { response in
      guard response == .OK, let url = panel.url else { return }
      completion(url)
    }
    if let window {
      panel.beginSheetModal(at: window, completionHandler: handler)
    } else {
      panel.begin(completionHandler: handler)
    }
  }
}
