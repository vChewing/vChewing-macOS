// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

// MARK: - BundleApps Command Plugin

// Assembles macOS `.app` bundles for vChewing and vChewingInstaller,
// replicating the output that `xcodebuild` produces from the xcodeproj.
//
// Usage:
//   swift package --allow-writing-to-package-directory bundle-apps
//   swift package --allow-writing-to-package-directory bundle-apps -- --debug
//   swift package --allow-writing-to-package-directory bundle-apps -- --archive
//
// For universal (arm64 + x86_64) builds, build externally first:
//   (Do not use both archs on one command which causes lexicon build failures.)
//   swift build -c release --arch x86_64
//   swift build -c release --arch arm64
//   swift package --allow-writing-to-package-directory bundle-apps \
//     -- --build-dir .build/apple/Products/Release

import Foundation
import PackagePlugin

// MARK: - BundleAppsPlugin

@main
struct BundleAppsPlugin: CommandPlugin {
  func performCommand(context: PluginContext, arguments: [String]) async throws {
    let packageDir = context.package.directoryURL
    let isDebug = arguments.contains("--debug")
    let shouldArchive = arguments.contains("--archive")
    let configName = isDebug ? "Debug" : "Release"
    let outputDir = packageDir.appending(path: "Build/Products/\(configName)")
    let fm = FileManager.default

    // --build-dir <path>: use pre-built executables (e.g. from an external
    //   `swift build --arch arm64 --arch x86_64` invocation).
    //   Accepts absolute paths or paths relative to the package root.
    //   When omitted, the plugin builds using the PackageManager API (native arch only).
    let externalBuildDir: String? = {
      guard let idx = arguments.firstIndex(of: "--build-dir"),
            idx + 1 < arguments.count else { return nil }
      return arguments[idx + 1]
    }()

    // Read version info from the single source of truth.
    let (marketingVersion, buildVersion) = try readVersionInfo(
      from: packageDir.appending(path: "Release-Version.plist")
    )
    let deploymentTarget = "12.0"

    // Xcode stamps a block of `DT*` build-environment metadata into Info.plist;
    // replicate it so SPM-assembled bundles are indistinguishable from Xcode-built
    // products (relevant to macOS Tahoe appearance / Liquid Glass eligibility).
    let buildMetadata = try buildEnvironmentMetadata()

    // ── Step 1: Build (or locate) executables ──────────────────────────
    let spmBuildDir: URL
    if let externalBuildDir {
      // Use pre-built artifacts supplied by the caller (e.g. universal binary).
      let dir = externalBuildDir.hasPrefix("/")
        ? URL(fileURLWithPath: externalBuildDir)
        : packageDir.appending(path: externalBuildDir)
      guard fm.fileExists(atPath: dir.path) else {
        throw PluginError("Build directory not found: \(dir.path)")
      }
      spmBuildDir = dir
      print("📦 Using pre-built executables from \(dir.path)")
    } else {
      // Build for native architecture via the plugin API.
      let configuration: PackageManager.BuildConfiguration = isDebug ? .debug : .release
      print("🔨 Building executables (\(configName))...")
      let buildResult = try packageManager.build(
        .all(includingTests: false),
        parameters: .init(configuration: configuration)
      )
      guard buildResult.succeeded else {
        print(buildResult.logText)
        throw PluginError("Build failed. See log above.")
      }
      print("  ✓ Build succeeded.")
      guard let firstExe = buildResult.builtArtifacts.first(where: {
        $0.kind == .executable
      }) else {
        throw PluginError("No executables found in build artifacts.")
      }
      spmBuildDir = firstExe.url.deletingLastPathComponent()
    }

    // Locate built executables.
    let vChewingExeURL = spmBuildDir.appending(path: "vChewing")
    let installerExeURL = spmBuildDir.appending(path: "vChewingInstaller")
    let rerankerExeURL = spmBuildDir.appending(path: "reranker")
    guard fm.fileExists(atPath: vChewingExeURL.path) else {
      throw PluginError("vChewing executable not found at \(vChewingExeURL.path)")
    }
    guard fm.fileExists(atPath: installerExeURL.path) else {
      throw PluginError("vChewingInstaller executable not found at \(installerExeURL.path)")
    }
    guard fm.fileExists(atPath: rerankerExeURL.path) else {
      throw PluginError(
        "reranker executable not found at \(rerankerExeURL.path). "
          + "Build the LibVanguard reranker product first (see the Makefile's release/debug targets)."
      )
    }

    // Discover SPM resource bundles and dynamic libraries next to the built executables.
    let spmArtifacts = (try? fm.contentsOfDirectory(
      at: spmBuildDir, includingPropertiesForKeys: [.isDirectoryKey]
    )) ?? []
    let spmBundles = spmArtifacts.filter { $0.pathExtension == "bundle" }
    // Dynamic products (`Product.library(type: .dynamic)`) land here as `lib<Name>.dylib`.
    let spmDylibs = spmArtifacts.filter { $0.pathExtension == "dylib" }

    // Prepare output directory.
    //
    // Only the artifacts this plugin owns are removed.  The same
    // `Build/Products/<Config>/` directory is also written by Xcode when the build
    // location is `<workspace>/Build/Products` (Xcode's `IDECustomBuildProductsPath`),
    // so removing the whole directory would destroy artifacts this plugin does not own
    // (`vChewingDebuggable.app`, the per-target `.o`/`.swiftmodule` blobs, and Xcode's
    // own `.app.dSYM` bundles).
    try fm.createDirectory(at: outputDir, withIntermediateDirectories: true)
    let vChewingApp = outputDir.appending(path: "vChewing.app")
    let installerApp = outputDir.appending(path: "vChewingInstaller.app")
    for ownedApp in [vChewingApp, installerApp] {
      try? fm.removeItem(at: ownedApp)
    }

    // ── Step 2: Assemble vChewing.app ──────────────────────────────────
    print("📦 Assembling vChewing.app...")
    try assembleMainIMEApp(
      appDir: vChewingApp,
      packageDir: packageDir,
      executableURL: vChewingExeURL,
      spmBundles: spmBundles,
      spmDylibs: spmDylibs,
      rerankerExecutableURL: rerankerExeURL,
      marketingVersion: marketingVersion,
      buildVersion: buildVersion,
      deploymentTarget: deploymentTarget,
      buildMetadata: buildMetadata
    )
    print("  ✓ vChewing.app assembled.")

    // ── Step 3: Assemble vChewingInstaller.app ─────────────────────────
    print("📦 Assembling vChewingInstaller.app...")
    try assembleInstallerApp(
      appDir: installerApp,
      packageDir: packageDir,
      executableURL: installerExeURL,
      embeddedMainIMEApp: vChewingApp,
      spmDylibs: spmDylibs,
      marketingVersion: marketingVersion,
      buildVersion: buildVersion,
      deploymentTarget: deploymentTarget,
      buildMetadata: buildMetadata
    )
    print("  ✓ vChewingInstaller.app assembled.")

    // ── Step 4 (optional): Create .xcarchive ──────────────────────────
    if shouldArchive {
      print("📁 Creating .xcarchive...")
      let archivePath = try assembleXcarchive(
        installerApp: installerApp,
        vChewingApp: vChewingApp,
        spmBuildDir: spmBuildDir,
        packageDir: packageDir,
        marketingVersion: marketingVersion,
        buildVersion: buildVersion
      )
      print("  ✓ Archive created: \(archivePath.path)")
    }

    print("✅ Done. Output: \(outputDir.path)")
  }
}

