// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import Homa
import Shared
import SwiftExtension

// MARK: - LXAssembly.OverrideSuggestion

extension LXAssembly {
  public struct OverrideSuggestion {
    public enum Scenario: String, Codable {
      case sameLenSwap
      case shortToLong
      case longToShort
    }

    public var candidates = [
      (keyArray: [String], value: String, probability: Double, previous: String?)
    ]()
    public var forceHighScoreOverride = false
    public var scenario: Scenario?
    public var overrideCursor: Int?

    public var isEmpty: Bool { candidates.isEmpty }

    public var suggestedOverrideType: Homa.Node.OverrideType {
      forceHighScoreOverride ? .withSpecified : .withTopGramScore
    }
  }

  /// POM 查詢模式。
  ///
  /// - `.exact`：**逐字等值（含第一聲）**——注音第一聲讀音字串雖無聲調記號（生＝`ㄕㄥ`），
  ///   仍屬具體讀音；跨聲調記憶不得命中（「打『有』出『右』」／「打ㄕㄥ出聖」類故障的守衛）。
  ///   語彙層的 `getSuggestion` 另以 ngramKey 等值＋`alternateKeys` 等值/後綴比對為之。
  /// - `.toneInsensitivePrefix`：容錯查詢（聲調桶／partial 語境專用）——讀音「逐段去聲調等值」
  ///   比對（query 讀音恆為完整音節，故前綴語義退化成去聲調等值，避免 `ma`↔`mang` 跨音節誤配），
  ///   values 於上下文位置維持 exact、head 位置放寬（容許建議替換當前最佳猜測）。
  public enum POMQueryMode: String, Sendable {
    case exact
    case toneInsensitivePrefix
  }

  /// 一筆漸退記憶的唯讀快照（供診斷與測試消費）。
  ///
  /// 語義：當組句器對 `headReading` 之既定選字為 `headValue` 時，使用者曾改選 `candidate`。
  /// 故「`headValue` 恰為本次升權之詞、而 `candidate` 另有其詞」者，即為升權之後仍會
  /// 被該記憶綁架的既存記錄；降權亦然（`candidate` 恰為本次降權之詞者）。
  public struct POMMemory: Sendable, Equatable {
    public let headReading: String
    public let headValue: String
    public let previous: String?
    public let anterior: String?
    public let candidate: String
    public let probability: Double
  }
}

// MARK: - LXAssembly.LXPerceptor

extension LXAssembly {
  /// 漸退記憶模組，用來學習使用者的打字行為偏好、且在之後的打字過程中給出建議。
  ///
  /// POM 使用野獸常數作為衰減曲線。
  /// 預設整個生存週期是八天，但可以藉由偏好設定銳減至 12 小時內。
  public final class LXPerceptor {
    // MARK: Lifecycle

    public init(
      capacity: Int = 500,
      thresholdProvider: (() -> Double)? = nil,
      dataURL: URL? = nil,
      locator: any UserDataLocator = LXAssembly.userDataLocator
    ) {
      self.mutCapacity = max(capacity, 1) // 該參數得始終大於 0.
      self.thresholdProvider = thresholdProvider
      self.persistor = .init(baseURL: dataURL, locator: locator)
    }

    // MARK: Public

    public func setCapacity(_ capacity: Int) {
      lock.withLock {
        mutCapacity = max(capacity, 1)
      }
    }

    // MARK: Internal

    /// 權重最低閾值。
    static let kDecayThreshold: Double = -13.0
    /// 權重計算乘數
    static let kWeightMultiplier: Double = .getBeastConstantUsingTadokoroFormula()

    var mutCapacity: Int
    var thresholdProvider: (() -> Double)?
    var mutLRUKeySeqList: [String] = []
    var mutLRUMap: [String: KeyPerceptionPair] = [:]

    /// 持久化層，負責 WAL 日誌與 JSON 快照。
    let persistor: LXAssembly.PerceptionPersistor

    /// 是否啟用急速遺忘模式（縮短 POM 壽命至 12 小時以內）。
    /// 由外部注入，取代 `calculateWeight` 內部直接讀取 `UserDefaults`。
    var reducedLifetime: Bool = false

    /// 僅供測試：注入的建議用於測試中以繞過內部評分邏輯。
    /// 設置後，`fetchSuggestion` 會立即返回此建議並將其清除。
    var testInjectedSuggestion: LXAssembly.OverrideSuggestion?

    var threshold: Double {
      let fallbackValue = Self.kDecayThreshold
      guard let thresholdCalculated = thresholdProvider?() else { return fallbackValue }
      guard thresholdCalculated < 0 else { return fallbackValue }
      return thresholdCalculated
    }

    // MARK: Private

    /// head 讀音（以組字分隔符正規化）→ 該 head 之下所有記憶鍵（最近使用者在前）。
    ///
    /// 供 `perceptionsFor` 的 `.exact` 查詢以 O(命中數) 取回記憶，免除逐鍵解析的全表掃描。
    private var headReadingIndex: [String: [String]] = [:]
    /// head 讀音逐段去除聲調後（正規化）→ 該 head 之下所有記憶鍵（最近使用者在前）。
    ///
    /// 供 `perceptionsFor(.toneInsensitivePrefix)` 與 `getToneInsensitiveSuggestion` 使用。
    private var toneStrippedHeadReadingIndex: [String: [String]] = [:]
    /// head 讀音的每一個讀音段 → 該段所屬的記憶鍵（最近使用者在前）。
    ///
    /// 供 `alternateKeys(for:)` 找出「單段候選插斷多段 head」類的替代鍵。
    private var headReadingSegmentIndex: [String: [String]] = [:]

    /// 記憶鍵 → 已解析的鍵部件快取。
    ///
    /// `parsePerceptionKey` 逐字元走訪且會產生大量字串配置；而檢索時同一批鍵會被反覆走訪，
    /// 故在此快取解析結果。快取內容恆為 `mutLRUMap` 現有鍵的子集：鍵一律隨索引一同登錄／除名。
    private var parsedKeyCache: [String: PerceptionKeyParts] = [:]

    /// 用於保護所有可變狀態的鎖，確保執行緒安全。
    private let lock = NSLock()
  }
}

// MARK: - Private Structures

extension LXAssembly.LXPerceptor {
  public struct Override: Hashable, Encodable, Decodable, CustomStringConvertible {
    // MARK: Lifecycle

    fileprivate init(count: Int, timestamp: Double) {
      self.count = count
      self.timestamp = timestamp
    }

    public init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      self.count = try container.decode(Int.self, forKey: .count)
      self.timestamp = try container.decode(Double.self, forKey: .timestamp)
    }

    // MARK: Public

    public fileprivate(set) var count: Int = 0
    public fileprivate(set) var timestamp: Double = 0.0

    // MARK: - CustomStringConvertible

    public var description: String {
      let encoder = JSONEncoder()
      encoder.outputFormatting = []
      if let jsonData = try? encoder.encode(self), let json = String(data: jsonData, encoding: .utf8) {
        return json
      }
      return "Override(count: \(count), timestamp: \(timestamp))"
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
      lhs.count == rhs.count && lhs.timestamp == rhs.timestamp
    }

    public func encode(to encoder: Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(count, forKey: .count)
      try container.encode(timestamp, forKey: .timestamp)
    }

    public func hash(into hasher: inout Hasher) {
      hasher.combine(count)
      hasher.combine(timestamp)
    }

    // MARK: Private

