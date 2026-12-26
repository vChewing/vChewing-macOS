// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit
import Darwin

/// 使用者片語辭典資料預設範例檔案名稱。
private let kTemplateNameUserPhrases = "template-userphrases"
private let kTemplateNameUserReplacements = "template-replacements"
private let kTemplateNameUserFilterList = "template-exclusions"
private let kTemplateNameUserSymbolPhrases = "template-usersymbolphrases"
private let kTemplateNameUserAssociatesCHS = "template-associatedPhrases-chs"
private let kTemplateNameUserAssociatesCHT = "template-associatedPhrases-cht"
private let kTemplateNameCandidateSequence = "template-candidate-sequence"

extension LXMgr {
  // MARK: - 取得原廠核心語彙檔案資料所在路徑。

  /// 取得辭典資料檔路徑。
  /// - Parameters:
  ///   - filenameSansExt: 檔名（不含副檔名）。
  ///   - bundled: 是否強制取同捆於 app 內者（`true` 時不考慮應用程式支援資料夾之覆寫）。
  ///   - ext: 副檔名。
  /// - Note: 未強制同捆時，唯當「盡量使用副廠核心辭典」開啟、且應用程式支援資料夾內
  ///   確有可讀之覆寫檔，才採用後者。步天歌繁簡轉換引擎之 `convdict.stringmap` 亦經此閘門。
  public static func getBundleDataPath(
    _ filenameSansExt: String,
    bundled: Bool = false,
    ext: String
  )
    -> String? {
    guard let bundledPath = Bundle.currentSPM?.path(forResource: filenameSansExt, ofType: ext)
    else { return nil }
    let preferBundled = PrefMgr.shared.useAftermarketCoreLexicon ? bundled : true
    let containerPath = Self.appSupportURL
      .appendingPathComponent("vChewingFactoryData/\(filenameSansExt).\(ext)").path
      .expandingTildeInPath
    var isFailed = false
    if !preferBundled {
      var isFolder = ObjCBool(false)
      if !FileManager.default
        .fileExists(atPath: containerPath, isDirectory: &isFolder) { isFailed = true }
      if !isFailed, !FileManager.default.isReadableFile(atPath: containerPath) { isFailed = true }
    }
    let result = (preferBundled || isFailed) ? bundledPath : containerPath
    return result
  }

  // MARK: - 原廠核心辭典（TextMap）之兩份實例路徑

  /// 內建（同捆）原廠核心辭典之路徑。此即主實例，行程內只載入一次。
  public static func bundledCoreLexiconPath() -> String? {
    getBundleDataPath("VanguardFactoryDict4Typing", bundled: true, ext: "txtMap")
  }

  /// 副廠核心辭典之路徑（舊稱「外置原廠辭典」）。
  /// - Returns: 偏好未開啟、或檔案不存在／不可讀時為 `nil`。
  public static func aftermarketCoreLexiconPath() -> String? {
    guard PrefMgr.shared.useAftermarketCoreLexicon else { return nil }
    let path = Self.appSupportURL
      .appendingPathComponent("vChewingFactoryData/VanguardFactoryDict4Typing.txtMap").path
      .expandingTildeInPath
    var isFolder = ObjCBool(false)
    guard FileManager.default.fileExists(atPath: path, isDirectory: &isFolder),
          !isFolder.boolValue,
          FileManager.default.isReadableFile(atPath: path)
    else { return nil }
    return path
  }

  // MARK: - 使用者片語檔案的具體檔案名稱路徑定義

  // Swift 的 appendingPathComponent 需要藉由 URL 完成。

  /// 指定的使用者片語辭典資料路徑。
  /// - Parameters:
  ///   - mode: 繁簡模式。
  ///   - type: 辭典資料類型
  ///   - basePath: 基礎目錄路徑（預設為當前使用者資料目錄）。
  /// - Returns: 資料路徑（URL）。
  public static func userDictDataURL(
    mode: Shared.InputMode,
    type: LXAssembly.ReplaceableUserDataType,
    basePath: String? = nil
  )
    -> URL {
    var fileName: String = {
      switch type {
      case .thePhrases: return "userdata"
      case .theFilter: return "exclude-phrases"
      case .theReplacements: return "phrases-replacement"
      case .theAssociates: return "associatedPhrases"
      case .theSymbols: return "usersymbolphrases"
      case .theCandidateSequence: return "candidate-sequence"
      }
    }()
    fileName.append((mode == .imeModeCHT) ? "-cht.txt" : "-chs.txt")
    let folderPath = basePath ?? dataFolderPath(isDefaultFolder: false)
    return URL(fileURLWithPath: folderPath)
      .appendingPathComponent(fileName)
  }

