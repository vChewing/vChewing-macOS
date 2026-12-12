// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import Homa
import Shared
import SwiftExtension
import TrieKit

// MARK: - VanguardTrie.Trie.EntryType

extension VanguardTrie.Trie.EntryType {
  fileprivate var defaultScore: Double {
    switch self {
    case .zhuyinwen: return -1
    case .cns: return -11
    case .symbolPhrases: return -13
    case .letterPunctuations: return -10
    default: return -9.9
    }
  }
}

// MARK: - Core Lexicon Lifecycle

extension LXAssembly.LXFacade {
  public enum FactoryCoreLookupStrategy {
    /// Route through the normal factory lookup path, respecting current config switches
    /// such as `partialMatchEnabled`.
    case configuredLookup
    /// Return only longer complete-key matches. This is independent from partial match.
    case strictSuperset
  }

  /// 連接內建（同捆）原廠核心辭典（主實例）。
  ///
  /// 主實例在行程內只需載入一次：偏好異動時**不得**走這條路重載它。切換「副廠核心辭典」
  /// 一律改走 ``connectAftermarketCoreLexicon(textMapPath:validateValues:config:completionHandler:)``
  /// 或 ``disconnectAftermarketCoreLexicon()``。
  /// - Parameters:
  ///   - textMapPath: 內建原廠核心辭典之路徑。
  ///   - validateValues: 是否逐行驗證 VALUES。受簽章保護之同捆資產可傳 `false`。
  ///   - config: 載入方式之設定；目前只讀 `coreLexiconMMAPEnabled`，`nil` 即採預設（MMAP 開啟）。
  ///     `coreLexiconMMAPEnabled` 為 `false` 者，`.txtMap` 不以檔案映射讀入、
  ///     索引亦改住匿名記憶體（見 `VanguardTrie.MappedArena`）。
  ///   - completionHandler: 完成回呼。非同步路徑之回呼亦在主佇列上執行。
  public static func connectBundledCoreLexicon(
    textMapPath: String,
    validateValues: Bool = true,
    config: Config? = nil,
    completionHandler: (@Sendable (Bool) -> ())? = nil
  ) {
    guard let resolvedPath = resolveTextMapPath(from: textMapPath) else {
      vCLMLog("Bundled core lexicon path not found: \(textMapPath)")
      completionHandler?(false)
      return
    }
    let useFileBackedMapping = (config ?? Config()).coreLexiconMMAPEnabled
    if !useFileBackedMapping { vCLMLog("Core lexicon MMAP disabled: \(resolvedPath)") }

    if !asyncLoadingUserData {
      do {
        let textMapData = try readCoreLexiconData(
          at: resolvedPath,
          useFileBackedMapping: useFileBackedMapping
        )
        let newTrie = try VanguardTrie.TextMapTrie(
          data: textMapData,
          validateValues: validateValues,
          useFileBackedMapping: useFileBackedMapping
        )
        factoryTrie = newTrie
        vCLMLog("Bundled core lexicon loading complete: \(resolvedPath)")
        completionHandler?(true)
        return
      } catch {
        vCLMLog("Bundled core lexicon loading failed: \(error.localizedDescription)")
        factoryTrie = nil
        completionHandler?(false)
        return
      }
    } else {
      LXAssembly.fileHandleQueue.async {
        mainSync {
          do {
            let textMapData = try Self.readCoreLexiconData(
              at: resolvedPath,
              useFileBackedMapping: useFileBackedMapping
            )
            let newTrie = try VanguardTrie.TextMapTrie(
              data: textMapData,
              validateValues: validateValues,
              useFileBackedMapping: useFileBackedMapping
            )
            factoryTrie = newTrie
            vCLMLog("Bundled core lexicon async loading complete: \(resolvedPath)")
            completionHandler?(true)
          } catch {
            vCLMLog("Bundled core lexicon async loading failed: \(error.localizedDescription)")
            factoryTrie = nil
            completionHandler?(false)
          }
        }
      }
      return
    }
  }

