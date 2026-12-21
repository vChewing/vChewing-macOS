// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import Foundation
import LibVanguard
import MainAssembly4Darwin
import Shared
import SwiftExtension

// MARK: - DebuggableEnvironment

/// vChewingDebuggable 之啟動環境（GUI 與 headless CLI／MCP 共用）。
enum DebuggableEnvironment {
  /// Debuggable 專用之隔離 defaults 容器。
  static let defaultsSuiteName = "org.atelierInmu.vChewing.vChewingDebuggable.Diagnostics"
  /// 當前建置之 Debuggable bundle identifier；供推導未沙盒化時之專用資料夾。
  static let bundleIdentifier = "org.atelierInmu.vChewing.vChewingDebuggable"

  /// Debuggable 專用之 Application Support 目錄。
  ///
  /// 沙盒化時即為系統指派之容器；目前 Debuggable 建置未開沙盒，故明確落在與 bundle id
  /// 對應之容器路徑，避免與輸入法本體或開發機其他 Application Support 資料混用。
  static var applicationSupportURL: URL {
    let fileManager = FileManager.default
    if let containerID = ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"],
       !containerID.isEmpty,
       let url = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
      return url
    }
    return fileManager.homeDirectoryForCurrentUser
      .appendingPathComponent("Library/Containers", isDirectory: true)
      .appendingPathComponent(bundleIdentifier, isDirectory: true)
      .appendingPathComponent("Data/Library/Application Support", isDirectory: true)
  }

  /// Debuggable 專用之 DOTF 匯入目錄（與 `RerankRuntime` 的固定匯入目錄同名）。
  static var importedDOTFDirectoryURL: URL {
    applicationSupportURL.appendingPathComponent(
      LXAssembly.RerankRuntime.importedRerankerDirectoryName,
      isDirectory: true
    )
  }

  /// 準備本掛具的語言模型與宿主閉包。
  /// - Parameter resetPreferences: 是否清空掛具專用偏好；GUI 啟動固定清空，headless 模式預設保留。
  @MainActor
  static func prepare(resetPreferences: Bool) throws {
    guard let defaults = UserDefaults(suiteName: defaultsSuiteName) else {
      throw DebuggableEnvironmentError.defaultsSuiteUnavailable(defaultsSuiteName)
    }
    OSUtils.defaultsStore = UserDefaultsStore(defaults)
    OSUtils.isRunningUnitTests = true
    if resetPreferences {
      UserDef.resetAll()
    }
    LXMgr.prepareForUnitTests()
    LXAssembly.LXFacade.asyncLoadingUserData = false
    SettingsUIHost.wireUp()
    SessionHost.wireUp()
    guard let bundledPath = LXMgr.bundledCoreLexiconPath() else {
      throw DebuggableEnvironmentError.factoryLexiconNotFound
    }
    LXMgr.connectCoreDB(dbPath: bundledPath)
  }
}

// MARK: - DebuggableEnvironmentError

enum DebuggableEnvironmentError: LocalizedError {
  case factoryLexiconNotFound
  case defaultsSuiteUnavailable(String)

  // MARK: Internal

  var errorDescription: String? {
    switch self {
    case .factoryLexiconNotFound:
      return "Bundled factory lexicon was not found in MainAssembly4Darwin resources."
    case let .defaultsSuiteUnavailable(name):
      return "Unable to open the isolated Debuggable defaults suite \(name)."
    }
  }
}