    private enum CodingKeys: String, CodingKey {
      case count = "cnt"
      case timestamp = "ts"
    }
  }

  public final class Perception: Hashable, Encodable, Decodable, CustomStringConvertible {
    // MARK: Lifecycle

    fileprivate init() {}

    public required init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      self.overrides = try container.decode([String: Override].self, forKey: .overrides)
    }

    // MARK: Public

    public fileprivate(set) var overrides: [String: Override] = [:]

    // MARK: - CustomStringConvertible

    public var description: String {
      let encoder = JSONEncoder()
      if #available(macOS 10.13, *) {
        encoder.outputFormatting = .sortedKeys
      }
      if let jsonData = try? encoder.encode(self), let json = String(data: jsonData, encoding: .utf8) {
        return json
      }
      return "Perception(count: \(count), overrides: \(overrides.keys.sorted()))"
    }

    public static func == (lhs: Perception, rhs: Perception) -> Bool {
      lhs.count == rhs.count && lhs.overrides == rhs.overrides
    }

    public func encode(to encoder: Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(overrides, forKey: .overrides)
    }

    public func hash(into hasher: inout Hasher) {
      hasher.combine(overrides)
    }

    // MARK: Internal

    var count: Int {
      overrides.values.map(\.count).reduce(0, +)
    }

    // MARK: Fileprivate

    fileprivate func update(candidate: String, timestamp: Double) {
      overrides[candidate, default: .init(count: 0, timestamp: timestamp)].count += 1
      overrides[candidate, default: .init(count: 0, timestamp: timestamp)].timestamp = timestamp
    }

    // MARK: Private

    private enum CodingKeys: String, CodingKey {
      case overrides = "ovr"
    }
  }

  public final class KeyPerceptionPair: Hashable, Encodable, Decodable, CustomStringConvertible {
    // MARK: Lifecycle

    fileprivate init(key: String, perception: Perception) {
      self.key = key
      self.perception = perception
    }

    public required init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      self.key = try container.decode(String.self, forKey: .key)
      self.perception = try container.decode(Perception.self, forKey: .perception)
    }

    // MARK: Public

    public fileprivate(set) var key: String
    public fileprivate(set) var perception: Perception

    public var latestTimeStamp: Double {
      perception.overrides.values.map(\.timestamp).max() ?? 0
    }

    // MARK: - CustomStringConvertible

    public var description: String {
      let encoder = JSONEncoder()
      if #available(macOS 10.13, *) {
        encoder.outputFormatting = .sortedKeys
      }
      if let jsonData = try? encoder.encode(self), let json = String(data: jsonData, encoding: .utf8) {
        return json
      }
      return "KeyPerceptionPair(key: \(key), perception: \(perception))"
    }

    public static func == (lhs: KeyPerceptionPair, rhs: KeyPerceptionPair) -> Bool {
      lhs.key == rhs.key && lhs.perception == rhs.perception
    }

    public func encode(to encoder: Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(key, forKey: .key)
      try container.encode(perception, forKey: .perception)
    }

    public func hash(into hasher: inout Hasher) {
      hasher.combine(key)
      hasher.combine(perception)
    }

    // MARK: Private

    private enum CodingKeys: String, CodingKey {
      case key = "k"
      case perception = "p"
    }
  }
}

// MARK: - Internal Methods in LXAssembly.

extension Array where Element == Homa.GramInPath {
  /// 在陣列內以給定游標位置找出對應的節點。
  /// - Parameters:
  ///   - cursor: 給定游標位置。
  ///   - outCursorPastNode: 找出的節點的前端位置。
  /// - Returns: 查找結果。
  public func findGramWithRange(at cursor: Int) -> (node: Homa.GramInPath, range: Range<Int>)? {
    guard !isEmpty else { return nil }
    let cursor = Swift.max(0, Swift.min(cursor, totalKeyCount - 1)) // 防呆
    let range = contextRange(ofGivenCursor: cursor)
    guard let rearNodeID = cursorRegionMap[cursor] else { return nil }
    guard count - 1 >= rearNodeID else { return nil }
    return (self[rearNodeID], range)
  }
}

extension LXAssembly.LXPerceptor {
  public func fetchSuggestion(
    assembledResult: [Homa.GramInPath],
    cursor: Int,
    timestamp: Double,
    matchMode: LXAssembly.POMQueryMode = .exact
  )
    -> LXAssembly.OverrideSuggestion {
    guard let currentNodeResult = assembledResult.findGramWithRange(at: cursor) else {
      return .init()
    }
    let keyCursorRaw = currentNodeResult.range.lowerBound
    guard let keyGenerationResult = assembledResult.generateKeyForPerception(cursor: keyCursorRaw)
    else {
      return .init()
    }
    var activeKey = keyGenerationResult.ngramKey
    guard !activeKey.isEmpty else { return .init() }

    return lock.withLock {
      if let injected = testInjectedSuggestion {
        testInjectedSuggestion = nil
        return injected
      }
      var suggestions = getSuggestion(
        key: activeKey,
        timestamp: timestamp
      )
      if suggestions == nil {
        for fallbackKey in alternateKeys(for: activeKey) {
          if let fallbackSuggestion = getSuggestion(
            key: fallbackKey,
            timestamp: timestamp
          ) {
            suggestions = fallbackSuggestion
            activeKey = fallbackKey
            break
          }
        }
      }
      // 容錯模式：exact＋alternateKeys 皆落空時，改以「逐段去聲調等值」全掃描重試。
      if suggestions == nil, matchMode == .toneInsensitivePrefix {
        if let tolerantSuggestion = getToneInsensitiveSuggestion(
          key: keyGenerationResult.ngramKey,
          timestamp: timestamp
        ) {
          suggestions = tolerantSuggestion
        }
      }

      guard let suggestions else { return .init() }
      let forceFlag = forceHighScoreOverrideFlag(for: activeKey)
      return .init(
        candidates: suggestions,
        forceHighScoreOverride: forceFlag,
        scenario: nil,
        overrideCursor: keyCursorRaw
      )
    }
  }

  /// 獲取由洞察過的記憶內容生成的選字建議。
  func getSuggestion(
    key: String,
    timestamp: Double
  )
    -> [(
      keyArray: [String],
      value: String,
      probability: Double,
      previous: String?
    )]? {
    guard let parts = parsePerceptionKey(key) else { return nil }
    guard !shouldIgnorePerception(parts) else { return nil }
    let frontEdgeReading = parts.headReading
    guard !frontEdgeReading.isEmpty else { return nil }
    guard !key.isEmpty, let kvPair = mutLRUMap[key] else { return nil }
    let perception: Perception = kvPair.perception
    var candidates:
      [(
        keyArray: [String],
        value: String,
        probability: Double,
        previous: String?
      )] = .init()
    var currentHighScore: Double = threshold // 初期化為閾值

    // 解析 key 用於衰減計算
    let separatorString = Homa.Assembler.theSeparator
    let keyArrayForCandidate =
      separatorString.isEmpty
        ? [frontEdgeReading]
        : frontEdgeReading.components(separatedBy: separatorString).filter { !$0.isEmpty }
    let isUnigramKey = parts.previous == nil && parts.anterior == nil
    let isSingleCharUnigram = isUnigramKey && keyArrayForCandidate.count == 1
    // 避免在每輪疊代中重複建立候選鍵陣列。
    let effectiveKeyArray = keyArrayForCandidate.isEmpty ? [frontEdgeReading] : keyArrayForCandidate
    let previousStr: String? = parts.previous?.value
    // 候選總數於迴圈中不變，先算一次以免逐輪重算造成 O(k²)。
    let totalCount: Int = perception.count

    for (candidate, override) in perception.overrides {
      // P192 資料守衛：注音讀音下候選字數 ≠ head 段數之錯位記憶不套用。
      guard !(isZhuyinReading(keyArrayForCandidate) && candidate.count != keyArrayForCandidate.count) else { continue }
      let overrideScore = calculateWeight(
        eventCount: override.count,
        totalCount: totalCount,
        eventTimestamp: override.timestamp,
        timestamp: timestamp,
        isUnigram: isUnigramKey,
        isSingleCharUnigram: isSingleCharUnigram
      )

      // 如果分數低於閾值則跳過
      if overrideScore <= threshold { continue }

      if overrideScore > currentHighScore {
        candidates = [
          (
            keyArray: effectiveKeyArray,
            value: candidate,
            probability: overrideScore,
            previous: previousStr
          ),
        ]
        currentHighScore = overrideScore
      } else if overrideScore == currentHighScore {
        candidates.append(
          (
            keyArray: effectiveKeyArray,
            value: candidate,
            probability: overrideScore,
            previous: previousStr
          )
        )
      }
    }

    return candidates.isEmpty ? nil : candidates // 確保當陣列為空時返回 nil
  }