  /// 連接副廠核心辭典（舊稱「外置原廠辭典」）。
  ///
  /// 本方法**只動**`FactoryDictionary.aftermarketTrie`，不觸碰內建主實例：故偏好開關之
  /// 往復只增減這一份辭典，內建者不重載。載入成功後凡副廠實例持有之 entry type 皆優先取用。
  /// - Parameters:
  ///   - textMapPath: 副廠核心辭典之路徑。
  ///   - validateValues: 是否逐行驗證 VALUES。外部檔案維持嚴格驗證。
  ///   - config: 載入方式之設定；語義同 ``connectBundledCoreLexicon(textMapPath:validateValues:config:completionHandler:)``。
  ///   - completionHandler: 完成回呼。非同步路徑之回呼亦在主佇列上執行。
  public static func connectAftermarketCoreLexicon(
    textMapPath: String,
    validateValues: Bool = true,
    config: Config? = nil,
    completionHandler: (@Sendable (Bool) -> ())? = nil
  ) {
    guard let resolvedPath = resolveTextMapPath(from: textMapPath) else {
      vCLMLog("Aftermarket core lexicon path not found: \(textMapPath)")
      completionHandler?(false)
      return
    }
    let useFileBackedMapping = (config ?? Config()).coreLexiconMMAPEnabled
    if !useFileBackedMapping { vCLMLog("Aftermarket core lexicon MMAP disabled: \(resolvedPath)") }

    if !asyncLoadingUserData {
      do {
        let textMapData = try readCoreLexiconData(
          at: resolvedPath,
          useFileBackedMapping: useFileBackedMapping
        )
        let newTrie = try VanguardTrie.TextMapTrie(
          data: textMapData,
          validateValues: validateValues,
          useFileBackedMapping: useFileBackedMapping
        )
        FactoryDictionary.shared.aftermarketTrie = newTrie
        vCLMLog("Aftermarket core lexicon loading complete: \(resolvedPath)")
        completionHandler?(true)
        return
      } catch {
        vCLMLog("Aftermarket core lexicon loading failed: \(error.localizedDescription)")
        FactoryDictionary.shared.aftermarketTrie = nil
        completionHandler?(false)
        return
      }
    } else {
      LXAssembly.fileHandleQueue.async {
        mainSync {
          do {
            let textMapData = try Self.readCoreLexiconData(
              at: resolvedPath,
              useFileBackedMapping: useFileBackedMapping
            )
            let newTrie = try VanguardTrie.TextMapTrie(
              data: textMapData,
              validateValues: validateValues,
              useFileBackedMapping: useFileBackedMapping
            )
            FactoryDictionary.shared.aftermarketTrie = newTrie
            vCLMLog("Aftermarket core lexicon async loading complete: \(resolvedPath)")
            completionHandler?(true)
          } catch {
            vCLMLog("Aftermarket core lexicon async loading failed: \(error.localizedDescription)")
            FactoryDictionary.shared.aftermarketTrie = nil
            completionHandler?(false)
          }
        }
      }
      return
    }
  }

  /// 依當前偏好求出核心辭典載入所需之設定。
  ///
  /// 載入係行程級之動作（寫入 `FactoryDictionary.shared`），任一 `LXFacade` 實例之 `config`
  /// 皆可能是另一份、亦可能尚未 `syncPrefs()`；故兩支連線 API 之呼叫端一律經此取用
  /// 「偏好 → `Config`」之單一出處，而不自行拼裝。
  public static func makeCoreLexiconConfig(
    from prefs: any PrefMgrProtocol = PrefMgr.sharedSansDidSetOps
  )
    -> Config {
    var config = Config()
    config.coreLexiconMMAPEnabled = prefs.coreLexiconMMAPEnabled
    return config
  }

  /// 斷開**本實例**所持之原廠核心辭典（兩份實例一併釋放）。
  public func disconnectFactoryDictionary() {
    factory.trie = nil
    factory.aftermarketTrie = nil
  }

  /// 斷開行程級共享之原廠核心辭典（兩份實例一併釋放）。
  public static func disconnectFactoryDictionary() {
    FactoryDictionary.shared.trie = nil
    FactoryDictionary.shared.aftermarketTrie = nil
  }

  /// 只釋放副廠核心辭典，內建主實例不動。
  public static func disconnectAftermarketCoreLexicon() {
    FactoryDictionary.shared.aftermarketTrie = nil
  }