  /// 使用者波浪符號選單資料路徑。
  /// - Returns: 資料路徑（URL）。
  public static func userSymbolMenuDataURL() -> URL {
    let fileName = "symbols.dat"
    return URL(fileURLWithPath: dataFolderPath(isDefaultFolder: false))
      .appendingPathComponent(fileName)
  }

  /// 使用者漸退記憶模組資料的存取頻次特別高，且資料新陳代謝速度快，所以只適合放在預設的使用者資料目錄下。
  /// 也就是「~/Library/Application Support/vChewing/」目錄下，且不會隨著使用者片語辭典目錄的改變而改變。
  /// - Parameter mode: 簡繁體輸入模式。
  /// - Returns: 資料路徑（URL）。
  public static func perceptionOverrideModelDataURL(_ mode: Shared.InputMode) -> URL {
    let fileName: String = {
      switch mode {
      case .imeModeCHS: return "vChewing_override-model-data-chs.dat"
      case .imeModeCHT: return "vChewing_override-model-data-cht.dat"
      case .imeModeNULL: return "vChewing_override-model-data-dummy.dat"
      }
    }()

    return URL(
      fileURLWithPath: dataFolderPath(isDefaultFolder: true)
    ).deletingLastPathComponent().appendingPathComponent(fileName)
  }

  // MARK: - 使用者片語檔案專用目錄的合規性檢查

  /// 判斷「指定的使用者資料目錄」是否實質等同於「未指定」。
  /// AppProperty 初次初始化時會把空字串預設值寫入 prefs，使「從未手動指定過目錄」看起來
  /// 像「指定了空路徑」；空字串經 `ensureTrailingSlash()` 補尾斜槓後會變成 "/"。
  /// 因此空字串與其補尾斜槓產物 "/" 皆必須視為「未指定」，而非失效路徑。
  internal static func userDataFolderPathIsEffectivelyUnset(_ path: String) -> Bool {
    path.isEmpty || path == "/"
  }

  // 一次性檢查給定的目錄是否存在寫入合規性（僅用於偏好設定檢查等初步檢查場合，不做任何糾偏行為）
  public static func checkIfSpecifiedUserDataFolderValid(_ folderPath: String?) -> Bool {
    // 空值代表使用者尚未指定自訂目錄。此狀態並非目錄失效，只是「尚未選擇」：
    // 直接視為合規（回傳 true）、且不觸發失效廣播，避免無謂的權限警示。
    if Self.userDataFolderPathIsEffectivelyUnset(folderPath ?? "") {
      Broadcaster.shared.clearLmMgrDataFolderPathInvalidity()
      return true
    }
    var isFolder = ObjCBool(false)
    let folderExist = FileManager.default.fileExists(
      atPath: folderPath ?? "",
      isDirectory: &isFolder
    )
    // The above "&" mutates the "isFolder" value to the real one received by the "folderExist".

    // 路徑沒有結尾斜槓的話，會導致目錄合規性判定失準。
    // 出於每個型別每個函式的自我責任原則，這裡多檢查一遍也不壞。
    var folderPath = folderPath // Convert the incoming constant to a variable.
    if isFolder.boolValue {
      folderPath?.ensureTrailingSlash()
    }
    let isFolderWritable = FileManager.default.isWritableFile(atPath: folderPath ?? "")
    // vCLog("mgrLM: Exist: \(folderExist), IsFolder: \(isFolder.boolValue), isWritable: \(isFolderWritable)")
    if ((folderExist && !isFolder.boolValue) || !folderExist) || !isFolderWritable {
      Broadcaster.shared.confirmLmMgrDataFolderPathInvalidity(folderPath ?? "")
      return false
    }
    Broadcaster.shared.clearLmMgrDataFolderPathInvalidity()
    return true
  }

  // 檢查給定的磁帶目錄是否存在讀入合規性、且是否為指定格式。
  public static func checkCassettePathValidity(_ cassettePath: String?) -> Bool {
    var isFolder = ObjCBool(true)
    let isExist = FileManager.default.fileExists(atPath: cassettePath ?? "", isDirectory: &isFolder)
    // The above "&" mutates the "isFolder" value to the real one received by the "isExist".
    let isReadable = FileManager.default.isReadableFile(atPath: cassettePath ?? "")
    let result = !isFolder.boolValue && isExist && isReadable
    if !result {
      Broadcaster.shared.confirmLmMgrCassettePathInvalidity(cassettePath ?? "")
    } else {
      Broadcaster.shared.clearLmMgrCassettePathInvalidity()
    }
    return result
  }

