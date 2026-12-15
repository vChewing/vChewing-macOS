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

  // MARK: Private

  private static func makeTemporaryDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("RerankSettingsSupportTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }
}