  /// 驗證副廠核心辭典（外部 TextMap）檔案的 schema 正確性。
  /// 僅解析並校驗，不修改主實例之狀態。
  /// - Parameter path: TextMap 檔案路徑
  /// - Returns: (isValid: Bool, errorDescription: String?)
  public static func validateFactoryTextMapFile(at path: String) -> (isValid: Bool, errorDescription: String?) {
    let url = URL(fileURLWithPath: path)
    let data: Data
    do {
      data = try Data(contentsOf: url, options: [.mappedIfSafe])
    } catch {
      return (false, "Cannot read file: \(error.localizedDescription)")
    }
    guard let content = String(data: data, encoding: .utf8), !content.isEmpty else {
      return (false, "File is empty or not valid UTF-8.")
    }
    guard !content.contains("#PRAGMA:VANGUARD_REVLOOKUP_TSV") else {
      return (false, "External revlookup fixtures are no longer supported.")
    }
    do {
      _ = try VanguardTrie.TextMapTrie(data: data)
      return (true, nil)
    } catch {
      return (false, "TextMap schema validation failed: \(error.localizedDescription)")
    }
  }

  @discardableResult
  public static func connectToTestFactoryDictionary(
    textMapData: String
  )
    -> Bool {
    connectToTestFactoryDictionary(textMapData: textMapData, into: .shared)
  }

  /// 把測試用 TextMap 連上指定之辭典物件（P316）：各測試套房可注入專屬者以免互相干擾。
  @discardableResult
  public static func connectToTestFactoryDictionary(
    textMapData: String,
    into factory: FactoryDictionary
  )
    -> Bool {
    guard !textMapData.isEmpty else { return false }
    guard !textMapData.contains("#PRAGMA:VANGUARD_REVLOOKUP_TSV") else {
      vCLMLog("External revlookup fixtures are no longer supported.")
      return false
    }

    do {
      factory.trie = try VanguardTrie.TextMapTrie(data: Data(textMapData.utf8))
      factory.aftermarketTrie = nil
      return true
    } catch {
      vCLMLog("Factory TextMap test fixture loading failed: \(error.localizedDescription)")
      factory.trie = nil
      factory.aftermarketTrie = nil
      return false
    }
  }

  /// 把測試用 TextMap 連上**本實例**所持之辭典物件（P316）。
  @discardableResult
  public func connectToTestFactoryDictionary(textMapData: String) -> Bool {
    Self.connectToTestFactoryDictionary(textMapData: textMapData, into: factory)
  }

  /// 就地造一份已連上給定 TextMap 的辭典物件（測試用）。
  public static func makeTestFactoryDictionary(textMapData: String) -> FactoryDictionary {
    let result = FactoryDictionary()
    connectToTestFactoryDictionary(textMapData: textMapData, into: result)
    return result
  }

  /// 反查：副廠核心辭典查得之讀音在前，內建原廠核心辭典補其缺者；兩者皆無即 `nil`。
  ///
  /// 反查沒有 type 參數，故不走逐 table 取用，而是逐字合流（同一讀音只留一次）。
  public static func getFactoryReverseLookupData(with kanji: String) -> [String]? {
    let aftermarket = FactoryDictionary.shared.aftermarketTrie?.reverseLookup(for: kanji) ?? []
    let bundled = factoryTrie?.reverseLookup(for: kanji) ?? []
    var seen: Set<String> = []
    let merged = (aftermarket + bundled).filter { seen.insert($0).inserted }
    return merged.isEmpty ? nil : merged
  }

  func getHaninSymbolMenuUnigrams() -> [Homa.Gram] {
    guard let trie = factory.trie(for: .letterPunctuations) else { return [] }
    let nodes = trie.getNodes(
      keyArray: ["_punct_list"],
      filterType: .letterPunctuations,
      partiallyMatch: false,
      longerSegment: false
    )
    let entries = nodes.flatMap(\.entries)
    let factoryGrams = makeFactoryUnigrams(
      entries: entries,
      keyArray: ["_punct_list"],
      sourceKey: "_punct_list",
      entryType: .letterPunctuations,
      includeHalfWidthVariants: false
    )
    // P359：標點已移出原廠核心辭典；辭典無此鍵時由子模組供應。
    return factoryGrams.isEmpty
      ? lxFactoryPunctuation.baseUnigramsFor(keyArray: ["_punct_list"])
      : factoryGrams
  }

  public func factoryCoreUnigramsFor(
    key: String,
    keyArray: [String],
    strategy: FactoryCoreLookupStrategy = .configuredLookup,
    perKeyEntryLimit: Int? = nil
  )
    -> [Homa.Gram] {
    switch strategy {
    case .configuredLookup:
      return factoryUnigramsFor(
        key: key,
        keyArray: keyArray,
        entryType: isCHS ? .chs : .cht,
        perKeyEntryLimit: perKeyEntryLimit
      )
    case .strictSuperset:
      return factoryStrictSupersetUnigramsFor(
        subsetKey: key,
        subsetKeyArray: keyArray,
        entryType: isCHS ? .chs : .cht
      )
    }
  }