  /// 容錯查詢（`.toneInsensitivePrefix`）：在 LRU 全表內掃描「逐段去聲調等值」匹配的記憶。
  ///
  /// 與 `getSuggestion` 相同的權重／閾值邏輯，但比對規則放寬：
  /// - 讀音：stored 與 query 的「對應位置」讀音逐段去除聲調記號後**等值**（含段數一致；
  ///   query 讀音恆為完整音節，去聲調等值即為安全的 prefix 退化，避免 `ma`↔`mang` 跨音節誤配）。
  /// - 上下文（previous／anterior）：values 維持 exact；query 無該位置上下文時視為萬用
  ///   （與 `alternateKeys` 的 `compareContextPart` 同語義）。
  /// - head：values 放寬（容許建議替換當前最佳猜測——POM 修正的核心用途）。
  /// - 回傳候選的 keyArray 採用 query 的 head 讀音段（套用至當前位置）。
  func getToneInsensitiveSuggestion(
    key: String,
    timestamp: Double
  )
    -> [(
      keyArray: [String],
      value: String,
      probability: Double,
      previous: String?
    )]? {
    guard let parts = parsePerceptionKey(key) else { return nil }
    guard !shouldIgnorePerception(parts) else { return nil }
    guard !parts.headReading.isEmpty else { return nil }
    let separatorString = Homa.Assembler.theSeparator
    let queryHeadSegments =
      separatorString.isEmpty
        ? (parts.headReading.isEmpty ? [] : [parts.headReading])
        : parts.headReading.components(separatedBy: separatorString).filter { !$0.isEmpty }
    let effectiveKeyArray = queryHeadSegments.isEmpty ? [parts.headReading] : queryHeadSegments
    let previousStr = parts.previous?.value

    var candidates:
      [(
        keyArray: [String],
        value: String,
        probability: Double,
        previous: String?
      )] = .init()
    var currentHighScore: Double = threshold

    let indexedKeys = toneStrippedHeadReadingIndex[
      toneStrippedIndexKey(forHeadReading: parts.headReading)
    ] ?? []
    for indexedKey in indexedKeys {
      guard let kvPair = mutLRUMap[indexedKey] else { continue }
      guard let candidateParts = cachedKeyParts(forKey: indexedKey) else { continue }
      guard !shouldIgnorePerception(candidateParts) else { continue }
      guard matchesToneInsensitively(candidateParts, query: parts, separatorString: separatorString) else {
        continue
      }
      let perception = kvPair.perception
      let isUnigramKey = candidateParts.previous == nil && candidateParts.anterior == nil
      let isSingleCharUnigram = isUnigramKey && queryHeadSegments.count == 1
      // 候選總數於迴圈中不變，先算一次以免逐輪重算造成 O(k²)。
      let totalCount: Int = perception.count
      for (candidate, override) in perception.overrides {
        // P192 資料守衛：注音讀音下候選字數 ≠ head 段數之錯位記憶不套用。
        guard !(isZhuyinReading(queryHeadSegments) && candidate.count != queryHeadSegments.count) else { continue }
        let overrideScore = calculateWeight(
          eventCount: override.count,
          totalCount: totalCount,
          eventTimestamp: override.timestamp,
          timestamp: timestamp,
          isUnigram: isUnigramKey,
          isSingleCharUnigram: isSingleCharUnigram
        )
        if overrideScore <= threshold { continue }
        if overrideScore > currentHighScore {
          candidates = [
            (
              keyArray: effectiveKeyArray,
              value: candidate,
              probability: overrideScore,
              previous: previousStr
            ),
          ]
          currentHighScore = overrideScore
        } else if overrideScore == currentHighScore {
          candidates.append(
            (
              keyArray: effectiveKeyArray,
              value: candidate,
              probability: overrideScore,
              previous: previousStr
            )
          )
        }
      }
    }
    return candidates.isEmpty ? nil : candidates
  }

  /// 容錯比對：三位置讀音「逐段去聲調等值」＋上下文 values exact。
  private func matchesToneInsensitively(
    _ stored: PerceptionKeyParts,
    query: PerceptionKeyParts,
    separatorString: String
  )
    -> Bool {
    func segments(of reading: String) -> [String] {
      guard !separatorString.isEmpty else { return reading.isEmpty ? [] : [reading] }
      return reading.components(separatedBy: separatorString).filter { !$0.isEmpty }
    }
    func readingToneStrippedEqual(_ stored: String, _ query: String) -> Bool {
      guard !stored.isEmpty, !query.isEmpty else { return false }
      return toneStrippedReading(stored) == toneStrippedReading(query)
    }
    func contextMatches(_ stored: (reading: String, value: String)?, query: (reading: String, value: String)?)
      -> Bool {
      // query 無上下文 → 萬用（與 alternateKeys 的 compareContextPart 同語義）。
      guard let query else { return true }
      guard let stored else { return false }
      guard stored.value == query.value else { return false }
      let storedSegments = segments(of: stored.reading)
      let querySegments = segments(of: query.reading)
      guard storedSegments.count == querySegments.count else { return false }
      return zip(storedSegments, querySegments).allSatisfy(readingToneStrippedEqual)
    }
    // head：讀音逐段去聲調等值（段數一致），values 放寬。
    let storedHeadSegments = segments(of: stored.headReading)
    let queryHeadSegments = segments(of: query.headReading)
    guard storedHeadSegments.count == queryHeadSegments.count,
          zip(storedHeadSegments, queryHeadSegments).allSatisfy(readingToneStrippedEqual)
    else { return false }
    guard contextMatches(stored.previous, query: query.previous) else { return false }
    guard contextMatches(stored.anterior, query: query.anterior) else { return false }
    return true
  }

  /// 去除讀音尾端的聲調記號（拼音數字聲調 1–5 與注音聲調記號 ˊˇˋ˙）。
  private func toneStrippedReading(_ reading: String) -> String {
    let toneScalars: Set<Unicode.Scalar> = ["1", "2", "3", "4", "5", "ˊ", "ˇ", "ˋ", "˙"]
    var scalars = Array(reading.unicodeScalars)
    while let last = scalars.last, toneScalars.contains(last) {
      scalars.removeLast()
    }
    return String(String.UnicodeScalarView(scalars))
  }

  /// 判斷一組 head 讀音段是否為「注音字形」讀音（Bopomofo 或注音聲調記號）。
  /// 用以限定 P192 錯位記憶守衛只作用於真實注音讀音——合成測試常用 ASCII 讀音
  /// （如 "target"）配多字候選，字數與段數本就不等、不屬資料錯位。
  private func isZhuyinReading(_ segments: [String]) -> Bool {
    guard !segments.isEmpty else { return false }
    let toneMarks: Set<Unicode.Scalar> = ["ˊ", "ˇ", "ˋ", "˙"]
    func isZhuyinScalar(_ scalar: Unicode.Scalar) -> Bool {
      (0x3100 ... 0x312F).contains(scalar.value) || toneMarks.contains(scalar)
    }
    return segments.allSatisfy { $0.unicodeScalars.contains(where: { isZhuyinScalar($0) }) }
  }

