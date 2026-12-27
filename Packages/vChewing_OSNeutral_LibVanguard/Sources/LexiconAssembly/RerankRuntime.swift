// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import Homa
import Shared

extension LXAssembly {
  /// 每個輸入法行程唯一的 rerank runtime：共用一個 session（也就是共用同一個 backend 子行程），
  /// 由各輸入工作階段各自持有 coordinator 來排程；manifest 變更、關閉與結束時一律走 `free()`。
  public final class RerankRuntime {
    // MARK: Lifecycle

    /// 以偏好設定的 manifest 路徑建立預設 runtime；路徑為空時 backend 惰性失敗，不啟動子行程。
    /// 若偏好未指定 manifest、但固定的匯入目錄已有 manifest，則自動採用它（手動部署後重啟生效）。
    public init(
      prefs: any PrefMgrProtocol = PrefMgr.sharedSansDidSetOps,
      textConverter: LXAssembly.RerankTextConverter = .identity
    ) {
      let box = ManifestPathBox(path: Self.resolvedManifestPath(prefs.externalRerankerManifestPath))
      self.prefs = prefs
      self.manifestPathBox = box
      self.session = RerankSession(
        backendFactory: {
          let path = box.path
          guard !path.isEmpty else { throw RerankBackendError.disabled }
          #if os(macOS)
            guard let executableURL = Self.bundledRerankerExecutableURL() else {
              throw RerankBackendError.processFailedToStart
            }
            return try ProcessRerankBackend(
              manifestURL: URL(fileURLWithPath: path),
              executableURL: executableURL
            )
          #else
            throw RerankBackendError.disabled
          #endif
        },
        prefs: prefs,
        textConverter: textConverter
      )
      refreshCandidateLimit()
    }

    /// 測試與替換 backend 用；仍共用同一個 runtime 生命週期與 free 語意。
    public init(
      backendFactory: @escaping RerankSession.BackendFactory,
      prefs: any PrefMgrProtocol = PrefMgr.sharedSansDidSetOps,
      textConverter: LXAssembly.RerankTextConverter = .identity
    ) {
      let box = ManifestPathBox(path: Self.resolvedManifestPath(prefs.externalRerankerManifestPath))
      self.prefs = prefs
      self.manifestPathBox = box
      self.session = RerankSession(
        backendFactory: backendFactory,
        prefs: prefs,
        textConverter: textConverter
      )
      refreshCandidateLimit()
    }

    // MARK: Public

    /// 每個行程唯一的共享 runtime；由輸入工作階段取用。
    public static let shared = RerankRuntime()

    /// 固定的 DOTF 匯入目錄名稱（Application Support 之下）。
    nonisolated public static let importedRerankerDirectoryName = "vChewingImportedDOTFData"
    nonisolated public static let importedRerankerManifestName = "manifest.json"
    nonisolated public static let importedRerankerModelName = "model.bin"

    public var isEnabled: Bool {
      get { session.isEnabled }
      set { session.isEnabled = newValue }
    }

    public var isPrepared: Bool { session.isPrepared }

    /// 目前送交模型的候選數上限；由 manifest 的 `max_candidates` 決定，預設 8。
    public var candidateLimit: Int { session.candidateLimit }

    /// 傳回固定的 DOTF 匯入目錄；`baseURL` 僅供測試指定父目錄。
    nonisolated public static func importedRerankerDirectoryURL(
      baseURL: URL? = nil,
      fileManager: FileManager = .default
    )
      -> URL? {
      let parentURL: URL
      if let baseURL {
        parentURL = baseURL
      } else {
        guard let applicationSupport = try? fileManager.url(
          for: .applicationSupportDirectory,
          in: .userDomainMask,
          appropriateFor: nil,
          create: true
        ) else { return nil }
        parentURL = applicationSupport
      }
      return parentURL.appendingPathComponent(
        importedRerankerDirectoryName,
        isDirectory: true
      )
    }

    /// 傳回固定匯入目錄內的 manifest URL。
    nonisolated public static func importedRerankerManifestURL(
      baseURL: URL? = nil,
      fileManager: FileManager = .default
    )
      -> URL? {
      importedRerankerDirectoryURL(baseURL: baseURL, fileManager: fileManager)?
        .appendingPathComponent(importedRerankerManifestName, isDirectory: false)
    }

    /// 建立一個輸入工作階段的 coordinator；所有 coordinator 共用同一個 session／backend。
    public func makeCoordinator(
      debounceNanoseconds: UInt64 = 40_000_000,
      clientBundleIdentifier: String? = nil
    )
      -> RerankCoordinator {
      RerankCoordinator(
        session: session,
        debounceNanoseconds: debounceNanoseconds,
        clientBundleIdentifier: clientBundleIdentifier
      )
    }

