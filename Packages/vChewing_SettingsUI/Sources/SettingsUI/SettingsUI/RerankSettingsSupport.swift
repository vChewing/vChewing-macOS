// (c) 2025 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import BookmarkManager
import Foundation

// MARK: - RerankSettingsSupport

/// Shared helpers for the external reranker settings UI.
enum RerankSettingsSupport {
  /// Returns a localized validation message for the manifest at the given path.
  static func manifestValidationMessage(for path: String) -> String {
    let trimmedPath = path.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedPath.isEmpty else {
      return "i18n:settings.externalReranker.status.unset".i18n
    }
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

  /// 儲存 manifest 的 security-scoped bookmark。
  static func saveManifestBookmark(
    for url: URL,
    saver: (URL) -> () = { BookmarkManager.shared.saveBookmark(for: $0) }
  ) {
    saver(url)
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
  }
}