  /// 以 head 讀音取回所有高於閾值的 perception 記憶（供 n-gram 餵入，Phase 160 / S2）。
  ///
  /// 讀音比對**預設 `.exact`＝逐段逐字等值（含第一聲）**——帶調的具體讀音不允許跨聲調注入
  /// （錯調 gram keyArray 與節點鍵不符仍可能被 DP 以 reading-mismatch 選中，
  /// 造成「打『有』出『右』」／「打ㄕㄥ出聖」類故障）。**不得**以「query 段無聲調記號」判斷
  /// 容錯：注音第一聲讀音在字串上本就不帶聲調記號（生＝`ㄕㄥ`），卻屬真實聲調；
  /// 真正的聲調桶／partial 容錯由呼叫端**顯式**以 `.toneInsensitivePrefix` 要求
  /// （引擎 alternatives 路徑、狂拼 LibVanguard 建議查詢）。
  /// 回傳每筆記憶的 head 詞值、previous 值（若有）與候選、權重。不做「只留最高分」篩選——
  /// n-gram 餵入需要全量記憶，各記憶的前後文（previous）即是 bigram 的條件鍵。
  ///
  /// `headValue` 係記憶鍵之 head 格所載的詞值＝記憶成形當下、組句器對該 head 讀音的**既定
  /// 選字**；`candidate` 才是使用者當時改選的結果。控頻查核需要兩者：只有「head 詞值恰為
  /// 本次升權之詞、而候選另有其詞」的記憶，才會在升權之後回過頭綁架選字。
  func perceptionsFor(
    headReading: String,
    timestamp: Double,
    matchMode: LXAssembly.POMQueryMode = .exact
  )
    -> [(
      headReading: String,
      headValue: String,
      previous: String?,
      anterior: String?,
      candidate: String,
      probability: Double
    )] {
    guard !headReading.isEmpty else { return [] }
    let separatorString = Homa.Assembler.theSeparator
    func segments(of reading: String) -> [String] {
      guard !separatorString.isEmpty else { return reading.isEmpty ? [] : [reading] }
      return reading.components(separatedBy: separatorString).filter { !$0.isEmpty }
    }
    let querySegments = segments(of: headReading)
    guard !querySegments.isEmpty else { return [] }
    var results: [(
      headReading: String,
      headValue: String,
      previous: String?,
      anterior: String?,
      candidate: String,
      probability: Double
    )] = []
    lock.withLock {
      // 以 head 讀音索引直接取回候選桶：`.exact` 走原文索引、`.toneInsensitivePrefix` 走去聲調索引，
      // 免除逐鍵 `parsePerceptionKey` 的全表掃描（原本的成本與記憶總量成正比）。
      let indexedKeys: [String]
      switch matchMode {
      case .toneInsensitivePrefix:
        indexedKeys = toneStrippedHeadReadingIndex[toneStrippedIndexKey(forHeadReading: headReading)] ?? []
      case .exact:
        indexedKeys = headReadingIndex[normalizedHeadReading(headReading)] ?? []
      }
      for indexedKey in indexedKeys {
        guard let kvPair = mutLRUMap[indexedKey] else { continue }
        guard let parts = cachedKeyParts(forKey: indexedKey) else { continue }
        guard !shouldIgnorePerception(parts) else { continue }
        let storedSegments = segments(of: parts.headReading)
        guard storedSegments.count == querySegments.count else { continue }
        // 比對規則：`.exact`＝逐段逐字等值（含第一聲——第一聲讀音字串無聲調記號，仍是具體讀音）；
        // `.toneInsensitivePrefix`＝全局去聲調等值（聲調桶／partial 語境由呼叫端顯式選用）。
        let headMatches: Bool
        switch matchMode {
        case .toneInsensitivePrefix:
          headMatches = zip(storedSegments, querySegments).allSatisfy {
            toneStrippedReading($0) == toneStrippedReading($1)
          }
        case .exact:
          headMatches = zip(storedSegments, querySegments).allSatisfy { $0 == $1 }
        }
        guard headMatches else { continue }
        let perception = kvPair.perception
        let isUnigramKey = parts.previous == nil && parts.anterior == nil
        let isSingleCharUnigram = isUnigramKey && querySegments.count == 1
        // 候選總數於迴圈中不變，先算一次以免逐輪重算造成 O(k²)。
        let totalCount: Int = perception.count
        for (candidate, override) in perception.overrides {
          // P192 資料守衛：注音 head 讀音段數與候選字數不符（如「體式」被記在單 ㄕˊ 下）
          // 的錯位記憶不得餵入/套用——否則單鍵輸入會被錯位記憶綁架（客訴「打時出體式」）。
          guard !(isZhuyinReading(storedSegments) && candidate.count != storedSegments.count) else { continue }
          let overrideScore = calculateWeight(
            eventCount: override.count,
            totalCount: totalCount,
            eventTimestamp: override.timestamp,
            timestamp: timestamp,
            isUnigram: isUnigramKey,
            isSingleCharUnigram: isSingleCharUnigram
          )
          guard overrideScore > threshold else { continue }
          results.append((
            headReading: parts.headReading,
            headValue: parts.headValue,
            previous: parts.previous?.value,
            anterior: parts.anterior?.value,
            candidate: candidate,
            probability: overrideScore
          ))
        }
      }
    }
    return results
  }

  public func memorizePerception(
    _ perception: (ngramKey: String, candidate: String),
    timestamp: Double,
    saveCallback: (() -> ())? = nil
  ) {
    let key = perception.ngramKey
    let candidate = perception.candidate
    // 檢查 key 是否有效
    guard !key.isEmpty else { return }
    guard !shouldIgnoreKey(key) else { return }

    lock.withLock {
      // 更新現有的洞察
      if let theNeta = mutLRUMap[key] {
        theNeta.perception.update(candidate: candidate, timestamp: timestamp)

        // 移除舊的項目引用
        if let index = mutLRUKeySeqList.firstIndex(where: { $0 == key }) {
          mutLRUKeySeqList.remove(at: index)
        }

        // 更新 Map 和 List
        mutLRUMap[key] = theNeta
        mutLRUKeySeqList.insert(key, at: 0)
        persistor.markKeyForUpsert(key)
      } else {
        // 建立新的 perception
        let perception: Perception = .init()
        perception.update(
          candidate: candidate,
          timestamp: timestamp
        )

        let koPair = KeyPerceptionPair(key: key, perception: perception)

        // 先將 key 添加到 map 和 list 的開頭
        mutLRUMap[key] = koPair
        mutLRUKeySeqList.insert(key, at: 0)
        registerPerceptionIndex(forKey: key)

        // 超過容量時收斂（含「映射因歷史資料而脫鉤膨脹」的情形）。
        // Capacity 始終大於 0，所以不用擔心逐出會吃到空值而出錯。
        enforceCapacity()
        persistor.markKeyForUpsert(key)
      }
    }

    saveCallback?() ?? saveData()
  }

  /// 清除指定的建議（基於 context + candidate 對）
  func bleachSpecifiedSuggestions(
    targets: [(ngramKey: String, candidate: String)],
    saveCallback: (() -> ())? = nil
  ) {
    if targets.isEmpty { return }

    let hasChanges: Bool = lock.withLock {
      var hasChanges = false
      var keysToRemoveCompletely: [String] = []
      var keysNeedingUpsert: Set<String> = []

      // 遍歷目標列表，針對每個 (ngramKey, candidate) 對進行移除
      for target in targets {
        guard let pair = mutLRUMap[target.ngramKey] else { continue }
        let perception = pair.perception

        // 移除指定的 candidate override
        if perception.overrides.removeValue(forKey: target.candidate) != nil {
          hasChanges = true

          // 如果 perception 已經沒有任何 overrides，則標記整個 key 需要移除
          if perception.overrides.isEmpty {
            keysToRemoveCompletely.append(target.ngramKey)
          }
          keysNeedingUpsert.insert(target.ngramKey)
        }
      }

      // 移除已經沒有任何 overrides 的 keys
      if !keysToRemoveCompletely.isEmpty {
        keysToRemoveCompletely.forEach {
          mutLRUMap.removeValue(forKey: $0)
          unregisterPerceptionIndex(forKey: $0)
        }
      }

      if hasChanges {
        resetLRUList()
        keysNeedingUpsert.subtract(keysToRemoveCompletely)
        keysNeedingUpsert.forEach { persistor.markKeyForUpsert($0) }
        keysToRemoveCompletely.forEach { persistor.markKeyForRemoval($0) }
      }

      return hasChanges
    }

    if hasChanges {
      saveCallback?() ?? saveData()
    }
  }

  /// 清除指定的建議（基於 candidate，移除所有上下文中的該候選詞）
  func bleachSpecifiedSuggestions(candidateTargets: [String], saveCallback: (() -> ())? = nil) {
    if candidateTargets.isEmpty { return }

    let hasChanges: Bool = lock.withLock {
      var hasChanges = false
      var keysToRemoveCompletely: [String] = []
      var keysNeedingUpsert: Set<String> = []

      // 遍歷所有 keys，檢查其 perception 中是否有需要清除的 overrides
      for key in mutLRUMap.keys {
        guard let pair = mutLRUMap[key] else { continue }
        let perception = pair.perception

        // 找出需要移除的 override keys
        let overridesToRemove = perception.overrides.keys.filter { candidateTargets.contains($0) }

        if !overridesToRemove.isEmpty {
          hasChanges = true

          // 移除指定的 overrides
          overridesToRemove.forEach { perception.overrides.removeValue(forKey: $0) }
          keysNeedingUpsert.insert(key)

          // 如果 perception 已經沒有任何 overrides，則標記整個 key 需要移除
          if perception.overrides.isEmpty {
            keysToRemoveCompletely.append(key)
          }
        }
      }

      // 移除已經沒有任何 overrides 的 keys
      if !keysToRemoveCompletely.isEmpty {
        keysToRemoveCompletely.forEach {
          mutLRUMap.removeValue(forKey: $0)
          unregisterPerceptionIndex(forKey: $0)
        }
      }

      if hasChanges {
        resetLRUList()
        keysNeedingUpsert.subtract(keysToRemoveCompletely)
        keysNeedingUpsert.forEach { persistor.markKeyForUpsert($0) }
        keysToRemoveCompletely.forEach { persistor.markKeyForRemoval($0) }
      }

      return hasChanges
    }

    if hasChanges {
      saveCallback?() ?? saveData()
    }
  }