    /// 在主執行緒以同一個 session／backend epoch 做可見套用；可帶入 IMEState 交易驗證。
    @discardableResult
    public func apply(
      _ computation: RerankComputation,
      to assembler: Homa.Assembler,
      expectedGeneration: Int? = nil,
      clientBundleIdentifier: String? = nil,
      precommit: ((Homa.CandidatePath, Int) throws -> ())? = nil
    )
      -> RerankOutcome {
      session.apply(
        computation,
        to: assembler,
        expectedGeneration: expectedGeneration,
        clientBundleIdentifier: clientBundleIdentifier,
        precommit: precommit
      )
    }

    /// 安裝送交模型前的跨腳本轉換器（由宿主注入；LexiconAssembly 本身不依賴任何轉換字典）。
    public func setTextConverter(_ converter: RerankTextConverter) {
      session.setTextConverter(converter)
    }

    /// 設定頁變更 manifest 後呼叫：更新路徑並立刻 free 舊子行程與在途 backend。
    public func reloadManifest() {
      updateManifestPath(Self.resolvedManifestPath(prefs.externalRerankerManifestPath))
    }

    /// 更新 manifest 路徑並 free；下一個合格的 rerank 才會重新建立 backend。
    public func updateManifestPath(_ path: String) {
      manifestPathBox.set(path)
      refreshCandidateLimit()
      session.free()
    }

    /// manifest 檔變更（例如模型參數更新）時 free 舊子行程。
    public func manifestDidChange() {
      refreshCandidateLimit()
      session.free()
    }

    /// 在 DOTF 已啟用、manifest 路徑存在且 backend 尚未準備時，於背景先行暖機。
    ///
    /// 關閉或路徑為空時不啟動子行程；已準備時不重複準備；暖機失敗留待首次 rerank 重試。
    public func prewarmIfNeeded() {
      guard session.isEnabled, !manifestPathBox.path.isEmpty, !session.isPrepared else { return }
      session.prewarm()
    }

    /// 關閉或工作階段結束時 free 共享子行程；不影響之後重新啟用。
    public func free() {
      session.free()
    }

    /// 清除連續失敗鎖定；保留既有 backend 與子行程，讓下一次 rerank 重新嘗試。
    public func resetFailureState() {
      session.resetFailureState()
    }

    /// 行程結束時的別名；與 `free()` 相同語意。
    public func shutdown() {
      session.free()
    }

    // MARK: Internal

    /// 明確指定的路徑優先；沒有指定時，若手動匯入的 manifest 存在則採用它。
    nonisolated static func resolvedManifestPath(
      _ explicitPath: String,
      baseURL: URL? = nil,
      fileManager: FileManager = .default
    )
      -> String {
      guard explicitPath.isEmpty else { return explicitPath }
      guard let importedURL = importedRerankerManifestURL(
        baseURL: baseURL,
        fileManager: fileManager
      ),
        fileManager.fileExists(atPath: importedURL.path)
      else { return "" }
      return importedURL.path
    }

    // MARK: Private

    private final class ManifestPathBox: @unchecked Sendable {
      // MARK: Lifecycle

      nonisolated init(path: String) {
        self.pathStorage = path
      }

      // MARK: Internal

      nonisolated var path: String {
        lock.lock()
        defer { lock.unlock() }
        return pathStorage
      }

      nonisolated func set(_ path: String) {
        lock.lock()
        pathStorage = path
        lock.unlock()
      }

      // MARK: Private

      nonisolated(unsafe) private var pathStorage: String
      private let lock = NSLock()
    }

    private let manifestPathBox: ManifestPathBox
    private let prefs: any PrefMgrProtocol
    private let session: RerankSession

    nonisolated private static func bundledRerankerExecutableURL() -> URL? {
      #if os(macOS)
        let candidateURLs: [URL] = [
          Bundle.main.url(forAuxiliaryExecutable: "reranker"),
          Bundle.main.bundleURL
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("MacOS", isDirectory: true)
            .appendingPathComponent("reranker", isDirectory: false),
        ].compactMap { $0 }
        return candidateURLs.first { FileManager.default.isExecutableFile(atPath: $0.path) }
      #else
        return nil
      #endif
    }

    /// 從 manifest 讀取候選上限；失敗時沿用安全的 8，避免設定頁尚未完成驗證時膨脹候選池。
    private func refreshCandidateLimit() {
      let path = manifestPathBox.path
      guard !path.isEmpty,
            let manifest = try? RerankManifest.load(from: URL(fileURLWithPath: path))
      else {
        session.candidateLimit = 8
        return
      }
      session.candidateLimit = manifest.maxCandidates
    }
  }
}
