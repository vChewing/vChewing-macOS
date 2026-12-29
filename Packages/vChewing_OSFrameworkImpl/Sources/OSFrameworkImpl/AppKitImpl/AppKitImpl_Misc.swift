// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

#if canImport(AppKit)

  import AppKit
  import CoreText
  #if canImport(Metal)
    import Metal
  #endif
  import SwiftExtension

  // Apple artificially gated `readToEnd()` behind macOS 10.15.4;
  // @backDeployed provides the fallback on older Darwin.
  extension FileHandle {
    @backDeployed(before: macOS 10.15)
    public nonisolated final func readToEnd() throws -> Data? {
      let data = readDataToEndOfFile()
      return data.isEmpty ? nil : data
    }
  }

  // MARK: - Get Bundle Signature Timestamp

  extension Bundle {
    public func getCodeSignedDate() -> Date? {
      var code: SecStaticCode?
      var information: CFDictionary?
      let status4Code = SecStaticCodeCreateWithPath(
        bundleURL as CFURL,
        SecCSFlags(rawValue: 0),
        &code
      )
      guard status4Code == 0, let code = code else {
        OSUtils.consoleLog("Error from getCodeSignedDate(): Failed from retrieving status4Code.")
        return nil
      }
      let status = SecCodeCopySigningInformation(
        code,
        SecCSFlags(rawValue: kSecCSSigningInformation),
        &information
      )
      guard status == noErr else {
        OSUtils.consoleLog(
          "Error from getCodeSignedDate(): Failed from retrieving code signing intelligence."
        )
        return nil
      }
      guard let dictionary = information as? [String: NSObject] else { return nil }
      guard dictionary[kSecCodeInfoIdentifier as String] != nil else {
        OSUtils.consoleLog("Error from getCodeSignedDate(): Target not signed.")
        return nil
      }
      guard let infoDate = dictionary[kSecCodeInfoTimestamp as String] as? Date else {
        OSUtils.consoleLog("Error from getCodeSignedDate(): Target signing timestamp is missing.")
        return nil
      }
      return infoDate as Date
    }
  }

  // MARK: - Detect whether a running application is Electron-based.

  extension NSRunningApplication {
    public static func isElectronBasedApp(identifier: String) -> Bool {
      let ids = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
      guard !ids.isEmpty else { return false }
      for id in ids {
        guard let bURL = id.bundleURL else { continue }
        if let cachedResult = map4ElectronBasedApp.value[bURL] {
          return cachedResult
        }
        guard let bundle = Bundle(url: bURL) else { continue }
        let isElectronBasedApp = bundle.isElectronBasedApp
        map4ElectronBasedApp.value[bURL] = isElectronBasedApp
        if isElectronBasedApp { return true }
      }
      return false
    }

    private static let map4ElectronBasedApp: NSMutex<[URL: Bool]> = .init([:])

    /// 取得執行中應用程式的短版本號（`CFBundleShortVersionString`）；查無時回傳 nil。
    public static func shortVersionString(identifier: String) -> String? {
      let apps = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
      guard !apps.isEmpty else { return nil }
      for app in apps {
        guard let bURL = app.bundleURL else { continue }
        let cacheKey = "\(app.processIdentifier)|\(bURL.path)"
        if let cached = map4ShortVersionString.value[cacheKey] {
          return cached.isEmpty ? nil : cached
        }
        guard let bundle = Bundle(url: bURL) else { continue }
        let version = (bundle.infoDictionary?["CFBundleShortVersionString"] as? String) ?? ""
        map4ShortVersionString.value[cacheKey] = version
        if !version.isEmpty { return version }
      }
      return nil
    }

    private static let map4ShortVersionString: NSMutex<[String: String]> = .init([:])
  }

  // MARK: - Detect whether a bundle is Electron-based.

  extension Bundle {
    public var isElectronBasedApp: Bool {
      // Check the info.plist.
      guard let dict = infoDictionary else { return false }
      if dict.keys.contains(where: { $0.lowercased().contains("electron") }) { return true }
      let selectedValues: [String] = dict.values.compactMap {
        ($0 as? CustomStringConvertible)?.description.lowercased()
      }
      if selectedValues.contains(where: { $0.contains("electron") }) { return true }
      // Check the existence of the Electron framework bundle.
      guard let urlFrameworks = privateFrameworksURL else { return false }
      guard let paths = try? FileManager.default.contentsOfDirectory(
        at: urlFrameworks,
        includingPropertiesForKeys: nil,
        options: []
      )
      else { return false }
      for path in paths {
        let pathLC = path.absoluteString.lowercased()
        if pathLC.contains("electron") { return true }
        if pathLC.contains("mswebview") { return true }
        if pathLC.contains("slimcorewebview") { return true }
      }
      return false
    }
  }

  // MARK: - AttributedStringMeasurementCounter

  /// 屬性字串量測之呼叫次數（**僅供測試**）。
  ///
  /// 用途是斷言「候選窗建池路徑不得逐格量測」：建池對整個候選清單建 cell（狂打可逾千格），
  /// 而排版只涉當前頁；逐格量測會令建池成本隨 N 線性疊加。計數置於量測入口，
  /// 方能涵蓋所有呼叫路徑（含 `getBoundingDimension(forceFallback:)`）。
  public enum AttributedStringMeasurementCounter {
    /// 累計呼叫次數。測試可比對建池前後之差。
    public static var callCount: Int = 0
  }

  // MARK: - AttributedStringMeasurementCache

  /// Isolated cache for NSAttributedString dimension measurements.
  ///
  /// 底下兩個型別以 compiler flag 分隔為兩套寫法：
  ///
  /// - **Swift 6.2 以上**：本快取的成員由非隔離的 `cacheQueue` 閉包讀寫，型別本身須標 `nonisolated`
  ///   方能脫離 `defaultIsolation(MainActor.self)`。
  /// - **Swift 6.2 以下**：採 `vChewing-OSX-Legacy` 的寫法（標頭不帶 `nonisolated`）。5.10 拒收
  ///   型別級 `nonisolated`（`'nonisolated' modifier cannot be applied to this declaration`），
  ///   而本側沒有 `defaultIsolation`，該標註在此亦無從依附。
  private enum AttributedStringMeasurementCache {
    #if compiler(>=6.2)
      nonisolated enum MeasurementPath: Hashable, Sendable { case fastSingleLine, textKitFallback }

      nonisolated struct CacheKey: Hashable, Sendable {
        nonisolated let stringHash: Int
        nonisolated let attributesHash: Int
        nonisolated let path: MeasurementPath
      }
    #else
      enum MeasurementPath: Hashable, Sendable { case fastSingleLine, textKitFallback }

      struct CacheKey: Hashable, Sendable {
        let stringHash: Int
        let attributesHash: Int
        let path: MeasurementPath
      }
    #endif

    nonisolated static let cachedSizes: NSMutex<[CacheKey: CGSize]> = .init([:])

    nonisolated static let cacheQueue = DispatchQueue(
      label: "org.vChewing.candidateWindow.measure.cache",
      attributes: .concurrent
    )

    nonisolated static func get(_ key: CacheKey) -> CGSize? {
      cacheQueue.sync { cachedSizes.value[key] }
    }

    nonisolated static func set(_ size: CGSize, for key: CacheKey) {
      cacheQueue.async(flags: .barrier) { cachedSizes.value[key] = size }
    }
  }

  // MARK: - NSAttributedString extension

  extension NSAttributedString {
    // MARK: Public API

    /// 回傳該 NSAttributedString 的邊界尺寸。單行、無附件文本會走 CoreText 快路徑。
    @objc
    public func getBoundingDimension(forceFallback: Bool = false) -> CGSize {
      AttributedStringMeasurementCounter.callCount += 1
      guard length > 0 else { return .zero }
      let shouldFallback = forceFallback || containsLineBreaks || containsAttachments
      let path: AttributedStringMeasurementCache.MeasurementPath = shouldFallback ? .textKitFallback : .fastSingleLine
      return Self.measure(self, using: path)
    }

    // MARK: Private Helpers

    private static let newlineSet = CharacterSet.newlines

    private static let textKitContext: TextKitContext = .init()

    private var containsLineBreaks: Bool { string.rangeOfCharacter(from: Self.newlineSet) != nil }

    private var containsAttachments: Bool {
      guard length > 0 else { return false }
      var result = false
      enumerateAttribute(
        .attachment,
        in: NSRange(location: 0, length: length),
        options: []
      ) { value, _, stop in
        guard value != nil else { return }
        result = true
        stop.pointee = true
      }
      return result
    }

    private static func measure(
      _ attributedString: NSAttributedString,
      using path: AttributedStringMeasurementCache.MeasurementPath
    )
      -> CGSize {
      let key = cacheKey(for: attributedString, path: path)
      if let cached = AttributedStringMeasurementCache.get(key) { return cached }

      let measured: CGSize
      switch path {
      case .fastSingleLine: measured = coreTextSize(for: attributedString)
      case .textKitFallback: measured = textKitSize(for: attributedString)
      }

      AttributedStringMeasurementCache.set(measured, for: key)
      return measured
    }

    private static func cacheKey(
      for attributedString: NSAttributedString,
      path: AttributedStringMeasurementCache.MeasurementPath
    )
      -> AttributedStringMeasurementCache.CacheKey {
      let stringHash = attributedString.string.hashValue
      let attributesHash = attributeHash(for: attributedString)
      return .init(stringHash: stringHash, attributesHash: attributesHash, path: path)
    }

    private static func attributeHash(for attributedString: NSAttributedString) -> Int {
      guard attributedString.length > 0 else { return 0 }
      var hasher = Hasher()
      let fullRange = NSRange(location: 0, length: attributedString.length)
      attributedString.enumerateAttributes(in: fullRange, options: []) { attributes, range, _ in
        hasher.combine(range.length)
        let sortedPairs = attributes.sorted { lhs, rhs in lhs.key.rawValue < rhs.key.rawValue }
        for (key, value) in sortedPairs {
          hasher.combine(key.rawValue)
          switch value {
          case let font as NSFont:
            hasher.combine(font.fontName)
            hasher.combine(font.pointSize)
            hasher.combine(font.fontDescriptor.symbolicTraits.rawValue)
          case let number as NSNumber:
            hasher.combine(number.doubleValue)
          case let paragraph as NSParagraphStyle:
            hasher.combine(paragraph.alignment.rawValue)
            hasher.combine(paragraph.lineBreakMode.rawValue)
            hasher.combine(paragraph.minimumLineHeight)
            hasher.combine(paragraph.maximumLineHeight)
            hasher.combine(paragraph.lineSpacing)
          case let color as NSColor:
            if let rgbColor = color.usingColorSpace(.sRGB) {
              hasher.combine(rgbColor.redComponent)
              hasher.combine(rgbColor.greenComponent)
              hasher.combine(rgbColor.blueComponent)
              hasher.combine(rgbColor.alphaComponent)
            } else {
              hasher.combine(color.description)
            }
          case let attachment as NSTextAttachment:
            hasher.combine(ObjectIdentifier(attachment))
            if #available(macOS 10.11, *) {
              hasher.combine(NSStringFromRect(attachment.bounds))
            }
            if let cell = attachment.attachmentCell {
              hasher.combine(String(describing: type(of: cell)))
              let cellSize = cell.cellSize()
              hasher.combine(cellSize.width)
              hasher.combine(cellSize.height)
            }
          default:
            hasher.combine(String(describing: value))
          }
        }
      }
      return hasher.finalize()
    }

    private static func coreTextSize(
      for attributedString: NSAttributedString
    )
      -> CGSize {
      let line = CTLineCreateWithAttributedString(attributedString as CFAttributedString)
      var ascent: CGFloat = 0
      var descent: CGFloat = 0
      var leading: CGFloat = 0
      let typographicWidth = CGFloat(
        CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
      )
      let glyphBounds = CTLineGetBoundsWithOptions(line, [.useGlyphPathBounds])
      let widthFromGlyphs = max(0, glyphBounds.width)
      let computedWidth = max(typographicWidth, widthFromGlyphs)

      let fontMetrics = maximumFontMetrics(in: attributedString)
      let typographicHeight = ascent + descent + leading
      let fallbackHeight = fontMetrics.ascent + fontMetrics.descent
      let height = ceil(max(typographicHeight, fallbackHeight))

      return CGSize(width: ceil(max(computedWidth, 0)), height: height)
    }

    private static func textKitSize(for attributedString: NSAttributedString) -> CGSize {
      mainSync {
        let context = textKitContext
        context.textContainer.containerSize = CGSize(
          width: CGFloat.greatestFiniteMagnitude,
          height: CGFloat.greatestFiniteMagnitude
        )
        context.textStorage.setAttributedString(attributedString)
        _ = context.layoutManager.glyphRange(for: context.textContainer)
        context.layoutManager.ensureLayout(for: context.textContainer)
        let usedRect = context.layoutManager.usedRect(for: context.textContainer)
        return CGSize(
          width: ceil(max(usedRect.width, 0)),
          height: ceil(max(usedRect.height, 0))
        )
      }
    }

    private static func maximumFontMetrics(in attributedString: NSAttributedString)
      -> (ascent: CGFloat, descent: CGFloat) {
      guard attributedString.length > 0 else { return (0, 0) }
      var maxAscent: CGFloat = 0
      var maxDescent: CGFloat = 0
      let fullRange = NSRange(location: 0, length: attributedString.length)
      attributedString.enumerateAttribute(.font, in: fullRange, options: []) { value, _, _ in
        guard let font = value as? NSFont else { return }
        maxAscent = max(maxAscent, font.ascender)
        maxDescent = max(maxDescent, abs(font.descender))
      }
      return (maxAscent, maxDescent)
    }

    private final class TextKitContext {
      // MARK: Lifecycle

      init() {
        self.textStorage = NSTextStorage()
        self.layoutManager = NSLayoutManager()
        self.textContainer = NSTextContainer()
        textContainer.containerSize = CGSize(
          width: CGFloat.greatestFiniteMagnitude,
          height: CGFloat.greatestFiniteMagnitude
        )
        textContainer.lineFragmentPadding = 0
        textContainer.widthTracksTextView = false
        textContainer.heightTracksTextView = false
        layoutManager.addTextContainer(textContainer)
        textStorage.addLayoutManager(layoutManager)
      }

      // MARK: Internal

      let textStorage: NSTextStorage
      let layoutManager: NSLayoutManager
      let textContainer: NSTextContainer
    }
  }

  // MARK: - Shell Extension

  extension NSApplication {
    /// 安全地以可執行檔路徑與參數呼叫外部程式，避免使用 shell -c 的命令注入風險。
    /// - Parameters:
    ///   - executable: 可執行檔完整路徑（ex: `/usr/bin/xattr`）
    ///   - args: 傳遞給程式的 arguments（不透過 shell 字串拼接）
    /// - Returns: 程式輸出的標準輸出／標準錯誤合併
    /// - Throws: 若無法啟動程式或程式執行失敗時拋出錯誤
    public static func exec(_ executable: String, args: [String]) throws -> String {
      let task = Process()
      let pipe = Pipe()

      task.standardOutput = pipe
      task.standardError = pipe
      task.arguments = args
      if #available(macOS 10.13, *) {
        task.executableURL = URL(fileURLWithPath: executable)
      } else {
        task.launchPath = executable
      }
      task.standardInput = nil

      if #available(macOS 10.13, *) {
        try task.run()
      } else {
        task.launch()
      }

      var output = ""
      do {
        let data = try pipe.fileHandleForReading.readToEnd()
        if let data = data, let str = String(data: data, encoding: .utf8) {
          output.append(str)
        }
      } catch {
        return ""
      }
      return output
    }
  }

  extension NSApplication {
    // MARK: - System Dark Mode Status Detector.

    public static var isDarkMode: Bool {
      // "NSApp" can be nil during SPM unit tests.
      // Therefore, the method dedicated for macOS 10.15 and later is not considered stable anymore.
      // Fortunately, the method for macOS 10.14 works well on later macOS releases.
      if #available(macOS 10.14, *),
         let strAIS = OSUtils.defaultsStore.string(forKey: "AppleInterfaceStyle") {
        return strAIS.lowercased().contains("dark")
      } else {
        return false
      }
    }

    // MARK: - Tell whether this IME is running with Root privileges.

    public static var isSudoMode: Bool {
      NSUserName() == "root"
    }
  }

  // MARK: - Memory Footprint Calculator

  // 協助釋放 malloc zone 中未使用的頁面，使得後續的足跡
  // 測量只計算實際有物理 backing 的記憶體。自我終止機制
  // 依賴準確的值；若不這麼做，allocator 可能保留大量空
  // 閒區塊而讓 RSS 看起來仍然很高。呼叫
  // `malloc_zone_pressure_relief` 是官方文件建議的釋放方式。
  extension NSApplication {
    public static func purgeMallocZones() {
      // `nil` 表示預設 zone；第二個參數是想要釋放的數量，但 zone
      // 可視情況選擇不釋放。
      malloc_zone_pressure_relief(nil, 0)
    }
  }

  // Ref: https://developer.apple.com/forums/thread/105088?answerId=357415022#357415022
  extension NSApplication {
    /// 該進程的私有匿名記憶體佔用量（bytes）。
    ///
    /// 使用 `task_vm_info.internal` 而非手動從 `phys_footprint` 扣除 ledger
    /// tags——兩者在實測中給出幾乎相同的數值（Phase 99 的 ledger subtraction
    /// 已正確排除 GPU surface），但 `internal` 是單次讀取、不依賴 ledger tag
    /// 的枚舉完整性（未來 macOS 可能新增 ledger category），語義更清晰。
    /// 只計入匿名私有頁面（malloc zone、stack、VM_ALLOCATE），自然排除 dyld
    /// 檔案映射與 GPU 共享記憶體。IMK 物件分配仍在 DefaultMallocZone 內。
    nonisolated public static var memoryFootprintAnonymous: UInt64? {
      guard let info = Self._vmInfo() else { return nil }
      return info.internal
    }

    // MARK: Internal

    nonisolated private static func _vmInfo() -> task_vm_info_data_t? {
      let count = mach_msg_type_number_t(
        MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size
      )
      let rev1Count = mach_msg_type_number_t(
        MemoryLayout.offset(of: \task_vm_info_data_t.min_address)! / MemoryLayout<integer_t>.size
      )
      var info = task_vm_info_data_t()
      var size = count
      let kr = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
          task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &size)
        }
      }
      guard kr == KERN_SUCCESS, size >= rev1Count else { return nil }
      return info
    }
  }

  // MARK: - Apple Silicon Detector

  // Ref: https://developer.apple.com/forums/thread/678914

  extension NSApplication {
    public static var isAppleSilicon: Bool {
      OSUtils.isAppleSilicon
    }
  }

  // MARK: - NSApp Activation Helper

  // This is to deal with changes brought by macOS 14.

  extension NSApplication {
    public func popup() {
      // 此處使用與 macOS 13 SDK 相容的方法來呼叫 macOS 14+ 的 API。
      let sel = NSSelectorFromString("activate")
      if let method = class_getInstanceMethod(Self.self, sel) {
        typealias Fn = @convention(c) (AnyObject, Selector) -> ()
        let imp = method_getImplementation(method)
        unsafeBitCast(imp, to: Fn.self)(self, sel)
      } else {
        activate(ignoringOtherApps: true)
      }
    }
  }

  // MARK: - Reading bundle's accent color.

  extension NSColor {
    public static var accentColor: NSColor {
      guard #unavailable(macOS 10.14) else { return .controlAccentColor }
      return .alternateSelectedControlColor
    }
  }

  extension Bundle {
    fileprivate func getAccentColor() -> NSColor {
      let defaultResult: NSColor = .accentColor
      let queryPhrase =
        localizedInfoDictionary?["NSAccentColorName"] as? String ?? infoDictionary?[
          "NSAccentColorName"
        ] as? String
      guard let queryPhrase = queryPhrase, !queryPhrase.isEmpty else { return defaultResult }
      guard #available(macOS 10.13, *) else { return defaultResult }
      return NSColor(named: queryPhrase, bundle: self) ?? defaultResult
    }
  }

  extension NSRunningApplication {
    nonisolated private static let temporatyBundlePtr: NSMutex<Bundle?> = .init(nil)

    public static func findAccentColor(with bundleIdentifier: String?) -> HSBA? {
      guard let bundleIdentifier else { return nil }
      let matchedRunningApps = Self.runningApplications(withBundleIdentifier: bundleIdentifier)
      guard let matchedAppURL = matchedRunningApps.first?.bundleURL else { return nil }
      Self.temporatyBundlePtr.value = Bundle(url: matchedAppURL)
      defer { temporatyBundlePtr.value = nil }
      return Self.temporatyBundlePtr.value?.getAccentColor().usingColorSpace(
        .deviceRGB
      )?.asHSBA
    }
  }

  // MARK: - Check whether system's accent color is fixed with non-default value.

  extension NSApplication {
    public var isAccentColorCustomized: Bool {
      UserDefaults.standard.object(forKey: "AppleAccentColor") != nil
    }
  }

  // MARK: - Pasteboard Type Extension.

  extension NSPasteboard.PasteboardType {
    public static let kUTTypeFileURL =
      Self(rawValue: "public.file-url") // import UniformTypeIdentifiers
    public static let kUTTypeData = Self(rawValue: "public.data") // import UniformTypeIdentifiers
    public static let kUTTypeAppBundle =
      Self(rawValue: "com.apple.application-bundle") // import UniformTypeIdentifiers
    public static let kUTTypeUTF8PlainText = Self(rawValue: "public.utf8-plain-text")
    public static let kNSFilenamesPboardType = Self(rawValue: "NSFilenamesPboardType")
  }

  // MARK: - UXLevel & GPU Detection.

  extension NSApplication {
    public enum UXLevel: Int {
      case liquidGlass = 2
      case material = 1
      case none = 0
    }

    /// 液態玻璃（`NSGlassEffectView`）之啟用判準——全域單一真源。
    ///
    /// **macOS 26 全代排除**：該代之玻璃於終末版本品質不穩，且本工作區之機器已於 27、
    /// 無從複驗 26 之實機行為。凡消費 `uxLevel` 之可見浮窗（TDK／GSI 選字窗、PCB）一律退回
    /// `NSVisualEffectView` 之材質路徑（`.material`）；27 起方用玻璃。
    public static var uxLevel: UXLevel {
      switch (OSUtils.isAppleSilicon, OSUtils.totalMemoryGiB) {
      case (true, 16...):
        if #available(macOS 27, *) {
          // 以 `DTPlatformVersion` 判「本建置是否以新設計之 SDK 建出」：
          // 以 26 之前之 SDK 建出者（如 5.10 之 legacy 支線）一律退回材質。
          if let infoDict = Bundle.main.infoDictionary {
            let verStr = (infoDict["DTPlatformVersion"] as? String)?.prefix(4) ?? "_"
            if let verDouble = Double(verStr), verDouble < 26 { return .material }
          }
          // 此處**不讀** `UIDesignRequiresCompatibility`：本倉之兩份 app plist 自 Phase 352 起
          // 一律填 `true`（求 macOS 26 之渲染與 15 看齊），而 macOS 27 起系統無視該鍵
          // ——若此處照讀，27 之玻璃會被我方自己關掉。
          return .liquidGlass
        } else {
          return .material
        }
      case (true, ..<16): return .material
      case (false, 8...): return .material
      case (false, ..<8): return .none
      case (_, _): return .none
      }
    }

    /// 一次性偵測目前環境的 GPU 硬體加速能力是否足以支援視窗動畫。
    /// 以下情況判定為能力不足，動畫效果將會被自動停用：
    /// - 系統無可用的 Metal GPU device（GPU 驅動缺失或硬體完全不支援）。
    /// - 執行於 Hypervisor / 虛擬機環境（`kern.hv_vmm_present` 為 1）。
    public static let isVideoHardwareAccelerationSufficient: Bool = {
      if #available(macOS 10.11, *) {
        // ---------------------------------------------------------
        // 1️⃣ macOS 10.11+ 使用 Metal
        // ---------------------------------------------------------
        #if canImport(Metal)
          guard MTLCreateSystemDefaultDevice() != nil else {
            return false
          }
        #endif
      } else {
        // -------------------------------------------------------
        // 2️⃣ macOS 10.9–10.10：檢查是否存在 IOAccelerator
        // -------------------------------------------------------
        let matching = IOServiceMatching("IOAccelerator")
        var iterator: io_iterator_t = 0
        let result = IOServiceGetMatchingServices(kIOMasterPortDefault, matching, &iterator)

        if result != KERN_SUCCESS {
          return false
        }

        let service = IOIteratorNext(iterator)
        IOObjectRelease(iterator)

        if service == 0 {
          // 沒有 GPU accelerator
          return false
        }

        IOObjectRelease(service)
      }

      // ---------------------------------------------------------
      // 3️⃣ 虛擬機檢查
      // ---------------------------------------------------------
      var vmPresent: UInt32 = 0
      var vmSize = MemoryLayout<UInt32>.size
      let sysctlResult = sysctlbyname(
        "kern.hv_vmm_present",
        &vmPresent,
        &vmSize,
        nil,
        0
      )

      if sysctlResult == 0, vmPresent != 0 {
        return false
      }

      return true
    }()
  }

  extension NSColor {
    nonisolated public var asHSBA: HSBA {
      .init(
        hue: hueComponent,
        saturation: saturationComponent,
        brightness: brightnessComponent,
        alpha: alphaComponent
      )
    }
  }

  extension HSBA {
    /// 轉換為 NSColor（僅 macOS）。確保數值合法。
    nonisolated public var nsColor: NSColor {
      let h = hue.isFinite ? max(0, min(1, hue)) : 0
      let s = saturation.isFinite ? max(0, min(1, saturation)) : 0
      let b = brightness.isFinite ? max(0, min(1, brightness)) : 0
      let a = alpha.isFinite ? max(0, min(1, alpha)) : 1
      return NSColor(hue: h, saturation: s, brightness: b, alpha: a)
    }

    /// 從 NSColor 初期化（僅 macOS）。
    public init(_ nsColor: NSColor) {
      self.init(
        hue: nsColor.hueComponent,
        saturation: nsColor.saturationComponent,
        brightness: nsColor.brightnessComponent,
        alpha: nsColor.alphaComponent
      )
    }
  }

#endif