  /// 清除指定讀音（head reading）底下的所有建議。
  func bleachSpecifiedSuggestions(headReadingTargets: [String], saveCallback: (() -> ())? = nil) {
    let targets = Set(headReadingTargets.filter { !$0.isEmpty })
    guard !targets.isEmpty else { return }

    let hasChanges: Bool = lock.withLock {
      var hasChanges = false
      var keysToRemove: [String] = []

      for key in mutLRUMap.keys {
        guard let parts = parsePerceptionKey(key) else { continue }
        if targets.contains(parts.headReading) {
          hasChanges = true
          keysToRemove.append(key)
        }
      }

      if !keysToRemove.isEmpty {
        keysToRemove.forEach {
          mutLRUMap.removeValue(forKey: $0)
          unregisterPerceptionIndex(forKey: $0)
        }
      }

      if hasChanges {
        keysToRemove.forEach { persistor.markKeyForRemoval($0) }
        resetLRUList()
      }

      return hasChanges
    }

    if hasChanges {
      saveCallback?() ?? saveData()
    }
  }

  /// 自 LRU 辭典內移除所有的單元圖。
  func bleachUnigrams(saveCallback: (() -> ())? = nil) {
    let hasChanges: Bool = lock.withLock {
      var keysToRemove: [String] = []
      for key in mutLRUMap.keys {
        guard let parts = parsePerceptionKey(key) else { continue }
        if parts.previous == nil, parts.anterior == nil {
          keysToRemove.append(key)
        }
      }
      if !keysToRemove.isEmpty {
        keysToRemove.forEach {
          mutLRUMap.removeValue(forKey: $0)
          unregisterPerceptionIndex(forKey: $0)
        }
        resetLRUList()
        keysToRemove.forEach { persistor.markKeyForRemoval($0) }
        return true
      }
      return false
    }

    if hasChanges {
      saveCallback?() ?? saveData()
    }
  }

  public func resetLRUList() {
    purgeUnderscorePrefixedKeys()
    mutLRUKeySeqList.removeAll()
    let mapLRUSorted = mutLRUMap.sorted {
      $0.value.latestTimeStamp > $1.value.latestTimeStamp
    }
    for neta in mapLRUSorted {
      mutLRUKeySeqList.append(neta.key)
    }
    rebuildPerceptionIndex()
  }

  /// 將記憶中的覆寫資料清空，並重置日誌追蹤狀態。
  public func clearData() {
    lock.withLock {
      mutLRUMap = [:]
      mutLRUKeySeqList = []
      headReadingIndex = [:]
      toneStrippedHeadReadingIndex = [:]
      headReadingSegmentIndex = [:]
      parsedKeyCache = [:]
    }
    persistor.resetPendingState()
  }

  /// 同時清除記憶體與磁碟上的快照與日誌。
  /// - Parameter fileURL: 可選的覆寫儲存位置 URL。
  func clearData(withURL fileURL: URL? = nil) {
    clearData()
    persistor.clearDataOnDisk(fileURL: fileURL, dataProvider: { [] })
  }

  public func getSavableData() -> [KeyPerceptionPair] {
    lock.withLock {
      mutLRUMap.values.sorted {
        $0.latestTimeStamp > $1.latestTimeStamp
      }
    }
  }

  public func loadData(from data: [KeyPerceptionPair]) {
    lock.withLock {
      var newMap = [String: KeyPerceptionPair]()
      data.forEach { currentPair in
        guard !shouldIgnoreKey(currentPair.key) else { return }
        newMap[currentPair.key] = currentPair
      }
      mutLRUMap = newMap
      resetLRUList()
      // 快照可能來自舊版（或容量上限調降前的）資料，載入後一律收斂回容量上限。
      enforceCapacity()
    }
  }

  /// 透過追加式日誌或完整快照將變更後的覆寫資料寫回磁碟。
  /// - Parameters:
  ///   - fileURL: 可選的儲存路徑，覆寫預設位置。
  ///   - skipDebounce: 為了 API 相容性而保留，實際的防抖處理由外部負責。
  func saveData(toURL fileURL: URL? = nil, skipDebounce _: Bool = false) {
    persistor.saveData(
      dataProvider: { [self] in getSavableData() },
      mapProvider: { [self] in lock.withLock { mutLRUMap } },
      keyValidator: { [self] in !shouldIgnoreKey($0) },
      toURL: fileURL
    )
  }

  /// 從磁碟載入覆寫資料並重播未處理的日誌。
  /// - Parameter fileURL: 可選的載入路徑，覆寫預設位置。
  func loadData(fromURL fileURL: URL? = nil) {
    persistor.loadData(
      loadCallback: { [self] in loadData(from: $0) },
      replayApplicator: { [self] changes in
        guard !changes.isEmpty else { return }
        lock.withLock {
          for change in changes {
            switch change {
            case .clear:
              mutLRUMap.removeAll()
            case let .upsert(pair):
              mutLRUMap[pair.key] = pair
            case let .remove(key):
              mutLRUMap.removeValue(forKey: key)
            }
          }
          // 日誌重播會增刪鍵值；重播後必須重建 LRU 序並收斂容量，
          // 否則重播鍵不會進入 LRU 清單、因而永遠不會被淘汰（記憶無界膨脹）。
          resetLRUList()
          enforceCapacity()
        }
      },
      keyValidator: { [self] in !shouldIgnoreKey($0) },
      fromURL: fileURL
    )
  }
}

// MARK: - Other Non-Public Internal Methods

extension LXAssembly.LXPerceptor {
  /// 判斷一個鍵是否為單漢字 (SegLength == 1)
  private func isSegLengthOne(key: String) -> Bool {
    !key.contains("-")
  }

  // 解析 Perception Key 的健壯 parser（不用正則）。
  // 現行格式示例：(anteReading,anteValue)&(prevReading,prevValue)&(headReading,headValue)
  struct PerceptionKeyParts {
    let headReading: String
    let headValue: String
    let previous: (reading: String, value: String)?
    let anterior: (reading: String, value: String)?
  }

  func parsePerceptionKey(_ key: String) -> PerceptionKeyParts? {
    parseDelimitedPerceptionKey(key)
  }

  private func parseDelimitedPerceptionKey(_ key: String) -> PerceptionKeyParts? {
    let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.contains("&") else { return nil }

    var components: [String] = []
    var buffer = ""
    var depth = 0
    for ch in trimmed {
      if ch == "&", depth == 0 {
        let token = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        if !token.isEmpty { components.append(token) }
        buffer.removeAll(keepingCapacity: true)
        continue
      }
      if ch == "(" { depth += 1 }
      if ch == ")" { depth -= 1 }
      buffer.append(ch)
      if depth < 0 { return nil }
    }

    let lastToken = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
    if !lastToken.isEmpty { components.append(lastToken) }
    guard let headComponent = components.last else { return nil }

    func parseComponent(_ component: String) -> (reading: String, value: String)? {
      let trimmedComponent = component.trimmingCharacters(in: .whitespacesAndNewlines)
      if trimmedComponent == "()" { return nil }
      guard trimmedComponent.first == "(", trimmedComponent.last == ")" else { return nil }
      let inner = trimmedComponent.dropFirst().dropLast()
      let segments = inner.split(separator: ",", maxSplits: 1).map(String.init)
      guard segments.count == 2 else { return nil }
      let reading = segments[0].trimmingCharacters(in: .whitespacesAndNewlines)
      let value = segments[1].trimmingCharacters(in: .whitespacesAndNewlines)
      guard !reading.isEmpty, !value.isEmpty else { return nil }
      return (reading, value)
    }

    guard let headPair = parseComponent(headComponent) else { return nil }
    let previous = components.count >= 2 ? parseComponent(components[components.count - 2]) : nil
    let anterior = components.count >= 3 ? parseComponent(components[components.count - 3]) : nil

    return .init(
      headReading: headPair.reading,
      headValue: headPair.value,
      previous: previous,
      anterior: anterior
    )
  }

  // MARK: - 檢索索引與容量收斂

  /// 將 head 讀音正規化為「去除空段後、以組字分隔符串接」的形式（索引鍵）。
  func normalizedHeadReading(_ headReading: String) -> String {
    let separatorString = Homa.Assembler.theSeparator
    guard !separatorString.isEmpty else { return headReading }
    let segments = headReading.components(separatedBy: separatorString).filter { !$0.isEmpty }
    return segments.joined(separator: separatorString)
  }

