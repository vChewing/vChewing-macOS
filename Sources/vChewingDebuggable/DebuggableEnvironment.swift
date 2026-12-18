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

  /// 準備本掛具的語言模型與宿主閉包。
  /// - Parameter resetPreferences: 是否清空掛具專用偏好；GUI 啟動固定清空，headless 模式預設保留。
  @MainActor
  static func prepare(resetPreferences: Bool) throws {
    OSUtils.defaultsStore = UserDefaultsStore(UserDefaults(suiteName: defaultsSuiteName) ?? .standard)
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

  // MARK: Internal

  var errorDescription: String? {
    switch self {
    case .factoryLexiconNotFound:
      return "Bundled factory lexicon was not found in MainAssembly4Darwin resources."
    }
  }
}