// MARK: - vChewing.app Assembly

extension BundleAppsPlugin {
  private func assembleMainIMEApp(
    appDir: URL,
    packageDir: URL,
    executableURL: URL,
    spmBundles: [URL],
    spmDylibs: [URL],
    rerankerExecutableURL: URL,
    marketingVersion: String,
    buildVersion: String,
    deploymentTarget: String,
    buildMetadata: [String: Any]
  ) throws {
    let fm = FileManager.default
    let contents = appDir.appending(path: "Contents")
    let macOS = contents.appending(path: "MacOS")
    let resources = contents.appending(path: "Resources")
    let srcRes = packageDir.appending(path: "Sources/vChewingIME_macOS/Resources")

    try fm.createDirectory(at: macOS, withIntermediateDirectories: true)
    try fm.createDirectory(at: resources, withIntermediateDirectories: true)

    // ── Executable ──
    let mainExecutable = macOS.appending(path: "vChewing")
    try fm.copyItem(at: executableURL, to: mainExecutable)

    // ── Bundled reranker helper ──
    let rerankerExecutable = macOS.appending(path: "reranker")
    try fm.copyItem(at: rerankerExecutableURL, to: rerankerExecutable)

    // ── Frameworks (SwiftPM dynamic products) ──
    let mainEmbeddedDylibs = try embedLinkedDylibs(
      of: mainExecutable, into: appDir, availableDylibs: spmDylibs
    )
    let rerankerEmbeddedDylibs = try embedLinkedDylibs(
      of: rerankerExecutable, into: appDir, availableDylibs: spmDylibs
    )
    var embeddedDylibs = mainEmbeddedDylibs
    for dylib in rerankerEmbeddedDylibs where !embeddedDylibs.contains(dylib) {
      embeddedDylibs.append(dylib)
    }

    // ── PkgInfo ──
    try Data("APPLMACV".utf8).write(to: contents.appending(path: "PkgInfo"))

    // ── Info.plist (with Xcode variable substitution) ──
    try processInfoPlist(
      source: srcRes.appending(path: "Info.plist"),
      destination: contents.appending(path: "Info.plist"),
      substitutions: [
        "$(PRODUCT_BUNDLE_IDENTIFIER)": "org.atelierInmu.inputmethod.vChewing",
        "$(MARKETING_VERSION)": marketingVersion,
        "$(CURRENT_PROJECT_VERSION)": buildVersion,
        "${EXECUTABLE_NAME}": "vChewing",
        "${PRODUCT_NAME}": "vChewing",
        "${MACOSX_DEPLOYMENT_TARGET}": deploymentTarget,
      ],
      additionalKeys: [
        "CFBundleIconFile": "AppIcon",
        "CFBundleIconName": "AppIcon",
        "CFBundleSupportedPlatforms": ["MacOSX"],
      ].merging(buildMetadata) { _, new in new }
    )

    // ── Compile xcassets → Assets.car + AppIcon.icns ──
    try compileXcassets(
      input: srcRes.appending(path: "Images.xcassets"),
      output: resources,
      deploymentTarget: deploymentTarget,
      appIcon: "AppIcon"
    )

    // ── Combine HiDPI menu icons → .tiff ──
    let menuIconsDir = srcRes.appending(path: "MenuIcons")
    for name in ["MenuIcon-TCVIM", "MenuIcon-SCVIM"] {
      try combineHiDPI(
        base: menuIconsDir.appending(path: "\(name).png"),
        retina: menuIconsDir.appending(path: "\(name)@2x.png"),
        output: resources.appending(path: "\(name).tiff")
      )
    }

    // ── Localization directories ──
    for lproj in ["Base.lproj", "en.lproj", "ja.lproj", "zh-Hans.lproj", "zh-Hant.lproj"] {
      let src = srcRes.appending(path: lproj)
      if fm.fileExists(atPath: src.path) {
        try fm.copyItem(at: src, to: resources.appending(path: lproj))
      }
    }

    // ── Sound files ──
    for file in ["Beep.m4a", "Fart.m4a"] {
      try fm.copyItem(
        at: srcRes.appending(path: "SoundFiles/\(file)"),
        to: resources.appending(path: file)
      )
    }

    // ── Template files ──
    for file in [
      "template-candidate-sequence.txt", "template-exclusions.txt",
      "template-replacements.txt", "template-userphrases.txt",
      "template-usersymbolphrases.txt",
    ] {
      try fm.copyItem(at: srcRes.appending(path: file), to: resources.appending(path: file))
    }

    // ── Ukelele keyboard layouts（P365）──
    //
    // 六份 `.keylayout` 於原始碼樹即置於 `Resources/` 根、並**平鋪**複製進 `Contents/Resources/`：
    // 系統只在該形制下把它們登記為「輸入法私有佈局」（不可選取、隨輸入法一起卸除）。先前之巢狀
    // `vChewingKeyLayout.bundle` 從未被登記（其 `KLInfo_*` 亦然），故已自原始碼樹移除。
    let keyLayoutSource = srcRes
    let keyLayouts = try fm.contentsOfDirectory(atPath: keyLayoutSource.path)
      .filter { $0.hasSuffix(".keylayout") }.sorted()
    guard keyLayouts.count == 6 else {
      throw PluginError("Expected 6 bundled .keylayout files, found \(keyLayouts.count).")
    }
    for file in keyLayouts {
      try fm.copyItem(
        at: keyLayoutSource.appending(path: file), to: resources.appending(path: file)
      )
    }

    // ── Root-level license and script files ──
    for file in [
      "LICENSE.txt", "LICENSE-CHT.txt", "LICENSE-CHS.txt", "LICENSE-JPN.txt",
      "fixinstall.sh", "uninstall.sh",
    ] {
      try fm.copyItem(
        at: packageDir.appending(path: file),
        to: resources.appending(path: file)
      )
    }

    // ── SPM resource bundles from dependencies ──
    // Placed in Contents/Resources/ (standard macOS bundle location).
    // Lookups go through ResourceLocator, which probes Bundle.main.resourceURL
    // before Bundle.main.bundleURL — no custom resource_bundle_accessor is involved.
    //
    // Exclude build-tool-only bundles that are not needed at runtime.  The old
    // `LexiconAssembly_` prefix no longer exists: the test-material target lives in the
    // `LibVanguard` package now, so its bundle is `LibVanguard_LXAssemblyMaterials4Tests.bundle`.
    // A prefix match on `LibVanguard_` would wrongly drop `LibVanguard_BPMFVS.bundle`,
    // which the BPMFVS lookup table needs at runtime — hence the exact-name match.
    let excludedBundlePrefixes = ["VanguardLexicon_"]
    let excludedBundleNames: Set<String> = ["LibVanguard_LXAssemblyMaterials4Tests"]
    for bundle in spmBundles {
      let name = bundle.lastPathComponent
      if excludedBundlePrefixes.contains(where: { name.hasPrefix($0) }) { continue }
      if excludedBundleNames.contains(name) { continue }
      try fm.copyItem(at: bundle, to: resources.appending(path: name))
    }

    // ── Lexicon metadata（簽章之前）──
    // `_COMMIT_HASH` 之 tag SHA 與 `_VENDOR` 之 Team ID 皆須在簽名前蓋章。建置階段尚不知
    // 簽名者，故先落規定的 `VANGUARDLEXICON`；發佈簽名腳本會再升級成實際 Team ID。
    try stampLexiconMetadata(in: appDir, packageDir: packageDir)

    // ── Configuration Assistant（教學文章）之收錄 ──
    // 必須在簽章之前：資源受簽章封印。見 `embedAssistant` 之說明。
    embedAssistant(into: appDir, packageDir: packageDir)

    // ── Code sign with entitlements ──
    // Inject entitlements that Xcode derives from build settings:
    //   ENABLE_APP_SANDBOX = YES
    //   ENABLE_OUTGOING_NETWORK_CONNECTIONS = YES
    //   ENABLE_USER_SELECTED_FILES = readwrite
    var additionalEntitlements: [String: Any] = [
      "com.apple.security.app-sandbox": true,
      "com.apple.security.network.client": true,
      "com.apple.security.files.user-selected.read-write": true,
    ]
    // Ad-hoc signing (`--sign -`) leaves the process with no Team ID, and library validation
    // rejects any framework whose Team ID differs from the process's — including one this very
    // bundle ships.  The relaxation is therefore only injected when frameworks are embedded,
    // and only on this path: the distribution path re-signs every nested binary with a real
    // Team ID (see `BuildPKG.sh`), where validation passes on its own terms.
    if !embeddedDylibs.isEmpty {
      additionalEntitlements["com.apple.security.cs.disable-library-validation"] = true
    }
    let processedEntitlements = try processEntitlements(
      source: srcRes.appending(path: "vChewing.entitlements"),
      bundleIdentifier: "org.atelierInmu.inputmethod.vChewing",
      additionalEntitlements: additionalEntitlements
    )
    // 同綑 helper 與 app 共用 ad-hoc 簽章；它只載入 app 之 dynamic product，
    // 故不比照 app 套用 hardened runtime（避免 library validation 拒絕同一 ad-hoc 簽章之 dylib）。
    // 正式發行版由 BuildPKG.sh 以發行 Team ID 重簽所有巢狀程式碼。
    try codesign(at: rerankerExecutable, hardenedRuntime: false)
    try codesign(at: appDir, entitlements: processedEntitlements, nestedCode: embeddedDylibs)
  }