  /// 逐段去除聲調後的索引鍵；段數資訊由分隔符保留，故索引鍵等值等價於「逐段去聲調等值」。
  func toneStrippedIndexKey(forHeadReading headReading: String) -> String {
    let separatorString = Homa.Assembler.theSeparator
    return readingSegments(of: headReading)
      .map { toneStrippedReading($0) }
      .joined(separator: separatorString)
  }

  private func readingSegments(of reading: String) -> [String] {
    let separatorString = Homa.Assembler.theSeparator
    guard !separatorString.isEmpty else { return reading.isEmpty ? [] : [reading] }
    return reading.components(separatedBy: separatorString).filter { !$0.isEmpty }
  }

  private func indexEntryInsert(_ index: inout [String: [String]], head: String, key: String) {
    guard !head.isEmpty else { return }
    var bucket = index[head] ?? []
    if let position = bucket.firstIndex(of: key) {
      guard position != 0 else { return }
      bucket.remove(at: position)
    }
    bucket.insert(key, at: 0)
    index[head] = bucket
  }

  private func indexEntryRemove(_ index: inout [String: [String]], head: String, key: String) {
    guard !head.isEmpty, var bucket = index[head] else { return }
    bucket.removeAll { $0 == key }
    if bucket.isEmpty {
      index[head] = nil
    } else {
      index[head] = bucket
    }
  }

  /// 取得（並快取）某記憶鍵的解析結果。
  func cachedKeyParts(forKey key: String) -> PerceptionKeyParts? {
    if let cached = parsedKeyCache[key] { return cached }
    guard let parts = parsePerceptionKey(key) else { return nil }
    parsedKeyCache[key] = parts
    return parts
  }

  /// 將一筆記憶鍵登錄進三組索引。同一鍵重複登錄僅會把該鍵移到所屬桶的前端。
  func registerPerceptionIndex(forKey key: String) {
    guard let parts = cachedKeyParts(forKey: key) else { return }
    indexEntryInsert(
      &headReadingIndex,
      head: normalizedHeadReading(parts.headReading),
      key: key
    )
    indexEntryInsert(
      &toneStrippedHeadReadingIndex,
      head: toneStrippedIndexKey(forHeadReading: parts.headReading),
      key: key
    )
    for segment in readingSegments(of: parts.headReading) {
      indexEntryInsert(&headReadingSegmentIndex, head: segment, key: key)
    }
  }

  /// 自三組索引內除名一筆記憶鍵。
  func unregisterPerceptionIndex(forKey key: String) {
    guard let parts = cachedKeyParts(forKey: key) else { return }
    parsedKeyCache[key] = nil
    indexEntryRemove(
      &headReadingIndex,
      head: normalizedHeadReading(parts.headReading),
      key: key
    )
    indexEntryRemove(
      &toneStrippedHeadReadingIndex,
      head: toneStrippedIndexKey(forHeadReading: parts.headReading),
      key: key
    )
    for segment in readingSegments(of: parts.headReading) {
      indexEntryRemove(&headReadingSegmentIndex, head: segment, key: key)
    }
  }

  /// 依現行 `mutLRUKeySeqList`（時間戳降冪）整個重建索引。
  func rebuildPerceptionIndex() {
    headReadingIndex.removeAll(keepingCapacity: true)
    toneStrippedHeadReadingIndex.removeAll(keepingCapacity: true)
    headReadingSegmentIndex.removeAll(keepingCapacity: true)
    parsedKeyCache.removeAll(keepingCapacity: true)
    // 由舊到新登錄，使各桶前端恆為最近使用者。
    for key in mutLRUKeySeqList.reversed() {
      registerPerceptionIndex(forKey: key)
    }
  }

  /// 將記憶收斂回容量上限，並使 `mutLRUMap` 與 `mutLRUKeySeqList` 恆保持同構。
  ///
  /// 逐出鍵一律標記給持久化層；完整快照係由現行映射寫出，故經此標記後，
  /// 下一次快照即不再含有該鍵。
  func enforceCapacity() {
    guard mutLRUMap.count > mutCapacity else { return }
    while mutLRUMap.count > mutCapacity, !mutLRUKeySeqList.isEmpty {
      let evictedKey = mutLRUKeySeqList.removeLast()
      guard mutLRUMap.removeValue(forKey: evictedKey) != nil else { continue }
      unregisterPerceptionIndex(forKey: evictedKey)
      persistor.markKeyForRemoval(evictedKey)
    }
    // 兜底：清單已空但映射仍超量（歷史資料造成兩者脫鉤）時，改以時間戳最舊者逐出。
    guard mutLRUMap.count > mutCapacity else { return }
    let surplus = mutLRUMap.count - mutCapacity
    let oldestKeys = mutLRUMap
      .sorted { $0.value.latestTimeStamp < $1.value.latestTimeStamp }
      .prefix(surplus)
      .map(\.key)
    for evictedKey in oldestKeys {
      guard mutLRUMap.removeValue(forKey: evictedKey) != nil else { continue }
      unregisterPerceptionIndex(forKey: evictedKey)
      persistor.markKeyForRemoval(evictedKey)
    }
  }

  /// 供 `alternateKeys(for:)` 使用的候選鍵超集：只掃描「head 可能與查詢 head 相關」的鍵。
  ///
  /// 收錄範圍（超集，事後仍由 `alternateKeys` 的完整判準覆核）：
  /// - 查詢 head 的所有**後綴**：涵蓋 `matchesFullHead`（後綴為全串）與
  ///   `matchesCombinedHead`（候選 head 加上其 previous 讀音後等於查詢 head，故候選 head
  ///   必為查詢 head 的後綴）；
  /// - 查詢 head 本身、及其**首段／尾段**：涵蓋 `matchesOriginalHead`
  ///   （候選 head 的某一段等於查詢 head）與 `matchesPrimaryHead`
  ///   （候選 head 的某一段等於查詢 head 的首段或尾段）。
  private func alternateCandidateKeys(forHeadReading headReading: String) -> Set<String> {
    var result = Set<String>()
    let segments = readingSegments(of: headReading)
    // (1) 後綴掃描：逐字元列舉所有後綴，故無須假設候選 head 的段數。
    let characters = Array(headReading)
    for startIndex in characters.indices {
      let suffix = String(characters[startIndex...])
      guard let bucket = headReadingIndex[normalizedHeadReading(suffix)] else { continue }
      result.formUnion(bucket)
    }
    // (2) 段命中：查詢 head 全串、首段、尾段。
    var segmentProbes: Set<String> = [headReading]
    if let firstSegment = segments.first { segmentProbes.insert(firstSegment) }
    if let lastSegment = segments.last { segmentProbes.insert(lastSegment) }
    for probe in segmentProbes {
      guard let bucket = headReadingSegmentIndex[probe] else { continue }
      result.formUnion(bucket)
    }
    return result
  }

  private func compareContextPart(
    _ lhs: (reading: String, value: String)?,
    _ rhs: (reading: String, value: String)?,
    separatorString: String
  )
    -> Bool {
    // 若原始（rhs）沒有上下文，則無論 lhs 為何都接受該候選。
    // 這允許短段候選（可能帶有額外的 previous/anterior 上下文）
    // 被視為多段原始的備選。
    if rhs == nil { return true }

    func splitSegments(_ reading: String) -> [String] {
      guard !separatorString.isEmpty else { return reading.isEmpty ? [] : [reading] }
      return reading.components(separatedBy: separatorString).filter { !$0.isEmpty }
    }

    func isSuffixContextMatch(
      _ candidate: (reading: String, value: String),
      within original: (reading: String, value: String)
    )
      -> Bool {
      let candidateSegments = splitSegments(candidate.reading)
      let originalSegments = splitSegments(original.reading)
      guard !candidateSegments.isEmpty, originalSegments.count > candidateSegments.count else {
        return false
      }
      guard Array(originalSegments.suffix(candidateSegments.count)) == candidateSegments else {
        return false
      }
      return original.value.hasSuffix(candidate.value)
    }

    switch (lhs, rhs) {
    case (.none, .none):
      return true
    case let (.some(lValue), .some(rValue)):
      if lValue.reading == rValue.reading, lValue.value == rValue.value { return true }
      return isSuffixContextMatch(lValue, within: rValue)
    default:
      return false
    }
  }

