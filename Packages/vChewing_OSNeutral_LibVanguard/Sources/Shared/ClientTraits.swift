// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation

// MARK: - ClientRuleValidationError

/// 客體規則之驗證錯誤（供 Client Manager UI 與解析器共用，禁止兩處各自驗證）。
public enum ClientRuleValidationError: Error, Equatable, Sendable {
  case emptyBundleIdentifier
  case invalidMinimumVersion
  case invalidMaximumVersion
  case minimumExceedsMaximum
}

// MARK: - ClientVersion

/// 客體短版本號之比較器。
///
/// 比較規則沿用既有語義：取 `-`／`+`／空白之前的數值核心，逐段以整數比較、缺段補零，
/// 尾端多餘之零正規化；`-beta` 等後綴不參與界限比較。`v2.6.7` 這類非數值開頭者視為無法解析。
public struct ClientVersion: Hashable, Comparable, Sendable {
  // MARK: Lifecycle

  public init(components: [Int]) {
    var normalized = components
    while normalized.count > 1, normalized.last == 0 {
      normalized.removeLast()
    }
    self.components = normalized
  }

  // MARK: Public

  public let components: [Int]

  public var stringValue: String {
    components.map(String.init).joined(separator: ".")
  }

  public static func parse(_ raw: String) -> Self? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    let core = trimmed.split(whereSeparator: { $0 == "-" || $0 == "+" || $0.isWhitespace }).first
      .map(String.init) ?? ""
    guard !core.isEmpty else { return nil }
    let rawParts = core.components(separatedBy: ".")
    guard !rawParts.isEmpty else { return nil }
    var parts: [Int] = []
    for rawPart in rawParts {
      let digits = rawPart.prefix { $0.isNumber }
      guard !digits.isEmpty, let value = Int(digits) else { return nil }
      parts.append(value)
    }
    return Self(components: parts)
  }

  public static func < (lhs: Self, rhs: Self) -> Bool {
    let count = max(lhs.components.count, rhs.components.count)
    for index in 0 ..< count {
      let left = index < lhs.components.count ? lhs.components[index] : 0
      let right = index < rhs.components.count ? rhs.components[index] : 0
      if left != right { return left < right }
    }
    return false
  }
}

// MARK: - ClientTraits

/// 客體相容策略 traits。所有欄位皆為單調加項：併集只做 OR，不得移除已命中者。
public struct ClientTraits: Hashable, Sendable {
  // MARK: Lifecycle

  public init(
    retainMarkedTextOnIntermediateCommit: Bool = false,
    forcePopupCompositionBuffer: Bool = false,
    disableSegmentedThickUnderline: Bool = false,
    useASCIIUnderscorePlaceholder: Bool = false,
    disableCandidateContextMenu: Bool = false
  ) {
    self.retainMarkedTextOnIntermediateCommit = retainMarkedTextOnIntermediateCommit
    self.forcePopupCompositionBuffer = forcePopupCompositionBuffer
    self.disableSegmentedThickUnderline = disableSegmentedThickUnderline
    self.useASCIIUnderscorePlaceholder = useASCIIUnderscorePlaceholder
    self.disableCandidateContextMenu = disableCandidateContextMenu
  }

  // MARK: Public

  /// 中間遞交前不臨時清空既有 marked text，令 Rune 走 `CommitMarked`（規避 #77104）。
  public var retainMarkedTextOnIntermediateCommit: Bool
  /// 強制 PCB：有效防護等級拉到 2（規避 #76311 等）。
  public var forcePopupCompositionBuffer: Bool
  /// 非 PCB 內文組字區禁用分段式粗型下劃線（以單一粗細底線替代）；涵蓋 `.ofMarking` 與
  /// 帶 thick marked range 的候選狀態（`.ofCandidates` 等 candidate-container）。
  public var disableSegmentedThickUnderline: Bool
  /// PCB／安全強化時之佔位符改用 ASCII 下劃線 `_`（而非一般空白佔位符）。
  public var useASCIIUnderscorePlaceholder: Bool
  /// 禁用選字窗之右鍵選單。
  public var disableCandidateContextMenu: Bool

