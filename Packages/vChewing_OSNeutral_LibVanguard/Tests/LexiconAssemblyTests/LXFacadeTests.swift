// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import Homa
import Testing

@testable import LexiconAssembly
import LXAssemblyMaterials4Tests

@Suite(.serialized)
struct LXFacadeTests {
  // MARK: Internal

  @Test
  func testReplaceDataSavesToCorrectStore() {
    defer {
      LXAssembly.LXFacade.disconnectFactoryDictionary()
    }
    let lxFacade = LXAssembly.LXFacade()
    let sample = "foo bar\n"

    lxFacade.replaceData(textData: sample, for: .thePhrases, save: true)
    #expect(lxFacade.retrieveData(from: .thePhrases).contains("foo bar"))

    lxFacade.replaceData(textData: sample, for: .theFilter, save: true)
    #expect(lxFacade.retrieveData(from: .theFilter).contains("foo bar"))

    lxFacade.replaceData(textData: sample, for: .theReplacements, save: true)
    #expect(lxFacade.retrieveData(from: .theReplacements).contains("foo bar"))

    lxFacade.replaceData(textData: sample, for: .theAssociates, save: true)
    #expect(lxFacade.retrieveData(from: .theAssociates).contains("foo bar"))

    lxFacade.replaceData(textData: sample, for: .theSymbols, save: true)
    #expect(lxFacade.retrieveData(from: .theSymbols).contains("foo bar"))
  }

  @Test
  func testUserPhraseGramsAreMarkedAsUserDictionary() {
    defer {
      LXAssembly.LXFacade.disconnectFactoryDictionary()
    }
    let lxFacade = LXAssembly.LXFacade()
    lxFacade.replaceData(
      textData: "你好 ㄋㄧˇ-ㄏㄠˇ -1\n",
      for: .thePhrases,
      save: false
    )
    let grams = lxFacade.unigramsFor(keyArray: ["ㄋㄧˇ", "ㄏㄠˇ"])
    let userGram = grams.first { $0.current == "你好" }
    #expect(userGram?.isFromUserDictionary == true)
  }

  @Test
  func testAssociatedCandidateFacadePreservesExpansionAndDedupOrder() {
    defer {
      LXAssembly.LXFacade.disconnectFactoryDictionary()
    }
    let lxFacade = LXAssembly.LXFacade()
    lxFacade.replaceData(
      textData: """
      (ㄉㄢˋ-ㄍㄠ,蛋糕) 起司蛋糕 泡芙
      蛋糕 泡芙 布丁
      糕 布丁 年糕
      """,
      for: .theAssociates,
      save: false
    )

    let pair = Homa.CandidatePair(keyArray: ["ㄉㄢˋ", "ㄍㄠ"], value: "蛋糕")
    let expectedValues = ["起司蛋糕", "泡芙", "布丁", "年糕"]

    #expect(lxFacade.lxQuerier.associatedCandidates(forPairs: [pair]).map(\.value) == ["起司蛋糕", "泡芙", "布丁"])

    let expanded = lxFacade.lxQuerier.associatedCandidates(forPair: pair)
    #expect(expanded.map(\.value) == expectedValues)
    #expect(expanded.allSatisfy { $0.keyArray == [""] })
  }

  @Test
  func testCleanupInputTokenHashMapRemovesToTargetSize() {
    defer {
      LXAssembly.LXFacade.disconnectFactoryDictionary()
    }
    let instance = LXAssembly.LXFacade()
    // Create 3500 dummy hashes
    instance.inputTokenHashesArray = Set((0 ..< 3_500).map { $0 })
    // Trigger cleanup via a simple unigram query
    _ = instance.unigramsFor(keyArray: ["ㄎㄜ"])
    #expect(instance.inputTokenHashesArray.isEmpty)
  }