  @available(*, deprecated, message: "Use strategy: .strictSuperset or .configuredLookup instead of onlyFindSupersets.")
  public func factoryCoreUnigramsFor(
    key: String,
    keyArray: [String],
    onlyFindSupersets: Bool
  )
    -> [Homa.Gram] {
    factoryCoreUnigramsFor(
      key: key,
      keyArray: keyArray,
      strategy: onlyFindSupersets ? .strictSuperset : .configuredLookup
    )
  }

  /// - Parameter supplyLimit: 該型別之供給上限（每查詢）；nil＝不限。只供 CNS／GBEX 之補充
  ///   取用使用——其餘型別之呼叫端皆不傳，故語義不變。
  func factoryUnigramsFor(
    key: String,
    keyArray: [String],
    entryType: VanguardTrie.Trie.EntryType,
    supplyLimit: Int? = nil,
    perKeyEntryLimit: Int? = nil
  )
    -> [Homa.Gram] {
    if key == "_punct_list" { return [] }
    guard let trie = factory.trie(for: entryType) else { return [] }
    if let perKeyEntryLimit {
      return factoryChoppedUnigramsFor(
        keyArray: keyArray,
        entryType: entryType,
        partiallyMatch: config.partialMatchEnabled,
        perKeyEntryLimit: perKeyEntryLimit
      )
    }
    if config.partialMatchEnabled {
      return factoryPartiallyMatchedUnigramsFor(
        queryKeyArray: keyArray,
        entryType: entryType,
        trie: trie,
        supplyLimit: supplyLimit
      )
    }
    let nodes = trie.getNodes(
      keyArray: keyArray,
      filterType: entryType,
      partiallyMatch: false,
      longerSegment: false
    )
    let entries = nodes.flatMap(\.entries)
    return makeFactoryUnigrams(
      entries: entries,
      keyArray: keyArray,
      sourceKey: key,
      entryType: entryType,
      includeHalfWidthVariants: true,
      supplyLimit: supplyLimit
    )
  }

  func factoryStrictSupersetUnigramsFor(
    subsetKey: String,
    subsetKeyArray: [String],
    entryType: VanguardTrie.Trie.EntryType
  )
    -> [Homa.Gram] {
    if subsetKey == "_punct_list" { return [] }
    guard let trie = factory.trie(for: entryType) else { return [] }
    let nodes = trie.getNodes(
      keyArray: subsetKeyArray,
      filterType: entryType,
      partiallyMatch: false,
      longerSegment: true
    )

    return nodes.flatMap { node in
      let nodeKeyArray = node.readingKey.split(separator: "-").map(String.init)
      return makeFactoryUnigrams(
        entries: node.entries,
        keyArray: nodeKeyArray,
        sourceKey: node.readingKey,
        entryType: entryType,
        includeHalfWidthVariants: true
      )
    }
  }

  func factoryPartiallyMatchedUnigramsFor(
    queryKeyArray: [String],
    entryType: VanguardTrie.Trie.EntryType,
    trie: VanguardTrie.TextMapTrie,
    supplyLimit: Int? = nil
  )
    -> [Homa.Gram] {
    let queriedGrams = trie.queryGrams(
      queryKeyArray,
      filterType: entryType,
      partiallyMatch: true
    )
    return makeFactoryUnigrams(
      queriedGrams: queriedGrams,
      entryType: entryType,
      includeHalfWidthVariants: true,
      supplyLimit: supplyLimit
    )
  }

  func factoryChoppedUnigramsFor(
    keyArray: [String],
    entryType: VanguardTrie.Trie.EntryType,
    perKeyEntryLimit: Int? = nil
  )
    -> [Homa.Gram] {
    factoryChoppedUnigramsFor(
      keyArray: keyArray,
      entryType: entryType,
      partiallyMatch: config.partialMatchEnabled,
      perKeyEntryLimit: perKeyEntryLimit
    )
  }