  public var isEmpty: Bool {
    !retainMarkedTextOnIntermediateCommit
      && !forcePopupCompositionBuffer
      && !disableSegmentedThickUnderline
      && !useASCIIUnderscorePlaceholder
      && !disableCandidateContextMenu
  }

  /// 併入另一組 traits：全部欄位取 OR。
  public mutating func merge(_ other: Self) {
    retainMarkedTextOnIntermediateCommit = retainMarkedTextOnIntermediateCommit
      || other.retainMarkedTextOnIntermediateCommit
    forcePopupCompositionBuffer = forcePopupCompositionBuffer || other.forcePopupCompositionBuffer
    disableSegmentedThickUnderline = disableSegmentedThickUnderline
      || other.disableSegmentedThickUnderline
    useASCIIUnderscorePlaceholder = useASCIIUnderscorePlaceholder
      || other.useASCIIUnderscorePlaceholder
    disableCandidateContextMenu = disableCandidateContextMenu
      || other.disableCandidateContextMenu
  }

  public func merging(_ other: Self) -> Self {
    var result = self
    result.merge(other)
    return result
  }
}

// MARK: - ClientMatch

/// 客體辨識條件：bundle identifier ＋ 可選最低／最高版本（含端點）。
public struct ClientMatch: Hashable, Sendable {
  // MARK: Lifecycle

  public init(
    bundleIdentifier: String,
    matchStyle: MatchStyle = .exact,
    minimumVersion: String? = nil,
    maximumVersion: String? = nil,
    maximumVersionIsExclusive: Bool = false
  ) {
    self.bundleIdentifier = bundleIdentifier
    self.matchStyle = matchStyle
    self.minimumVersion = minimumVersion
    self.maximumVersion = maximumVersion
    self.maximumVersionIsExclusive = maximumVersionIsExclusive
  }

  // MARK: Public

  public enum MatchStyle: String, Sendable {
    case exact
    case prefix
    case contains
  }

  public var bundleIdentifier: String
  public var matchStyle: MatchStyle
  public var minimumVersion: String?
  public var maximumVersion: String?
  public var maximumVersionIsExclusive: Bool

  public var validationError: ClientRuleValidationError? {
    if bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return .emptyBundleIdentifier
    }
    var lower: ClientVersion?
    var upper: ClientVersion?
    if let minimumVersion {
      guard let parsed = ClientVersion.parse(minimumVersion) else { return .invalidMinimumVersion }
      lower = parsed
    }
    if let maximumVersion {
      guard let parsed = ClientVersion.parse(maximumVersion) else { return .invalidMaximumVersion }
      upper = parsed
    }
    if let lower, let upper, lower > upper {
      return .minimumExceedsMaximum
    }
    return nil
  }

  public func matches(bundleIdentifier candidateBundleID: String, shortVersion: String?) -> Bool {
    guard validationError == nil else { return false }
    switch matchStyle {
    case .exact:
      guard candidateBundleID == bundleIdentifier else { return false }
    case .prefix:
      guard candidateBundleID.hasPrefix(bundleIdentifier) else { return false }
    case .contains:
      guard candidateBundleID.contains(bundleIdentifier) else { return false }
    }
    guard minimumVersion != nil || maximumVersion != nil else { return true }
    guard let shortVersion, let version = ClientVersion.parse(shortVersion) else { return false }
    if let minimumVersion, let lower = ClientVersion.parse(minimumVersion), version < lower {
      return false
    }
    if let maximumVersion, let upper = ClientVersion.parse(maximumVersion) {
      if maximumVersionIsExclusive {
        if version >= upper { return false }
      } else if version > upper {
        return false
      }
    }
    return true
  }
}

// MARK: - ClientTraitRule

/// 使用者可編輯之客體規則：精確 bundle identifier ＋ 可選版本範圍 ＋ traits。
public struct ClientTraitRule: Hashable, Sendable {
  // MARK: Lifecycle

