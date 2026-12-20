// (c) 2025 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit
import BookmarkManager
import Foundation
import UniformTypeIdentifiers

// MARK: - RerankSettingsSupport (Import)

extension RerankSettingsSupport {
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
}