  /// Stamps `_COMMIT_HASH` (the pinned lexicon tag's SHA) and `_VENDOR` in the factory TextMap
  /// inside the assembled app. Must run before signing, because the signature seals every resource.
  ///
  /// The vendor is set to the specified fallback here: the build has no signer yet (it signs
  /// ad-hoc). `BuildPKG.sh` and `Scripts/notarize-app-installers.sh` upgrade it to the actual
  /// Apple Developer Team ID right before they apply the distribution signature.
  private func stampLexiconMetadata(in appDir: URL, packageDir: URL) throws {
    let script = packageDir.appending(path: "Scripts/stamp-lexicon-metadata.sh")
    guard FileManager.default.fileExists(atPath: script.path) else {
      throw PluginError("Lexicon metadata stamper is missing: \(script.path)")
    }
    print("🏷️  Stamping lexicon metadata…")
    _ = try run(
      "/bin/bash",
      arguments: [
        script.path,
        "--path", appDir.path,
        "--vendor", "VANGUARDLEXICON",
      ]
    )
  }
}

// MARK: - vChewingInstaller.app Assembly

extension BundleAppsPlugin {
  private func assembleInstallerApp(
    appDir: URL,
    packageDir: URL,
    executableURL: URL,
    embeddedMainIMEApp: URL,
    spmDylibs: [URL],
    marketingVersion: String,
    buildVersion: String,
    deploymentTarget: String,
    buildMetadata: [String: Any]
  ) throws {
    let fm = FileManager.default
    let contents = appDir.appending(path: "Contents")
    let macOS = contents.appending(path: "MacOS")
    let resources = contents.appending(path: "Resources")
    let srcRes = packageDir.appending(path: "Sources/Installer_macOS/Resources")

    try fm.createDirectory(at: macOS, withIntermediateDirectories: true)
    try fm.createDirectory(at: resources, withIntermediateDirectories: true)

    // ── Executable ──
    let mainExecutable = macOS.appending(path: "vChewingInstaller")
    try fm.copyItem(at: executableURL, to: mainExecutable)

    // ── Frameworks (SwiftPM dynamic products) ──
    let embeddedDylibs = try embedLinkedDylibs(
      of: mainExecutable, into: appDir, availableDylibs: spmDylibs
    )

    // ── PkgInfo ──
    try Data("APPLMBIN".utf8).write(to: contents.appending(path: "PkgInfo"))

    // ── Info.plist ──
    try processInfoPlist(
      source: srcRes.appending(path: "Info.plist"),
      destination: contents.appending(path: "Info.plist"),
      substitutions: [
        "$(PRODUCT_BUNDLE_IDENTIFIER)": "org.atelierInmu.vChewing.vChewingInstaller",
        "$(MARKETING_VERSION)": marketingVersion,
        "$(CURRENT_PROJECT_VERSION)": buildVersion,
        "${EXECUTABLE_NAME}": "vChewingInstaller",
        "${PRODUCT_NAME}": "vChewingInstaller",
        "${MACOSX_DEPLOYMENT_TARGET}": deploymentTarget,
      ],
      additionalKeys: [
        "CFBundleIconFile": "AppIcon",
        "CFBundleIconName": "AppIcon",
        "CFBundleSupportedPlatforms": ["MacOSX"],
      ].merging(buildMetadata) { _, new in new }
    )

    // ── Compile xcassets ──
    try compileXcassets(
      input: srcRes.appending(path: "Images.xcassets"),
      output: resources,
      deploymentTarget: deploymentTarget,
      appIcon: "AppIcon"
    )

    // ── Localization directories ──
    for lproj in ["en.lproj", "ja.lproj", "zh-Hans.lproj", "zh-Hant.lproj"] {
      let src = srcRes.appending(path: lproj)
      if fm.fileExists(atPath: src.path) {
        try fm.copyItem(at: src, to: resources.appending(path: lproj))
      }
    }

    // ── Embed the entire vChewing.app ──
    try fm.copyItem(
      at: embeddedMainIMEApp,
      to: resources.appending(path: "vChewing.app")
    )

    // ── Code sign ──
    // Ad-hoc signing leaves the process with no Team ID, so library validation would reject
    // the dylibs this bundle ships; the relaxation is therefore injected only when they are
    // actually embedded.  See `embedLinkedDylibs(of:into:availableDylibs:)`.
    var additionalEntitlements: [String: Any] = [:]
    if !embeddedDylibs.isEmpty {
      additionalEntitlements["com.apple.security.cs.disable-library-validation"] = true
    }
    let processedEntitlements = try processEntitlements(
      source: srcRes.appending(path: "vChewingInstaller.entitlements"),
      bundleIdentifier: "org.atelierInmu.vChewing.vChewingInstaller",
      additionalEntitlements: additionalEntitlements
    )
    try codesign(at: appDir, entitlements: processedEntitlements, nestedCode: embeddedDylibs)
  }
}

