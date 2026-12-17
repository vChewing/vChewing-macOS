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

  /// 儲存 manifest 所在資料夾與 manifest 自身的 security-scoped bookmarks。
  ///
  /// App Sandbox 只會授與使用者透過開啟面板選取的項目；manifest 驗證與 rerank
  /// 子行程還需要存取同資料夾的模型與執行檔，因此必須選取資料夾。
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
  /// 同資料夾的模型與執行檔。取消任一步驟都不會呼叫 completion。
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