  public init(
    bundleIdentifier: String,
    minimumVersion: String? = nil,
    maximumVersion: String? = nil,
    traits: ClientTraits = ClientTraits()
  ) {
    self.bundleIdentifier = bundleIdentifier
    self.minimumVersion = minimumVersion
    self.maximumVersion = maximumVersion
    self.traits = traits
  }

  // MARK: Public

  public var bundleIdentifier: String
  public var minimumVersion: String?
  public var maximumVersion: String?
  public var traits: ClientTraits

  public var match: ClientMatch {
    ClientMatch(
      bundleIdentifier: bundleIdentifier,
      matchStyle: .exact,
      minimumVersion: minimumVersion,
      maximumVersion: maximumVersion
    )
  }

  public var validationError: ClientRuleValidationError? {
    match.validationError
  }

  public var isValid: Bool {
    validationError == nil
  }
}

// MARK: - ClientCompatibilityEntry

/// 內建相容目錄之一列。
public struct ClientCompatibilityEntry: Hashable, Identifiable, Sendable {
  // MARK: Lifecycle

  public init(id: String, match: ClientMatch, traits: ClientTraits) {
    self.id = id
    self.match = match
    self.traits = traits
  }

  // MARK: Public

  public var id: String
  public var match: ClientMatch
  public var traits: ClientTraits
}

// MARK: - ClientCompatibilityCatalog

/// 內建相容目錄：碼內唯讀，不寫入使用者清單；使用者僅得以停用 ID 清單停用個別規則。
public enum ClientCompatibilityCatalog {
  // MARK: Public

  public static let builtInRuleIDPrefix = "#BuiltinRule:"

  public static let entries: [ClientCompatibilityEntry] = [
    ClientCompatibilityEntry(
      id: ruleID(forBundleIdentifier: "ai.opencode.desktop"),
      match: ClientMatch(
        bundleIdentifier: "ai.opencode.desktop",
        matchStyle: .prefix,
        minimumVersion: nil,
        maximumVersion: "2.6.7"
      ),
      traits: ClientTraits(
        retainMarkedTextOnIntermediateCommit: true
      )
    ),
    ClientCompatibilityEntry(
      id: ruleID(forBundleIdentifier: "jp.naver.line.mac"),
      match: ClientMatch(
        bundleIdentifier: "jp.naver.line.mac",
        matchStyle: .exact,
        minimumVersion: nil,
        maximumVersion: "26.7.0",
        maximumVersionIsExclusive: true
      ),
      traits: ClientTraits(
        forcePopupCompositionBuffer: true
      )
    ),
    ClientCompatibilityEntry(
      id: ruleID(forBundleIdentifier: "com.valvesoftware.steam"),
      match: ClientMatch(
        bundleIdentifier: "com.valvesoftware.steam",
        matchStyle: .exact,
        minimumVersion: nil,
        maximumVersion: "5.0",
        maximumVersionIsExclusive: true
      ),
      traits: ClientTraits(
        forcePopupCompositionBuffer: true
      )
    ),
    ClientCompatibilityEntry(
      id: ruleID(forBundleIdentifier: "com.openai.chat"),
      match: ClientMatch(
        bundleIdentifier: "com.openai.chat",
        matchStyle: .exact,
        minimumVersion: nil,
        maximumVersion: nil
      ),
      traits: ClientTraits(
        forcePopupCompositionBuffer: true
      )
    ),
  ] + asciiPlaceholderEntries + [
    ClientCompatibilityEntry(
      id: ruleID(forBundleIdentifier: "com.apple.Spotlight"),
      match: ClientMatch(bundleIdentifier: "com.apple.Spotlight", matchStyle: .contains),
      traits: ClientTraits(disableCandidateContextMenu: true)
    ),
    ClientCompatibilityEntry(
      id: ruleID(forBundleIdentifier: "com.raycast.macos"),
      match: ClientMatch(bundleIdentifier: "com.raycast.macos", matchStyle: .contains),
      traits: ClientTraits(disableCandidateContextMenu: true)
    ),
  ]

  /// 依客體 bundle identifier 生成公開且穩定之內建規則 ID。
  public static func ruleID(forBundleIdentifier bundleIdentifier: String) -> String {
    builtInRuleIDPrefix + bundleIdentifier
  }