  /// 找出可替代給定記憶鍵的候選鍵（供 `fetchSuggestion` 於逐字等值查詢落空時重試）。
  ///
  /// 判準之界線：候選之 head 可比查詢之 head **短**（此時須以其 `previous` 交代所缺之前段）；
  /// 亦可以其尾段**覆蓋**查詢之 head（向左延伸之 short→long）；但**不得**僅憑共用首／尾段即以
  /// 更長之 head 冒充——那會令建議之鍵數超出當前節點所能承接者（見下 `matchesPrimaryHead` 處）。
  private func alternateKeys(for originalKey: String) -> [String] {
    guard let originalParts = parsePerceptionKey(originalKey) else { return [] }
    guard !shouldIgnorePerception(originalParts) else { return [] }
    let separatorString = Homa.Assembler.theSeparator
    let headSegments =
      separatorString.isEmpty
        ? (originalParts.headReading.isEmpty ? [] : [originalParts.headReading])
        : originalParts.headReading.components(separatedBy: separatorString).filter { !$0.isEmpty }
    let primaryHeadCandidates: Set<String> = {
      guard let first = headSegments.first else { return [] }
      guard let last = headSegments.last else { return [first] }
      if first == last { return [first] }
      return [first, last]
    }()
    guard !primaryHeadCandidates.isEmpty else { return [] }

    var results: [String] = []
    // 由索引取出「head 可能相關」的候選鍵超集（原本是逐鍵 parse 全表掃描），
    // 再以 `mutLRUKeySeqList` 的既有次序走訪，故不必另行排序。
    let candidateKeySet = alternateCandidateKeys(forHeadReading: originalParts.headReading)
    guard !candidateKeySet.isEmpty else { return [] }
    for keyCandidate in mutLRUKeySeqList {
      guard candidateKeySet.contains(keyCandidate) else { continue }
      guard keyCandidate != originalKey else { continue }
      guard let candidateParts = cachedKeyParts(forKey: keyCandidate) else { continue }
      guard !shouldIgnorePerception(candidateParts) else { continue }
      let matchesFullHead = candidateParts.headReading == originalParts.headReading
      // 若候選的 previous 與 head 串接後等於原始 head（例如切分候選
      // (B,B)&(C,C) 與原始 (BC,BC)），則視為匹配。
      var matchesCombinedHead = false
      if !matchesFullHead {
        let candidateCombinedHead: String = {
          if let prev = candidateParts.previous { return prev.reading + candidateParts.headReading }
          return candidateParts.headReading
        }()
        matchesCombinedHead = candidateCombinedHead == originalParts.headReading
      }
      var candidateHeadSegments: [String] = []
      var matchesOriginalHead = false
      var matchesPrimaryHead = false
      if !matchesFullHead, !matchesCombinedHead {
        candidateHeadSegments =
          separatorString.isEmpty
            ? (candidateParts.headReading.isEmpty ? [] : [candidateParts.headReading])
            : candidateParts.headReading.components(
              separatedBy: separatorString
            ).filter { !$0.isEmpty }
        matchesOriginalHead = candidateHeadSegments.contains(originalParts.headReading)
        matchesPrimaryHead = candidateHeadSegments.contains(
          where: primaryHeadCandidates.contains
        )
        // 四種 head 條件若全不成立，該候選必被拒絕；在此先行否決可省下後續的上下文比對。
        guard matchesOriginalHead || matchesPrimaryHead else { continue }
        // ★ 查詢之 head 為**多段**（該節點已跨多鍵）時，候選之 head 不短於查詢者僅「向左延伸」
        // 方為合法替代：候選頭部之尾段必須恰好是查詢頭部。只憑共用首／尾段者一律拒絕——
        // 否則更長之記憶會冒充當前節點之建議。實測病灶：查詢節點「回來」（`ㄏㄨㄟˊ-ㄌㄞˊ`，
        // 兩鍵）之尾段 `ㄌㄞˊ` 與記憶「好萊塢」（`ㄏㄠˇ-ㄌㄞˊ-ㄨˋ`，三段）之中段重合，後者遂被
        // 當成前者的建議：在「回來」之前插入任一標點之後，狂打 copilot 窗之首即變為「好萊塢」。
        // **單段**之查詢不在本守衛之列（「單音節查詢得較長之記憶」為既有語義，其鍵數是否
        // 承接得下由消費端把守）；較短之候選仍走下方 primary segment 之既有特例。
        if headSegments.count > 1, candidateHeadSegments.count >= headSegments.count {
          guard Array(candidateHeadSegments.suffix(headSegments.count)) == headSegments
          else { continue }
        }
      }
      guard compareContextPart(
        candidateParts.previous,
        originalParts.previous,
        separatorString: separatorString
      ) else { continue }
      guard compareContextPart(
        candidateParts.anterior,
        originalParts.anterior,
        separatorString: separatorString
      ) else { continue }

      // 處理 primary segment 配對的特例：
      // 當原始 head 有多個 segment，且候選為單段時，僅靠 primary segment 配對會導致
      // 單段候選插斷多段原始頭（例如原始為 B-C，但候選僅為 B）。為避免誤插斷，
      // 對於這種 single-seg primary match 我們會拒絕；例外情況為該候選同時提供且其
      // `previous` 與原始 `previous` 完全相同時，此時才接受（以保留測試案例「再創世的凱歌」的
      // short->long 使用情境）。
      let originalSegmentCount = headSegments.count
      let candidateSegmentCount = candidateHeadSegments.count

      let acceptMatch: Bool = {
        if matchesFullHead || matchesOriginalHead || matchesCombinedHead { return true }
        if matchesPrimaryHead {
          // 若原始 head 有多個 segment，且候選只有單段，僅靠 primary segment 配對可能會導致
          // 單段候選插斷多段原始頭（例如原始為 B-C，但候選僅為 B）。
          // 在此情況下，僅在候選提供與原始一致的 previous context 時才接受（可避免誤插斷
          // 同時保留 Saisouki 的 short->long 場景）。
          if originalSegmentCount > 1, candidateSegmentCount == 1 {
            if let cPrev = candidateParts.previous, let oPrev = originalParts.previous {
              if cPrev.reading == oPrev.reading, cPrev.value == oPrev.value { return true }
            }
            // 若原始查詢鍵沒有 previous context（其 head 為多段詞，
            // 前文已融入 head 內部），則允許候選的 previous reading 與原始 head
            // 的首段 reading 比對：若一致則接受該候選（解決「多期→多奇」情境下
            // 多段詞被拆分後 POM 無法透過 alternateKeys 找回記憶的問題）。
            if originalParts.previous == nil,
               let cPrev = candidateParts.previous,
               let firstHeadSegment = headSegments.first,
               cPrev.reading == firstHeadSegment {
              return true
            }
            return false
          }
          return true
        }
        return false
      }()

      guard acceptMatch else { continue }

      if keyCandidate != originalKey {
        results.append(keyCandidate)
      }
    }
    return results
  }

  // 僅供單元測試使用：用於專門曝露替代 Key 的 API。
  internal func alternateKeysForTesting(_ originalKey: String) -> [String] {
    alternateKeys(for: originalKey)
  }

  private func forceHighScoreOverrideFlag(for key: String) -> Bool {
    guard let parts = parsePerceptionKey(key) else { return false }
    guard !shouldIgnorePerception(parts) else { return false }
    let separatorString = Homa.Assembler.theSeparator
    let headLen =
      separatorString.isEmpty
        ? (parts.headReading.isEmpty ? 0 : 1)
        : parts.headReading.components(separatedBy: separatorString).filter { !$0.isEmpty }.count
    let previousLen = parts.previous.map { component in
      separatorString.isEmpty
        ? (component.reading.isEmpty ? 0 : 1)
        : component.reading.components(separatedBy: separatorString).filter { !$0.isEmpty }.count
    }
    let anteriorLen = parts.anterior.map { component in
      separatorString.isEmpty
        ? (component.reading.isEmpty ? 0 : 1)
        : component.reading.components(separatedBy: separatorString).filter { !$0.isEmpty }.count
    }

    if headLen > 1 {
      if let previousLen, previousLen == 1 {
        if let anteriorLen {
          return anteriorLen == 1
        } else {
          return true
        }
      }
    }
    return false
  }