  // 檢查給定的目錄是否存在寫入合規性、且糾偏，不接受任何傳入變數。
  public static var userDataFolderExists: Bool {
    let folderPath = Self.dataFolderPath(isDefaultFolder: false)
    var isFolder = ObjCBool(false)
    var folderExist = FileManager.default.fileExists(atPath: folderPath, isDirectory: &isFolder)
    // The above "&" mutates the "isFolder" value to the real one received by the "folderExist".
    // 發現目標路徑不是目錄的話：
    // 如果要找的目標路徑是原廠目標路徑的話，先將這個路徑的所指對象更名、再認為目錄不存在。
    // 如果要找的目標路徑不是原廠目標路徑的話，則直接報錯。
    if folderExist, !isFolder.boolValue {
      do {
        if dataFolderPath(isDefaultFolder: false)
          == dataFolderPath(isDefaultFolder: true) {
          let formatter = DateFormatter()
          formatter.dateFormat = "YYYYMMDD-HHMM'Hrs'-ss's'"
          let dirAlternative = folderPath + formatter.string(from: Date())
          try FileManager.default.moveItem(atPath: folderPath, toPath: dirAlternative)
        } else {
          throw folderPath
        }
      } catch {
        print("Failed to make path available at: \(error)")
        return false
      }
      folderExist = false
    }
    if !folderExist {
      do {
        try FileManager.default.createDirectory(
          atPath: folderPath,
          withIntermediateDirectories: true,
          attributes: nil
        )
      } catch {
        print("Failed to create folder: \(error)")
        return false
      }
    }
    return true
  }

  // MARK: - 用以讀取使用者片語檔案目錄的函式，會自動對 PrefMgr 當中的參數糾偏。

  // 當且僅當 PrefMgr 當中的參數不合規（比如非實在路徑、或者無權限寫入）時，才會糾偏。

  public static let appSupportURL = FileManager.default.urls(
    for: .applicationSupportDirectory,
    in: .userDomainMask
  )[0]

  public static func dataFolderPath(isDefaultFolder: Bool) -> String {
    if #available(macOS 10.15, *), OSUtils.isRunningUnitTests {
      return unitTestFolderPath(isDefaultFolder: isDefaultFolder)
    }
    var userDictPathSpecified = PrefMgr.shared.userDataFolderSpecified.expandingTildeInPath
    var userDictPathDefault =
      Self.appSupportURL.appendingPathComponent("vChewing").path.expandingTildeInPath

    userDictPathDefault.ensureTrailingSlash()
    userDictPathSpecified.ensureTrailingSlash()

    // 空值（含空字串補尾斜槓後變成 "/" 的情形）等同於「從未指定」：不經合規性驗證、
    // 不廣播失效事件，直接採用預設目錄；並順手清除殘留在 prefs 的空值與失效廣播。
    if Self.userDataFolderPathIsEffectivelyUnset(userDictPathSpecified) {
      if !isDefaultFolder {
        OSUtils.defaultsStore.removeObject(forKey: UserDef.kUserDataFolderSpecified.rawValue)
        Broadcaster.shared.clearLmMgrDataFolderPathInvalidity()
      }
      return userDictPathDefault
    }