// MARK: - .xcarchive Assembly

extension BundleAppsPlugin {
  /// Assembles an `.xcarchive` compatible with Xcode Organizer.
  ///
  /// Layout:
  /// ```
  /// Name.xcarchive/
  ///   Info.plist
  ///   Products/Applications/vChewingInstaller.app/
  ///   dSYMs/
  ///     vChewing.app.dSYM/
  ///     vChewingInstaller.app.dSYM/
  /// ```
  private func assembleXcarchive(
    installerApp: URL,
    vChewingApp: URL,
    spmBuildDir: URL,
    packageDir: URL,
    marketingVersion: String,
    buildVersion: String
  ) throws
    -> URL {
    let fm = FileManager.default

    // Determine archive name: Name-YYYY-M-D-HHMMhrs.xcarchive
    let now = Date()
    let cal = Calendar.current
    let year = cal.component(.year, from: now)
    let month = cal.component(.month, from: now)
    let day = cal.component(.day, from: now)
    let hour = cal.component(.hour, from: now)
    let minute = cal.component(.minute, from: now)
    let archiveName =
      "vChewingInstaller-\(year)-\(month)-\(day)-\(String(format: "%02d%02d", hour, minute))hrs.xcarchive"

    // Build the xcarchive inside the package directory first (sandbox-safe).
    let archiveDir = packageDir.appending(path: "Build/Products/\(archiveName)")
    try? fm.removeItem(at: archiveDir)
    try fm.createDirectory(at: archiveDir, withIntermediateDirectories: true)

    // ── Products/Applications/ ──
    let productsApps = archiveDir.appending(path: "Products/Applications")
    try fm.createDirectory(at: productsApps, withIntermediateDirectories: true)
    try fm.copyItem(at: installerApp, to: productsApps.appending(path: "vChewingInstaller.app"))

    // ── dSYMs/ ──
    let dSYMsDir = archiveDir.appending(path: "dSYMs")
    try fm.createDirectory(at: dSYMsDir, withIntermediateDirectories: true)

    // Generate dSYMs for both executables using dsymutil.
    for (name, app) in [
      ("vChewing", vChewingApp),
      ("vChewingInstaller", installerApp),
    ] {
      let execPath = app.appending(path: "Contents/MacOS/\(name)").path
      let dSYMDest = dSYMsDir.appending(path: "\(name).app.dSYM").path
      try run("/usr/bin/xcrun", arguments: [
        "dsymutil", execPath, "-o", dSYMDest,
      ])
    }

    // ── Info.plist ──
    let archiveInfo: [String: Any] = [
      "ArchiveVersion": 2,
      "CreationDate": now,
      "Name": "vChewingInstaller",
      "SchemeName": "vChewingInstaller",
      "ApplicationProperties": [
        "ApplicationPath": "Applications/vChewingInstaller.app",
        "Architectures": try detectArchitectures(
          executable: installerApp.appending(path: "Contents/MacOS/vChewingInstaller")
        ),
        "CFBundleIdentifier": "org.atelierInmu.vChewing.vChewingInstaller",
        "CFBundleShortVersionString": marketingVersion,
        "CFBundleVersion": buildVersion,
        "SigningIdentity": "",
        "Team": "",
      ] as [String: Any],
    ]
    let plistData = try PropertyListSerialization.data(
      fromPropertyList: archiveInfo, format: .xml, options: 0
    )
    try plistData.write(to: archiveDir.appending(path: "Info.plist"))

    return archiveDir
  }