  /// 「&」連讀查詢的原廠核心辭典版本，可指定逐位置前綴語義（與 `partialMatchEnabled` 偏好無關）。
  /// 供狂拼整詞簡拼查詢（R2-α）使用：簡拼整詞查詢恆為逐位置前綴比對。
  /// - Parameter supplyLimit: 該型別之供給上限（每查詢、跨各組合累計）；nil＝不限。
  ///   `keysChopped` 之一格含 N 個替代讀音時會展開為 N 次查詢，本上限**跨展開累計**，
  ///   故「上限 200」即整次查詢至多 200 筆，而非每組合 200 筆。取前者之因：copilot 窗之桶
  ///   可達 300 鍵，逐組合各 200 筆等於不設限。截取之次序為 trie 之組合序／值列序
  ///   （確定性，見下之排序說明），非分數序——分數序在截取之後才由本函式尾端決定。
  func factoryChoppedUnigramsFor(
    keyArray: [String],
    entryType: VanguardTrie.Trie.EntryType,
    partiallyMatch: Bool,
    supplyLimit: Int? = nil,
    perKeyEntryLimit: Int? = nil
  )
    -> [Homa.Gram] {
    guard let trie = factory.trie(for: entryType) else { return [] }
    let entryGroups = trie.getEntryGroups(
      keysChopped: keyArray,
      filterType: entryType,
      partiallyMatch: partiallyMatch,
      perKeyEntryLimit: perKeyEntryLimit
    )
    guard !entryGroups.isEmpty else { return [] }
    var remaining = supplyLimit ?? Int.max
    var grams: [Homa.Gram] = []
    for group in entryGroups where remaining > 0 {
      let groupGrams = makeFactoryUnigrams(
        entries: group.entries,
        keyArray: group.keyArray,
        sourceKey: group.keyArray.joined(separator: "-"),
        entryType: entryType,
        includeHalfWidthVariants: true,
        supplyLimit: remaining
      )
      grams += groupGrams
      remaining -= groupGrams.count
    }
    // 詞值去重、保留最高機率者（狂拼 copilot 窗候選排序修正）：
    // 同一個詞值可能以「無調墊底」與「聲調專屬」兩種讀音鍵同時存在
    // （如「我」ㄨㄛ 與 ㄨㄛˇ），trie 鍵序使無調低權重條目先插入，
    // 下游既有的「先插入者勝」去重（consolidate）會把高權重的聲調條目丟掉——
    // 桶查詢（multipleKeys，狂拼注拼槽展開）中「我」便以墊底權重下沉、
    // 排在「喔」等低權重單字之後。此處以「最高機率者勝出」去重，
    // 使「我」以真實權重（ㄨㄛˇ）浮出於候選前列。
    // 呼叫端最終仍會依機率排序（unigramsFor 的 sort），此處迭代順序不影響結果。
    // 去重身分含前驗詞鏈（Phase 324）：同一詞值在前文不同時是不同的統計條目。
    var bestByValue: [String: Homa.Gram] = [:]
    bestByValue.reserveCapacity(grams.count)
    for gram in grams {
      guard !gram.current.isEmpty else { continue }
      let identity = "\(gram.current)\u{1}\(gram.previous ?? "")\u{1}\(gram.anterior ?? "")"
      if let existing = bestByValue[identity] {
        if gram.probability > existing.probability {
          bestByValue[identity] = gram
        }
      } else {
        bestByValue[identity] = gram
      }
    }
    // 以確定序回傳：Dictionary 之迭代序跨行程不保證（Hasher 逐行程加鹽），而
    // `abbreviatedWordCandidates` 係「先按詞值去重、後排序」——次序一旦不確定，同一份資料
    // 在兩次啟動之間就會給出不同的名次。按「機率降冪、同分按身分升冪」收斂之後：
    // ① 輸出可重現；② 先到先得之去重恰好吃到最高分者（與上方「保留最高機率者」同義）。
    return bestByValue.values.sorted { lhs, rhs in
      if lhs.probability != rhs.probability { return lhs.probability > rhs.probability }
      if lhs.current != rhs.current { return lhs.current < rhs.current }
      if (lhs.previous ?? "") != (rhs.previous ?? "") {
        return (lhs.previous ?? "") < (rhs.previous ?? "")
      }
      return (lhs.anterior ?? "") < (rhs.anterior ?? "")
    }
  }

  func factoryChoppedCoreUnigramsFor(
    keyArray: [String],
    strategy: LXAssembly.LXFacade.FactoryCoreLookupStrategy,
    perKeyEntryLimit: Int? = nil
  )
    -> [Homa.Gram] {
    let entryType: VanguardTrie.Trie.EntryType = isCHS ? .chs : .cht
    switch strategy {
    case .configuredLookup:
      return factoryChoppedUnigramsFor(
        keyArray: keyArray,
        entryType: entryType,
        perKeyEntryLimit: perKeyEntryLimit
      )
    case .strictSuperset:
      guard let trie = factory.trie(for: entryType) else { return [] }
      let entryGroups = trie.getEntryGroups(
        keysChopped: keyArray,
        filterType: entryType,
        partiallyMatch: false,
        perKeyEntryLimit: perKeyEntryLimit
      )
      return entryGroups.flatMap { group in
        guard group.keyArray.count > keyArray.count else { return [] as [Homa.Gram] }
        return makeFactoryUnigrams(
          entries: group.entries,
          keyArray: group.keyArray,
          sourceKey: group.keyArray.joined(separator: "-"),
          entryType: entryType,
          includeHalfWidthVariants: true
        )
      }
    }
  }