  /// 僅計算內建目錄對給定客體命中與否（測試與 UI 唯讀顯示用）。
  public static func matchedTraits(
    bundleIdentifier: String,
    shortVersion: String?,
    entries: [ClientCompatibilityEntry] = Self.entries,
    disabledBuiltInRuleIDs: [String] = []
  )
    -> ClientTraits {
    let disabledIDs = Set(disabledBuiltInRuleIDs)
    var result = ClientTraits()
    for entry in entries where !disabledIDs.contains(entry.id) && entry.match.matches(
      bundleIdentifier: bundleIdentifier, shortVersion: shortVersion
    ) {
      result.merge(entry.traits)
    }
    return result
  }

  // MARK: Private

  private static let asciiPlaceholderBundleIdentifiers: [String] = [
    "org.mozilla.thunderbird",
    "org.mozilla.thunderbirdbeta",
    "org.mozilla.thunderbird-daily",
    "org.mozilla.thunderbirddebug",
    "org.mozilla.firefox",
    "org.mozilla.firefoxdeveloperedition",
    "org.mozilla.nightly",
    "org.mozilla.nightlyunofficial",
    // 既有 Discord 穩定版（舊制 `.Discord` 後綴）亦沿用 ASCII 下劃線佔位符。
    "com.hnc.Discord",
  ]

  private static var asciiPlaceholderEntries: [ClientCompatibilityEntry] {
    asciiPlaceholderBundleIdentifiers.map { bundleID in
      ClientCompatibilityEntry(
        id: ruleID(forBundleIdentifier: bundleID),
        match: ClientMatch(bundleIdentifier: bundleID),
        traits: ClientTraits(useASCIIUnderscorePlaceholder: true)
      )
    }
  }
}

// MARK: - ClientTraitResolver

/// 客體 traits 解析器：內建目錄、Electron 動態 suite、使用者規則之聯集。
public enum ClientTraitResolver {
  /// Electron-app 策略之 trait-suite：true 給強制 PCB；false 維持一般內文組字區。
  public static func electronSuiteTraits(
    isElectronBasedApp: Bool,
    alwaysUsePCBWithElectronBasedClients: Bool
  )
    -> ClientTraits {
    guard isElectronBasedApp, alwaysUsePCBWithElectronBasedClients else { return ClientTraits() }
    return ClientTraits(forcePopupCompositionBuffer: true)
  }

  public static func resolve(
    bundleIdentifier: String,
    shortVersion: String?,
    userRules: [ClientTraitRule],
    catalogEntries: [ClientCompatibilityEntry]? = nil,
    isElectronBasedApp: Bool = false,
    alwaysUsePCBWithElectronBasedClients: Bool = false,
    disabledBuiltInRuleIDs: [String] = []
  )
    -> ClientTraits {
    let entries = catalogEntries ?? ClientCompatibilityCatalog.entries
    let disabledIDs = Set(disabledBuiltInRuleIDs)
    var result = ClientTraits()
    for entry in entries where !disabledIDs.contains(entry.id) && entry.match.matches(
      bundleIdentifier: bundleIdentifier, shortVersion: shortVersion
    ) {
      result.merge(entry.traits)
    }
    for rule in userRules where rule.isValid {
      guard rule.match.matches(
        bundleIdentifier: bundleIdentifier, shortVersion: shortVersion
      ) else { continue }
      result.merge(rule.traits)
    }
    result.merge(
      electronSuiteTraits(
        isElectronBasedApp: isElectronBasedApp,
        alwaysUsePCBWithElectronBasedClients: alwaysUsePCBWithElectronBasedClients
      )
    )
    return result
  }
}

// MARK: - ClientRuleSet

/// Client Manager 使用者規則之 JSON 容器（schema version 1）。
///
/// 以 `JSONSerialization` 手動編解碼，兼容 Swift 5.10 與 macOS 10.9 legacy 建置。
public struct ClientRuleSet: Equatable, Sendable {
  // MARK: Lifecycle