  /// Detects the architecture(s) of the given Mach-O executable using `lipo`.
  private func detectArchitectures(executable: URL) throws -> [String] {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/lipo")
    process.arguments = ["-archs", executable.path]
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    try process.run()
    process.waitUntilExit()
    let output = String(
      data: pipe.fileHandleForReading.readDataToEndOfFile(),
      encoding: .utf8
    ) ?? ""
    let archs = output.trimmingCharacters(in: .whitespacesAndNewlines)
      .components(separatedBy: " ")
      .filter { !$0.isEmpty }
    return archs.isEmpty ? ["arm64"] : archs
  }
}

// MARK: - Helper Methods

extension BundleAppsPlugin {
  /// Reads marketing version and build version from `Release-Version.plist`, the single source
  /// of truth for a release's identity. `Update-Info.plist` is deliberately not consulted: it is
  /// the update-checker feed served from `main`, and `[SUPPRESSOR]` reverts it to the shipped
  /// version right after `[VersionUp]` — so reading it here once stamped main-branch builds with
  /// the previous release's number.
  private func readVersionInfo(from url: URL) throws -> (marketing: String, build: String) {
    let data = try Data(contentsOf: url)
    guard let plist = try PropertyListSerialization.propertyList(
      from: data, format: nil
    ) as? [String: Any] else {
      throw PluginError("Cannot parse Release-Version.plist.")
    }
    let marketing = plist["CFBundleShortVersionString"] as? String ?? "0.0.0"
    let build = plist["CFBundleVersion"] as? String ?? "0"
    return (marketing, build)
  }