  /// CNS+GBEX 模式的補充單元圖（一般查詢路徑）：CNS 開關開啟時同時補給 CNS 與 GBEX。
  /// 排序規則：GBEX 資料放在 CNS 資料之後；簡體中文模式例外，GBEX 優先於 CNS。
  /// 因為最終 consolidate 以「先插入者勝」去重且保持插入順序，此處的排列次序即為同權重
  /// （CNS／GBEX 基礎權重皆為 -11）下的候選次序。
  /// - Parameter supplyLimit: 每來源之供給上限（CNS、GBEX 各計）；nil＝不限。
  func supplementalCNSAndGBEXUnigramsFor(
    key: String,
    keyArray: [String],
    supplyLimit: Int? = nil
  )
    -> [Homa.Gram] {
    let cnsGrams = factoryUnigramsFor(
      key: key, keyArray: keyArray, entryType: .cns, supplyLimit: supplyLimit
    )
    let gbexGrams = factoryUnigramsFor(
      key: key, keyArray: keyArray, entryType: .gbex, supplyLimit: supplyLimit
    )
    return isCHS ? gbexGrams + cnsGrams : cnsGrams + gbexGrams
  }

  /// CNS+GBEX 模式的補充單元圖（「&」連讀／chopped 查詢路徑），排序規則同上。
  /// - Parameter supplyLimit: 每來源之供給上限（CNS、GBEX 各計、跨展開累計）；nil＝不限。
  func supplementalChoppedCNSAndGBEXUnigramsFor(
    keyArray: [String],
    supplyLimit: Int? = nil
  )
    -> [Homa.Gram] {
    let cnsGrams = factoryChoppedUnigramsFor(
      keyArray: keyArray, entryType: .cns, partiallyMatch: config.partialMatchEnabled,
      supplyLimit: supplyLimit
    )
    let gbexGrams = factoryChoppedUnigramsFor(
      keyArray: keyArray, entryType: .gbex, partiallyMatch: config.partialMatchEnabled,
      supplyLimit: supplyLimit
    )
    return isCHS ? gbexGrams + cnsGrams : cnsGrams + gbexGrams
  }

  internal func factoryCNSFilterThreadFor(key: String) -> String? {
    if key == "_punct_list" { return nil }
    guard let trie = factory.trie(for: .cns) else { return nil }
    let nodes = trie.getNodes(
      keyArray: [key],
      filterType: .cns,
      partiallyMatch: false,
      longerSegment: false
    )
    let result = nodes.flatMap(\.entries)
      .filter { $0.typeID == .cns }
      .map(\.value)
    return result.isEmpty ? nil : result.joined(separator: "\t")
  }

  func hasFactoryCoreUnigramsFor(keyArray: [String]) -> Bool {
    let entryType: VanguardTrie.Trie.EntryType = isCHS ? .chs : .cht
    guard let trie = factory.trie(for: entryType) else { return false }
    if config.partialMatchEnabled {
      return trie.hasGrams(
        keyArray,
        filterType: entryType,
        partiallyMatch: true
      )
    }
    let nodes = trie.getNodes(
      keyArray: keyArray,
      filterType: entryType,
      partiallyMatch: false,
      longerSegment: false
    )
    return nodes.flatMap(\.entries).contains(where: { $0.typeID == entryType })
  }

  /// 輕量版 factoryUnigramsFor：僅檢查 trie 層級是否存在，不建構 Gram 陣列。
  func hasFactoryUnigramsFor(keyArray: [String], entryType: VanguardTrie.Trie.EntryType) -> Bool {
    guard let trie = factory.trie(for: entryType) else { return false }
    return trie.hasGrams(keyArray, filterType: entryType, partiallyMatch: config.partialMatchEnabled)
  }

