// (c) 2026 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import Foundation
import Testing

@testable import SettingsUI

// MARK: - RerankSettingsSupportTests

@Suite(.serialized)
struct RerankSettingsSupportTests {
  // MARK: Internal

  @Test
  func testAddingDisabledClientsResolvesExecutableInsideAppBundle() throws {
    let root = try Self.makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }

    let appURL = root.appendingPathComponent("Fake.app", isDirectory: true)
    let contentsURL = appURL.appendingPathComponent("Contents", isDirectory: true)
    let macOSURL = contentsURL.appendingPathComponent("MacOS", isDirectory: true)
    try FileManager.default.createDirectory(at: macOSURL, withIntermediateDirectories: true)
    let info: [String: Any] = [
      "CFBundleIdentifier": "com.example.fake",
      "CFBundleName": "Fake",
      "CFBundleExecutable": "Fake",
      "CFBundlePackageType": "APPL",
      "CFBundleVersion": "1",
      "CFBundleShortVersionString": "1.0",
    ]
    (info as NSDictionary).write(
      to: contentsURL.appendingPathComponent("Info.plist"),
      atomically: true
    )
    let executableURL = macOSURL.appendingPathComponent("Fake")
    try Data([0x7F, 0x45, 0x4C, 0x46]).write(to: executableURL)
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o755],
      ofItemAtPath: executableURL.path
    )

    #expect(RerankSettingsSupport.bundleIdentifier(for: appURL) == "com.example.fake")
    #expect(RerankSettingsSupport.bundleIdentifier(for: executableURL) == "com.example.fake")
    #expect(
      RerankSettingsSupport.addingDisabledClients(
        from: [executableURL],
        to: ["com.example.existing"]
      ) == ["com.example.existing", "com.example.fake"]
    )
  }

  @Test
  func testAddingDisabledClientsIgnoresBareExecutable() throws {
    let root = try Self.makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }

    let executableURL = root.appendingPathComponent("bare-tool")
    try Data([0x7F, 0x45, 0x4C, 0x46]).write(to: executableURL)
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o755],
      ofItemAtPath: executableURL.path
    )

    #expect(RerankSettingsSupport.bundleIdentifier(for: executableURL) == nil)
    #expect(
      RerankSettingsSupport.addingDisabledClients(
        from: [executableURL],
        to: ["com.example.existing"]
      ) == ["com.example.existing"]
    )
  }

  @Test
  func testManifestFolderAndManifestBookmarksAreSaved() throws {
    let root = try Self.makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }

    let folderURL = root.appendingPathComponent("model", isDirectory: true)
    try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
    let manifestURL = folderURL.appendingPathComponent("manifest.json")
    try Data("{}".utf8).write(to: manifestURL)
    var savedURLs: [URL] = []
    var loaderCallCount = 0

    let resolvedURL = RerankSettingsSupport.saveManifestBookmarks(
      forFolder: folderURL,
      saver: { savedURLs.append($0) },
      loader: { loaderCallCount += 1 }
    )

    #expect(resolvedURL == manifestURL)
    #expect(savedURLs == [folderURL, manifestURL])
    #expect(loaderCallCount == 1)
  }

  @Test
  func testManifestFileAndFolderBookmarksAreSaved() throws {
    let root = try Self.makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }

    let folderURL = root.appendingPathComponent("model", isDirectory: true)
    try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
    let manifestURL = folderURL.appendingPathComponent("manifest.json")
    try Data("{}".utf8).write(to: manifestURL)
    var savedURLs: [URL] = []
    var loaderCallCount = 0

    let resolvedURL = RerankSettingsSupport.saveManifestBookmarks(
      forManifest: manifestURL,
      inFolder: folderURL,
      saver: { savedURLs.append($0) },
      loader: { loaderCallCount += 1 }
    )

    #expect(resolvedURL == manifestURL)
    #expect(savedURLs == [folderURL, manifestURL])
    #expect(loaderCallCount == 1)
  }

  @Test
  func testImportManifestCopiesRawDataIntoSandboxFolder() throws {
    let root = try Self.makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }

    let sourceFolder = root.appendingPathComponent("source", isDirectory: true)
    try FileManager.default.createDirectory(at: sourceFolder, withIntermediateDirectories: true)
    let manifestData = Data(Self.manifestJSON().utf8)
    try manifestData.write(to: sourceFolder.appendingPathComponent("manifest.json"))

    let importedURL = try RerankSettingsSupport.importManifest(
      from: sourceFolder,
      destinationBaseURL: root.appendingPathComponent("container", isDirectory: true)
    )

    #expect(importedURL.path.hasSuffix("/vChewingImportedDOTFData/manifest.json"))
    #expect(try Data(contentsOf: importedURL) == manifestData)
    let manifest = try LXAssembly.RerankManifest.load(from: importedURL)
    #expect(manifest.maxCandidates == 16)
    #expect(try Self.manifestObject(at: importedURL)["custom_field"] as? String == "keep-me")
  }

  @Test
  func testImportManifestRejectsMissingOrInvalidManifest() throws {
    let root = try Self.makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }

    let emptyFolder = root.appendingPathComponent("empty", isDirectory: true)
    try FileManager.default.createDirectory(at: emptyFolder, withIntermediateDirectories: true)

    do {
      _ = try RerankSettingsSupport.importManifest(
        from: emptyFolder,
        destinationBaseURL: root.appendingPathComponent("container", isDirectory: true)
      )
      Issue.record("expected manifestNotFound")
    } catch let error as RerankSettingsSupport.ImportError {
      #expect(error == .manifestNotFound)
    }

    let badFolder = root.appendingPathComponent("bad", isDirectory: true)
    try FileManager.default.createDirectory(at: badFolder, withIntermediateDirectories: true)
    try Data("{}".utf8).write(to: badFolder.appendingPathComponent("manifest.json"))

    do {
      _ = try RerankSettingsSupport.importManifest(
        from: badFolder,
        destinationBaseURL: root.appendingPathComponent("container", isDirectory: true)
      )
      Issue.record("expected invalidManifest")
    } catch let error as RerankSettingsSupport.ImportError {
      guard case .invalidManifest = error else {
        Issue.record("unexpected error: \(error)")
        return
      }
    }
  }

  @Test
  func testImportModelUpdatesManifestAndPreservesExtraFields() throws {
    let root = try Self.makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }

    let sourceFolder = root.appendingPathComponent("source", isDirectory: true)
    try FileManager.default.createDirectory(at: sourceFolder, withIntermediateDirectories: true)
    try Data(Self.manifestJSON().utf8)
      .write(to: sourceFolder.appendingPathComponent("manifest.json"))
    let sourceModel = root.appendingPathComponent("selected.model")
    try Data((0 ..< 4_096).map { UInt8($0 % 251) }).write(to: sourceModel)

    let destinationBase = root.appendingPathComponent("container", isDirectory: true)
    _ = try RerankSettingsSupport.importManifest(
      from: sourceFolder,
      destinationBaseURL: destinationBase
    )
    let importedManifestURL = try RerankSettingsSupport.importModel(
      from: sourceModel,
      destinationBaseURL: destinationBase
    )

    let manifest = try LXAssembly.RerankManifest.load(from: importedManifestURL)
    #expect(manifest.model == "model.bin")
    #expect(manifest.modelCRC32 == (try LXAssembly.RerankManifest.crc32(of: sourceModel)))
    let modelURL = importedManifestURL.deletingLastPathComponent()
      .appendingPathComponent(manifest.model)
    #expect(try Data(contentsOf: modelURL) == Data(contentsOf: sourceModel))
    #expect(try Self.manifestObject(at: importedManifestURL)["custom_field"] as? String == "keep-me")
  }

  @Test
  func testImportModelRequiresManifestAndExistingFile() throws {
    let root = try Self.makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }

    let sourceModel = root.appendingPathComponent("selected.model")
    try Data([1, 2, 3]).write(to: sourceModel)
    let destinationBase = root.appendingPathComponent("container", isDirectory: true)

    do {
      _ = try RerankSettingsSupport.importModel(
        from: sourceModel,
        destinationBaseURL: destinationBase
      )
      Issue.record("expected manifestRequired")
    } catch let error as RerankSettingsSupport.ImportError {
      #expect(error == .manifestRequired)
    }

    let sourceFolder = root.appendingPathComponent("source", isDirectory: true)
    try FileManager.default.createDirectory(at: sourceFolder, withIntermediateDirectories: true)
    try Data(Self.manifestJSON().utf8)
      .write(to: sourceFolder.appendingPathComponent("manifest.json"))
    _ = try RerankSettingsSupport.importManifest(
      from: sourceFolder,
      destinationBaseURL: destinationBase
    )

    do {
      _ = try RerankSettingsSupport.importModel(
        from: root.appendingPathComponent("missing.model"),
        destinationBaseURL: destinationBase
      )
      Issue.record("expected modelNotFound")
    } catch let error as RerankSettingsSupport.ImportError {
      #expect(error == .modelNotFound)
    }
  }

  @Test
  func testOpenApplicationSupportFolderForwardsToInjectedHost() {
    let oldHost = SettingsUIHost.shared
    defer { SettingsUIHost.shared = oldHost }
    var openCount = 0
    let host = SettingsUIHost()
    host.openAppSupportFolder = { openCount += 1 }
    SettingsUIHost.shared = host
    RerankSettingsSupport.openApplicationSupportFolder()
    #expect(openCount == 1)
  }

  @Test
  func testWrappedButtonRowIndicesKeepsSingleRowWhenItFits() {
    let rows = RerankSettingsSupport.wrappedButtonRowIndices(
      buttonWidths: [120, 110, 160],
      maxWidth: 600,
      spacing: 6
    )
    #expect(rows == [[0, 1, 2]])
  }

  @Test
  func testWrappedButtonRowIndicesWrapsEnglishDOTFButtons() {
    // 英文介面三顆 DOTF 按鈕（Import Manifest…／Import Model…／Open Application Support Folder）
    // 在窄一行的寬度下須改分兩列，不得溢出分節邊緣。
    let rows = RerankSettingsSupport.wrappedButtonRowIndices(
      buttonWidths: [138, 126, 208],
      maxWidth: 420,
      spacing: 6
    )
    #expect(rows == [[0, 1], [2]])
  }

  @Test
  func testDOTFDiagnosticsPaletteUsesHostClosure() {
    let oldHost = SettingsUIHost.shared
    defer { SettingsUIHost.shared = oldHost }
    let host = SettingsUIHost()
    var invocationCount = 0
    host.showDOTFDiagnosticsPalette = { invocationCount += 1 }
    SettingsUIHost.shared = host

    RerankSettingsSupport.showDOTFDiagnosticsPalette()
    #expect(invocationCount == 1)
  }

  // MARK: Private

  private enum ImportTestError: Error {
    case invalidManifestRoot
  }

  private static func manifestJSON() -> String {
    """
    {
      "schema": "vchewing-rerank-v1",
      "weight": 2.5,
      "margin": 3.0,
      "tau": 1.5,
      "context_runes": 64,
      "max_candidates": 16,
      "min_syllables": 1,
      "max_syllables": 64,
      "score_base": "log10",
      "identifier": "org.example.rerank",
      "model": "model.bin",
      "model_crc32": "00000000",
      "model_version": "1",
      "custom_field": "keep-me"
    }
    """
  }

  private static func manifestObject(at url: URL) throws -> [String: Any] {
    let data = try Data(contentsOf: url)
    guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      throw ImportTestError.invalidManifestRoot
    }
    return object
  }

  private static func makeTemporaryDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("RerankSettingsSupportTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }
}