  /// Reads the template Info.plist, substitutes Xcode build variables
  /// (e.g. `$(PRODUCT_BUNDLE_IDENTIFIER)`), injects additional keys
  /// (e.g. `CFBundleIconFile`), and writes the result to `destination`.
  private func processInfoPlist(
    source: URL,
    destination: URL,
    substitutions: [String: String],
    additionalKeys: [String: Any] = [:]
  ) throws {
    var xml = try String(contentsOf: source, encoding: .utf8)
    for (token, value) in substitutions {
      xml = xml.replacingOccurrences(of: token, with: value)
    }
    guard let data = xml.data(using: .utf8),
          var dict = try PropertyListSerialization.propertyList(
            from: data, format: nil
          ) as? [String: Any]
    else {
      throw PluginError("Cannot parse Info.plist at \(source.path).")
    }
    for (key, value) in additionalKeys {
      dict[key] = value
    }
    let output = try PropertyListSerialization.data(
      fromPropertyList: dict, format: .xml, options: 0
    )
    try output.write(to: destination)
  }

  /// Processes entitlements plist by substituting `$(PRODUCT_BUNDLE_IDENTIFIER)`
  /// and injecting entitlements that Xcode normally derives from build settings
  /// (e.g. `ENABLE_APP_SANDBOX`, `ENABLE_HARDENED_RUNTIME`, etc.).
  /// Returns a temporary file URL suitable for passing to `codesign`.
  private func processEntitlements(
    source: URL,
    bundleIdentifier: String,
    additionalEntitlements: [String: Any] = [:]
  ) throws
    -> URL {
    var xml = try String(contentsOf: source, encoding: .utf8)
    xml = xml.replacingOccurrences(of: "$(PRODUCT_BUNDLE_IDENTIFIER)", with: bundleIdentifier)
    guard let data = xml.data(using: .utf8),
          var dict = try PropertyListSerialization.propertyList(
            from: data, format: nil
          ) as? [String: Any]
    else {
      throw PluginError("Cannot parse entitlements at \(source.path).")
    }
    for (key, value) in additionalEntitlements {
      dict[key] = value
    }
    let output = try PropertyListSerialization.data(
      fromPropertyList: dict, format: .xml, options: 0
    )
    let tmp = FileManager.default.temporaryDirectory
      .appending(path: "entitlements-\(UUID().uuidString).plist")
    try output.write(to: tmp)
    return tmp
  }