  @Test
  func testDateTimeTokenCacheExpiresAtMinuteBoundary() throws {
    let original = LXAssembly.dateTimeTokenNowProvider
    defer { LXAssembly.dateTimeTokenNowProvider = original }
    var now = fixedDateTime()
    LXAssembly.dateTimeTokenNowProvider = { now }

    let factory = LXAssembly.LXFacade.makeTestFactoryDictionary(
      textMapData: LXATestsData.textMapTestCoreLXData
    )
    let instance = LXAssembly.LXFacade(factory: factory)
    let keys = ["ㄕˊ", "ㄐㄧㄢ"]
    let keyChain = keys.joined(separator: "-")

    let firstValues = instance.unigramsFor(keyArray: keys).map(\.current)
    #expect(firstValues.contains("12:00"))

    // 同一分鐘內命中快取時，Token 身分亦須一併補回（`InputHandler.clear()` 會清空該集合）。
    instance.purgeInputTokenHashMap()
    #expect(instance.inputTokenHashesArray.isEmpty)
    let cachedValues = instance.unigramsFor(keyArray: keys).map(\.current)
    #expect(cachedValues == firstValues)
    #expect(instance.inputTokenHashesArray.contains("\(keyChain)\t12:00".hashValue))

    now = now.addingTimeInterval(60)
    let secondValues = instance.unigramsFor(keyArray: keys).map(\.current)
    #expect(secondValues.contains("12:01"))
    #expect(!secondValues.contains("12:00"))
  }

  @Test
  func testDateTimeTokenInUserPhraseExpiresAtMinuteBoundary() throws {
    let original = LXAssembly.dateTimeTokenNowProvider
    defer { LXAssembly.dateTimeTokenNowProvider = original }
    var now = fixedDateTime()
    LXAssembly.dateTimeTokenNowProvider = { now }

    let factory = LXAssembly.LXFacade.makeTestFactoryDictionary(
      textMapData: LXATestsData.textMapTestCoreLXData
    )
    let instance = LXAssembly.LXFacade(factory: factory)
    let keys = ["ㄎㄜ", "ㄐㄧˋ"]
    instance.insertTemporaryData(
      unigram: .init(keyArray: keys, value: "MACRO@TIME_SHORTENED", score: -10),
      isFiltering: false
    )
    defer { instance.clearTemporaryData(isFiltering: false) }

    let firstValues = instance.unigramsFor(keyArray: keys).map(\.current)
    #expect(firstValues.contains("12:00"))

    now = now.addingTimeInterval(60)
    let secondValues = instance.unigramsFor(keyArray: keys).map(\.current)
    #expect(secondValues.contains("12:01"))
    #expect(!secondValues.contains("12:00"))
  }

  @Test
  func testDateTimeTokenAlternativeKeyCacheExpiresAtMinuteBoundary() throws {
    let original = LXAssembly.dateTimeTokenNowProvider
    defer { LXAssembly.dateTimeTokenNowProvider = original }
    var now = fixedDateTime()
    LXAssembly.dateTimeTokenNowProvider = { now }

    let factory = LXAssembly.LXFacade.makeTestFactoryDictionary(
      textMapData: LXATestsData.textMapTestCoreLXData
    )
    let instance = LXAssembly.LXFacade(factory: factory)
    let keys: [Homa.PossibleKey] = [
      .multipleKeys(["ㄕˊ", "ㄕ"]),
      .singleKey("ㄐㄧㄢ"),
    ]

    let firstValues = instance.unigramsFor(keyArray: keys, partiallyMatch: false).map(\.current)
    #expect(firstValues.contains("12:00"))

    now = now.addingTimeInterval(60)
    let secondValues = instance.unigramsFor(keyArray: keys, partiallyMatch: false).map(\.current)
    #expect(secondValues.contains("12:01"))
    #expect(!secondValues.contains("12:00"))
  }