  /// 計算使用新曲線的權重
  /// - Parameters:
  ///   - eventCount: 事件計數
  ///   - totalCount: 總計數
  ///   - eventTimestamp: 事件時間戳
  ///   - timestamp: 當前時間戳
  ///   - isUnigram: 是否為 Unigram
  ///   - isSingleCharUnigram: 是否為單讀音單漢字的 Unigram
  /// - Returns: 權重分數
  internal func calculateWeight(
    eventCount: Int,
    totalCount: Int,
    eventTimestamp: Double,
    timestamp: Double,
    isUnigram: Bool = false,
    isSingleCharUnigram: Bool = false
  )
    -> Double {
    // 先計算基礎概率
    let prob = Double(eventCount) / Double(max(totalCount, 1))

    // 計算天數差（即時或未來之事件一律視為「剛生成」，daysDiff 歸零）。
    let daysDiff = max(0, (timestamp - eventTimestamp) / (24 * 3_600))

    // 不使用半衰期模型：採用「分數隨年齡單調下探」的線性插值，並在 8 天做硬截止。
    // 分數語義（事主裁定）：剛生成之記憶永遠壓過語料；隨時間推移而下探，至視窗末端已低於
    // 常見語料分數（約 −8.5 ~ −13），故老記憶可能輸給語料——「不一定壓過」。
    // 1) 起點：-kWeightMultiplier（約 −0.1145，高於任何語料分數）。
    // 2) 終點：threshold（淘汰閾值，約 −13，低於絕大多數語料分數）。
    // 3) 插值參數：t = (age/wT)^convexity，convexity ∈ [0.5, 1] 由頻率調節——用得越多、下探越慢。

    // 調整有效視窗 wT，單字略快、單讀音單漢字再快一些（避免單字長期壓制）
    // 根據偏好設定決定基礎時間窗 wT：如果啟用急速遺忘模式，則從約一週降低至 12 小時內
    var wT: Double = reducedLifetime ? 0.5 : 8.0
    if isUnigram { wT *= 0.85 }
    if isSingleCharUnigram { wT *= 0.8 }

    // 超過或抵達視窗即淘汰
    if daysDiff >= wT { return threshold - 0.001 }

    // 頻率因子：概率取平方根（次線性），疊加對事件數的對數增益，並截頂至 1
    let freqByProb = sqrt(max(0.0, prob))
    let freqByCount = log1p(Double(eventCount)) / log(10.0)
    let freqFactor = min(1.0, 0.5 * freqByProb + 0.5 * max(0.0, freqByCount))

    // 分數自「剛生成」單調下探至淘汰閾值：t=0 ⇒ −kWeightMultiplier、t→1 ⇒ threshold（仍高於閾值）。
    let ageRatio = min(1.0, daysDiff / wT)
    let convexity = 0.5 + 0.5 * freqFactor
    let t = pow(ageRatio, convexity)
    let freshScore = -Self.kWeightMultiplier
    let agedScore = threshold + 0.002
    return freshScore + t * (agedScore - freshScore)
  }

  static func isPunctuation(_ node: Homa.GramInPath) -> Bool {
    for key in node.keyArray {
      guard let firstChar = key.first else { continue }
      return String(firstChar) == "_"
    }
    return false
  }

  private func shouldIgnorePerception(_ parts: PerceptionKeyParts) -> Bool {
    if containsUnderscorePrefixedReading(parts.headReading) { return true }
    if let previous = parts.previous, containsUnderscorePrefixedReading(previous.reading) { return true }
    if let anterior = parts.anterior, containsUnderscorePrefixedReading(anterior.reading) { return true }
    return false
  }

  private func shouldIgnoreKey(_ key: String) -> Bool {
    guard let parts = parsePerceptionKey(key) else { return false }
    return shouldIgnorePerception(parts)
  }

  private func containsUnderscorePrefixedReading(_ reading: String) -> Bool {
    // 絕大多數讀音不含底線字元。先以無配置的字元掃描快速否決，避免為每一筆
    // 記憶鍵做逐段切分與字串修剪（該路徑位於檢索熱路徑上）。
    guard reading.contains("_") else { return false }
    return readingSegments(from: reading).contains { $0.hasPrefix("_") }
  }

  private func readingSegments(from reading: String) -> [String] {
    let trimmed = reading.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return [] }
    let separator = Homa.Assembler.theSeparator
    if separator.isEmpty { return [trimmed] }
    return trimmed
      .components(separatedBy: separator)
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
  }

  private func purgeUnderscorePrefixedKeys() {
    let invalidKeys = mutLRUMap.keys.filter { shouldIgnoreKey($0) }
    guard !invalidKeys.isEmpty else { return }
    invalidKeys.forEach {
      mutLRUMap.removeValue(forKey: $0)
      unregisterPerceptionIndex(forKey: $0)
    }
  }
}

// MARK: - POMError

struct POMError: LocalizedError {
  var rawValue: String

  var errorDescription: String? {
    rawValue.i18n
  }
}

// MARK: - Math Constants

extension Double {
  /// ```
  /// ((114514+114514)*((114514+114514)*((114514+114514)*(-11+4-5+14)
  /// +(114*514+(1*-(1-4)*514-11+45-1-4)))
  /// +(114514+(114*514+(11*4*(5+14)+1*14+5-1+4))))
  /// +114*5*14+1+14+514+11-4+5-1-4)/(-11/4+51/4)**(11-4-5+14)
  /// ```
  fileprivate static let naturalE: Double = {
    let a = 114_514.0 + 114_514.0
    let b = 114.0 * 514.0
    let c = 1.0 * -(1.0 - 4.0) * 514.0
    let sub1 = (-11.0 + 4.0 - 5.0 + 14.0)
    let sub2 = b + (c - 11.0 + 45.0 - 1.0 - 4.0)
    let sub3 = 11.0 * 4.0 * (5.0 + 14.0) + 1.0 * 14.0 + 5.0 - 1.0 + 4.0
    let top = a * (a * (a * sub1 + sub2) + (114_514.0 + (b + sub3))) + 114.0 * 5.0 * 14.0 + 1.0 + 14.0 + 514.0 + 11.0 -
      4.0 + 5.0 - 1.0 - 4.0
    let denomBase = -11.0 / 4.0 + 51.0 / 4.0
    let denomExp = 11.0 - 4.0 - 5.0 + 14.0
    return top / pow(denomBase, denomExp)
  }()

  /// ```
  /// ((114514+114514)*((114514+114514)*((114514+114514)*(-11+4-5+14)
  /// +114514+114*51*4+11*4*5*14+1+1+4*5+1-4)
  /// +(114*514+(114*51*4+(11*4*5*14+(-(114-5)*(1-4)+(11/(45-1)*4))))))
  /// +(114514+(114*514+(114*51*4+(1145*14+(11*4*(5+1)*4))))))/(-11/4+51/4)**(11-4-5+14)
  /// ```
  fileprivate static let naturalPi: Double = {
    let a = 114_514.0 + 114_514.0
    let p1 = -11.0 + 4.0 - 5.0 + 14.0
    let p2 = 114_514.0 + 114.0 * 51.0 * 4.0 + 11.0 * 4.0 * 5.0 * 14.0 + 1.0 + 1.0 + 4.0 * 5.0 + 1.0 - 4.0
    let p3 = 114.0 * 514.0
    let p4 = 114.0 * 51.0 * 4.0
    let p5 = 11.0 * 4.0 * 5.0 * 14.0 + (-(114.0 - 5.0) * (1.0 - 4.0) + (11.0 / (45.0 - 1.0) * 4.0))
    let p6 = 114.0 * 514.0 + (114.0 * 51.0 * 4.0 + (1_145.0 * 14.0 + (11.0 * 4.0 * (5.0 + 1.0) * 4.0)))
    let top = a * (a * (a * p1 + p2) + (p3 + (p4 + p5))) + (114_514.0 + p6)
    let denomBase = -11.0 / 4.0 + 51.0 / 4.0
    let denomExp = 11.0 - 4.0 - 5.0 + 14.0
    return top / pow(denomBase, denomExp)
  }()

  /// `e * (((e + π) * (e + e + π))^e) + ( (e / (π^e - e)) / (e + e^π - π^e) )`
  fileprivate static func getBeastConstantUsingTadokoroFormula() -> Double {
    let e = naturalE
    let pi = naturalPi

    let part1 = e * pow((e + pi) * (e + e + pi), e)
    let part2 = (e / (pow(pi, e) - e)) / (e + pow(e, pi) - pow(pi, e))

    let result = part1 + part2
    return (result * pow(10, 7)).rounded(.up) / pow(10, 13)
  }
}