  public init(version: Int = 1, rules: [ClientTraitRule] = []) {
    self.version = version
    self.rules = rules
  }

  // MARK: Public

  public static let supportedVersion = 1

  /// 舊版預設 LINE 強制 PCB 規則（遷移前）；現由 `ClientCompatibilityCatalog` 有版本上限的內建規則取代。
  public static let legacyDefaultLineRule = ClientTraitRule(
    bundleIdentifier: "jp.naver.line.mac",
    traits: ClientTraits(forcePopupCompositionBuffer: true)
  )

  /// 舊版預設 Steam 強制 PCB 規則（遷移前）；現由 `ClientCompatibilityCatalog` 有版本上限的內建規則取代。
  public static let legacyDefaultSteamRule = ClientTraitRule(
    bundleIdentifier: "com.valvesoftware.steam",
    traits: ClientTraits(forcePopupCompositionBuffer: true)
  )

  /// 舊版預設 ChatGPT 強制 PCB 規則（遷移前）；現由 `ClientCompatibilityCatalog` 的內建規則取代。
  public static let legacyDefaultChatGPTRule = ClientTraitRule(
    bundleIdentifier: "com.openai.chat",
    traits: ClientTraits(forcePopupCompositionBuffer: true)
  )

  /// 舊版出廠預設規則集合；遷移時自使用者規則剔除（保留自訂規則）。
  public static let legacyDefaultRules: [ClientTraitRule] = [
    legacyDefaultLineRule, legacyDefaultSteamRule, legacyDefaultChatGPTRule,
  ]

  /// 出廠預設使用者規則（皆已移入內建目錄，故目前為空）。
  public static var defaultRules: [ClientTraitRule] {
    rules(fromLegacyDictionary: UserDef.defaultValue4ClientsIMKTextInputIncapable)
  }

  public var version: Int
  public var rules: [ClientTraitRule]

  public static func strippingLegacyDefaultRules(
    from rules: [ClientTraitRule]
  )
    -> [ClientTraitRule] {
    rules.filter { !legacyDefaultRules.contains($0) }
  }

  public static func rules(
    fromLegacyDictionary legacy: [String: Bool],
    legacyDisableSegmentedThickUnderlineForUnchecked: Bool = false
  )
    -> [ClientTraitRule] {
    legacy.keys.sorted().map { key in
      let enabled = legacy[key] ?? false
      let traits = enabled
        ? ClientTraits(forcePopupCompositionBuffer: true)
        : ClientTraits(
          disableSegmentedThickUnderline: legacyDisableSegmentedThickUnderlineForUnchecked
        )
      return ClientTraitRule(bundleIdentifier: key, traits: traits)
    }
  }

  public static func rules(fromLegacyIdentifiers identifiers: [String]) -> [ClientTraitRule] {
    let unique = Set(identifiers.filter { !$0.isEmpty }).sorted()
    return unique.map { key in
      ClientTraitRule(
        bundleIdentifier: key,
        traits: ClientTraits(forcePopupCompositionBuffer: true)
      )
    }
  }

  /// 將 JSON 字串解為規則集；空字串、格式損壞或未知 schema 版本皆回傳 nil。
  public static func decode(jsonString: String) -> Self? {
    let trimmed = jsonString.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8),
          let rawObject = try? JSONSerialization.jsonObject(with: data),
          let object = rawObject as? [String: Any]
    else { return nil }
    guard let rawVersion = object["version"] as? Int, rawVersion == supportedVersion else {
      return nil
    }
    guard let rawRules = object["rules"] as? [[String: Any]] else { return nil }
    var rules: [ClientTraitRule] = []
    for rawRule in rawRules {
      if let rule = ClientTraitRule(jsonObject: rawRule) {
        rules.append(rule)
      }
    }
    return Self(version: rawVersion, rules: rules)
  }

  /// 解析器入口：空字串代表尚未初始化（沿用出廠預設規則）；損壞之非空 JSON 視為空規則。
  public static func rules(fromJSONString jsonString: String) -> [ClientTraitRule] {
    let trimmed = jsonString.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return defaultRules }
    guard let decoded = decode(jsonString: jsonString) else { return [] }
    return decoded.rules.filter(\.isValid)
  }

  public func jsonString() -> String {
    guard let data = try? JSONSerialization.data(
      withJSONObject: jsonObject(), options: [.prettyPrinted]
    ), let string = String(data: data, encoding: .utf8)
    else { return "{}" }
    return string
  }

  public func jsonObject() -> [String: Any] {
    [
      "version": version,
      "rules": rules.map { $0.jsonObject() },
    ]
  }
}