  /// Compiles an `.xcassets` catalog using `actool` from the Xcode toolchain.
  /// Produces `Assets.car` and `AppIcon.icns` in the output directory.
  private func compileXcassets(
    input: URL,
    output: URL,
    deploymentTarget: String,
    appIcon: String
  ) throws {
    let partialPlist = FileManager.default.temporaryDirectory
      .appending(path: "actool-partial-\(UUID().uuidString).plist")
    try run("/usr/bin/xcrun", arguments: [
      "actool",
      "--compile", output.path,
      "--platform", "macosx",
      "--minimum-deployment-target", deploymentTarget,
      "--app-icon", appIcon,
      "--output-partial-info-plist", partialPlist.path,
      input.path,
    ])
  }

  /// Combines a 1x and 2x image into a multi-resolution TIFF using `tiffutil`.
  private func combineHiDPI(base: URL, retina: URL, output: URL) throws {
    try run("/usr/bin/tiffutil", arguments: [
      "-cathidpicheck", base.path, retina.path,
      "-out", output.path,
    ])
  }

  /// Copies the dynamic products the executable actually links into `Contents/Frameworks/`
  /// and adds the rpath entry that resolves them.
  ///
  /// Only dylibs named in the executable's `@rpath/` dependency list are copied, so a stale
  /// artifact left behind in the build directory cannot smuggle itself into the bundle.
  /// They are linked as `@rpath/lib<Name>.dylib` while SwiftPM's own rpath entry is
  /// `@loader_path` (which resolves to `Contents/MacOS/` for the executable), hence the extra
  /// rpath entry.  `install_name_tool` invalidates any existing signature, so it must run
  /// before signing.
  @discardableResult
  private func embedLinkedDylibs(
    of executable: URL,
    into appDir: URL,
    availableDylibs: [URL]
  ) throws
    -> [URL] {
    let fm = FileManager.default
    let linkedNames = try linkedDylibNames(of: executable)
    guard !linkedNames.isEmpty else { return [] }
    let frameworks = appDir.appending(path: "Contents/Frameworks")
    let available = Dictionary(
      availableDylibs.map { ($0.lastPathComponent, $0) }, uniquingKeysWith: { first, _ in first }
    )
    var embedded = [URL]()
    var unmatched = [String]()
    for name in linkedNames {
      guard let source = available[name] else {
        unmatched.append(name)
        continue
      }
      if embedded.isEmpty {
        try fm.createDirectory(at: frameworks, withIntermediateDirectories: true)
      }
      let destination = frameworks.appending(path: name)
      if !fm.fileExists(atPath: destination.path) {
        try fm.copyItem(at: source, to: destination)
      }
      embedded.append(destination)
    }
    guard unmatched.isEmpty else {
      throw PluginError(
        "Executable links dylib(s) that are not next to the built binaries: "
          + unmatched.joined(separator: ", ")
      )
    }
    try run("/usr/bin/install_name_tool", arguments: [
      "-add_rpath", "@executable_path/../Frameworks", executable.path,
    ])
    return embedded
  }

  /// Names of the `@rpath/…` dylibs the given executable links against, de-duplicated.
  ///
  /// `otool -L` prints the dependency list once per architecture slice, so a universal
  /// executable would otherwise yield the same name twice.
  private func linkedDylibNames(of executable: URL) throws -> [String] {
    let output = try capture("/usr/bin/otool", arguments: ["-L", executable.path])
    var seen = Set<String>()
    var names = [String]()
    for line in output.split(separator: "\n") {
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      guard trimmed.hasPrefix("@rpath/") else { continue }
      let name = String(trimmed.dropFirst("@rpath/".count).prefix { $0 != " " })
      guard name.hasSuffix(".dylib"), seen.insert(name).inserted else { continue }
      names.append(name)
    }
    return names
  }

  /// Signs a code object ad-hoc with the hardened runtime.  Entitlements belong to the
  /// app itself; nested code (e.g. embedded dylibs) gets none.
  ///
  /// Nested code is signed first and the app afterwards, so no `--deep` is used: Apple
  /// deprecates `--deep` for signing, and it does not reliably propagate
  /// hardened-runtime options to nested binaries.

