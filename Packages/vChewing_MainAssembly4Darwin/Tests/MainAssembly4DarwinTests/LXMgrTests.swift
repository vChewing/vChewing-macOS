// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import Foundation
import Shared
import Testing

@testable import MainAssembly4Darwin

// MARK: - LXMgrTests

/// LXMgr（Darwin 宿主的使用者資料管理器）單元測試。
///
/// 收納原 `MainAssemblyTests` 的 001 家族——使用者資料沙盒 IO、磁帶快取路徑與退路、
/// iCloud 指引、符號連結解析、使用者資料夾規格空值判定——與原 `LXMgrMigrateTests`
/// 的位元組級使用者資料遷移。測試編號沿用原檔，便於與歷史紀錄對照。
@Suite(.serialized)
final class LXMgrTests {
  // MARK: Lifecycle

  init() {
    OSUtils.defaultsStore = InMemoryDefaultsStore()
    OSUtils.isRunningUnitTests = true
    UserDef.resetAll()
    // 生產路徑的 LXMgr.shared 已改由 phraseEditorDelegateProvider 延遲實體化；
    // 測試需要其 KVO 觀察器在場以錄製路徑失效警示，故在此顯式武裝。
    _ = LXMgr.shared
    LXMgr.prepareForUnitTests()
    LXMgr.resetRecordedPathInvalidityAlerts()
  }

  deinit {
    mainSync {
      LXMgr.resetAfterUnitTests()
      LXMgr.resetRecordedPathInvalidityAlerts()
    }
    OSUtils.isRunningUnitTests = false
  }

  // MARK: Internal