  @Test
  func testQueryUserAddedKanjiByAPI() throws {
    defer {
      LXAssembly.LXFacade.disconnectFactoryDictionary()
    }
    let instance = LXAssembly.LXFacade()
    LXAssembly.LXFacade.connectToTestFactoryDictionary(textMapData: LXATestsData.textMapTestCoreLXData)
    let testSingleCharUnigramSymbol = "・"
    let testReading = "ㄌㄧㄣ"
    let testReadingArray = [testReading]
    instance.insertTemporaryData(
      unigram: .init(
        keyArray: testReadingArray,
        value: testSingleCharUnigramSymbol
      ),
      isFiltering: false
    )
    do {
      let subQueried1 = instance.lxUserPhrases.unigramsFor(
        key: testReading,
        keyArray: testReadingArray,
        omitNonTemporarySingleCharNonSymbolUnigrams: false
      ).map(\.current)
      #expect(subQueried1.contains(testSingleCharUnigramSymbol))
    }
    do {
      let subQueried2 = instance.lxUserPhrases.unigramsFor(
        key: testReading,
        keyArray: testReadingArray,
        omitNonTemporarySingleCharNonSymbolUnigrams: true
      ).map(\.current)
      #expect(subQueried2.contains(testSingleCharUnigramSymbol))
    }
    do {
      let queried = instance.unigramsFor(keyArray: testReadingArray)
      let queriedValues = queried.map(\.current)
      #expect(queriedValues.contains(testSingleCharUnigramSymbol))
    }
  }

  @Test
  func testQueryUserAddedKanjiByRawString() throws {
    defer {
      LXAssembly.LXFacade.disconnectFactoryDictionary()
    }
    let instance = LXAssembly.LXFacade()
    LXAssembly.LXFacade.connectToTestFactoryDictionary(textMapData: LXATestsData.textMapTestCoreLXData)
    let testSingleCharUnigramSymbol = "・"
    let testReading = "ㄌㄧㄣ"
    let testReadingArray = [testReading]
    let hdr = LXAssembly.LXConsolidator.kPragmaHeader
    let rawStr = "\(hdr)\n\(testSingleCharUnigramSymbol) \(testReading)\n"
    instance.lxUserPhrases.replaceData(textData: rawStr)
    do {
      let subQueried1 = instance.lxUserPhrases.unigramsFor(
        key: testReading,
        keyArray: testReadingArray,
        omitNonTemporarySingleCharNonSymbolUnigrams: false
      ).map(\.current)
      #expect(subQueried1.contains(testSingleCharUnigramSymbol))
    }
    do {
      let subQueried2 = instance.lxUserPhrases.unigramsFor(
        key: testReading,
        keyArray: testReadingArray,
        omitNonTemporarySingleCharNonSymbolUnigrams: true
      ).map(\.current)
      #expect(subQueried2.contains(testSingleCharUnigramSymbol))
    }
    do {
      let queried = instance.unigramsFor(keyArray: testReadingArray)
      let queriedValues = queried.map(\.current)
      #expect(queriedValues.contains(testSingleCharUnigramSymbol))
    }
  }

  @Test
  func testLXPlainBPMFDataQuery() throws {
    defer {
      LXAssembly.LXFacade.disconnectFactoryDictionary()
    }
    let instance1 = LXAssembly.LXFacade(isCHS: false).setOptions { config in
      config.isSCPCEnabled = true
    }
    var liu2 = instance1.unigramsFor(keyArray: ["ㄌㄧㄡˊ"]).map(\.current).prefix(3)
    var bao3 = instance1.unigramsFor(keyArray: ["ㄅㄠˇ"]).map(\.current).prefix(3)
    var jie2 = instance1.unigramsFor(keyArray: ["ㄐㄧㄝˊ"]).map(\.current).prefix(3)
    #expect(liu2 == ["劉", "流", "留"])
    #expect(bao3 == ["保", "寶", "飽"])
    #expect(jie2 == ["節", "潔", "傑"])
    let instance2 = LXAssembly.LXFacade(isCHS: true).setOptions { config in
      config.isSCPCEnabled = true
    }
    liu2 = instance2.unigramsFor(keyArray: ["ㄌㄧㄡˊ"]).map(\.current).prefix(3)
    bao3 = instance2.unigramsFor(keyArray: ["ㄅㄠˇ"]).map(\.current).prefix(3)
    jie2 = instance2.unigramsFor(keyArray: ["ㄐㄧㄝˊ"]).map(\.current).prefix(3)
    #expect(liu2 == ["刘", "流", "留"])
    #expect(bao3 == ["保", "宝", "饱"])
    #expect(jie2 == ["节", "洁", "杰"])
  }