  /// 收錄「教學文章」（＝配置助手之產物）進輸入法之 main bundle（Phase 246）。
  ///
  /// 何以由此處呼叫、而非於 `Makefile` 之 plugin 呼叫之後補做：`--archive` 會在同一趟
  /// plugin 執行內完成組裝與封存，故事後補做會漏掉 `.xcarchive`；而此處亦恰好落在
  /// **簽章之前**——資源受簽章封印，簽後追加會使簽章失效。
  ///
  /// 該腳本自身之紀律：**當且僅當偵測到 `tsc` 時**才編譯並收錄，否則印警告並以 0 收場；
  /// 故本呼叫不因助手之缺席而中斷輸入法之建置。
  private func embedAssistant(into appDir: URL, packageDir: URL) {
    let script = packageDir.appending(path: "ValueAdd/WebConfigAssistant/tools/embed-into-bundle.sh")
    guard FileManager.default.fileExists(atPath: script.path) else { return }
    print("📄 Embedding the Configuration Assistant (teaching articles)…")
    guard (try? run("/bin/sh", arguments: [script.path, appDir.path])) != nil else {
      print("  ⚠️ 助手之收錄未竟（腳本無法執行）；輸入法之建置照常。")
      return
    }
  }

  private func codesign(
    at target: URL,
    entitlements: URL? = nil,
    nestedCode: [URL] = [],
    hardenedRuntime: Bool = true
  ) throws {
    for nested in nestedCode {
      try codesign(at: nested)
    }
    var arguments = ["--sign", "-", "--force"]
    if hardenedRuntime {
      arguments += ["--options", "runtime"]
    }
    if let entitlements {
      arguments += ["--entitlements", entitlements.path]
    }
    arguments.append(target.path)
    try run("/usr/bin/codesign", arguments: arguments)
  }

  /// Captures the stdout of an external process, trimmed of trailing whitespace.
  private func capture(_ executable: String, arguments: [String]) throws -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    let pipe = Pipe()
    process.standardOutput = pipe
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
      throw PluginError(
        "\(URL(fileURLWithPath: executable).lastPathComponent) exited with code "
          + "\(process.terminationStatus)."
      )
    }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    return String(data: data, encoding: .utf8)?
      .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
  }

  /// Computes the `DT*` build-environment metadata that Xcode normally stamps into
  /// Info.plist (`DTSDKName`, `DTPlatformVersion`, `DTXcode`, …), sourced live from the
  /// active toolchain so SPM-assembled bundles align with Xcode-built products.
  private func buildEnvironmentMetadata() throws -> [String: Any] {
    let sdkVersion = try capture("/usr/bin/xcrun", arguments: ["--sdk", "macosx", "--show-sdk-version"])
    let sdkBuild = try capture("/usr/bin/xcrun", arguments: ["--sdk", "macosx", "--show-sdk-build-version"])
    let osBuild = try capture("/usr/bin/sw_vers", arguments: ["-buildVersion"])
    // `xcodebuild -version` prints two lines: "Xcode <ver>" and "Build version <build>".
    let xcodeRaw = try capture("/usr/bin/xcodebuild", arguments: ["-version"])
    var xcodeVersion = ""
    var xcodeBuild = ""
    for line in xcodeRaw.split(separator: "\n") {
      let s = String(line)
      if s.hasPrefix("Xcode ") {
        xcodeVersion = String(s.dropFirst("Xcode ".count))
      } else if s.hasPrefix("Build version ") {
        xcodeBuild = String(s.dropFirst("Build version ".count))
      }
    }
    // DTXcode encodes the version as major*100 + minor*10 (e.g. 27.0 -> 2700, 15.3 -> 1530).
    let dtXcode: String = {
      let parts = xcodeVersion.split(separator: ".")
      let major = Int(parts.first ?? "") ?? 0
      let minor = parts.count > 1 ? (Int(parts[1]) ?? 0) : 0
      return String(major * 100 + minor * 10)
    }()
    return [
      "BuildMachineOSBuild": osBuild,
      "DTCompiler": "com.apple.compilers.llvm.clang.1_0",
      "DTPlatformBuild": sdkBuild,
      "DTPlatformName": "macosx",
      "DTPlatformVersion": sdkVersion,
      "DTSDKBuild": sdkBuild,
      "DTSDKName": "macosx\(sdkVersion)",
      "DTXcode": dtXcode,
      "DTXcodeBuild": xcodeBuild,
    ]
  }

  /// Runs an external process synchronously. Throws on non-zero exit.
  @discardableResult
  private func run(_ executable: String, arguments: [String]) throws -> Int32 {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
      let cmd = ([executable] + arguments).joined(separator: " ")
      throw PluginError(
        "\(URL(fileURLWithPath: executable).lastPathComponent) exited with code "
          + "\(process.terminationStatus).\nCommand: \(cmd)"
      )
    }
    return process.terminationStatus
  }
}

// MARK: - PluginError

struct PluginError: LocalizedError {
  // MARK: Lifecycle

  init(_ message: String) { self.errorDescription = message }

  // MARK: Internal

  let errorDescription: String?
}