  @Test
  func test011_LXMgr_UnitTestSandboxIO() throws {
    let directories = [
      (label: "default", url: LXMgr.unitTestDataURL(isDefaultFolder: true)),
      (label: "custom", url: LXMgr.unitTestDataURL(isDefaultFolder: false)),
    ]
    let fileManager = FileManager.default

    for (label, folderURL) in directories {
      let path = folderURL.path
      var isDirectory = ObjCBool(false)
      #expect(
        fileManager.fileExists(atPath: path, isDirectory: &isDirectory),
        "Missing \(label) folder at: \(path)"
      )
      #expect(isDirectory.boolValue, "Path is not directory for \(label) folder at: \(path)")
      #expect(
        fileManager.isReadableFile(atPath: path),
        "Unreadable \(label) folder at: \(path)"
      )
      #expect(
        fileManager.isWritableFile(atPath: path),
        "Unwritable \(label) folder at: \(path)"
      )

      let payload = "io-check-\(UUID().uuidString)"
      let fileURL = folderURL.appendingPathComponent("io-check-\(UUID().uuidString).txt")

      try Data(payload.utf8).write(to: fileURL, options: [.atomic])
      let readBack = try String(contentsOf: fileURL, encoding: .utf8)
      #expect(readBack == payload, "Mismatched content for \(label) folder at: \(path)")
      try fileManager.removeItem(at: fileURL)
    }
  }

  @Test
  func test012_LXMgr_CassetteCacheUsesUnitTestSandbox() {
    let expectedURL = LXMgr.unitTestDataURL(isDefaultFolder: true).appendingPathComponent("Cassettes")
    #expect(LXMgr.cassetteCacheDirectoryURL.path == expectedURL.path)
  }

  @Test
  func test013_LXMgr_CassettePathFallsBackToCachedCopy() throws {
    let fileManager = FileManager.default
    let externalURL = LXMgr.unitTestDataURL(isDefaultFolder: false)
      .appendingPathComponent("phase25-fallback-\(UUID().uuidString).cin2")
    let cacheURL = LXMgr.cassetteCacheDirectoryURL.appendingPathComponent(externalURL.lastPathComponent)

    defer {
      try? fileManager.removeItem(at: externalURL)
      try? fileManager.removeItem(at: cacheURL)
      LXMgr.resetCassettePath()
    }

    try fileManager.createDirectory(
      at: LXMgr.cassetteCacheDirectoryURL,
      withIntermediateDirectories: true
    )
    try Data("phase25-fallback".utf8).write(to: externalURL, options: [.atomic])
    #expect(LXMgr.importCassetteFileToCache(from: externalURL))

    PrefMgr.shared.cassettePath = externalURL.path
    try fileManager.removeItem(at: externalURL)

    #expect(LXMgr.cassettePath() == cacheURL.path)

    // Verify that a path-invalidity alert was captured (instead of a blocking modal).
    let cassetteAlerts = LXMgr.recordedPathInvalidityAlerts.filter {
      $0.infoText.contains(externalURL.lastPathComponent)
    }
    #expect(
      !cassetteAlerts.isEmpty,
      "Expected a cassette-path-invalidity alert for \(externalURL.lastPathComponent)."
    )
  }

  @Test
  func test014_LXMgr_ResetCassettePathKeepsDirectCacheSource() throws {
    let fileManager = FileManager.default
    let cacheURL = LXMgr.cassetteCacheDirectoryURL
      .appendingPathComponent("phase25-direct-cache-\(UUID().uuidString).cin2")

    defer {
      try? fileManager.removeItem(at: cacheURL)
      LXMgr.resetCassettePath()
    }

    try fileManager.createDirectory(
      at: LXMgr.cassetteCacheDirectoryURL,
      withIntermediateDirectories: true
    )
    try Data("phase25-direct-cache".utf8).write(to: cacheURL, options: [.atomic])

    PrefMgr.shared.cassettePath = cacheURL.path
    LXMgr.resetCassettePath()

    #expect(fileManager.fileExists(atPath: cacheURL.path))
  }

  @Test
  func test015_LXMgr_ResetCassettePathRemovesImportedCacheCopy() throws {
    let fileManager = FileManager.default
    let externalURL = LXMgr.unitTestDataURL(isDefaultFolder: false)
      .appendingPathComponent("phase25-reset-\(UUID().uuidString).cin2")
    let cacheURL = LXMgr.cassetteCacheDirectoryURL.appendingPathComponent(externalURL.lastPathComponent)

    defer {
      try? fileManager.removeItem(at: externalURL)
      try? fileManager.removeItem(at: cacheURL)
      LXMgr.resetCassettePath()
    }

    try fileManager.createDirectory(
      at: LXMgr.cassetteCacheDirectoryURL,
      withIntermediateDirectories: true
    )
    try Data("phase25-reset".utf8).write(to: externalURL, options: [.atomic])
    #expect(LXMgr.importCassetteFileToCache(from: externalURL))

    PrefMgr.shared.cassettePath = externalURL.path
    LXMgr.resetCassettePath()

    #expect(fileManager.fileExists(atPath: externalURL.path))
    #expect(!fileManager.fileExists(atPath: cacheURL.path))
  }

  @Test
  func test016_LXMgr_CassetteAccessFailureAddsICloudGuidanceForCloudDocsPaths() {
    let mirroredPath = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
      .appendingPathComponent("Library", isDirectory: true)
      .appendingPathComponent("Mobile Documents", isDirectory: true)
      .appendingPathComponent("com~apple~CloudDocs", isDirectory: true)
      .appendingPathComponent("phase25-guidance.cin2")
      .path
    let advice = "i18n:LXMgr.pathInvalidityFound.iCloudDriveManagedPathAdvice".i18n
    let privacySuggestion = "i18n:LXMgr.pathInvalidityFound.suggestVerifyingSystemPrivacySettings".i18n
    let description = LXMgr.cassetteAccessFailureDescription(path: mirroredPath)

    #expect(description.contains(advice))
    #expect(description.contains(privacySuggestion))
  }

  @Test
  func test017_LXMgr_CassetteAccessFailureAddsICloudGuidanceForMirroredFoldersWhenSyncEnabled() {
    let originalOverride = LXMgr.iCloudPathDetectionOverride
    LXMgr.iCloudPathDetectionOverride = { candidatePath in
      candidatePath.contains("/Documents/")
    }
    defer { LXMgr.iCloudPathDetectionOverride = originalOverride }

    let mirroredPath = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
      .appendingPathComponent("Documents", isDirectory: true)
      .appendingPathComponent("phase25-mirrored-guidance.cin2")
      .path
    let advice = "i18n:LXMgr.pathInvalidityFound.iCloudDriveManagedPathAdvice".i18n
    let privacySuggestion = "i18n:LXMgr.pathInvalidityFound.suggestVerifyingSystemPrivacySettings".i18n
    let description = LXMgr.cassetteAccessFailureDescription(path: mirroredPath)

    #expect(description.contains(advice))
    #expect(description.contains(privacySuggestion))
  }

  @Test
  func test018_LXMgr_CassetteAccessFailureSkipsICloudGuidanceOutsideMirroredFolders() {
    let originalOverride = LXMgr.iCloudPathDetectionOverride
    LXMgr.iCloudPathDetectionOverride = { _ in false }
    defer { LXMgr.iCloudPathDetectionOverride = originalOverride }

    let localPath = LXMgr.unitTestDataURL(isDefaultFolder: false)
      .appendingPathComponent("phase25-local-guidance.cin2")
      .path
    let base = "i18n:LXMgr.accessFailure.cassette.description".i18n
    let advice = "i18n:LXMgr.pathInvalidityFound.iCloudDriveManagedPathAdvice".i18n
    let privacySuggestion = "i18n:LXMgr.pathInvalidityFound.suggestVerifyingSystemPrivacySettings".i18n
    let description = LXMgr.cassetteAccessFailureDescription(path: localPath)

    #expect(description.contains(base))
    #expect(!description.contains(advice))
    #expect(description.contains(privacySuggestion))
  }

  @Test
  func test019_LXMgr_ResolveUserSpecifiedURLResolvesCassetteSymlink() throws {
    let fileManager = FileManager.default
    let baseURL = LXMgr.unitTestDataURL(isDefaultFolder: false)
    let targetURL = baseURL.appendingPathComponent("phase25-real-\(UUID().uuidString).cin2")
    let symlinkURL = baseURL.appendingPathComponent("phase25-link-\(UUID().uuidString).cin2")

    defer {
      try? fileManager.removeItem(at: symlinkURL)
      try? fileManager.removeItem(at: targetURL)
    }

    try Data("phase25-symlink-target".utf8).write(to: targetURL, options: [.atomic])
    try fileManager.createSymbolicLink(atPath: symlinkURL.path, withDestinationPath: targetURL.path)

    let resolvedURL = LXMgr.resolveUserSpecifiedURL(symlinkURL)

    #expect(resolvedURL.path == targetURL.standardizedFileURL.path)
  }

  @Test
  func test020_LXMgr_ResolveUserSpecifiedURLResolvesUserDataFolderSymlink() throws {
    let fileManager = FileManager.default
    let baseURL = LXMgr.unitTestDataURL(isDefaultFolder: false)
    let targetURL = baseURL.appendingPathComponent("phase25-real-folder-\(UUID().uuidString)", isDirectory: true)
    let symlinkURL = baseURL.appendingPathComponent("phase25-link-folder-\(UUID().uuidString)", isDirectory: true)

    defer {
      try? fileManager.removeItem(at: symlinkURL)
      try? fileManager.removeItem(at: targetURL)
    }

    try fileManager.createDirectory(at: targetURL, withIntermediateDirectories: true)
    try fileManager.createSymbolicLink(atPath: symlinkURL.path, withDestinationPath: targetURL.path)

    let resolvedURL = LXMgr.resolveUserSpecifiedURL(symlinkURL)

    #expect(resolvedURL.path == targetURL.standardizedFileURL.path)
  }

  // 單元測試模式下 dataFolderPath() 會提早跳入測試沙盒，無法直接驅動其產品分支；
  // 故直接測試空值判定函式與合規性驗證器的行為（空字串不得被解讀成 "/" 而誤報失效）。

  @Test
  func test021_LXMgr_EmptyUserDataFolderSpecIsEffectivelyUnset() {
    // AppProperty 初次初始化會把空字串預設值寫入 prefs，使「從未指定」看起來像「指定了空路徑」。
    // 空字串與其補尾斜槓產物 "/" 皆必須視為「未指定」。
    #expect(LXMgr.userDataFolderPathIsEffectivelyUnset(""))
    #expect(LXMgr.userDataFolderPathIsEffectivelyUnset("/"))
    #expect(!LXMgr.userDataFolderPathIsEffectivelyUnset("/Users/Shared/vChewing/"))
    #expect(!LXMgr.userDataFolderPathIsEffectivelyUnset("~"))
  }

  @Test
  func test022_LXMgr_EmptyUserDataFolderSpecSkipsValidityAlert() {
    LXMgr.resetRecordedPathInvalidityAlerts()
    defer { LXMgr.resetRecordedPathInvalidityAlerts() }
    Broadcaster.shared.clearLmMgrDataFolderPathInvalidity()

    // 空值（nil／空字串）＝「尚未指定自訂目錄」：視為合規、不得觸發失效警示。
    #expect(LXMgr.checkIfSpecifiedUserDataFolderValid(""))
    #expect(LXMgr.checkIfSpecifiedUserDataFolderValid(nil))
    #expect(LXMgr.recordedPathInvalidityAlerts.isEmpty)

    // 真實存在且可寫入的目錄依然照常通過。
    #expect(
      LXMgr.checkIfSpecifiedUserDataFolderValid(LXMgr.unitTestDataURL(isDefaultFolder: true).path)
    )
    #expect(LXMgr.recordedPathInvalidityAlerts.isEmpty)
  }

  @Test
  func test023_LXMgr_AppPropertyAutoSeedsEmptyDefaultIntoPrefs() {
    // 前提驗證：AppProperty 的 init 會在 key 缺席時把預設值寫入 prefs——這使「從未手動指定」
    // 的 kUserDataFolderSpecified 以空字串形式存在於 prefs，成為被誤讀成 "/" 的來源。
    let defaults = OSUtils.defaultsStore
    defaults.removeObject(forKey: UserDef.kUserDataFolderSpecified.rawValue)
    defer { defaults.removeObject(forKey: UserDef.kUserDataFolderSpecified.rawValue) }
    _ = PrefMgr() // 每次實體化皆會重新觸發所有 @AppProperty 的 seeding。
    #expect(defaults.string(forKey: UserDef.kUserDataFolderSpecified.rawValue) == "")
  }

  // MARK: - 使用者資料遷移

  @Test
  func testMigratePreservesInvalidUTF8() throws {
    // migrateUserDataFrom 全程以位元組進行：非法 UTF-8 位元組原樣保留（不再經 String 解碼成 U+FFFD）。
    let (oldDir, newDir) = try Self.makeDirs()
    defer {
      try? FileManager.default.removeItem(at: oldDir)
      try? FileManager.default.removeItem(at: newDir)
    }

    let type = LXAssembly.ReplaceableUserDataType.theAssociates
    let mode = Shared.InputMode.imeModeCHT
    let oldURL = LXMgr.userDictDataURL(mode: mode, type: type, basePath: oldDir.path)
    let newURL = LXMgr.userDictDataURL(mode: mode, type: type, basePath: newDir.path)

    let newBytes = Array("芳 苑 鄰 香\n".utf8)
    let oldBytes: [UInt8] = Array("芳 芳香 苑\n".utf8) + [0xFF, 0xFE]
    try Data(newBytes).write(to: newURL)
    try Data(oldBytes).write(to: oldURL)

    let migrated = LXMgr.migrateUserDataFrom(oldPath: oldDir.path, to: newDir.path)
    #expect(migrated == 1)
    let merged = try Data(contentsOf: newURL)
    #expect(Array(merged) == newBytes + [0x0A] + oldBytes)
  }

  @Test
  func testMigrateSkipsWhitespaceOnlyOldFile() throws {
    // 舊檔全為空白／斷行時跳過合併（byte 層級空檔判斷，對齊 CharacterSet.whitespacesAndNewlines）。
    let (oldDir, newDir) = try Self.makeDirs()
    defer {
      try? FileManager.default.removeItem(at: oldDir)
      try? FileManager.default.removeItem(at: newDir)
    }

    let type = LXAssembly.ReplaceableUserDataType.theAssociates
    let mode = Shared.InputMode.imeModeCHT
    let oldURL = LXMgr.userDictDataURL(mode: mode, type: type, basePath: oldDir.path)
    let newURL = LXMgr.userDictDataURL(mode: mode, type: type, basePath: newDir.path)

    let newBytes = Array("芳 苑 鄰 香\n".utf8)
    let oldBytes: [UInt8] = Array("\u{3000} \t\n\u{00A0}\u{2028}".utf8) // 全為空白／斷行字元
    try Data(newBytes).write(to: newURL)
    try Data(oldBytes).write(to: oldURL)

    let migrated = LXMgr.migrateUserDataFrom(oldPath: oldDir.path, to: newDir.path)
    #expect(migrated == 0)
    let merged = try Data(contentsOf: newURL)
    #expect(Array(merged) == newBytes) // 舊檔未合併，新檔原樣。
  }

  @Test
  func testMigrateIncludesCandidateSequenceTable() throws {
    // 候選字詞排序表不屬於可熱置換語彙型別，故其遷移另列一條；合併序與其他使用者資料相同。
    let (oldDir, newDir) = try Self.makeDirs()
    defer {
      try? FileManager.default.removeItem(at: oldDir)
      try? FileManager.default.removeItem(at: newDir)
    }

    let mode = Shared.InputMode.imeModeCHT
    let oldURL = LXMgr.userDictDataURL(mode: mode, type: .theCandidateSequence, basePath: oldDir.path)
    let newURL = LXMgr.userDictDataURL(mode: mode, type: .theCandidateSequence, basePath: newDir.path)
    let newBytes = Array("ㄅㄚ 八 巴\n".utf8)
    let oldBytes = Array("ㄅㄚ 巴 八\n".utf8)
    try Data(newBytes).write(to: newURL)
    try Data(oldBytes).write(to: oldURL)

    let migrated = LXMgr.migrateUserDataFrom(oldPath: oldDir.path, to: newDir.path)
    #expect(migrated == 1)
    let merged = try Data(contentsOf: newURL)
    #expect(Array(merged) == newBytes + [0x0A] + oldBytes)
  }

  @Test
  func testCandidateSequenceDataURLNamesFollowInputMode() {
    let base = "/tmp/vChewingTest-candidate-sequence"
    #expect(
      LXMgr.userDictDataURL(mode: .imeModeCHT, type: .theCandidateSequence, basePath: base).lastPathComponent
        == "candidate-sequence-cht.txt"
    )
    #expect(
      LXMgr.userDictDataURL(mode: .imeModeCHS, type: .theCandidateSequence, basePath: base).lastPathComponent
        == "candidate-sequence-chs.txt"
    )
    #expect(
      LXMgr.userDictDataURL(mode: .imeModeNULL, type: .theCandidateSequence, basePath: base).lastPathComponent
        == "candidate-sequence-chs.txt"
    )
  }

  // MARK: - 使用者資料寫入巷（P345）

  /// 就地加詞／濾除之落盤不得卡住呼叫端（P345，GH Issue #625）。
  ///
  /// IMK 之鍵盤事件鏈路（Session 收到 `KBEvent` → 回報 IMK）本該非阻塞；而「就地加詞」係打字
  /// 過程中觸發之操作，一次會牽動兩支使用者資料檔之追加與一次整檔重載。本組測試以「先把寫入巷
  /// 佔住、再量呼叫端耗時」直接證明該鏈路已不再等磁碟。
  @Test
  func test024_LXMgr_UserPhraseWriteDoesNotBlockTheCallingThread() throws {
    let mode = Shared.InputMode.imeModeCHT
    let phrasesURL = LXMgr.userDictDataURL(mode: mode, type: .thePhrases)
    try Data("".utf8).write(to: phrasesURL)

    // 佔住寫入巷：若就地加詞仍在呼叫端之執行緒上等磁碟，本呼叫就會被卡在這裡。
    let releaseGate = DispatchSemaphore(value: 0)
    LXAssembly.withUserDataWriteQueueAsync {
      _ = releaseGate.wait(timeout: .now() + 10)
    }

    let phrase = UserPhraseInsertable(
      keyArray: ["ㄐㄧㄚ", "ㄓㄨ"],
      value: "家主",
      inputMode: mode
    )
    let startingTime = Date()
    let accepted = LXMgr.writeUserPhrasesAtOnce(phrase, areWeFiltering: false)
    let elapsed = Date().timeIntervalSince(startingTime)
    releaseGate.signal()

    #expect(accepted, "落盤計畫於主執行緒備妥後應即受理。")
    #expect(elapsed < 0.1, "就地加詞不得在呼叫端之執行緒上等候磁碟（實測 \(elapsed) 秒）。")

    // 受理之後，寫入巷仍會把資料寫進檔案。
    LXAssembly.drainUserDataWriteQueue()
    let phrasesContent = try String(contentsOf: phrasesURL, encoding: .utf8)
    #expect(phrasesContent.contains("家主 ㄐㄧㄚ-ㄓㄨ"))
  }

  /// 加入濾除清單亦然：受理即返回，落盤於寫入巷上完成。
  @Test
  func test025_LXMgr_PhraseFilteringDoesNotBlockTheCallingThread() throws {
    let mode = Shared.InputMode.imeModeCHT
    let filterURL = LXMgr.userDictDataURL(mode: mode, type: .theFilter)
    try Data("".utf8).write(to: filterURL)

    let releaseGate = DispatchSemaphore(value: 0)
    LXAssembly.withUserDataWriteQueueAsync {
      _ = releaseGate.wait(timeout: .now() + 10)
    }

    let phrase = UserPhraseInsertable(
      keyArray: ["ㄏㄨㄛˋ", "ㄗㄨㄟˋ"],
      value: "獲罪",
      inputMode: mode
    )
    let startingTime = Date()
    let accepted = LXMgr.writeUserPhrasesAtOnce(phrase, areWeFiltering: true)
    let elapsed = Date().timeIntervalSince(startingTime)
    releaseGate.signal()

    #expect(accepted)
    #expect(elapsed < 0.1, "濾除不得在呼叫端之執行緒上等候磁碟（實測 \(elapsed) 秒）。")

    LXAssembly.drainUserDataWriteQueue()
    let filterContent = try String(contentsOf: filterURL, encoding: .utf8)
    #expect(filterContent.contains("獲罪 ㄏㄨㄛˋ-ㄗㄨㄟˋ"))
  }

  @Test
  func testCandidateSequenceTemplateFileIsCreated() throws {
    // `chkUserLMFilesExist` 亦須確保候選字詞排序表存在（範本在測試宿主內缺席時可為空檔）。
    let mode = Shared.InputMode.imeModeCHT
    let url = LXMgr.userDictDataURL(mode: mode, type: .theCandidateSequence)
    try? FileManager.default.removeItem(at: url)
    #expect(LXMgr.chkUserLMFilesExist(mode))
    #expect(FileManager.default.fileExists(atPath: url.path))
  }

  @Test
  func testAssociatedPhraseTemplatesResolveFromSPMResourceBundle() throws {
    // 關聯詞範本隨原廠核心辭典住 `MainAssembly4Darwin_MainAssembly4Darwin.bundle`，
    // 不在 `Bundle.main` 的 `Contents/Resources/`。
    for mode in [Shared.InputMode.imeModeCHS, Shared.InputMode.imeModeCHT] {
      let url = try #require(LXMgr.templateURL(for: .theAssociates, mode: mode))
      let data = try Data(contentsOf: url)
      #expect(!data.isEmpty, "Associated-phrase template for \(mode) must not be empty.")
    }
  }

  @Test
  func testChkUserLMFilesWritesAssociatedPhraseTemplates() throws {
    for mode in [Shared.InputMode.imeModeCHS, Shared.InputMode.imeModeCHT] {
      let url = LXMgr.userDictDataURL(mode: mode, type: .theAssociates)
      try? FileManager.default.removeItem(at: url)
      #expect(LXMgr.chkUserLMFilesExist(mode))
      let templateURL = try #require(LXMgr.templateURL(for: .theAssociates, mode: mode))
      let expected = try Data(contentsOf: templateURL)
      let written = try Data(contentsOf: url)
      #expect(!written.isEmpty)
      #expect(written == expected)
    }
  }

  // MARK: - 增量套用與寫入失敗之通報（P346）

  /// 增量套用：只把該列收進記憶體索引，不必整檔重載。
  @Test
  func test026_LXMgr_UserPhraseRowAppliesIncrementally() {
    let mode = Shared.InputMode.imeModeCHT
    let keyArray = ["ㄑㄩㄝˋ", "ㄕˊ"]
    let value = "乂乂乂乂"
    let row = "\(value) \(keyArray.joined(separator: "-"))"
    defer { _ = mode.lexicon.removeFilteredUserDataRow(row) }

    let applied = LXMgr.applyUserPhraseRowIncrementally(
      row: (primary: row, converted: row),
      inputMode: mode,
      kind: .append,
      isFiltering: true
    )
    #expect(applied)
    #expect(LXMgr.checkIfPhrasePairIsFiltered(userPhrase: value, mode: mode, keyArray: keyArray))
  }

  /// 寫入失敗須經可指派之 lambda 通報（宿主於啟動時指派為 Notifier）。
  @Test
  func test027_LXMgr_UserDataWriteFailureIsReported() async throws {
    let mode = Shared.InputMode.imeModeCHT
    let phrasesURL = LXMgr.userDictDataURL(mode: mode, type: .thePhrases)
    // 讓目標路徑成為目錄：寫入必然失敗。
    try? FileManager.default.removeItem(at: phrasesURL)
    try FileManager.default.createDirectory(at: phrasesURL, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: phrasesURL) }

    var capturedReasons: [String] = []
    var reporterRanOnMainThread = false
    let previousReporter = LXMgr.userDataWriteFailureReporter
    LXMgr.userDataWriteFailureReporter = { reason in
      capturedReasons.append(reason)
      reporterRanOnMainThread = isOnMainQueue()
    }
    defer { LXMgr.userDataWriteFailureReporter = previousReporter }

    let phrase = UserPhraseInsertable(
      keyArray: ["ㄐㄧㄚ", "ㄓㄨ"],
      value: "家主",
      inputMode: mode
    )
    let accepted = LXMgr.writeUserPhrasesAtOnce(phrase, areWeFiltering: false)
    #expect(accepted, "受理與落盤成敗脫鉤：受理即返回。")
    LXAssembly.drainUserDataWriteQueue()
    for _ in 0 ..< 200 where capturedReasons.isEmpty {
      await Task.yield()
      try? await Task.sleep(nanoseconds: 5_000_000)
    }
    #expect(capturedReasons.count == 1, "失敗須通報一次。")
    #expect(capturedReasons.first?.isEmpty == false)
    #expect(reporterRanOnMainThread, "通報須在主執行緒上為之（Notifier 需主執行緒）。")
  }

  // MARK: Private

  private static func makeDirs() throws -> (old: URL, new: URL) {
    let oldDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("vChewingTest_migrate_old_\(UUID().uuidString)")
    let newDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("vChewingTest_migrate_new_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: oldDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: newDir, withIntermediateDirectories: true)
    return (oldDir, newDir)
  }
}
