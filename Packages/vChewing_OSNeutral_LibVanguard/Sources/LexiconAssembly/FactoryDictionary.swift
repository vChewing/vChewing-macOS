// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import TrieKit

// MARK: - FactoryDictionary

/// 原廠核心辭典、磁帶資料、注音文資料的持有者（P316）。
///
/// 這三項在 `LXFacade` 尚為「靜態命名空間」時是行程級全域，於是「換一份辭典」必然是全有全無：
/// 任何一份 `LXFacade` 實例都無從持有自己的一份，兩個測試套房也不可能真並行。
/// 本型別把它們收攏成一個可被注入的物件：
///
/// - 生產：`FactoryDictionary.shared` 由 `Shared.InputMode.lexicon` 之兩份實例共持
///   ——同一份 TextMap 只解析一次、反查索引只建一次，行為與記憶體佔用皆與舊制相同。
/// - 測試：各套房自持一份，於是「連上測試辭典」與「斷開」只影響該套房自己。
///
/// 原廠核心辭典分兩份實例：
///
/// - `trie`：內建（同捆）者，係**主實例**。行程內只載入一次；偏好異動不得使它重載。
/// - `aftermarketTrie`：副廠核心辭典（舊稱「外置原廠辭典」），可有可無。載入後逐 table
///   優先於主實例取用；偏好異動只增減這一份，主實例不動。
///
/// 「世代計數器」亦隨之搬家：辭典與磁帶的異動只令**持有該份資料**的實例之查詢快取失效，
/// 不再因為別處換了一張磁帶而全體作廢。
public final class FactoryDictionary: @unchecked Sendable {
  // MARK: Lifecycle

  public init() {}

  // MARK: Public

  /// 預設共享實例（生產環境與舊有靜態 API 之落點）。
  public static var shared = FactoryDictionary()

  /// 內建（同捆）原廠核心辭典（TextMapTrie；主實例）。指派即遞增辭典世代。
  ///
  /// 本實例擔負兩個角色：既是預設的查詢對象，也是副廠核心辭典缺某個 table 時的補位者。
  /// 其載入時機只有起動與顯式重連；偏好異動不得令其重載。
  public var trie: VanguardTrie.TextMapTrie? {
    didSet {
      dictionaryGeneration &+= 1
    }
  }

  /// 副廠核心辭典（TextMapTrie；舊稱「外置原廠辭典」）。指派即遞增辭典世代。
  ///
  /// 可有可無：偏好關閉、檔案不存在或載入失敗時為 `nil`，此時所有查詢落回 `trie`。
  /// 載入後，凡本實例持有之 entry type 皆優先於 `trie` 取用；語義見 `trie(for:)`。
  public var aftermarketTrie: VanguardTrie.TextMapTrie? {
    didSet {
      dictionaryGeneration &+= 1
    }
  }

  /// 依 entry type 決定本次查詢應落哪一份原廠核心辭典實例。
  ///
  /// - 沒有副廠核心辭典時，恆回 `trie`（內建者）。
  /// - 副廠核心辭典對該 type 至少有一筆條目時，回副廠實例——**不**與內建者合流。
  /// - 副廠核心辭典對該 type 零條目時，回內建 `trie`；內建者亦無該 type 時，
  ///   呼叫端拿到的自然仍是空結果。
  /// - `filterType` 為空（跨 type 查詢）或非單一 type 時，回副廠實例（若已載入）：
  ///   跨 type 的逐表合流不在本函式之語義內。
  public func trie(for type: VanguardTrie.Trie.EntryType) -> VanguardTrie.TextMapTrie? {
    guard !type.isEmpty, Self.discreteEntryTypeIDs.contains(type.rawValue) else {
      return aftermarketTrie ?? trie
    }
    if let aftermarketTrie, aftermarketTrie.hasEntries(ofType: type) { return aftermarketTrie }
    return trie ?? aftermarketTrie
  }

  // MARK: Internal

  var plainBopomofo = LXAssembly.LXPlainBopomofo()

  /// 原廠核心辭典世代計數器。
  private(set) var dictionaryGeneration: Int = 0
  /// 磁帶資料世代計數器。
  private(set) var cassetteGeneration: Int = 0

  /// 磁帶資料（唯讀使用；中繼資料由 `LXCassette` 自身提供）。指派即遞增磁帶世代。
  var cassette = LXAssembly.LXCassette() {
    didSet {
      cassetteGeneration &+= 1
    }
  }

  /// 磁帶內容就地變更（而非整顆替換）時，由呼叫端明確遞增世代。
  func bumpCassetteGeneration() {
    cassetteGeneration &+= 1
  }

  /// 辭典內容就地變更時，由呼叫端明確遞增世代。
  func bumpDictionaryGeneration() {
    dictionaryGeneration &+= 1
  }

  // MARK: Private

  /// TextMap 內以單一 typeID 成表的 entry type（3 為保留、100 屬磁帶，皆不在內）。
  private static let discreteEntryTypeIDs: Set<Int32> = [2, 4, 5, 6, 7, 8, 9, 10, 11]
}