    if (userDictPathSpecified == userDictPathDefault)
      || isDefaultFolder {
      return userDictPathDefault
    }
    if OSUtils.defaultsStore.object(forKey: UserDef.kUserDataFolderSpecified.rawValue) != nil {
      BookmarkManager.shared.loadBookmarks()
      if Self.checkIfSpecifiedUserDataFolderValid(userDictPathSpecified) {
        return userDictPathSpecified
      }
      OSUtils.defaultsStore.removeObject(forKey: UserDef.kUserDataFolderSpecified.rawValue)
    }
    return userDictPathDefault
  }

  public static func cassettePath() -> String {
    let rawCassettePath = PrefMgr.shared.cassettePath.expandingTildeInPath
    if OSUtils.defaultsStore.object(forKey: UserDef.kCassettePath.rawValue) != nil {
      BookmarkManager.shared.loadBookmarks()
      if Self.checkCassettePathValidity(rawCassettePath) { return rawCassettePath }
      // External path failed (e.g. iCloud Drive bookmark stale); try internal cache.
      let cached = Self.cachedCassetteFilePath(for: rawCassettePath)
      if Self.isFileReadable(cached) {
        Broadcaster.shared.clearLmMgrCassettePathInvalidity()
        return cached
      }
      OSUtils.defaultsStore.removeObject(forKey: UserDef.kCassettePath.rawValue)
    }
    return ""
  }

  public static func resolveUserSpecifiedURL(_ url: URL) -> URL {
    guard url.isFileURL else { return url }
    return url.resolvingSymlinksInPath().standardizedFileURL
  }

  // MARK: - Cassette file internal cache (iCloud Drive bookmark workaround)

  /// Directory for cached cassette files inside App Support (no bookmark needed).
  public static var cassetteCacheDirectoryURL: URL {
    if #available(macOS 10.15, *), OSUtils.isRunningUnitTests {
      return unitTestDataURL(isDefaultFolder: true).appendingPathComponent("Cassettes")
    }
    return appSupportURL.appendingPathComponent("vChewing/Cassettes")
  }

  /// Import (copy) a cassette file to the internal cache directory.
  /// Returns `true` on success. Silently skips if source and destination are the same file.
  @discardableResult
  public static func importCassetteFileToCache(from sourceURL: URL) -> Bool {
    let cacheDir = cassetteCacheDirectoryURL
    do {
      try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
    } catch {
      return false
    }
    let destURL = cacheDir.appendingPathComponent(sourceURL.lastPathComponent)
    guard sourceURL.path != destURL.path else { return true }
    do {
      if FileManager.default.fileExists(atPath: destURL.path) {
        try FileManager.default.removeItem(at: destURL)
      }
      try FileManager.default.copyItem(at: sourceURL, to: destURL)
      return true
    } catch {
      return false
    }
  }

  /// Returns the cached cassette file path derived from an external path's filename.
  private static func cachedCassetteFilePath(for externalPath: String) -> String {
    guard !externalPath.isEmpty else { return "" }
    let fileName = URL(fileURLWithPath: externalPath).lastPathComponent
    guard !fileName.isEmpty else { return "" }
    return cassetteCacheDirectoryURL.appendingPathComponent(fileName).path
  }

  /// Check if a file is readable without firing broadcaster side effects.
  private static func isFileReadable(_ path: String) -> Bool {
    guard !path.isEmpty else { return false }
    var isFolder = ObjCBool(true)
    let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isFolder)
    return exists && !isFolder.boolValue && FileManager.default.isReadableFile(atPath: path)
  }

  public static func cassetteAccessFailureDescription(path: String? = nil) -> String {
    pathGuidanceDescription(baseKey: "i18n:LXMgr.accessFailure.cassette.description", path: path)
  }

  public static func cassettePathInvalidityDescription(path: String? = nil) -> String {
    pathGuidanceDescription(baseKey: "i18n:LXMgr.pathInvalidityFound.cassette.description", path: path)
  }

  public static func userDataFolderInvalidityDescription(path: String? = nil) -> String {
    pathGuidanceDescription(
      baseKey: "i18n:LXMgr.pathInvalidityFound.userDataFolder.description",
      path: path
    )
  }

  private static func pathGuidanceDescription(baseKey: String, path: String?) -> String {
    let base = baseKey.i18n
    guard let path else { return base }
    var resultStack: [String] = [
      base,
      "→ \(path)",
    ]
    if iCloudMirroredPathSuspected(path) {
      resultStack.append("i18n:LXMgr.pathInvalidityFound.iCloudDriveManagedPathAdvice".i18n)
    }
    resultStack.append("i18n:LXMgr.pathInvalidityFound.suggestVerifyingSystemPrivacySettings".i18n)
    return resultStack.joined(separator: "\n\n")
  }

  private static func iCloudMirroredPathSuspected(_ path: String) -> Bool {
    if let override = Self.iCloudPathDetectionOverride {
      return override(path)
    }

    let expanded = path.expandingTildeInPath
    guard !expanded.isEmpty else { return false }
    let resolved = (expanded as NSString).resolvingSymlinksInPath
    let normalized = URL(fileURLWithPath: resolved).standardizedFileURL.path
    let homeURL = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
    let cloudDocsRoot = homeURL.appendingPathComponent("Library", isDirectory: true)
      .appendingPathComponent("Mobile Documents", isDirectory: true)
      .appendingPathComponent("com~apple~CloudDocs", isDirectory: true).path
    if normalized == cloudDocsRoot || normalized.hasPrefix(cloudDocsRoot + "/") {
      return true
    }

    let mirroredRoots = [
      homeURL.appendingPathComponent("Documents", isDirectory: true).path,
      homeURL.appendingPathComponent("Desktop", isDirectory: true).path,
    ]
    let isMirroredHomeFolder = mirroredRoots.contains { root in
      normalized == root || normalized.hasPrefix(root + "/")
    }
    guard isMirroredHomeFolder else { return false }
    return isICloudDesktopDocumentsSyncEnabled(homeURL: homeURL)
  }

  private static func isICloudDesktopDocumentsSyncEnabled(homeURL: URL) -> Bool {
    let attributeNames = ["com.apple.icloud.desktop", "com.apple.icloud.documents"]
    let mirrorRoots = [
      homeURL.appendingPathComponent("Desktop", isDirectory: true).path,
      homeURL.appendingPathComponent("Documents", isDirectory: true).path,
    ]
    return mirrorRoots.contains { rootPath in
      attributeNames.contains { attributeName in
        hasExtendedAttribute(named: attributeName, atPath: rootPath)
      }
    }
  }

  private static func hasExtendedAttribute(named name: String, atPath path: String) -> Bool {
    getxattr(path, name, nil, 0, 0, 0) >= 0
  }

  // MARK: - 重設使用者片語檔案目錄

  /// 將舊目錄的使用者片語檔案內容合併至新目錄的對應檔案。
  /// 合併策略為 append 模式（新目錄檔案內容在前，舊目錄內容追加在後）。
  /// - Parameters:
  ///   - oldPath: 舊的使用者資料目錄路徑。
  ///   - newPath: 新的使用者資料目錄路徑。
  /// - Returns: 成功合併的檔案數量。
  @discardableResult
  public static func migrateUserDataFrom(oldPath: String, to newPath: String) -> Int {
    var migratedCount = 0
    for type in LXAssembly.ReplaceableUserDataType.allCases {
      for mode in Shared.InputMode.validCases {
        if mergeUserDataFile(
          oldURL: userDictDataURL(mode: mode, type: type, basePath: oldPath),
          newURL: userDictDataURL(mode: mode, type: type, basePath: newPath),
          label: "\(type) for \(mode)"
        ) {
          migratedCount += 1
        }
      }
    }
    return migratedCount
  }

  /// 將舊目錄某一份使用者資料併入新目錄之同名檔（新檔內容在前、舊檔內容追加在後）。
  /// - Returns: 是否實際併入（舊檔不存在、新檔不存在、或舊檔全為空白／斷行時皆為假）。
  private static func mergeUserDataFile(oldURL: URL, newURL: URL, label: String) -> Bool {
    guard FileManager.default.isReadableFile(atPath: oldURL.path),
          FileManager.default.isReadableFile(atPath: newURL.path) else { return false }
    do {
      // 直接以位元組讀取與拼接：非法 UTF-8 位元組原樣保留（不再經 String 解碼成 U+FFFD）。
      let oldBytes = [UInt8](try Data(contentsOf: oldURL))
      let newBytes = [UInt8](try Data(contentsOf: newURL))
      // 跳過空檔案（byte 層級：全為空白／斷行字元即視為空）。
      guard !isOnlyWhitespaceAndNewlines(oldBytes) else { return false }
      var merged = newBytes
      merged.append(0x0A)
      merged.append(contentsOf: oldBytes)
      try Data(merged).write(to: newURL, options: .atomic)
      return true
    } catch {
      vCLog("Failed to migrate \(label): \(error)")
      return false
    }
  }

  /// 判斷給定位元組是否全為空白／斷行字元（對齊 `CharacterSet.whitespacesAndNewlines` 的 UTF-8 位元組集合）。
  private static func isOnlyWhitespaceAndNewlines(_ bytes: [UInt8]) -> Bool {
    var index = 0
    while index < bytes.count {
      let b = bytes[index]
      if b < 0x80 {
        if !(b == 0x09 || b == 0x0A || b == 0x0B || b == 0x0C || b == 0x0D || b == 0x20) { return false }
        index += 1
      } else if b == 0xC2, index + 1 < bytes.count, bytes[index + 1] == 0x85 || bytes[index + 1] == 0xA0 {
        index += 2 // U+0085／U+00A0
      } else if b == 0xE1, index + 2 < bytes.count, bytes[index + 1] == 0x9A, bytes[index + 2] == 0x80 {
        index += 3 // U+1680
      } else if b == 0xE2, index + 2 < bytes.count, bytes[index + 1] == 0x80, bytes[index + 2] >= 0x80,
                bytes[index + 2] <= 0x8A {
        index += 3 // U+2000–U+200A
      } else if b == 0xE2, index + 2 < bytes.count, bytes[index + 1] == 0x80,
                bytes[index + 2] == 0xA8 || bytes[index + 2] == 0xA9 || bytes[index + 2] == 0xAF {
        index += 3 // U+2028／U+2029／U+202F
      } else if b == 0xE2, index + 2 < bytes.count, bytes[index + 1] == 0x81, bytes[index + 2] == 0x9F {
        index += 3 // U+205F
      } else if b == 0xE3, index + 2 < bytes.count, bytes[index + 1] == 0x80, bytes[index + 2] == 0x80 {
        index += 3 // U+3000
      } else {
        return false
      }
    }
    return true
  }

  public static func resetSpecifiedUserDataFolder() {
    // 在重設前，請確保先停止所有先前啟動的 security-scoped 存取（避免殘留權限）
    BookmarkManager.shared.stopAllSecurityScopedAccesses()

    OSUtils.defaultsStore.set(
      dataFolderPath(isDefaultFolder: true),
      forKey: UserDef.kUserDataFolderSpecified.rawValue
    )
    Self.initUserLexicons()
  }

  public static func resetCassettePath() {
    // 停止先前的 security-scope 存取，以避免權限或資源洩漏
    BookmarkManager.shared.stopAllSecurityScopedAccesses()
    // Clean up cached cassette file before clearing the path.
    let rawPath = PrefMgr.shared.cassettePath.expandingTildeInPath
    if !rawPath.isEmpty {
      let cached = cachedCassetteFilePath(for: rawPath)
      if !cached.isEmpty, cached != rawPath {
        try? FileManager.default.removeItem(atPath: cached)
      }
    }
    OSUtils.defaultsStore.set("", forKey: UserDef.kCassettePath.rawValue)
    Self.loadCassetteData()
  }

  // MARK: - 寫入使用者檔案

  /// 就地加詞／降權／升權／濾除之落盤。
  ///
  /// **本函式不在呼叫端之執行緒上碰磁碟**（P345）：決策——語言模組查詢、目標路徑、跨簡繁轉換
  /// ——於此（主執行緒）完成，落盤與其後續之資料重載則整批派至
  /// ``LXAssembly/userDataWriteQueue``。故其回傳值之語義由「已寫入成功」改為「已受理」：
  /// IMK 之鍵盤事件鏈路只認受理與否，磁碟之成敗於寫入巷上記錄。
  ///
  /// 之所以要這樣切：就地加詞／濾除是**打字過程中**的操作，而它一次會觸發兩支檔案之追加與
  /// 一次整檔重載（含格式整理）；使用者資料若落在極慢或已失效的卷上，這串工作便足以讓整個
  /// 輸入法行程失去回應（GH Issue #625）。寫入巷是序列的，故同一批操作之先後次序不變。
  @discardableResult
  public static func writeUserPhrasesAtOnce(
    _ userPhrase: UserPhraseInsertable, areWeFiltering: Bool
  )
    -> Bool {
    guard let primaryPlan = userPhrase.makeWritePlan(toFilter: areWeFiltering) else { return false }
    guard let convertedPlan = userPhrase.crossConverted.makeWritePlan(toFilter: areWeFiltering)
    else { return false }
    // 重載對象取決於「剛才動的是哪一支檔」：移出濾除清單者動的是濾除清單，加入濾除者亦然，
    // 升權／降權動的才是片語表。此處不得以 `areWeFiltering` 一概而論——移出濾除清單之呼叫端
    // 傳的是 `false`，但動到的仍是濾除清單（P345；舊制由 `removeFromFilter` 內之同步重載兜住）。
    let reloadType: LXAssembly.ReplaceableUserDataType =
      switch primaryPlan.kind {
      case .unfilter: .theFilter
      case .append: areWeFiltering ? .theFilter : .thePhrases
      }
    let primaryRow = primaryPlan.cells.joined(separator: " ")
    let convertedRow = convertedPlan.cells.joined(separator: " ")
    let writeKind = primaryPlan.kind
    let theInputMode = userPhrase.inputMode
    LXAssembly.withUserDataWriteQueueAsync {
      let primaryOutcome = LXAssembly.UserPhraseFileWriter.perform(primaryPlan)
      let convertedOutcome = LXAssembly.UserPhraseFileWriter.perform(convertedPlan)
      asyncOnMain {
        guard primaryOutcome.isSucceeded, convertedOutcome.isSucceeded else {
          let reason = "\(primaryOutcome) \(convertedOutcome)"
          vCLog("UserPhrasesAtOnce: Failed to write phrase data. \(reason)")
          // 該次按鍵早已回報 IMK，成敗只得另行通報。
          Self.userDataWriteFailureReporter?(reason)
          return
        }
        if PrefMgr.shared.phraseEditorAutoReloadExternalModifications {
          Broadcaster.shared.postEventForReloadingPhraseEditor()
        }
        // 增量套用：只把剛才那一列收進記憶體索引（不重讀整檔、不重解析既有列）。
        // 任一環節不合格即退回整檔重載——重載本身亦為非同步，讀檔與整理都在寫入巷上。
        let incrementalApplied = Self.applyUserPhraseRowIncrementally(
          row: (primaryRow, convertedRow),
          inputMode: theInputMode,
          kind: writeKind,
          isFiltering: areWeFiltering
        )
        guard !incrementalApplied else { return }
        Self.loadUserPhrasesData(type: reloadType, async: true)
      }
    }
    return true
  }

  /// 把剛才落盤的那一列就地收進兩個語言模組（正體與跨簡繁各一），不重讀整檔。
  ///
  /// - Parameters:
  ///   - row: 正體與跨簡繁之兩列內容。
  ///   - inputMode: 該次操作之輸入模式（跨簡繁者取其 `reversed`）。
  ///   - kind: 追加或移出。
  ///   - isFiltering: 追加者是否進濾除清單。
  /// - Returns: 兩邊皆成功才回傳真；否則呼叫端應退回整檔重載。
  @discardableResult
  static func applyUserPhraseRowIncrementally(
    row: (primary: String, converted: String),
    inputMode: Shared.InputMode,
    kind: LXAssembly.UserPhraseFileWriter.Kind,
    isFiltering: Bool
  )
    -> Bool {
    let primaryLexicon = inputMode.lexicon
    let convertedLexicon = inputMode.reversed.lexicon
    switch kind {
    case .append:
      let primaryApplied = primaryLexicon.insertUserDataRow(row.primary, isFiltering: isFiltering)
      let convertedApplied = convertedLexicon.insertUserDataRow(
        row.converted, isFiltering: isFiltering
      )
      return primaryApplied && convertedApplied
    case .unfilter:
      let primaryApplied = primaryLexicon.removeFilteredUserDataRow(row.primary)
      let convertedApplied = convertedLexicon.removeFilteredUserDataRow(row.converted)
      return primaryApplied && convertedApplied
    }
  }

  // MARK: - 藉由語彙編輯器開啟使用者檔案

  private static func checkIfUserFilesExistBeforeOpening() -> Bool {
    if !Self.chkUserLMFilesExist(.imeModeCHS)
      || !Self.chkUserLMFilesExist(.imeModeCHT) {
      let content = String(
        format: "i18n:ErrorMessage.CheckPermission:%@".i18n,
        Self.dataFolderPath(isDefaultFolder: false)
      )
      asyncOnMain {
        let alert = NSAlert()
        alert.messageText = "i18n:ErrorMessage.UnableToCreateUserPhraseFile".i18n
        alert.informativeText = content
        alert.addButton(withTitle: "i18n:Common.OK".i18n)
        alert.runModal()
        NSApp.popup()
      }
      return false
    }
    return true
  }

  public static func openUserDictFile(
    type: LXAssembly.ReplaceableUserDataType,
    dual: Bool = false,
    alt: Bool
  ) {
    let app: FileOpenMethod = alt ? .textEdit : .finder
    openPhraseFile(fromURL: userDictDataURL(mode: IMEApp.currentInputMode, type: type), using: app)
    guard dual else { return }
    openPhraseFile(
      fromURL: userDictDataURL(mode: IMEApp.currentInputMode.reversed, type: type),
      using: app
    )
  }

  /// 用指定應用開啟指定檔案。
  /// - Parameters:
  ///   - url: 檔案 URL。
  ///   - FileOpenMethod: 指定 App 應用。
  public static func openPhraseFile(fromURL url: URL, using app: FileOpenMethod) {
    if !Self.checkIfUserFilesExistBeforeOpening() { return }
    asyncOnMain {
      app.open(url: url)
    }
  }

  // MARK: - 檢查具體的使用者片語檔案是否存在

  /// 取得使用者資料範本檔之位置。
  ///
  /// 一般使用者片語範本平鋪於 `Bundle.main`；關聯詞範本（`template-associatedPhrases-*`）
  /// 隨原廠核心辭典一同注入 `MainAssembly4Darwin_MainAssembly4Darwin.bundle`，故須再查
  /// `Bundle.currentSPM`（與 `getBundleDataPath` 同一個 bundle）。
  private static func templateFileURL(
    named basename: String,
    withExtension ext: String = "txt"
  )
    -> URL? {
    Bundle.main.url(forResource: basename, withExtension: ext)
      ?? Bundle.currentSPMURL(forResource: basename, withExtension: ext)
  }

  private static func ensureFileExists(
    _ fileURL: URL, deployTemplate templateBasename: String = "1145141919810",
    extension ext: String = "txt"
  )
    -> Bool {
    let filePath = fileURL.path
    if !FileManager.default.fileExists(atPath: filePath) {
      let templateURL = templateFileURL(named: templateBasename, withExtension: ext)
      var templateData = Data("".utf8)
      if templateBasename != "" {
        do {
          try templateData = Data(contentsOf: templateURL ?? URL(fileURLWithPath: ""))
        } catch {
          templateData = Data("".utf8)
        }
        do {
          try LXAssembly.withFileHandleQueueSync {
            try templateData.write(to: URL(fileURLWithPath: filePath))
          }
        } catch {
          vCLog("Failed to write template data to: \(filePath)")
          return false
        }
      }
    }
    return true
  }

  @discardableResult
  public static func chkUserLMFilesExist(_ mode: Shared.InputMode) -> Bool {
    if !userDataFolderExists {
      return false
    }
    /// CandidateNode 資料與 PerceptionOverrideModel 漸退模組資料檔案不需要強行確保存在。
    /// 前者的話，需要該檔案存在的人自己會建立。
    /// 後者的話，你在敲字時自己就會建立。
    var failed = false
    caseCheck: for type in LXAssembly.ReplaceableUserDataType.allCases {
      let templateName = Self.templateName(for: type, mode: mode)
      if !ensureFileExists(userDictDataURL(mode: mode, type: type), deployTemplate: templateName) {
        failed = true
        break caseCheck
      }
    }
    return !failed
  }

  /// 該型別之使用者資料檔的範本資源位置（不存在者為 `nil`）。
  ///
  /// 供使用者資料寫入巷於「目標檔不存在」時鋪底——該巷不得回頭詢問語言模組，
  /// 故範本位置須隨落盤計畫一併備妥。
  public static func templateURL(
    for type: LXAssembly.ReplaceableUserDataType,
    mode: Shared.InputMode
  )
    -> URL? {
    let basename = templateName(for: type, mode: mode)
    guard !basename.isEmpty else { return nil }
    return templateFileURL(named: basename)
  }

  internal static func templateName(
    for type: LXAssembly.ReplaceableUserDataType,
    mode: Shared.InputMode
  )
    -> String {
    switch type {
    case .thePhrases: return kTemplateNameUserPhrases
    case .theFilter: return kTemplateNameUserFilterList
    case .theReplacements: return kTemplateNameUserReplacements
    case .theSymbols: return kTemplateNameUserSymbolPhrases
    case .theCandidateSequence: return kTemplateNameCandidateSequence
    case .theAssociates:
      return mode == .imeModeCHS ? kTemplateNameUserAssociatesCHS : kTemplateNameUserAssociatesCHT
    }
  }
}

// MARK: - 將當前輸入法的所有使用者片語辭典資料傾印成 JSON

// 唯音輸入法並非可永續的專案。用單個 JSON 檔案遷移資料的話，可方便其他程式開發者們實作相關功能。

extension LXMgr {
  @discardableResult
  public static func dumpUserDictDataToJSON(
    print: Bool = false,
    all: Bool
  )
    -> String? {
    var summarizedDict = [LXAssembly.UserDictionarySummarized]()
    Shared.InputMode.allCases.forEach { mode in
      guard mode != .imeModeNULL else { return }
      summarizedDict.append(mode.lexicon.summarize(all: all))
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = .prettyPrinted
    if #available(macOS 10.13, *) {
      encoder.outputFormatting.insert(.sortedKeys)
    }
    guard let data = try? encoder.encode(summarizedDict) else { return nil }
    guard let outputStr = String(data: data, encoding: .utf8) else { return nil }
    if print { Swift.print(outputStr) }
    return outputStr
  }
}