  /// 輕量版 factoryChoppedUnigramsFor：僅檢查 trie 層級是否存在，不建構 Gram 陣列。
  func hasFactoryChoppedUnigramsFor(keyArray: [String], entryType: VanguardTrie.Trie.EntryType) -> Bool {
    guard let trie = factory.trie(for: entryType) else { return false }
    return trie.hasGrams(keyArray, filterType: entryType, partiallyMatch: config.partialMatchEnabled)
  }

  func checkCNSConformation(for unigram: Homa.Gram, keyArray: [String]) -> Bool {
    guard unigram.current.count == keyArray.count else { return true }
    let chars = unigram.current.map(\.description)
    for (index, key) in keyArray.enumerated() {
      guard !key.hasPrefix("_") else { continue }
      guard let matchedResult = factoryCNSFilterThreadFor(key: key) else { continue }
      guard matchedResult.contains(chars[index]) else { return false }
    }
    return true
  }

  /// 「原廠核心辭典僅傳回符合全字庫讀音者」之單一出口（單鍵路徑與替代讀音路徑共用）。
  ///
  /// 判準一律取**該元圖自身之讀音**（`unigram.keyArray`）——這既是
  /// `kFilterNonCNSReadingsForCHTInput` 之語義，也令兩條查詢路徑共用同一規則。舊制之替代讀音
  /// 路徑係以「查詢之任一展開變體符合即放行」判之，遂令桶查詢幾乎不可能 demote；且該式須先
  /// 展開笛卡爾積，超預算時整段過濾被靜默略過。改以自身讀音之後，兩者一併收口。
  /// - Parameter unigram: 待判之元圖。
  /// - Returns: 合規者原樣回傳；不合規之**單音節**元圖 demote 至 −9.5、**多讀音詞組**剔除（nil）。
  ///   單音節取 demote 而非剔除係既有之 UX 裁定：否則「播」（CNS 僅收 ㄅㄛˋ）一類常用字會在
  ///   ㄅㄛ 讀音下整批消失。
  func cnsReadingFiltered(_ unigram: Homa.Gram) -> Homa.Gram? {
    guard !checkCNSConformation(for: unigram, keyArray: unigram.keyArray) else { return unigram }
    guard unigram.keyArray.count == 1 else { return nil }
    return .init(keyArray: unigram.keyArray, value: unigram.current, score: -9.5)
  }

  /// Automatically generated half-width punctuation aliases should stay selectable,
  /// but must rank behind the lexicon's canonical full-width entry.
  private static let generatedHalfWidthPunctuationPenalty = 0.0001

  /// TextMap build output normalizes raw kana weights, so suppression must key off
  /// the entry value's script rather than a hard-coded probability bucket.
  private static func isKanaSyllableValue(_ value: String) -> Bool {
    guard !value.isEmpty else { return false }
    return value.unicodeScalars.allSatisfy { scalar in
      switch scalar.value {
      case 0x3031 ... 0x3035, // 假名迭代符號 (Kana Iteration Marks: ゝゞヽヾ〵)
           0x3040 ... 0x309F, // 平假名 (Hiragana)
           0x30A0 ... 0x30FF, // 片假名 (Katakana)
           0x31F0 ... 0x31FF, // 片假名拼音擴展 (Katakana Phonetic Extensions)
           0xFF66 ... 0xFF9F, // 半形片假名 (Half-width Katakana)
           0x1AFF0 ... 0x1AFFF, // 假名擴展-B (Kana Extended-B, 含閩南語假名等)
           0x1B000 ... 0x1B16F: // 假名補充 & 擴展-A (Hentaigana / Historic)
        return true
      default:
        return false
      }
    }
  }

