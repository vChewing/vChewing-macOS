// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import Testing
import TrieKit

@testable import LexiconAssembly

/// 副廠核心辭典（舊稱「外置原廠辭典」）只在內建者缺該 table 時補位；
/// 偏好異動只增減副廠實例，內建主實例不重載。
@Suite(.serialized)
struct LXFacadeAftermarketTextMapTests {
  // MARK: Internal

  @Test("[LexiconAssembly] Aftermarket table wins; no per-key fallback when the table exists")
  func testAftermarketTableWinsWithoutPerKeyFallback() throws {
    let instance = try makeInstance(isCHS: true)
    let presentKey = instance.factoryCoreUnigramsFor(
      key: "ㄐㄧㄚˇ",
      keyArray: ["ㄐㄧㄚˇ"]
    )
    #expect(presentKey.map(\.current) == ["假"])

    // 副廠實例有 CHS table（只是「ㄨˇ」沒有 CHS 條目）⇒ 不回退、結果為空。
    let missingKey = instance.factoryCoreUnigramsFor(
      key: "ㄨˇ",
      keyArray: ["ㄨˇ"]
    )
    #expect(missingKey.isEmpty)
  }

  @Test("[LexiconAssembly] Missing table falls back to the bundled core lexicon")
  func testMissingTableFallsBackToBundled() throws {
    let instance = try makeInstance(isCHS: false)
    let jia = instance.factoryCoreUnigramsFor(
      key: "ㄐㄧㄚˇ",
      keyArray: ["ㄐㄧㄚˇ"]
    )
    // 副廠實例沒有 CHT table ⇒ 整張表改問內建者。
    #expect(jia.map(\.current) == ["甲"])
    let yi = instance.factoryCoreUnigramsFor(
      key: "ㄧˇ",
      keyArray: ["ㄧˇ"]
    )
    #expect(yi.map(\.current) == ["乙"])
  }

  @Test("[LexiconAssembly] CNS table falls back independently")
  func testSupplementalTableFallsBack() throws {
    let instance = try makeInstance(isCHS: false)
    instance.setOptions { config in
      config.isCNSEnabled = true
    }
    let cnsGrams = instance.supplementalCNSAndGBEXUnigramsFor(
      key: "ㄐㄧㄚˇ",
      keyArray: ["ㄐㄧㄚˇ"]
    )
    #expect(cnsGrams.map(\.current).sorted() == ["甲"])
    #expect(instance.factory.trie(for: .cns) === instance.factory.trie)
    #expect(instance.factory.trie(for: .chs) === instance.factory.aftermarketTrie)
  }

  @Test("[LexiconAssembly] Reverse lookup merges the aftermarket and bundled readings")
  func testReverseLookupMerges() throws {
    defer { LXAssembly.LXFacade.disconnectFactoryDictionary() }
    FactoryDictionary.shared.trie = try VanguardTrie.TextMapTrie(data: Data(bundledMap.utf8))
    FactoryDictionary.shared.aftermarketTrie = try VanguardTrie.TextMapTrie(
      data: Data(aftermarketMap.utf8)
    )

    #expect(LXAssembly.LXFacade.getFactoryReverseLookupData(with: "甲") == ["ㄐㄧㄚˇ"])
    #expect(LXAssembly.LXFacade.getFactoryReverseLookupData(with: "假") == ["ㄐㄧㄚˇ"])
    #expect(LXAssembly.LXFacade.getFactoryReverseLookupData(with: "無") == nil)
  }

  /// 偏好開關之往復只增減副廠實例；內建主實例之身分不得因此改變（即不得重載）。
  @Test("[LexiconAssembly] Connecting the aftermarket lexicon keeps the bundled instance")
  func testAftermarketConnectionKeepsBundledInstance() async throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer {
      try? FileManager.default.removeItem(at: tempDir)
      LXAssembly.LXFacade.disconnectFactoryDictionary()
    }

    let textMapPath = tempDir.appendingPathComponent("VanguardFactoryDict4Typing.txtMap")
    try aftermarketMap.write(to: textMapPath, atomically: true, encoding: .utf8)

    let bundledTrie = try VanguardTrie.TextMapTrie(data: Data(bundledMap.utf8))
    FactoryDictionary.shared.trie = bundledTrie

    let originalAsyncLoading = LXAssembly.LXFacade.asyncLoadingUserData
    LXAssembly.LXFacade.asyncLoadingUserData = false
    defer {
      LXAssembly.LXFacade.asyncLoadingUserData = originalAsyncLoading
    }

    let connected: Bool = await withCheckedContinuation { continuation in
      LXAssembly.LXFacade.connectAftermarketCoreLexicon(textMapPath: textMapPath.path) {
        continuation.resume(returning: $0)
      }
    }
    #expect(connected)
    #expect(FactoryDictionary.shared.trie === bundledTrie)
    #expect(FactoryDictionary.shared.aftermarketTrie != nil)

    LXAssembly.LXFacade.disconnectAftermarketCoreLexicon()
    #expect(FactoryDictionary.shared.trie === bundledTrie)
    #expect(FactoryDictionary.shared.aftermarketTrie == nil)
  }

  // MARK: Private

  /// 內建原廠核心辭典（副本 A）：CHT 與 CNS 俱全，CHS 有兩個鍵。
  private let bundledMap = """
  #PRAGMA:VANGUARD_HOMA_LEXICON_HEADER
  VERSION\t2.0
  TYPE\tTYPING
  READING_SEPARATOR\t-
  ENTRY_COUNT\t5
  KEY_COUNT\t3
  DEFAULT_PROB_5\t-5
  DEFAULT_PROB_6\t-5
  DEFAULT_PROB_7\t-11
  #PRAGMA:VANGUARD_HOMA_LEXICON_VALUES
  >5\t甲
  >6\t甲
  >7\t甲
  >6\t乙
  >5\t戊
  #PRAGMA:VANGUARD_HOMA_LEXICON_KEY_LINE_MAP
  ㄐㄧㄚˇ\t0\t3
  ㄧˇ\t3\t1
  ㄨˇ\t4\t1
  """

  /// 副廠核心辭典（副本 B）：只有 CHS table。
  private let aftermarketMap = """
  #PRAGMA:VANGUARD_HOMA_LEXICON_HEADER
  VERSION\t2.0
  TYPE\tTYPING
  READING_SEPARATOR\t-
  ENTRY_COUNT\t2
  KEY_COUNT\t2
  DEFAULT_PROB_5\t-5
  #PRAGMA:VANGUARD_HOMA_LEXICON_VALUES
  @-5\t假\t\u{7}
  >5\t丙
  #PRAGMA:VANGUARD_HOMA_LEXICON_KEY_LINE_MAP
  ㄐㄧㄚˇ\t0\t1
  ㄧˇ\t1\t1
  """

  private func makeInstance(isCHS: Bool) throws -> LXAssembly.LXFacade {
    let factory = FactoryDictionary()
    factory.trie = try VanguardTrie.TextMapTrie(data: Data(bundledMap.utf8))
    factory.aftermarketTrie = try VanguardTrie.TextMapTrie(data: Data(aftermarketMap.utf8))
    let instance = LXAssembly.LXFacade(isCHS: isCHS, factory: factory)
    instance.setOptions { config in
      config.alwaysSupplyETenDOSUnigrams = false
      config.isSymbolEnabled = false
    }
    return instance
  }
}
