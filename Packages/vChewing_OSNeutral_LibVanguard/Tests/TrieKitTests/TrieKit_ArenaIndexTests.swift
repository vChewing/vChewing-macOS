// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import Testing
@testable import TrieKit

/// 驗證 TextMap 之索引改住檔案映射區域後，查詢語義與全物化版本一致。
///
/// 索引之載體由匿名堆改為映射區域，唯一可觀測之差異應為記憶體記帳；
/// 故本組測試以「與 `VanguardTrie.Trie` 對位」為判準，另加一項
/// 「映射確實成立」之平台斷言、以及「畸形尾隨分隔符不污染鄰桶」之耐性用例。
@Suite
struct TrieKitArenaIndexTests {
  // MARK: Internal

  @Test("[TrieKit] Mapped index keeps exact and partial queries identical to materialization")
  func testMappedIndexMatchesMaterialization() throws {
    let textMap = Self.sharedInitialsTextMap
    let fullTrie = try VanguardTrie.TrieIO.deserializeFromTextMap(textMap)
    let mappedTrie = try VanguardTrie.TextMapTrie(data: Data(textMap.utf8))

    let queries: [[String]] = [
      ["ㄅ"],
      ["ㄅ", "ㄚ"],
      ["ㄅ", "ㄚ", "ㄇ"],
      ["ㄅ", "ㄛ"],
      ["ㄆ", "ㄚ"],
    ]
    for reading in queries {
      for filterType in [VanguardTrie.Trie.EntryType(rawValue: 5), .init(rawValue: 6)] {
        for longerSegment in [false, true] {
          let expected = fullTrie.getNodes(
            keyArray: reading,
            filterType: filterType,
            partiallyMatch: false,
            longerSegment: false
          ).map(\.readingKey).sorted()
          let exact = mappedTrie.getNodes(
            keyArray: reading,
            filterType: filterType,
            partiallyMatch: false,
            longerSegment: false
          ).map(\.readingKey).sorted()
          #expect(exact == expected, "exact \(reading) \(filterType)")

          // 部分比對才走「初聲桶」這條路——索引改住映射區域後此徑最須對位。
          let expectedPartial = fullTrie.getNodes(
            keyArray: reading,
            filterType: filterType,
            partiallyMatch: true,
            longerSegment: longerSegment
          ).map(\.readingKey).sorted()
          let mappedPartial = mappedTrie.getNodes(
            keyArray: reading,
            filterType: filterType,
            partiallyMatch: true,
            longerSegment: longerSegment
          ).map(\.readingKey).sorted()
          #expect(
            mappedPartial == expectedPartial,
            "partial \(reading) \(filterType) longer=\(longerSegment)"
          )
        }
      }
    }
  }

  @Test("[TrieKit] Trailing separator does not disturb neighbouring initials buckets")
  func testTrailingSeparatorDoesNotDisturbNeighbouringBuckets() throws {
    let clean = try VanguardTrie.TextMapTrie(data: Data(Self.sharedInitialsTextMap.utf8))
    let withTrailingSeparator = try VanguardTrie.TextMapTrie(
      data: Data(Self.textMapWithTrailingSeparator.utf8)
    )

    let queries: [[String]] = [["ㄅ"], ["ㄅ", "ㄚ"], ["ㄅ", "ㄚ", "ㄇ"], ["ㄅ", "ㄛ"], ["ㄆ", "ㄚ"]]
    for reading in queries {
      let baseline = clean.getNodes(
        keyArray: reading,
        filterType: .init(rawValue: 5),
        partiallyMatch: false,
        longerSegment: false
      ).map(\.readingKey).sorted()
      let perturbed = withTrailingSeparator.getNodes(
        keyArray: reading,
        filterType: .init(rawValue: 5),
        partiallyMatch: false,
        longerSegment: false
      ).map(\.readingKey).sorted()
      #expect(perturbed == baseline, "\(reading)")
      #expect(!baseline.isEmpty, "\(reading)")
    }
  }

  /// 映射成立之平台斷言。
  ///
  /// `MappedArena` 於 Windows（無 POSIX 映射）一律退回匿名記憶體，故該平臺不作斷言；
  /// 其餘平臺若退回匿名，即表示映射路徑壞了——那正是本測試要抓的回歸。
  @Test("[TrieKit] Index storage is file-backed on POSIX platforms")
  func testIndexStorageIsFileBacked() throws {
    let trie = try VanguardTrie.TextMapTrie(data: Data(Self.sharedInitialsTextMap.utf8))
    #if os(Windows)
      #expect(trie.isIndexFileBacked == false)
    #else
      #expect(trie.isIndexFileBacked)
    #endif
  }

  /// 關掉檔案映射後，索引須改住匿名記憶體，而查詢語義一字不變。
  ///
  /// 此即偏好 `kCoreLexiconMMAPEnabled` 關閉時所走之路徑：慢速儲存裝置上，
  /// 映射頁之寫回會拖長載入時間，故須能整段繞開暫存檔。
  @Test("[TrieKit] Disabling the file-backed mapping keeps queries identical")
  func testDisabledFileBackedMappingKeepsQueriesIdentical() throws {
    let textMap = Self.sharedInitialsTextMap
    let mapped = try VanguardTrie.TextMapTrie(data: Data(textMap.utf8))
    let anonymous = try VanguardTrie.TextMapTrie(
      data: Data(textMap.utf8),
      useFileBackedMapping: false
    )
    // 該平臺本即退回匿名，故只驗「確實不是映射」；其餘平臺另驗映射確實成立。
    #expect(anonymous.isIndexFileBacked == false)
    #if !os(Windows)
      #expect(mapped.isIndexFileBacked)
    #endif

    let queries: [[String]] = [["ㄅ"], ["ㄅ", "ㄚ"], ["ㄅ", "ㄚ", "ㄇ"], ["ㄅ", "ㄛ"], ["ㄆ", "ㄚ"]]
    for reading in queries {
      for partiallyMatch in [false, true] {
        let expected = mapped.getNodes(
          keyArray: reading,
          filterType: .init(rawValue: 5),
          partiallyMatch: partiallyMatch,
          longerSegment: false
        ).map(\.readingKey).sorted()
        let actual = anonymous.getNodes(
          keyArray: reading,
          filterType: .init(rawValue: 5),
          partiallyMatch: partiallyMatch,
          longerSegment: false
        ).map(\.readingKey).sorted()
        #expect(actual == expected, "\(reading) partial=\(partiallyMatch)")
        #expect(!actual.isEmpty, "\(reading) partial=\(partiallyMatch)")
      }
    }
  }

  // MARK: Private

  /// 五把讀音鍵共用同一個首初聲、且分段數不一：足以把「初聲桶分組」之差異曝露出來。
  private static let sharedInitialsTextMap = """
  #PRAGMA:VANGUARD_HOMA_LEXICON_HEADER
  VERSION\t2.0
  TYPE\tTYPING
  READING_SEPARATOR\t-
  ENTRY_COUNT\t5
  KEY_COUNT\t5
  DEFAULT_PROB_4\t0
  #PRAGMA:VANGUARD_HOMA_LEXICON_VALUES
  @-5.0\t八\t八
  @-5.1\t把\t把
  @-5.2\t爸\t爸
  @-5.3\t怕\t怕
  @-5.4\t包\t包
  #PRAGMA:VANGUARD_HOMA_LEXICON_KEY_LINE_MAP
  ㄅ\t0\t1
  ㄅ-ㄚ\t1\t1
  ㄅ-ㄚ-ㄇ\t2\t1
  ㄅ-ㄛ\t3\t1
  ㄆ-ㄚ\t4\t1
  """

  /// 同上，另加一把「尾隨分隔符」之鍵（`ㄅ-`）：其段數為 2、初聲卻只有 `ㄅ`，
  /// 正是「段數」與「初聲」會脫鉤的形狀。
  private static let textMapWithTrailingSeparator = """
  #PRAGMA:VANGUARD_HOMA_LEXICON_HEADER
  VERSION\t2.0
  TYPE\tTYPING
  READING_SEPARATOR\t-
  ENTRY_COUNT\t6
  KEY_COUNT\t6
  DEFAULT_PROB_4\t0
  #PRAGMA:VANGUARD_HOMA_LEXICON_VALUES
  @-5.0\t八\t八
  @-5.1\t把\t把
  @-5.2\t爸\t爸
  @-5.3\t怕\t怕
  @-5.4\t包\t包
  @-5.9\t逋\t逋
  #PRAGMA:VANGUARD_HOMA_LEXICON_KEY_LINE_MAP
  ㄅ\t0\t1
  ㄅ-ㄚ\t1\t1
  ㄅ-ㄚ-ㄇ\t2\t1
  ㄅ-ㄛ\t3\t1
  ㄆ-ㄚ\t4\t1
  ㄅ-\t5\t1
  """
}