  /// - Parameter supplyLimit: 本次取用之上限（nil＝不限）；只計主條目、不含半形變體之補列。
  private func makeFactoryUnigrams(
    entries: [VanguardTrie.Trie.Entry],
    keyArray: [String],
    sourceKey: String,
    entryType: VanguardTrie.Trie.EntryType,
    includeHalfWidthVariants: Bool,
    supplyLimit: Int? = nil
  )
    -> [Homa.Gram] {
    let limit = supplyLimit ?? Int.max
    var grams: [Homa.Gram] = []
    var extraHalfWidthGrams: [Homa.Gram] = []
    for entry in entries where entry.typeID == entryType {
      guard grams.count < limit else { break }
      if entryType == .nonKanji,
         config.suppressFactoryUnigramsOfKanaSyllables,
         Self.isKanaSyllableValue(entry.value) {
        continue
      }
      // 當前打字方式所屬那一側之狂打啟用時，抑制來自原廠核心辭典（TextMapTrie）的注音文資料。
      if entryType == .zhuyinwen, config.shouldSuppressFactoryZhuyinwenData {
        continue
      }

      var score = entry.probability
      if score > 0 {
        score *= -1
      }

      // Phase 324：TextMap 的型別 C 條目可帶前驗詞鏈；此處必須原樣帶進 Homa.Gram，
      // 否則 bigram／trigram 會在建構候選節點時被壓成普通 unigram。
      grams.append(.init(
        keyArray: keyArray,
        value: entry.value,
        score: score,
        previous: entry.previous,
        anterior: entry.anterior
      ))

      guard includeHalfWidthVariants, sourceKey.contains("_punct") else { continue }
      let halfWidthValue = entry.value.applyingTransformFW2HW(reverse: false)
      if halfWidthValue != entry.value {
        extraHalfWidthGrams.append(
          .init(
            keyArray: keyArray,
            value: halfWidthValue,
            score: score - Self.generatedHalfWidthPunctuationPenalty
          )
        )
      }
    }

    grams.append(contentsOf: extraHalfWidthGrams)
    return grams
  }

  private func makeFactoryUnigrams(
    queriedGrams: [VanguardTrie.TrieGram],
    entryType: VanguardTrie.Trie.EntryType,
    includeHalfWidthVariants: Bool,
    supplyLimit: Int? = nil
  )
    -> [Homa.Gram] {
    let limit = supplyLimit ?? Int.max
    var grams: [Homa.Gram] = []
    var extraHalfWidthGrams: [Homa.Gram] = []
    for queriedGram in queriedGrams {
      guard grams.count < limit else { break }
      if entryType == .nonKanji,
         config.suppressFactoryUnigramsOfKanaSyllables,
         Self.isKanaSyllableValue(queriedGram.value) {
        continue
      }
      // 當前打字方式所屬那一側之狂打啟用時，抑制來自原廠核心辭典（TextMapTrie）的注音文資料。
      if entryType == .zhuyinwen, config.shouldSuppressFactoryZhuyinwenData {
        continue
      }

      var score = queriedGram.probability
      if score > 0 {
        score *= -1
      }

      // 攜帶 trie 的 previous／anterior 欄（雙元／三元圖資料）；無資料時維持 nil、行為零變更。
      grams.append(.init(
        keyArray: queriedGram.keyArray,
        value: queriedGram.value,
        score: score,
        previous: queriedGram.previous,
        anterior: queriedGram.anterior
      ))

      let sourceKey = queriedGram.keyArray.joined(separator: "-")
      guard includeHalfWidthVariants, sourceKey.contains("_punct") else { continue }
      let halfWidthValue = queriedGram.value.applyingTransformFW2HW(reverse: false)
      if halfWidthValue != queriedGram.value {
        extraHalfWidthGrams.append(
          .init(
            keyArray: queriedGram.keyArray,
            value: halfWidthValue,
            score: score - Self.generatedHalfWidthPunctuationPenalty
          )
        )
      }
    }

    grams.append(contentsOf: extraHalfWidthGrams)
    return grams
  }

  /// 讀入核心辭典 `.txtMap` 之內容。
  ///
  /// `useFileBackedMapping` 為假者以普通讀取取回（整份落於堆）；為真者以 `.mappedIfSafe`
  /// 讓系統按需映射——後者不計 footprint，卻會令載入走檔案頁。
  private static func readCoreLexiconData(
    at path: String,
    useFileBackedMapping: Bool
  )
    throws -> Data {
    let url = URL(fileURLWithPath: path)
    guard useFileBackedMapping else { return try Data(contentsOf: url) }
    return try Data(contentsOf: url, options: [.mappedIfSafe])
  }

  private static func resolveTextMapPath(from incomingPath: String) -> String? {
    let manager = FileManager.default
    let incomingURL = URL(fileURLWithPath: incomingPath)

    if incomingURL.pathExtension == "txtMap", manager.isReadableFile(atPath: incomingURL.path) {
      return incomingURL.path
    }

    let sameStem = incomingURL.deletingPathExtension().appendingPathExtension("txtMap")
    if manager.isReadableFile(atPath: sameStem.path) {
      return sameStem.path
    }

    let fixedName = incomingURL.deletingLastPathComponent()
      .appendingPathComponent("VanguardFactoryDict4Typing")
      .appendingPathExtension("txtMap")
    if manager.isReadableFile(atPath: fixedName.path) {
      return fixedName.path
    }

    return nil
  }
}