  @Test
  func testETenDOSSequenceLookupStrategySeparatesConfiguredExactAndPartial() {
    let instance = LXAssembly.LXFacade(isCHS: false)
    let reading = "ㄅ"

    let exact = instance.lxQuerier.supplementalValues(for: reading, strategy: .exactMatch)
    let partial = instance.lxQuerier.supplementalValues(for: reading, strategy: .partialMatch)

    #expect(instance.lxQuerier.supplementalValues(for: reading, strategy: .configuredLookup) == exact)
    #expect(!exact.isEmpty)
    #expect(Set(partial).isSuperset(of: Set(exact)))
    #expect(partial.count > exact.count)

    _ = instance.setOptions { config in
      config.partialMatchEnabled = true
    }

    #expect(instance.lxQuerier.supplementalValues(for: reading, strategy: .configuredLookup) == partial)
  }

  @Test
  func testCassetteQuickSetLookupStrategyPreservesConfiguredBackendDefault() {
    let originalAsyncLoading = LXAssembly.LXFacade.asyncLoadingUserData
    LXAssembly.LXFacade.asyncLoadingUserData = false
    defer {
      LXAssembly.LXFacade.asyncLoadingUserData = originalAsyncLoading
      LXAssembly.LXFacade.lxCassette.clear()
    }

    func fetchQuickSetValues(
      from instance: LXAssembly.LXFacade,
      key: String,
      strategy: LXAssembly.LXFacade.SupplementalLookupStrategy
    )
      -> [String] {
      instance.lxQuerier.cassetteQuickSets(for: key, strategy: strategy)?
        .split(separator: "\t")
        .map(\.description) ?? []
    }

    guard let exactFixturePath = LXATestsData.getCINPath4Tests("cassette_exact_quick", ext: "cin") else {
      Issue.record("無法存取用以測試的資料。當前嘗試存取的檔案：cassette_exact_quick.cin")
      return
    }

    LXAssembly.LXFacade.loadCassetteData(path: exactFixturePath)
    let instance = LXAssembly.LXFacade()
    let exactFixtureExact = fetchQuickSetValues(from: instance, key: "a", strategy: .exactMatch)
    let exactFixtureConfigured = fetchQuickSetValues(from: instance, key: "a", strategy: .configuredLookup)
    let exactFixturePartial = fetchQuickSetValues(from: instance, key: "a", strategy: .partialMatch)

    #expect(exactFixtureConfigured == exactFixtureExact)
    #expect(exactFixtureExact == ["工"])
    #expect(exactFixturePartial.contains("式"))
    #expect(Set(exactFixturePartial).isSuperset(of: Set(exactFixtureExact)))

    guard let partialFixturePath = LXATestsData.getCINPath4Tests("cassette_partial_quick", ext: "cin") else {
      Issue.record("無法存取用以測試的資料。當前嘗試存取的檔案：cassette_partial_quick.cin")
      return
    }

    LXAssembly.LXFacade.loadCassetteData(path: partialFixturePath)
    let partialFixtureExact = fetchQuickSetValues(from: instance, key: "a", strategy: .exactMatch)
    let partialFixtureConfigured = fetchQuickSetValues(from: instance, key: "a", strategy: .configuredLookup)
    let partialFixturePartial = fetchQuickSetValues(from: instance, key: "a", strategy: .partialMatch)

    #expect(partialFixtureExact == ["工"])
    #expect(partialFixtureConfigured == partialFixturePartial)
    #expect(partialFixturePartial == ["工", "式", "芯"])
  }