// MARK: - JSON 編解碼細節

extension ClientTraitRule {
  public func jsonObject() -> [String: Any] {
    [
      "bundleIdentifier": bundleIdentifier,
      "minimumVersion": minimumVersion ?? NSNull(),
      "maximumVersion": maximumVersion ?? NSNull(),
      "traits": traits.jsonObject(),
    ]
  }

  public init?(jsonObject: [String: Any]) {
    guard let bundleIdentifier = jsonObject["bundleIdentifier"] as? String else { return nil }
    let minimumVersion = Self.decodeOptionalString(jsonObject["minimumVersion"])
    let maximumVersion = Self.decodeOptionalString(jsonObject["maximumVersion"])
    if jsonObject.keys.contains("minimumVersion"), minimumVersion == nil,
       !(jsonObject["minimumVersion"] is NSNull), !(jsonObject["minimumVersion"] == nil) {
      return nil
    }
    if jsonObject.keys.contains("maximumVersion"), maximumVersion == nil,
       !(jsonObject["maximumVersion"] is NSNull), !(jsonObject["maximumVersion"] == nil) {
      return nil
    }
    let rawTraits = jsonObject["traits"]
    let traits: ClientTraits
    if rawTraits == nil || rawTraits is NSNull {
      traits = ClientTraits()
    } else if let dictionary = rawTraits as? [String: Any],
              let parsed = ClientTraits(jsonObject: dictionary) {
      traits = parsed
    } else {
      return nil
    }
    self.init(
      bundleIdentifier: bundleIdentifier,
      minimumVersion: minimumVersion,
      maximumVersion: maximumVersion,
      traits: traits
    )
  }

  private static func decodeOptionalString(_ value: Any?) -> String? {
    guard let value, !(value is NSNull) else { return nil }
    return value as? String
  }
}

extension ClientTraits {
  public func jsonObject() -> [String: Any] {
    [
      "retainMarkedTextOnIntermediateCommit": retainMarkedTextOnIntermediateCommit,
      "forcePopupCompositionBuffer": forcePopupCompositionBuffer,
      "disableSegmentedThickUnderline": disableSegmentedThickUnderline,
      "useASCIIUnderscorePlaceholder": useASCIIUnderscorePlaceholder,
      "disableCandidateContextMenu": disableCandidateContextMenu,
    ]
  }

  public init?(jsonObject: [String: Any]) {
    func decodeBool(_ key: String, defaultValue: Bool) -> Bool? {
      guard let raw = jsonObject[key], !(raw is NSNull) else { return defaultValue }
      if let boolValue = raw as? Bool { return boolValue }
      if let numberValue = raw as? NSNumber { return numberValue.boolValue }
      return nil
    }
    guard let retain = decodeBool(
      "retainMarkedTextOnIntermediateCommit", defaultValue: false
    ), let force = decodeBool(
      "forcePopupCompositionBuffer", defaultValue: false
    ), let disableSegmented = decodeBool(
      "disableSegmentedThickUnderline", defaultValue: false
    ), let useASCIIUnderscore = decodeBool(
      "useASCIIUnderscorePlaceholder", defaultValue: false
    ), let disableContextMenu = decodeBool(
      "disableCandidateContextMenu", defaultValue: false
    ) else { return nil }
    self.init(
      retainMarkedTextOnIntermediateCommit: retain,
      forcePopupCompositionBuffer: force,
      disableSegmentedThickUnderline: disableSegmented,
      useASCIIUnderscorePlaceholder: useASCIIUnderscore,
      disableCandidateContextMenu: disableContextMenu
    )
  }
}