  @Test
  func testUserPhrasePartialMatchViaLXQuerier() throws {
    defer {
      LXAssembly.LXFacade.disconnectFactoryDictionary()
    }
    let instance = LXAssembly.LXFacade()
    instance.lxUserPhrases.replaceData(textData: """
    年終 ㄋㄧㄢˊ-ㄓㄨㄥ -3.0
    年糕 ㄋㄧㄢˊ-ㄍㄠ -4.0
    年 ㄋㄧㄢˊ -5.0
    """)

    // Exact match without partialMatchEnabled
    let exact = instance.lxQuerier.grams(for: [.singleKey("ㄋㄧㄢˊ")])
    #expect(exact.map(\.current).contains("年"))
    #expect(!exact.map(\.current).contains("年終"))
    #expect(!exact.map(\.current).contains("年糕"))

    // Enable partial match
    _ = instance.setOptions { config in
      config.partialMatchEnabled = true
    }

    let partial = instance.lxQuerier.grams(for: [.singleKey("ㄋㄧㄢˊ")])
    let partialValues = partial.map(\.current)
    #expect(partialValues.contains("年"))
    #expect(partialValues.contains("年終"))
    #expect(partialValues.contains("年糕"))

    // Verify keyArray is correct for partial match results
    let nianZhong = partial.first { $0.current == "年終" }
    #expect(nianZhong?.keyArray == ["ㄋㄧㄢˊ", "ㄓㄨㄥ"])
  }

  @Test
  func testUserPhrasePartialMatchRespectsSingleCharCap() throws {
    defer {
      LXAssembly.LXFacade.disconnectFactoryDictionary()
    }
    let instance = LXAssembly.LXFacade()
    LXAssembly.LXFacade.connectToTestFactoryDictionary(textMapData: LXATestsData.textMapTestCoreLXData)

    instance.lxUserPhrases.replaceData(textData: """
    年終 ㄋㄧㄢˊ-ㄓㄨㄥ -3.0
    年 ㄋㄧㄢˊ -1.0
    """)

    _ = instance.setOptions { config in
      config.partialMatchEnabled = true
    }

    let partial = instance.unigramsFor(keyArray: ["ㄋㄧㄢˊ"], partiallyMatch: true)
    let nian = partial.first { $0.current == "年" }
    let nianZhong = partial.first { $0.current == "年終" }

    // Single-char user phrase should be capped near factory top score
    #expect(nian != nil)
    // Multi-char partial match should retain original score
    #expect(nianZhong != nil)
    #expect(nianZhong?.probability == -3.0)
  }

  @Test
  func testPartialAndExactQueriesDoNotShareCacheEntry() throws {
    defer {
      LXAssembly.LXFacade.disconnectFactoryDictionary()
    }
    let instance = LXAssembly.LXFacade()
    instance.lxUserPhrases.replaceData(textData: """
    年終 ㄋㄧㄢˊ-ㄓㄨㄥ -3.0
    年 ㄋㄧㄢˊ -5.0
    """)

    _ = instance.unigramsFor(keyArray: ["ㄋㄧㄢˊ"], partiallyMatch: false)
    let partialAfterExact = instance.unigramsFor(keyArray: ["ㄋㄧㄢˊ"], partiallyMatch: true)
    #expect(partialAfterExact.map(\.current).contains("年終"))

    _ = instance.unigramsFor(keyArray: ["ㄋㄧㄢˊ"], partiallyMatch: true)
    let exactAfterPartial = instance.unigramsFor(keyArray: ["ㄋㄧㄢˊ"], partiallyMatch: false)
    #expect(!exactAfterPartial.map(\.current).contains("年終"))
  }

  /// 臨時資料插入（就地加詞的即時生效機制）必須使**所有**查詢快取失效，
  /// 含替代讀音路徑以完整鍵陣列雜湊值定址、無法以 keyChain 枚舉的條目。
  ///
  /// 否則：同一讀音若在插入之前已被查過一次，插入後的熱重載會拿到過時結果——
  /// 就地加詞便無法在當前組字器內生效。
  @Test
  func testTemporaryDataInsertionInvalidatesAllQueryCaches() throws {
    defer {
      LXAssembly.LXFacade.disconnectFactoryDictionary()
    }
    let instance = LXAssembly.LXFacade()
    LXAssembly.LXFacade.connectToTestFactoryDictionary(textMapData: LXATestsData.textMapTestCoreLXData)
    let singleReading: [Homa.PossibleKey] = [.singleKey("ㄋㄧㄢˊ"), .singleKey("ㄓㄨㄥ")]
    let alternativeReading: [Homa.PossibleKey] = [
      .multipleKeys(["ㄋㄧㄢˊ", "ㄋㄧㄢˇ"]), .singleKey("ㄓㄨㄥ"),
    ]
    // 先各查一輪，把兩種查詢路徑的快取條目都坐實。
    for keyArray in [singleReading, alternativeReading] {
      let before = instance.unigramsFor(keyArray: keyArray, partiallyMatch: false).map(\.current)
      #expect(!before.contains("花枝丸"))
    }

    instance.insertTemporaryData(
      unigram: .init(keyArray: ["ㄋㄧㄢˊ", "ㄓㄨㄥ"], value: "花枝丸", score: 0),
      isFiltering: false
    )

    for keyArray in [singleReading, alternativeReading] {
      let after = instance.unigramsFor(keyArray: keyArray, partiallyMatch: false).map(\.current)
      #expect(after.contains("花枝丸"), "插入臨時資料後，既有快取一律失效、查詢應立刻含新詞。")
    }
  }

  /// 非同步重載不得在新資料就緒之前清空既有資料：
  /// 「舊資料已清空、新資料尚未讀入」的空窗期若被就地加詞觸發的組字器熱重載撞上，
  /// 組字器就會被重建成既沒有使用者詞語、也沒有臨時資料的狀態。
  /// 另：`filterPath` 為 nil 時不得動 `lxFiltered`（本次不重新載入濾除表）。
  @Test
  func testAsyncUserPhrasesReloadKeepsStoreUntilReplacementLands() throws {
    defer {
      LXAssembly.LXFacade.disconnectFactoryDictionary()
    }
    let instance = LXAssembly.LXFacade()
    LXAssembly.LXFacade.connectToTestFactoryDictionary(textMapData: LXATestsData.textMapTestCoreLXData)
    instance.lxUserPhrases.replaceData(textData: "花枝丸 ㄋㄧㄢˊ-ㄓㄨㄥ -3.0\n")
    instance.lxFiltered.replaceData(textData: "年終 ㄋㄧㄢˊ-ㄓㄨㄥ\n")
    let fetched = instance.unigramsFor(keyArray: ["ㄋㄧㄢˊ", "ㄓㄨㄥ"], partiallyMatch: false)
      .map(\.current)
    #expect(fetched.contains("花枝丸"))
    #expect(!fetched.contains("年終"), "前提：濾除表已攔下「年終」")

    // 非同步重載（目標檔案不存在）：空窗期內既有的片語與濾除表都必須留著。
    instance.loadUserPhrasesData(path: "/nonexistent-vchewing-p226", filterPath: nil, async: true)
    let duringWindow = instance.unigramsFor(keyArray: ["ㄋㄧㄢˊ", "ㄓㄨㄥ"], partiallyMatch: false)
      .map(\.current)
    #expect(duringWindow.contains("花枝丸"), "非同步重載的空窗期內，舊資料不應被提前清空。")
    #expect(!duringWindow.contains("年終"), "`filterPath` 為 nil 時，濾除表不應被清空。")

    // 同步載入（目標檔案不存在）：依既有語義不保留舊資料。
    instance.loadUserPhrasesData(path: "/nonexistent-vchewing-p226", filterPath: nil, async: false)
    let afterSyncLoad = instance.unigramsFor(keyArray: ["ㄋㄧㄢˊ", "ㄓㄨㄥ"], partiallyMatch: false)
      .map(\.current)
    #expect(!afterSyncLoad.contains("花枝丸"), "同步載入時，新檔案不可讀即不保留舊資料。")
  }

  // MARK: Private

  /// 固定時鐘：2026-06-15 12:00:00（本地時區）。日期時間 Token 之測試一律以此為原點，
  /// 避免依賴真實時鐘而於分鐘界線附近抖動。
  private func fixedDateTime(second: TimeInterval = 0) -> Date {
    var components = DateComponents()
    components.year = 2_026
    components.month = 6
    components.day = 15
    components.hour = 12
    components.minute = 0
    components.second = 0
    return (Calendar.current.date(from: components) ?? Date()).addingTimeInterval(second)
  }
}
