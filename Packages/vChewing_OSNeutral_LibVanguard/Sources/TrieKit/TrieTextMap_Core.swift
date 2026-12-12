// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation

// MARK: - VanguardTrie.TextMapTrie

extension VanguardTrie {
  /// TextMap 專用的高效率 Trie backend。
  ///
  /// 此實作保留 `VanguardTrie.TextMapTrie` 既有的 public surface，
  /// 但內核改為 dedicated loader：
  /// - raw `Data` 常駐
  /// - sorted key index + binary search
  /// - prefix-range scan for longer-segment queries
  /// - lazy reverse lookup index（第一次反查時才建立）
  /// - key initials prefilter for partial match
  public final class TextMapTrie {
    // MARK: Lifecycle

    /// - Parameters:
    ///   - data: TextMap 之內容。其本身是否以檔案映射讀入，由呼叫端決定。
    ///   - validateValues: 是否逐行驗證 VALUES 區段。預設 `true`。
    ///     受信任、且已由 app 簽章保護的 bundled TextMap 可傳 `false` 以省下整段
    ///     驗證成本；外部匯入的 TextMap 仍應維持 `true`。
    ///   - useFileBackedMapping: 索引是否住檔案映射區域（`MappedArena`）。預設 `true`；
    ///     傳 `false` 者索引改住匿名記憶體，完全不碰暫存檔——供偏好
    ///     `kCoreLexiconMMAPEnabled` 關閉時使用（見 `MappedArena` 之說明）。查詢語義不受影響。
    public init(data: Data, validateValues: Bool = true, useFileBackedMapping: Bool = true) throws {
      self.rawData = data

      let bounds = try Self.locatePragmaBounds(in: data)
      let headerContent = Self.extractString(
        from: data,
        start: bounds.headerContentStart,
        end: bounds.valuesLineStart
      )
      try Self.validateMinimumSupportedTextMapVersion(in: headerContent)
      let header = Self.parseHeaderContent(headerContent)

      self.readingSeparator = header.separator
      self.isTyping = header.isTyping
      self.defaultProbs = header.defaultProbs

      // 索引預設住 `MappedArena`（檔案映射區域），不住匿名堆：映射頁是可回收的檔案頁，
      // 不計入行程之 dirty footprint。呼叫端得要求改住匿名記憶體（見 `useFileBackedMapping`）。
      // 容量於此一次算定：逐段取上界、配置只進不退。
      let valueLineCapacity = Self.countValueLineOffsets(
        in: data,
        from: bounds.valuesContentStart,
        to: bounds.keyMapLineStart
      )
      let keyLineStats = Self.scanKeyLineStats(
        in: data,
        from: bounds.keyMapContentStart,
        to: data.count,
        separator: header.separator
      )
      let perKeyLineBytes = MemoryLayout<KeyEntry>.stride
        + MemoryLayout<UInt32>.stride * 2
        + MemoryLayout<UInt64>.stride
        + MemoryLayout<InitialsBucket>.stride
      let arena = VanguardTrie.MappedArena(
        capacity: valueLineCapacity * MemoryLayout<UInt32>.stride
          + keyLineStats.lineCapacity * perKeyLineBytes
          + keyLineStats.initialsByteCapacity,
        useFileBackedMapping: useFileBackedMapping
      )

      let valuesLineOffsets = Self.fillValueLineOffsets(
        in: data,
        from: bounds.valuesContentStart,
        to: bounds.keyMapLineStart,
        capacity: valueLineCapacity,
        arena: arena
      )
      if validateValues {
        self.presentEntryTypes = try Self.validateValueLines(
          in: data,
          offsets: valuesLineOffsets,
          valuesEndOffset: bounds.keyMapLineStart,
          isTyping: header.isTyping,
          defaultProbs: header.defaultProbs
        )
      } else {
        self.presentEntryTypes = Self.scanPresentEntryTypes(
          in: data,
          offsets: valuesLineOffsets,
          valuesEndOffset: bounds.keyMapLineStart,
          isTyping: header.isTyping
        )
      }
      self.valuesLineOffsets = valuesLineOffsets
      self.valuesEndOffset = bounds.keyMapLineStart

      let (parsedEntries, initialsBuckets) = Self.parseKeyLineMapContent(
        in: data,
        from: bounds.keyMapContentStart,
        to: data.count,
        separator: header.separator,
        stats: keyLineStats,
        arena: arena
      )
      self.keyEntries = parsedEntries
      self.keyInitialsBuckets = initialsBuckets
      self.keyInitialsBucketsByFirstScalar = Self.makeFirstScalarRanges(of: initialsBuckets)
      self.arena = arena
      self.valueLineToKeyEntryIndex = []
      self.reverseLookupTable = .empty
      self.reverseLookupReady = false
    }

    // MARK: Public

    public let readingSeparator: Character

    /// 本 TextMap 內實際出現過條目的 entry typeID 集合。
    ///
    /// TextMap 沒有「宣告某 table 但零筆」之表示法，故「空 table」即「其 typeID 不在此集合內」。
    /// 該集合於初始化時一次算定：逐行驗證路徑直接以解析結果累加；受信任之免驗證路徑
    /// 以 VALUES 行首與欄位位置判型（與 `parseValidatedValueLine` 之四種行型別一致）。
    public private(set) var presentEntryTypes: Set<Int32>

    /// 該 entry type 在本 TextMap 內是否至少有一筆條目。
    public func hasEntries(ofType type: VanguardTrie.Trie.EntryType) -> Bool {
      presentEntryTypes.contains(type.rawValue)
    }

    public func reverseLookup(for kanji: String) -> [String]? {
      ensureReverseLookupIndex()
      guard let index = reverseLookupIndex(for: kanji) else { return nil }
      let start = Int(reverseLookupTable.lineIndexOffsets[index])
      let end = Int(reverseLookupTable.lineIndexOffsets[index + 1])
      let readings = parsedReadings(from: reverseLookupTable.lineIndexValues[start ..< end])
      return readings.isEmpty ? nil : readings
    }

    /// 清除所有 QueryBuffer 快取（node、nodeIDs、nodes、entryGroups）。
    /// 應在適當的時機呼叫，避免舊查詢結果污染新的查詢。
    public func flushCaches() {
      queryBuffer4Node.clear()
      queryBuffer4Nodes.clear()
      queryBuffer4NodeIDs.clear()
      queryBuffer4EntryGroups.clear()
    }

    /// 釋放反查索引佔用的記憶體。
    /// 關閉獨立 RevLookup 視窗後可呼叫；下次反查會自動重新建立。
    public func flushReverseLookupIndex() {
      reverseLookupReady = false
      valueLineToKeyEntryIndex.removeAll(keepingCapacity: false)
      reverseLookupTable = .empty
    }

    // MARK: Internal

    /// 索引是否真的住檔案映射區域（而非退回匿名記憶體）。
    ///
    /// 供量測與測試判別映射是否成立——退回匿名後備時行為不變、只是記憶體記在 dirty footprint 上。
    var isIndexFileBacked: Bool { arena.isFileBacked }

    // MARK: Private

    private typealias Entry = VanguardTrie.Trie.Entry
    private typealias EntryGroup = (keyArray: [String], entries: [Entry])

    private struct KeyEntry {
      let keyStart: UInt32
      let keyEnd: UInt32
      let startLine: UInt32
      let count: UInt32
      /// Precomputed reading-key segment count (number of `-`-separated sub-keys).
      /// A segment count of 1 means the key represents a single syllable.
      let segmentCount: UInt8
    }

    private struct ReverseLookupIndex {
      static let empty = Self(
        keys: [],
        lineIndexOffsets: [0],
        lineIndexValues: []
      )

      let keys: [UInt32]
      let lineIndexOffsets: [UInt32]
      let lineIndexValues: [UInt32]
    }

    /// 初聲桶：本體住 `MappedArena`，故此處只存指向區域內之指標與長度。
    private struct InitialsBucket {
      let initialsPointer: UnsafePointer<UInt8>
      let initialsCount: Int
      let nodeIDsPointer: UnsafePointer<UInt32>
      let nodeIDsCount: Int

      /// 各段首字元之位元組串（排序鍵）。
      var initialsUTF8: UnsafeBufferPointer<UInt8> {
        UnsafeBufferPointer(start: initialsPointer, count: initialsCount)
      }

      /// 本桶之節點 ID（＝排序後之 `keyEntries` 下標），恆遞增。
      var nodeIDs: UnsafeBufferPointer<UInt32> {
        UnsafeBufferPointer(start: nodeIDsPointer, count: nodeIDsCount)
      }
    }

    /// KEY_LINE_MAP 區段之容量上界：行數與初聲位元組總量。
    ///
    /// 上界以「假設該行都會被接受」計，故必然不小於 `parseKeyLineMapContent` 實際寫入之量；
    /// 差額只是映射區域內未被觸及之尾端（檔案孔洞，不佔實體頁）。
    private struct KeyLineStats {
      let lineCapacity: Int
      let initialsByteCapacity: Int
    }

    private struct PragmaBounds {
      let headerContentStart: Int
      let valuesLineStart: Int
      let valuesContentStart: Int
      let keyMapLineStart: Int
      let keyMapContentStart: Int
    }

    private struct HeaderInfo {
      let separator: Character
      let isTyping: Bool
      let defaultProbs: [Int32: Double]
    }

    private struct ChoppedColumnCandidate {
      let text: String
      let bytes: [UInt8]
    }

    private struct ChoppedColumn {
      let candidates: [ChoppedColumnCandidate]
      let firstBytes: Set<UInt8>
    }

    private static let revLookupEntryType = VanguardTrie.Trie.EntryType(rawValue: 3)
    private static let cnsEntryType = VanguardTrie.Trie.EntryType(rawValue: 7)

    private static let cacheLimit = 1_024

    private let rawData: Data
    private let isTyping: Bool
    private let defaultProbs: [Int32: Double]
    /// 承載 `valuesLineOffsets`、`keyEntries`、`keyInitialsBuckets` 與其載荷之映射區域。
    /// 各視圖只存指向區域內之指標、不擁有其記憶體，故區域之壽命由本屬性獨佔。
    private let arena: VanguardTrie.MappedArena
    private let valuesLineOffsets: VanguardTrie.ArenaArray<UInt32>
    private let valuesEndOffset: Int
    private let keyEntries: VanguardTrie.ArenaArray<KeyEntry>
    private let keyInitialsBuckets: VanguardTrie.ArenaArray<InitialsBucket>
    /// 首 scalar → 桶索引之區間（`candidateNodeIDsForChoppedColumns` 只查首 scalar 命中的桶、
    /// 取代全量掃描——狂拼大讀音桶查詢的主要開銷）。桶按初聲位元組排序，
    /// 首 scalar 相同者恆連續，故區間足以表達整份索引。
    private let keyInitialsBucketsByFirstScalar: [UInt32: Range<Int>]
    private var valueLineToKeyEntryIndex: [Int32] = []
    private var reverseLookupTable: ReverseLookupIndex = .empty
    private var reverseLookupReady: Bool = false

    private var cachedEntries: [Int: [Entry]] = [:]
    private var cachedEntriesLRUOrder: [Int] = []
    private let queryBuffer4Node: QueryBuffer<VanguardTrie.Trie.TNode?> = .init(maxCount: 2_048)
    private let queryBuffer4Nodes: QueryBuffer<[VanguardTrie.Trie.TNode]> = .init(maxCount: 2_048)
    private let queryBuffer4NodeIDs: QueryBuffer<[Int]> = .init(maxCount: 2_048)
    private let queryBuffer4EntryGroups: QueryBuffer<[EntryGroup]> = .init(maxCount: 512)
    /// 供 `getNodeIDsForKeyArray` 複用的臨時緩衝區，避免每次 cache miss 時分配新陣列。
    /// 僅在呼叫者確保單一執行緒存取 Trie 時安全（TextMap 查詢在主執行緒或序列佇列上進行）。
    private var scratchNodeIDs: [Int] = []
  }
}

// MARK: - Init Helpers

extension VanguardTrie.TextMapTrie {
  private static func locatePragmaBounds(in data: Data) throws -> PragmaBounds {
    let pragmaHeader = Array("#PRAGMA:VANGUARD_HOMA_LEXICON_HEADER".utf8)
    let pragmaValues = Array("#PRAGMA:VANGUARD_HOMA_LEXICON_VALUES".utf8)
    let pragmaKeyMap = Array("#PRAGMA:VANGUARD_HOMA_LEXICON_KEY_LINE_MAP".utf8)
    let newline: UInt8 = 0x0A

    var headerContentStart: Int?
    var valuesLineStart: Int?
    var valuesContentStart: Int?
    var keyMapLineStart: Int?
    var keyMapContentStart: Int?

    data.withUnsafeBytes { rawBuffer in
      let buffer = rawBuffer.bindMemory(to: UInt8.self)
      let total = buffer.count
      var cursor = 0

      while cursor < total {
        let lineStart = cursor
        while cursor < total, buffer[cursor] != newline {
          cursor += 1
        }
        let nextLineStart = Swift.min(cursor + 1, total)

        if lineStart < total, buffer[lineStart] == 0x23 {
          if matchPrefix(buffer, at: lineStart, count: total, prefix: pragmaHeader) {
            headerContentStart = nextLineStart
          } else if matchPrefix(buffer, at: lineStart, count: total, prefix: pragmaValues) {
            valuesLineStart = lineStart
            valuesContentStart = nextLineStart
          } else if matchPrefix(buffer, at: lineStart, count: total, prefix: pragmaKeyMap) {
            keyMapLineStart = lineStart
            keyMapContentStart = nextLineStart
          }
        }
        // Early exit once all three pragmas are found.
        if headerContentStart != nil, valuesLineStart != nil, keyMapLineStart != nil {
          break
        }
        cursor = nextLineStart
      }
    }

    guard let headerContentStart,
          let valuesLineStart,
          let valuesContentStart,
          let keyMapLineStart,
          let keyMapContentStart
    else {
      throw VanguardTrie.TrieIO.Exception.deserializationFailed(
        NSError(domain: "VanguardTrie.TextMapTrie", code: -1, userInfo: [
          NSLocalizedDescriptionKey: "TextMap missing required PRAGMA sections.",
        ])
      )
    }

    return .init(
      headerContentStart: headerContentStart,
      valuesLineStart: valuesLineStart,
      valuesContentStart: valuesContentStart,
      keyMapLineStart: keyMapLineStart,
      keyMapContentStart: keyMapContentStart
    )
  }

  private static func matchPrefix(
    _ buffer: UnsafeBufferPointer<UInt8>,
    at offset: Int,
    count: Int,
    prefix: [UInt8]
  )
    -> Bool {
    guard offset + prefix.count <= count else { return false }
    for index in 0 ..< prefix.count where buffer[offset + index] != prefix[index] {
      return false
    }
    return true
  }

  private static func validateMinimumSupportedTextMapVersion(in headerContent: String) throws {
    let versionLine = headerContent.split(
      omittingEmptySubsequences: false,
      whereSeparator: \.isNewline
    ).first.map(String.init) ?? ""
    let parts = versionLine.split(separator: "\t", omittingEmptySubsequences: false)
    guard parts.count == 2, parts[0] == "VERSION",
          parts[1].trimmingCharacters(in: .whitespaces) == "2.0"
    else {
      throw makeUnsupportedTextMapVersionError()
    }
  }

  private static func makeUnsupportedTextMapVersionError() -> VanguardTrie.TrieIO.Exception {
    VanguardTrie.TrieIO.Exception.deserializationFailed(
      NSError(domain: "VanguardTrie.TextMapTrie", code: -1, userInfo: [
        NSLocalizedDescriptionKey: "TextMap v2.0 requires an explicit VERSION 2.0 header line.",
      ])
    )
  }

  /// - Returns: 本檔 VALUES 區段實際出現過條目的 entry typeID 集合。
  ///
  /// 多數條目是「三欄之型別 C」：`詞值\t機率\ttypeID`。建置器產出的此類行若只含
  /// 可直接判讀的位元組，即以純 byte 快檢驗證、不配置 `String`（外部辭典之 67 萬行
  /// 中有七成屬此形）；其餘行才交給 `parseValidatedValueLine` 逐欄解析。快檢只接受
  /// 嚴格格式之子集，故語義與嚴格解析相同——驗不過者一律回退，不會放行。
  private static func validateValueLines(
    in data: Data,
    offsets: VanguardTrie.ArenaArray<UInt32>,
    valuesEndOffset: Int,
    isTyping: Bool,
    defaultProbs: [Int32: Double]
  )
    throws
    -> Set<Int32> {
    var presentEntryTypes: Set<Int32> = []
    for lineIndex in offsets.indices {
      let start = Int(offsets[lineIndex])
      var end = lineIndex + 1 < offsets.count ? Int(offsets[lineIndex + 1]) : valuesEndOffset
      while end > start, data[end - 1] == 0x0A || data[end - 1] == 0x0D {
        end -= 1
      }
      if let fastTypeID = fastValidateSimpleCLine(in: data, start: start, end: end) {
        presentEntryTypes.insert(fastTypeID)
        continue
      }
      if let fastSides = fastValidateSimpleBLine(in: data, start: start, end: end, isTyping: isTyping) {
        if fastSides.chs { presentEntryTypes.insert(5) }
        if fastSides.cht { presentEntryTypes.insert(6) }
        continue
      }
      if let fastTypeID = fastValidateSimpleC4Line(in: data, start: start, end: end) {
        presentEntryTypes.insert(fastTypeID)
        continue
      }
      if let fastTypeID = fastValidateSimpleDLine(in: data, start: start, end: end) {
        presentEntryTypes.insert(fastTypeID)
        continue
      }
      let line = extractString(from: data, start: start, end: end)
      do {
        let entries = try VanguardTrie.TrieIO.parseValidatedValueLine(
          line,
          isTyping: isTyping,
          defaultProbs: defaultProbs
        )
        for entry in entries {
          presentEntryTypes.insert(entry.typeID.rawValue)
        }
      } catch {
        throw VanguardTrie.TrieIO.Exception.deserializationFailed(
          NSError(domain: "VanguardTrie.TextMapTrie", code: -1, userInfo: [
            NSLocalizedDescriptionKey: "Invalid VALUES line \(lineIndex): \(error.localizedDescription)",
          ])
        )
      }
    }
    return presentEntryTypes
  }

  /// 三欄型別 B 行（`@機率\tCHS\tCHT`）之純 byte 快檢；無法證明合格時回傳 nil。
  ///
  /// 兩側 cell 只收「單一、無跳脫、無分組」之詞值：空 cell 不產生條目（BEL 佔位者回退），
  /// 非空者分別對應 typeID 5／6。含 `|`／`\\`／Cc／C1 者一律回退，交由嚴格解析判定。
  private static func fastValidateSimpleBLine(
    in data: Data,
    start: Int,
    end: Int,
    isTyping: Bool
  )
    -> (chs: Bool, cht: Bool)? {
    guard isTyping, end > start, data[start] == 0x40 else { return nil } // '@'
    var tabs = [Int]()
    var index = start
    while index < end {
      let byte = data[index]
      if byte == 0x09 {
        tabs.append(index)
        if tabs.count > 2 { return nil }
      } else if byte < 0x20 || byte == 0x7F {
        return nil
      } else if byte == 0xC2, index + 1 < end, (0x80 ... 0x9F).contains(data[index + 1]) {
        return nil
      }
      index += 1
    }
    guard tabs.count == 2, tabs[0] > start + 1, tabs[1] > tabs[0] + 1, tabs[1] < end - 1 else {
      return nil
    }
    guard isValidFastProbability(data, start: start + 1, end: tabs[0]) else { return nil }
    func isSimpleCell(_ lower: Int, _ upper: Int) -> Bool {
      guard upper > lower else { return true } // 空 cell 合法（不產生條目）
      for byteIndex in lower ..< upper {
        let byte = data[byteIndex]
        if byte == 0x5C || byte == 0x7C { return false } // \ 或 |
        if byte < 0x20 || byte == 0x7F { return false }
        if byte == 0xC2, byteIndex + 1 < upper, (0x80 ... 0x9F).contains(data[byteIndex + 1]) {
          return false
        }
      }
      return true
    }
    guard isSimpleCell(tabs[0] + 1, tabs[1]), isSimpleCell(tabs[1] + 1, end) else { return nil }
    return (chs: tabs[1] > tabs[0] + 1, cht: end > tabs[1] + 1)
  }

  /// 三欄型別 C 行之純 byte 快檢；無法證明合格時回傳 nil，交由嚴格解析處置。
  ///
  /// 接受條件（皆為嚴格解析之充分條件）：
  /// - 恰兩個 tab，欄位皆非空。
  /// - 詞值不含 Cc／換行（含 UTF-8 編碼之 C1），亦不以 `>`／`@`／`!` 起首。
  /// - 機率為 `-?digits(.digits)?`，總位數 ≤ 18（必為有限 Double）。
  /// - typeID 為 `-?digits` 且落於 Int32 範圍。
  private static func fastValidateSimpleCLine(in data: Data, start: Int, end: Int) -> Int32? {
    guard end > start else { return nil }
    var firstTab = -1
    var secondTab = -1
    var tabCount = 0
    var index = start
    while index < end {
      let byte = data[index]
      if byte == 0x09 {
        tabCount += 1
        if firstTab < 0 {
          firstTab = index
        } else if secondTab < 0 {
          secondTab = index
        } else {
          return nil
        }
      } else if byte < 0x20 || byte == 0x7F {
        return nil
      } else if byte == 0xC2, index + 1 < end, (0x80 ... 0x9F).contains(data[index + 1]) {
        return nil
      }
      index += 1
    }
    guard tabCount == 2, firstTab > start, secondTab > firstTab + 1, secondTab < end - 1 else {
      return nil
    }
    let firstByte = data[start]
    guard firstByte != 0x3E, firstByte != 0x40, firstByte != 0x21 else { return nil } // > @ !
    guard isValidFastProbability(data, start: firstTab + 1, end: secondTab) else { return nil }
    guard let typeID = parseFastInt32(data, start: secondTab + 1, end: end) else { return nil }
    return typeID
  }

  /// 四欄型別 C 行（含一格前文）之純 byte 快檢；無法證明合格時回傳 nil。
  private static func fastValidateSimpleC4Line(in data: Data, start: Int, end: Int) -> Int32? {
    guard end > start else { return nil }
    let firstByte = data[start]
    guard firstByte != 0x3E, firstByte != 0x40, firstByte != 0x21 else { return nil } // > @ !
    guard let tabs = fastTabOffsets(in: data, start: start, end: end), tabs.count == 3 else { return nil }
    guard tabs[0] > start, tabs[1] > tabs[0] + 1, tabs[2] > tabs[1] + 1, tabs[2] < end - 1 else {
      return nil
    }
    guard isValidFastProbability(data, start: tabs[0] + 1, end: tabs[1]) else { return nil }
    guard let typeID = parseFastInt32(data, start: tabs[1] + 1, end: tabs[2]) else { return nil }
    guard isSimpleContextCell(data, start: tabs[2] + 1, end: end) else { return nil }
    return typeID
  }

  /// 型別 D 行（`!詞值\ttypeID\t(機率\t前文)…`）之純 byte 快檢；無法證明合格時回傳 nil。
  private static func fastValidateSimpleDLine(in data: Data, start: Int, end: Int) -> Int32? {
    guard end > start, data[start] == 0x21 else { return nil } // '!'
    guard let tabs = fastTabOffsets(in: data, start: start, end: end) else { return nil }
    // 1 個 `!詞值` 欄、1 個 typeID 欄、其後成對的（機率, 前文）欄。
    let partsCount = tabs.count + 1
    guard partsCount > 4, partsCount % 2 == 0 else { return nil }
    let pairCount = (partsCount - 2) / 2
    guard (2 ... 16).contains(pairCount) else { return nil }
    guard tabs[0] > start + 1 else { return nil }
    guard isSimpleValueBytes(data, start: start + 1, end: tabs[0]) else { return nil }
    guard let typeID = parseFastInt32(data, start: tabs[0] + 1, end: tabs[1]) else { return nil }
    var pairIndex = 0
    while pairIndex < pairCount {
      let probabilityLower = tabs[1 + pairIndex * 2] + 1
      let probabilityUpper = tabs[2 + pairIndex * 2]
      let contextLower = probabilityUpper + 1
      let contextUpper = 3 + pairIndex * 2 < tabs.count ? tabs[3 + pairIndex * 2] : end
      guard isValidFastProbability(data, start: probabilityLower, end: probabilityUpper) else {
        return nil
      }
      guard isSimpleContextCell(data, start: contextLower, end: contextUpper) else { return nil }
      pairIndex += 1
    }
    return typeID
  }

  /// 收集 tab 位置；遇到 Cc／C1 即回傳 nil（該行改走嚴格解析）。
  private static func fastTabOffsets(in data: Data, start: Int, end: Int) -> [Int]? {
    var tabs = [Int]()
    var index = start
    while index < end {
      let byte = data[index]
      if byte == 0x09 {
        tabs.append(index)
      } else if byte < 0x20 || byte == 0x7F {
        return nil
      } else if byte == 0xC2, index + 1 < end, (0x80 ... 0x9F).contains(data[index + 1]) {
        return nil
      }
      index += 1
    }
    return tabs
  }

  /// 詞值欄之保守檢查：非空、無跳脫、無 Cc／C1。
  private static func isSimpleValueBytes(_ data: Data, start: Int, end: Int) -> Bool {
    guard end > start else { return false }
    for index in start ..< end {
      let byte = data[index]
      if byte == 0x5C { return false } // \
      if byte < 0x20 || byte == 0x7F { return false }
      if byte == 0xC2, index + 1 < end, (0x80 ... 0x9F).contains(data[index + 1]) { return false }
    }
    return true
  }

  /// 前文 cell：以 `|` 分為 1～2 個非空 token；`*` 只准作兩格鏈之末格。
  private static func isSimpleContextCell(_ data: Data, start: Int, end: Int) -> Bool {
    guard end > start else { return false }
    var tokenCount = 0
    var hasWildcard = false
    var lastTokenIsWildcard = false
    var tokenStart = start
    var index = start
    while index <= end {
      let atSeparator = index == end || data[index] == 0x7C
      if atSeparator {
        let tokenLength = index - tokenStart
        guard tokenLength > 0 else { return false }
        let isWildcard = tokenLength == 1 && data[tokenStart] == 0x2A
        hasWildcard = hasWildcard || isWildcard
        lastTokenIsWildcard = isWildcard
        tokenCount += 1
        guard tokenCount <= 2 else { return false }
        tokenStart = index + 1
      } else {
        let byte = data[index]
        if byte == 0x5C || byte == 0x20 { return false } // \ 或 ASCII 空白
        if byte < 0x20 || byte == 0x7F { return false }
        if byte == 0xC2, index + 1 < end, (0x80 ... 0x9F).contains(data[index + 1]) { return false }
      }
      index += 1
    }
    if hasWildcard {
      guard tokenCount == 2, lastTokenIsWildcard else { return false }
    }
    return true
  }

  /// `-?digits(.digits)?`；位數合計 ≤ 18。
  private static func isValidFastProbability(_ data: Data, start: Int, end: Int) -> Bool {
    guard end > start else { return false }
    var index = start
    if data[index] == 0x2D { // '-'
      index += 1
      guard index < end else { return false }
    }
    var digitCount = 0
    var sawDot = false
    var sawDigitAfterDot = false
    while index < end {
      let byte = data[index]
      switch byte {
      case 0x30 ... 0x39:
        digitCount += 1
        if sawDot { sawDigitAfterDot = true }
      case 0x2E where !sawDot:
        sawDot = true
      default:
        return false
      }
      index += 1
    }
    if sawDot, !sawDigitAfterDot { return false }
    return digitCount > 0 && digitCount <= 18
  }

  /// `-?digits`，落於 Int32 範圍。
  private static func parseFastInt32(_ data: Data, start: Int, end: Int) -> Int32? {
    guard end > start else { return nil }
    var index = start
    let isNegative = data[index] == 0x2D
    if isNegative {
      index += 1
      guard index < end else { return nil }
    }
    var value: Int64 = 0
    var digitCount = 0
    while index < end {
      let byte = data[index]
      guard byte >= 0x30, byte <= 0x39 else { return nil }
      digitCount += 1
      guard digitCount <= 10 else { return nil }
      value = value * 10 + Int64(byte - 0x30)
      index += 1
    }
    guard digitCount > 0 else { return nil }
    if isNegative { value = -value }
    guard value >= Int64(Int32.min), value <= Int64(Int32.max) else { return nil }
    return Int32(value)
  }

  /// 受信任、免逐行驗證之 TextMap 的 table 存在性掃描。
  ///
  /// 只讀行首與 tab 位置，不配置 `String`、亦不解析詞值。判型與 `parseValidatedValueLine`
  /// 一致：`>typeID` 且恰兩欄＝型別 A；`@機率`、恰三欄且機率為十進位、僅 TYPING＝型別 B
  /// （CHS 對 5、CHT 對 6；空 cell 與 BEL 佔位不算）；`!` 起首且至少五欄＝型別 D
  /// （typeID 在第二欄）；其餘至少三欄者＝型別 C（typeID 在第三欄）。
  /// 舊式 bare grouped line（`機率\tchs\tcht`）視同型別 B。
  private static func scanPresentEntryTypes(
    in data: Data,
    offsets: VanguardTrie.ArenaArray<UInt32>,
    valuesEndOffset: Int,
    isTyping: Bool
  )
    -> Set<Int32> {
    var result: Set<Int32> = []
    let tabByte = UInt8(ascii: "\t")
    let belByte: UInt8 = 0x07
    data.withUnsafeBytes { rawBuffer in
      let buffer = rawBuffer.bindMemory(to: UInt8.self)

      func parseInt32(from start: Int, to end: Int) -> Int32? {
        guard end > start else { return nil }
        var value: Int32 = 0
        for index in start ..< end {
          let byte = buffer[index]
          guard byte >= 0x30, byte <= 0x39 else { return nil }
          let multiplied = value.multipliedReportingOverflow(by: 10)
          guard !multiplied.overflow else { return nil }
          let added = multiplied.partialValue.addingReportingOverflow(Int32(byte - 0x30))
          guard !added.overflow else { return nil }
          value = added.partialValue
        }
        return value
      }

      /// 只接受 `-?\d+(\.\d+)?`——足以辨識 builder 產出的機率欄，且不配置 `String`。
      func isPlainDecimal(from start: Int, to end: Int) -> Bool {
        var index = start
        guard index < end else { return false }
        if buffer[index] == 0x2D {
          index += 1
        }
        var sawDigit = false
        while index < end, buffer[index] >= 0x30, buffer[index] <= 0x39 {
          sawDigit = true
          index += 1
        }
        if index < end, buffer[index] == 0x2E {
          index += 1
          while index < end, buffer[index] >= 0x30, buffer[index] <= 0x39 {
            index += 1
          }
        }
        return sawDigit && index == end
      }

      func noteGroupedCell(from cellStart: Int, to cellEnd: Int, typeID: Int32) {
        guard cellEnd > cellStart else { return }
        guard !(cellEnd - cellStart == 1 && buffer[cellStart] == belByte) else { return }
        result.insert(typeID)
      }

      for lineIndex in offsets.indices {
        let start = Int(offsets[lineIndex])
        var end = lineIndex + 1 < offsets.count ? Int(offsets[lineIndex + 1]) : valuesEndOffset
        while end > start, buffer[end - 1] == 0x0A || buffer[end - 1] == 0x0D {
          end -= 1
        }
        guard end > start else { continue }

        var tab0 = -1
        var tab1 = -1
        var tab2 = -1
        var tabCount = 0
        var cursor = start
        while cursor < end, tabCount < 4 {
          if buffer[cursor] == tabByte {
            switch tabCount {
            case 0: tab0 = cursor
            case 1: tab1 = cursor
            case 2: tab2 = cursor
            default: break
            }
            tabCount += 1
          }
          cursor += 1
        }

        switch buffer[start] {
        case 0x3E where tabCount == 1: // 型別 A：>typeID
          if let typeID = parseInt32(from: start + 1, to: tab0) {
            result.insert(typeID)
          }
        case 0x40 where tabCount == 2 && isTyping
          && isPlainDecimal(from: start + 1, to: tab0): // 型別 B：@probability
          noteGroupedCell(from: tab0 + 1, to: tab1, typeID: 5)
          noteGroupedCell(from: tab1 + 1, to: end, typeID: 6)
        case 0x21 where tabCount >= 4: // 型別 D：!value
          if let typeID = parseInt32(from: tab0 + 1, to: tab1) {
            result.insert(typeID)
          }
        default:
          // 舊式 bare grouped line：機率、CHS、CHT 三欄；第三欄不是 typeID。
          if isTyping, tabCount == 2,
             isPlainDecimal(from: start, to: tab0),
             !isPlainDecimal(from: tab0 + 1, to: tab1),
             parseInt32(from: tab1 + 1, to: end) == nil {
            noteGroupedCell(from: tab0 + 1, to: tab1, typeID: 5)
            noteGroupedCell(from: tab1 + 1, to: end, typeID: 6)
            continue
          }
          // 型別 C：value、probability、typeID（+ context）。
          guard tabCount >= 2 else { continue }
          let typeEnd = tabCount >= 3 ? tab2 : end
          if let typeID = parseInt32(from: tab1 + 1, to: typeEnd) {
            result.insert(typeID)
          }
        }
      }
    }
    return result
  }

  private static func parseHeaderContent(_ content: String) -> HeaderInfo {
    var separator: Character = "-"
    var isTyping = false
    var defaultProbs: [Int32: Double] = [:]

    content.enumerateLines { line, _ in
      let parts = line.split(separator: "\t", maxSplits: 1).map(String.init)
      guard parts.count >= 2 else { return }
      switch parts[0] {
      case "READING_SEPARATOR":
        if let character = parts[1].first {
          separator = character
        }
      case "TYPE":
        isTyping = parts[1] == "TYPING"
      default:
        guard parts[0].hasPrefix("DEFAULT_PROB_") else { return }
        let suffix = parts[0].dropFirst("DEFAULT_PROB_".count)
        guard let typeID = Int32(suffix), let probability = Double(parts[1]) else { return }
        defaultProbs[typeID] = probability
      }
    }

    return .init(separator: separator, isTyping: isTyping, defaultProbs: defaultProbs)
  }

  /// 計算 VALUES 區段之行數上界（行首數）：供 `MappedArena` 一次算定容量。
  private static func countValueLineOffsets(
    in data: Data,
    from start: Int,
    to end: Int
  )
    -> Int {
    guard end > start else { return 0 }
    var count = 0
    data.withUnsafeBytes { rawBuffer in
      let buffer = rawBuffer.bindMemory(to: UInt8.self)
      for index in start ..< end where buffer[index] == 0x0A {
        if index + 1 < end { count += 1 }
      }
    }
    return count + 1
  }

  /// 把 VALUES 區段之行首位移寫進映射區域。
  private static func fillValueLineOffsets(
    in data: Data,
    from start: Int,
    to end: Int,
    capacity: Int,
    arena: VanguardTrie.MappedArena
  )
    -> VanguardTrie.ArenaArray<UInt32> {
    let reserved = Swift.max(capacity, 1)
    var offsets = VanguardTrie.ArenaArray<UInt32>(
      base: arena.allocate(UInt32.self, count: reserved),
      capacity: reserved
    )
    guard end > start else { return offsets }
    offsets.append(UInt32(start))
    data.withUnsafeBytes { rawBuffer in
      let buffer = rawBuffer.bindMemory(to: UInt8.self)
      for index in start ..< end where buffer[index] == 0x0A {
        let nextLineStart = index + 1
        if nextLineStart < end {
          offsets.append(UInt32(nextLineStart))
        }
      }
    }
    return offsets
  }

  /// 掃出 KEY_LINE_MAP 之容量上界：行數與「各段首字元」位元組總量。
  private static func scanKeyLineStats(
    in data: Data,
    from start: Int,
    to end: Int,
    separator: Character
  )
    -> KeyLineStats {
    guard end > start else { return KeyLineStats(lineCapacity: 0, initialsByteCapacity: 0) }
    let separatorByte = separator.asciiValue ?? UInt8(ascii: "-")
    var lineCapacity = 0
    var initialsByteCapacity = 0
    data.withUnsafeBytes { rawBuffer in
      let buffer = rawBuffer.bindMemory(to: UInt8.self)
      var lineStart = start
      var cursor = start

      func processLine(_ lowerBound: Int, _ rawUpperBound: Int) {
        lineCapacity += 1
        var upperBound = rawUpperBound
        while upperBound > lowerBound, buffer[upperBound - 1] == 0x0D {
          upperBound -= 1
        }
        guard upperBound > lowerBound else { return }
        let keyEnd = firstTabPosition(in: buffer, from: lowerBound, to: upperBound) ?? upperBound
        guard keyEnd > lowerBound else { return }
        var segmentStart = lowerBound
        while true {
          let length = Swift.min(utf8SequenceLength(buffer[segmentStart]), keyEnd - segmentStart)
          if length > 0 { initialsByteCapacity += length }
          guard let next = nextSegmentStart(
            in: buffer,
            from: segmentStart,
            to: keyEnd,
            separator: separatorByte
          )
          else { break }
          segmentStart = next
        }
      }

      while cursor <= end {
        if cursor == end || buffer[cursor] == 0x0A {
          processLine(lineStart, cursor)
          lineStart = cursor + 1
        }
        cursor += 1
      }
    }
    return KeyLineStats(lineCapacity: lineCapacity, initialsByteCapacity: initialsByteCapacity)
  }

  /// 該行載荷區（至第一個 tab 為止）之中止位置。
  private static func firstTabPosition(
    in buffer: UnsafeBufferPointer<UInt8>,
    from lowerBound: Int,
    to upperBound: Int
  )
    -> Int? {
    var index = lowerBound
    while index < upperBound {
      if buffer[index] == 0x09 { return index }
      index += 1
    }
    return nil
  }

  /// 下一個「非空」段之首位置；已無者回 `nil`。
  ///
  /// 尾隨分隔符（`ㄅ-`）之後沒有段，故與 `parseKeyLineMapContent` 之取逕一致。
  private static func nextSegmentStart(
    in buffer: UnsafeBufferPointer<UInt8>,
    from segmentStart: Int,
    to keyEnd: Int,
    separator: UInt8
  )
    -> Int? {
    guard segmentStart < keyEnd else { return nil }
    var index = segmentStart
    while index < keyEnd {
      if buffer[index] == separator {
        let next = index + 1
        return next < keyEnd ? next : nil
      }
      index += 1
    }
    return nil
  }

  /// 比較兩把讀音鍵之初聲序列（各段首字元、逐位元組）。
  ///
  /// 與 `appendInitialsBytes` 取同一批位元組，故「以本函式排序」與
  /// 「以串接後之位元組排序」等價。
  private static func compareInitials(
    _ lhs: KeyEntry,
    _ rhs: KeyEntry,
    in buffer: UnsafeBufferPointer<UInt8>,
    separator: UInt8
  )
    -> Int {
    let lhsEnd = Int(lhs.keyEnd)
    let rhsEnd = Int(rhs.keyEnd)
    var lhsSegment: Int? = Int(lhs.keyStart) < lhsEnd ? Int(lhs.keyStart) : nil
    var rhsSegment: Int? = Int(rhs.keyStart) < rhsEnd ? Int(rhs.keyStart) : nil
    while let lhsPosition = lhsSegment, let rhsPosition = rhsSegment {
      let lhsLength = Swift.min(utf8SequenceLength(buffer[lhsPosition]), lhsEnd - lhsPosition)
      let rhsLength = Swift.min(utf8SequenceLength(buffer[rhsPosition]), rhsEnd - rhsPosition)
      let common = Swift.min(lhsLength, rhsLength)
      var index = 0
      while index < common {
        let lhsByte = buffer[lhsPosition + index]
        let rhsByte = buffer[rhsPosition + index]
        if lhsByte != rhsByte { return lhsByte < rhsByte ? -1 : 1 }
        index += 1
      }
      if lhsLength != rhsLength { return lhsLength < rhsLength ? -1 : 1 }
      lhsSegment = nextSegmentStart(in: buffer, from: lhsPosition, to: lhsEnd, separator: separator)
      rhsSegment = nextSegmentStart(in: buffer, from: rhsPosition, to: rhsEnd, separator: separator)
    }
    if lhsSegment == nil, rhsSegment == nil { return 0 }
    return lhsSegment == nil ? -1 : 1
  }

  /// 把某讀音鍵之「各段首字元」位元組串寫到目的地，回傳寫入長度。
  private static func appendInitialsBytes(
    of entry: KeyEntry,
    in buffer: UnsafeBufferPointer<UInt8>,
    separator: UInt8,
    to destination: UnsafeMutablePointer<UInt8>
  )
    -> Int {
    let keyEnd = Int(entry.keyEnd)
    guard Int(entry.keyStart) < keyEnd else { return 0 }
    var segmentStart = Int(entry.keyStart)
    var written = 0
    while true {
      let length = Swift.min(utf8SequenceLength(buffer[segmentStart]), keyEnd - segmentStart)
      for offset in 0 ..< length {
        destination[written] = buffer[segmentStart + offset]
        written += 1
      }
      guard let next = nextSegmentStart(
        in: buffer,
        from: segmentStart,
        to: keyEnd,
        separator: separator
      )
      else { return written }
      segmentStart = next
    }
  }

  /// 由（已按初聲位元組排序之）桶表建出「首 scalar → 桶索引區間」。
  private static func makeFirstScalarRanges(
    of buckets: VanguardTrie.ArenaArray<InitialsBucket>
  )
    -> [UInt32: Range<Int>] {
    var result: [UInt32: Range<Int>] = [:]
    var runStart = 0
    var runScalar: UInt32?
    for index in 0 ..< buckets.count {
      let scalar = firstScalarValue(of: buckets[index].initialsUTF8)
      guard index > 0 else {
        runScalar = scalar
        continue
      }
      guard scalar != runScalar else { continue }
      if let runScalar { result[runScalar] = runStart ..< index }
      runStart = index
      runScalar = scalar
    }
    if let runScalar, buckets.count > runStart {
      result[runScalar] = runStart ..< buckets.count
    }
    return result
  }

  /// 解析非負十進位 `UInt32`；不接受正負號、空白或非 ASCII 數字。
  private static func parseDecimalUInt32(
    _ buffer: UnsafeBufferPointer<UInt8>,
    from start: Int,
    to end: Int
  )
    -> UInt32? {
    guard end > start else { return nil }
    var result: UInt32 = 0
    for index in start ..< end {
      let byte = buffer[index]
      guard byte >= 0x30, byte <= 0x39 else { return nil }
      let (multiplied, multiplyOverflow) = result.multipliedReportingOverflow(by: 10)
      guard !multiplyOverflow else { return nil }
      let (added, addOverflow) = multiplied.addingReportingOverflow(UInt32(byte - 0x30))
      guard !addOverflow else { return nil }
      result = added
    }
    return result
  }

  private static func parseKeyLineMapContent(
    in data: Data,
    from start: Int,
    to end: Int,
    separator: Character,
    stats: KeyLineStats,
    arena: VanguardTrie.MappedArena
  )
    -> (VanguardTrie.ArenaArray<KeyEntry>, VanguardTrie.ArenaArray<InitialsBucket>) {
    let entryCapacity = Swift.max(stats.lineCapacity, 1)
    var entries = VanguardTrie.ArenaArray<KeyEntry>(
      base: arena.allocate(KeyEntry.self, count: entryCapacity),
      capacity: entryCapacity
    )
    guard end >= start, stats.lineCapacity > 0 else {
      let emptyBuckets = VanguardTrie.ArenaArray<InitialsBucket>(
        base: arena.allocate(InitialsBucket.self, count: 1),
        capacity: 0
      )
      return (entries, emptyBuckets)
    }

    let separatorByte = separator.asciiValue ?? UInt8(ascii: "-")
    let newline: UInt8 = 0x0A

    data.withUnsafeBytes { rawBuffer in
      let buffer = rawBuffer.bindMemory(to: UInt8.self)
      var lineStart = start
      var cursor = start

      func processLine(_ lowerBound: Int, _ rawUpperBound: Int) {
        var upperBound = rawUpperBound
        while upperBound > lowerBound, buffer[upperBound - 1] == 0x0D {
          upperBound -= 1
        }
        guard upperBound > lowerBound else { return }
        guard let firstTab = firstTabPosition(in: buffer, from: lowerBound, to: upperBound),
              let secondTab = firstTabPosition(in: buffer, from: firstTab + 1, to: upperBound)
        else { return }
        guard firstTab > lowerBound else { return }
        guard let startLine = parseDecimalUInt32(buffer, from: firstTab + 1, to: secondTab),
              let count = parseDecimalUInt32(buffer, from: secondTab + 1, to: upperBound)
        else { return }

        var segmentCount: UInt8 = 1
        for position in lowerBound ..< firstTab where buffer[position] == separatorByte {
          if segmentCount < UInt8.max { segmentCount += 1 }
        }
        entries.append(KeyEntry(
          keyStart: UInt32(lowerBound),
          keyEnd: UInt32(firstTab),
          startLine: startLine,
          count: count,
          segmentCount: segmentCount
        ))
      }

      while cursor <= end {
        if cursor == end || buffer[cursor] == newline {
          processLine(lineStart, cursor)
          lineStart = cursor + 1
        }
        cursor += 1
      }
    }

    // 排序鍵為完整讀音鍵之位元組（與 `binarySearchIndex` 之比較同法）。
    data.withUnsafeBytes { rawBuffer in
      let sortBuffer = rawBuffer.bindMemory(to: UInt8.self)
      entries.sort { lhs, rhs in
        let lhsStart = Int(lhs.keyStart)
        let rhsStart = Int(rhs.keyStart)
        let lhsLength = Int(lhs.keyEnd - lhs.keyStart)
        let rhsLength = Int(rhs.keyEnd - rhs.keyStart)
        let minLength = Swift.min(lhsLength, rhsLength)
        var index = 0
        while index < minLength {
          let lhsByte = sortBuffer[lhsStart + index]
          let rhsByte = sortBuffer[rhsStart + index]
          if lhsByte < rhsByte { return true }
          if lhsByte > rhsByte { return false }
          index += 1
        }
        return lhsLength < rhsLength
      }
    }

    // 分桶：以「按初聲序列排序之下標置換」取代逐桶的 `[UInt8]: [UInt32]` 字典。
    // 排序後初聲相同者恆連續，故一趟掃描即可切出各桶，且桶之次序即初聲之位元組序。
    let entryCount = entries.count
    var initialsSortKeys = VanguardTrie.ArenaArray<UInt64>(
      base: arena.allocate(UInt64.self, count: entryCapacity),
      capacity: entryCapacity
    )
    let permutationCapacity = Swift.max(entryCount, 1)
    var permutation = VanguardTrie.ArenaArray<UInt32>(
      base: arena.allocate(UInt32.self, count: permutationCapacity),
      capacity: permutationCapacity
    )
    // 初聲序列之前 8 bytes（右對齊大端、零填充）：供分桶排序先行比較。
    // 前 N bytes 相同者恆得相同之值，且「較短之初聲」其值亦較小——與逐位元組之字典序一致。
    // 此趟必須在 `entries` 排序之後：排序鍵隨下標而異。
    data.withUnsafeBytes { rawBuffer in
      let keyBuffer = rawBuffer.bindMemory(to: UInt8.self)
      for entry in entries {
        var sortKey: UInt64 = 0
        var keyByteCount = 0
        let keyEnd = Int(entry.keyEnd)
        var segmentStart = Int(entry.keyStart)
        while segmentStart < keyEnd {
          let length = Swift.min(utf8SequenceLength(keyBuffer[segmentStart]), keyEnd - segmentStart)
          var offset = 0
          while offset < length, keyByteCount < 8 {
            sortKey = (sortKey << 8) | UInt64(keyBuffer[segmentStart + offset])
            keyByteCount += 1
            offset += 1
          }
          guard let next = nextSegmentStart(
            in: keyBuffer,
            from: segmentStart,
            to: keyEnd,
            separator: separatorByte
          )
          else { break }
          segmentStart = next
        }
        // 左對齊：首 byte 恆落於最高位，故「較短之初聲」其值亦較小，
        // 與逐位元組之字典序一致（右對齊之大端數則會令長度凌駕於內容之上）。
        sortKey <<= 8 * (8 - keyByteCount)
        initialsSortKeys.append(sortKey)
      }
    }
    for index in 0 ..< entryCount {
      permutation.append(UInt32(index))
    }
    data.withUnsafeBytes { rawBuffer in
      let sortBuffer = rawBuffer.bindMemory(to: UInt8.self)
      permutation.sort { lhs, rhs in
        let lhsKey = initialsSortKeys[Int(lhs)]
        let rhsKey = initialsSortKeys[Int(rhs)]
        if lhsKey != rhsKey { return lhsKey < rhsKey }
        let comparison = compareInitials(
          entries[Int(lhs)],
          entries[Int(rhs)],
          in: sortBuffer,
          separator: separatorByte
        )
        if comparison != 0 { return comparison < 0 }
        return lhs < rhs
      }
    }

    let bucketCapacity = Swift.max(entryCount, 1)
    var buckets = VanguardTrie.ArenaArray<InitialsBucket>(
      base: arena.allocate(InitialsBucket.self, count: bucketCapacity),
      capacity: bucketCapacity
    )
    let initialsCapacity = Swift.max(stats.initialsByteCapacity, 1)
    let initialsBase = arena.allocate(UInt8.self, count: initialsCapacity)
    let nodeIDCapacity = Swift.max(entryCount, 1)
    let nodeIDBase = arena.allocate(UInt32.self, count: nodeIDCapacity)
    var initialsUsed = 0
    var nodeIDsUsed = 0

    data.withUnsafeBytes { rawBuffer in
      let scanBuffer = rawBuffer.bindMemory(to: UInt8.self)
      var runStart = 0
      while runStart < entryCount {
        let headIndex = Int(permutation[runStart])
        var runEnd = runStart + 1
        while runEnd < entryCount {
          let candidateIndex = Int(permutation[runEnd])
          let comparison = compareInitials(
            entries[headIndex],
            entries[candidateIndex],
            in: scanBuffer,
            separator: separatorByte
          )
          if comparison != 0 { break }
          runEnd += 1
        }

        let initialsPointer = initialsBase + initialsUsed
        let initialsLength = appendInitialsBytes(
          of: entries[headIndex],
          in: scanBuffer,
          separator: separatorByte,
          to: initialsPointer
        )
        initialsUsed += initialsLength

        let nodeIDsPointer = nodeIDBase + nodeIDsUsed
        var writeIndex = 0
        for offset in runStart ..< runEnd {
          nodeIDsPointer[writeIndex] = permutation[offset]
          writeIndex += 1
        }
        nodeIDsUsed += writeIndex

        buckets.append(InitialsBucket(
          initialsPointer: UnsafePointer(initialsPointer),
          initialsCount: initialsLength,
          nodeIDsPointer: UnsafePointer(nodeIDsPointer),
          nodeIDsCount: writeIndex
        ))
        runStart = runEnd
      }
    }

    return (entries, buckets)
  }

  private static func buildLineOwnerIndex(
    keyEntries: VanguardTrie.ArenaArray<KeyEntry>,
    valueLineCount: Int
  )
    -> [Int32] {
    guard valueLineCount > 0 else { return [] }
    var lineOwners = Array(repeating: Int32(-1), count: valueLineCount)
    for (keyEntryIndex, keyEntry) in keyEntries.enumerated() {
      let start = Int(keyEntry.startLine)
      let end = Swift.min(start + Int(keyEntry.count), valueLineCount)
      for lineIndex in start ..< end {
        lineOwners[lineIndex] = Int32(keyEntryIndex)
      }
    }
    return lineOwners
  }

  /// Sequential-pass reverse-lookup table builder.
  ///
  /// Replaces the previous random-access-per-key implementation.
  /// Now makes a single sequential walk over VALUES using the pre-built
  /// `valueLineToKeyEntryIndex` to look up the owning key for each line,
  /// and extracts ideographic characters via byte-level scanning (no full
  /// `parseValueLine` or per-line `String` allocation for the line body).
  private static func buildReverseLookupTable(
    in data: Data,
    keyEntries: VanguardTrie.ArenaArray<KeyEntry>,
    valueLineOffsets: VanguardTrie.ArenaArray<UInt32>,
    valuesEndOffset: Int,
    valueLineToKeyEntryIndex: [Int32],
    isTyping: Bool,
    defaultProbs: [Int32: Double],
    separator: Character
  )
    -> ReverseLookupIndex {
    // UInt32 scalar values as dictionary keys to avoid per-character String allocations.
    var charToLineIndices: [UInt32: [UInt32]] = [:]

    for lineIndex in 0 ..< valueLineOffsets.count {
      let keyEntryIndex = Int(valueLineToKeyEntryIndex[lineIndex])
      guard keyEntryIndex >= 0, keyEntryIndex < keyEntries.count else { continue }
      let keyEntry = keyEntries[keyEntryIndex]
      let isSingleSegment = keyEntry.segmentCount == 1

      let start = Int(valueLineOffsets[lineIndex])
      var end = lineIndex + 1 < valueLineOffsets.count
        ? Int(valueLineOffsets[lineIndex + 1])
        : valuesEndOffset
      while end > start, data[end - 1] == 0x0A || data[end - 1] == 0x0D {
        end -= 1
      }
      guard end > start else { continue }

      let chars = collectReverseLookupCharsFromLine(
        in: data,
        start: start,
        end: end,
        isTyping: isTyping,
        includeGroupedTypingLine: isSingleSegment
      )
      for sv in chars {
        charToLineIndices[sv, default: []].append(UInt32(lineIndex))
      }
    }

    let sortedScalars = charToLineIndices.keys.sorted()
    let totalLineIndices = charToLineIndices.values.reduce(0) { $0 + $1.count }

    var keys: [UInt32] = []
    keys.reserveCapacity(sortedScalars.count)
    var lineIndexOffsets: [UInt32] = [0]
    var lineIndexValues: [UInt32] = []
    lineIndexValues.reserveCapacity(totalLineIndices)

    for scalarValue in sortedScalars {
      let sortedLineIndices = charToLineIndices[scalarValue]!.sorted()
      var deduplicatedLineIndices: [UInt32] = []
      deduplicatedLineIndices.reserveCapacity(sortedLineIndices.count)
      for currentLineIndex in sortedLineIndices
        where deduplicatedLineIndices.last != currentLineIndex {
        deduplicatedLineIndices.append(currentLineIndex)
      }

      keys.append(scalarValue)
      lineIndexValues.append(contentsOf: deduplicatedLineIndices)
      lineIndexOffsets.append(UInt32(lineIndexValues.count))
    }

    return ReverseLookupIndex(
      keys: keys,
      lineIndexOffsets: lineIndexOffsets,
      lineIndexValues: lineIndexValues
    )
  }

  // MARK: - Byte-Level Reverse-Lookup Char Extraction

  /// Byte-level scanner that extracts ideographic characters from a single
  /// VALUES line without allocating a full `String` for the line body or
  /// building complete `Entry` structs.
  ///
  /// Handles all three TextMap line formats (A / B / C) and legacy compat
  /// formats directly on `Data` bytes.
  private static func collectReverseLookupCharsFromLine(
    in data: Data,
    start: Int,
    end: Int,
    isTyping: Bool,
    includeGroupedTypingLine: Bool
  )
    -> [UInt32] {
    guard end > start else { return [] }
    let tab: UInt8 = 0x09

    // --- Locate tab positions (up to 3 tabs needed) ---
    let tabPositions: [Int] = data.withUnsafeBytes { rawBuffer in
      let buffer = rawBuffer.bindMemory(to: UInt8.self)
      var tabs: [Int] = []
      var cursor = start
      while cursor < end, tabs.count < 4 {
        if buffer[cursor] == tab { tabs.append(cursor) }
        cursor += 1
      }
      return tabs
    }

    // --- Determine format by first byte ---
    let firstByte = data[start]

    if firstByte == 0x3E, tabPositions.count >= 1 { // '>' = Format A
      // `>typeID\tgroupedCell`
      let typeIDStart = start + 1
      let typeIDEnd = tabPositions[0]
      let typeIDRaw = parsePositiveInt32(from: data, start: typeIDStart, end: typeIDEnd) ?? -1

      let cellStart = tabPositions[0] + 1
      let cellEnd = end

      if typeIDRaw == cnsEntryType.rawValue {
        return collectCharsFromGroupedCellBytes(
          in: data, start: cellStart, end: cellEnd, ideographicOnly: false
        )
      } else if includeGroupedTypingLine {
        return collectCharsFromGroupedCellBytes(
          in: data, start: cellStart, end: cellEnd, ideographicOnly: true
        )
      }
      return []
    }

    if firstByte == 0x40, tabPositions.count >= 2, isTyping { // '@' = Format B
      // `@prob\tchsCell\tchtCell`
      guard includeGroupedTypingLine else { return [] }
      var chars: [UInt32] = []
      let chsStart = tabPositions[0] + 1
      let chsEnd = tabPositions[1]
      chars.append(contentsOf: collectCharsFromGroupedCellBytes(
        in: data, start: chsStart, end: chsEnd, ideographicOnly: true
      ))
      let chtStart = tabPositions[1] + 1
      let chtEnd = tabPositions.count >= 3 ? tabPositions[2] : end
      chars.append(contentsOf: collectCharsFromGroupedCellBytes(
        in: data, start: chtStart, end: chtEnd, ideographicOnly: true
      ))
      return chars
    }

    if firstByte == 0x21, tabPositions.count == 4 { // '!' = Format D
      // `!value\ttypeID\tprob\tcontext[…]`；此掃描器只需 value 與 typeID。
      let typeIDRaw = parsePositiveInt32(
        from: data,
        start: tabPositions[0] + 1,
        end: tabPositions[1]
      ) ?? -1
      guard typeIDRaw == cnsEntryType.rawValue else { return [] }
      return collectCharsFromPlainCellBytes(
        in: data,
        start: start + 1,
        end: tabPositions[0],
        ideographicOnly: false
      )
    }

    // --- Format C: `value\tprob\ttypeID[\tprevious]` ---
    // --- Legacy 4-column / bare numeric grouped (TYPING only) ---

    // Legacy bare numeric grouped: `prob\tchsCell\tchtCell` (TYPING, first cell parses as Double)
    if isTyping, includeGroupedTypingLine, tabPositions.count >= 2,
       data[start] >= 0x30, data[start] <= 0x39 || data[start] == 0x2D {
      var chars: [UInt32] = []
      let chsStart = tabPositions[0] + 1
      let chsEnd = tabPositions[1]
      chars.append(contentsOf: collectCharsFromGroupedCellBytes(
        in: data, start: chsStart, end: chsEnd, ideographicOnly: true
      ))
      let chtStart = tabPositions[1] + 1
      let chtEnd = tabPositions.count >= 3 ? tabPositions[2] : end
      chars.append(contentsOf: collectCharsFromGroupedCellBytes(
        in: data, start: chtStart, end: chtEnd, ideographicOnly: true
      ))
      return chars
    }

    // Legacy 4-column: `chsValue\tchsProb\tchtValue\tchtProb` (TYPING only)
    if isTyping, includeGroupedTypingLine, tabPositions.count >= 3 {
      var chars: [UInt32] = []
      let chsValEnd = tabPositions[0]
      chars.append(contentsOf: collectCharsFromPlainCellBytes(
        in: data, start: start, end: chsValEnd, ideographicOnly: true
      ))
      let chtValStart = tabPositions[1] + 1
      let chtValEnd = tabPositions[2]
      chars.append(contentsOf: collectCharsFromPlainCellBytes(
        in: data, start: chtValStart, end: chtValEnd, ideographicOnly: true
      ))
      return chars
    }

    // Format C: `value\tprob\ttypeID[\tprevious]` (minimum 2 tabs = 3 fields)
    if tabPositions.count >= 2 {
      let typeIDStart = tabPositions[1] + 1
      let typeIDEnd = tabPositions.count >= 3 ? tabPositions[2] : end
      let typeIDRaw = parsePositiveInt32(from: data, start: typeIDStart, end: typeIDEnd) ?? -1

      let valueStart = start
      let valueEnd = tabPositions[0]

      if typeIDRaw == cnsEntryType.rawValue {
        return collectCharsFromPlainCellBytes(
          in: data, start: valueStart, end: valueEnd, ideographicOnly: false
        )
      } else if includeGroupedTypingLine {
        return collectCharsFromPlainCellBytes(
          in: data, start: valueStart, end: valueEnd, ideographicOnly: true
        )
      }
      return []
    }

    return []
  }

  /// Extract characters from a **plain** cell (no pipe-escaping).
  /// - Parameter ideographicOnly: if `true`, only ideographic scalars are kept;
  ///   if `false`, every scalar is returned.
  /// - Returns: Array of UInt32 scalar values (avoids per-character String allocation).
  private static func collectCharsFromPlainCellBytes(
    in data: Data,
    start: Int,
    end: Int,
    ideographicOnly: Bool
  )
    -> [UInt32] {
    guard end > start else { return [] }
    var result: [UInt32] = []
    data.withUnsafeBytes { rawBuffer in
      let buffer = rawBuffer.bindMemory(to: UInt8.self)
      var i = start
      while i < end {
        let byte = buffer[i]
        let len = utf8SequenceLength(byte)
        guard len > 0, i + len <= end else { i += 1; continue }
        if len == 1 { i += 1; continue } // ASCII, skip
        // Decode raw UInt32 + fast CJK range check instead of Unicode.Scalar + isIdeographic.
        let sv = decodeUTF8ScalarValue(from: buffer, at: i, length: len)
        if !ideographicOnly || isFastCJKIdeographic(sv) {
          result.append(sv)
        }
        i += len
      }
    }
    return result
  }

  /// Extract characters from a **grouped** cell (pipe-separated, backslash-escaped).
  /// - Parameter ideographicOnly: if `true`, only ideographic scalars are kept;
  ///   if `false`, every decoded scalar is returned.
  /// - Returns: Array of UInt32 scalar values (single-pass scan, no pre-scan, no String allocation).
  private static func collectCharsFromGroupedCellBytes(
    in data: Data,
    start: Int,
    end: Int,
    ideographicOnly: Bool
  )
    -> [UInt32] {
    guard end > start else { return [] }
    var result: [UInt32] = []
    // Single-pass scan handles escape/separator inline; no pre-scan needed.
    data.withUnsafeBytes { rawBuffer in
      let buffer = rawBuffer.bindMemory(to: UInt8.self)
      var i = start
      while i < end {
        let byte = buffer[i]
        if byte == 0x5C { // '\\' escape: skip this and the next byte
          i += 2
          continue
        }
        if byte == 0x7C { // '|' separator
          i += 1
          continue
        }
        let len = utf8SequenceLength(byte)
        guard len > 0, i + len <= end else { i += 1; continue }
        if len == 1 { i += 1; continue }
        // Decode raw UInt32 + fast CJK range check.
        let sv = decodeUTF8ScalarValue(from: buffer, at: i, length: len)
        if !ideographicOnly || isFastCJKIdeographic(sv) {
          result.append(sv)
        }
        i += len
      }
    }
    return result
  }

  // MARK: - Lightweight Parsing Helpers

  /// Returns the length of a UTF-8 sequence given its leading byte.
  /// Returns 0 if the byte is a continuation byte or invalid.
  @inline(__always)
  private static func utf8SequenceLength(_ byte: UInt8) -> Int {
    if byte & 0x80 == 0 { return 1 }
    if byte & 0xE0 == 0xC0 { return 2 }
    if byte & 0xF0 == 0xE0 { return 3 }
    if byte & 0xF8 == 0xF0 { return 4 }
    return 0 // continuation byte or invalid
  }

  /// Decodes a Unicode scalar from a UTF-8 buffer at a given offset.
  @inline(__always)
  private static func decodeUTF8Scalar(
    from buffer: UnsafeBufferPointer<UInt8>,
    at offset: Int,
    length: Int
  )
    -> Unicode.Scalar {
    let fallback: Unicode.Scalar = "\u{FFFD}"
    switch length {
    case 1:
      return Unicode.Scalar(buffer[offset]) // ?? fallback
    case 2:
      return Unicode.Scalar(
        (UInt32(buffer[offset] & 0x1F) << 6) |
          UInt32(buffer[offset + 1] & 0x3F)
      ) ?? fallback
    case 3:
      return Unicode.Scalar(
        (UInt32(buffer[offset] & 0x0F) << 12) |
          (UInt32(buffer[offset + 1] & 0x3F) << 6) |
          UInt32(buffer[offset + 2] & 0x3F)
      ) ?? fallback
    case 4:
      return Unicode.Scalar(
        (UInt32(buffer[offset] & 0x07) << 18) |
          (UInt32(buffer[offset + 1] & 0x3F) << 12) |
          (UInt32(buffer[offset + 2] & 0x3F) << 6) |
          UInt32(buffer[offset + 3] & 0x3F)
      ) ?? fallback
    default:
      return fallback
    }
  }

  // Decodes raw UInt32 scalar value without Unicode.Scalar allocation.
  @inline(__always)
  private static func decodeUTF8ScalarValue(
    from buffer: UnsafeBufferPointer<UInt8>,
    at offset: Int,
    length: Int
  )
    -> UInt32 {
    switch length {
    case 1:
      return UInt32(buffer[offset])
    case 2:
      return (UInt32(buffer[offset] & 0x1F) << 6) |
        UInt32(buffer[offset + 1] & 0x3F)
    case 3:
      return (UInt32(buffer[offset] & 0x0F) << 12) |
        (UInt32(buffer[offset + 1] & 0x3F) << 6) |
        UInt32(buffer[offset + 2] & 0x3F)
    case 4:
      return (UInt32(buffer[offset] & 0x07) << 18) |
        (UInt32(buffer[offset + 1] & 0x3F) << 12) |
        (UInt32(buffer[offset + 2] & 0x3F) << 6) |
        UInt32(buffer[offset + 3] & 0x3F)
    default:
      return 0xFFFD
    }
  }

  /// Fast CJK ideographic range check.
  /// Covers all CJK Unified Ideographs blocks (Extensions A–I) and compatibility blocks.
  /// CNS-only entries bypass this check entirely via `ideographicOnly: false`,
  /// so PUA / surrogate-pair CNS characters are always captured.
  @inline(__always)
  private static func isFastCJKIdeographic(_ scalarValue: UInt32) -> Bool {
    (scalarValue >= 0x3400 && scalarValue <= 0x4DBF) // Extension A
      || (scalarValue >= 0x4E00 && scalarValue <= 0x9FFF) // Unified
      || (scalarValue >= 0xF900 && scalarValue <= 0xFAFF) // Compatibility
      || (scalarValue >= 0x20000 && scalarValue <= 0x2A6DF) // Extension B
      || (scalarValue >= 0x2A700 && scalarValue <= 0x2B73F) // Extension C
      || (scalarValue >= 0x2B740 && scalarValue <= 0x2B81F) // Extension D
      || (scalarValue >= 0x2B820 && scalarValue <= 0x2CEAF) // Extension E
      || (scalarValue >= 0x2CEB0 && scalarValue <= 0x2EBEF) // Extension F
      || (scalarValue >= 0x30000 && scalarValue <= 0x3134F) // Extension G
      || (scalarValue >= 0x31350 && scalarValue <= 0x323AF) // Extension H
      || (scalarValue >= 0x2EBF0 && scalarValue <= 0x2EE5F) // Extension I
      || (scalarValue >= 0x2F800 && scalarValue <= 0x2FA1F) // Compatibility Supplement
  }

  /// Parses a positive Int32 from a byte range without String allocation.
  @inline(__always)
  private static func parsePositiveInt32(from data: Data, start: Int, end: Int) -> Int32? {
    guard end > start else { return nil }
    let count = end - start
    guard count <= 10 else { return nil } // Max digits for Int32
    return data.withUnsafeBytes { rawBuffer in
      let buffer = rawBuffer.bindMemory(to: UInt8.self)
      var result: Int32 = 0
      for i in start ..< end {
        let byte = buffer[i]
        guard byte >= 0x30, byte <= 0x39 else { return nil as Int32? } // '0'..'9'
        result = result &* 10 &+ Int32(byte &- 0x30)
      }
      return result
    }
  }

  private static func extractString(from data: Data, start: Int, end: Int) -> String {
    guard end > start else { return "" }
    return String(decoding: data[start ..< end], as: UTF8.self)
  }
}

// MARK: - Query Helpers

extension VanguardTrie.TextMapTrie {
  private var reverseLookupNodeIDOffset: Int { keyEntries.count + 1 }

  /// 確保反查索引已建立；若尚未建立，則從 rawData 重建 `valueLineToKeyEntryIndex` 與 `reverseLookupTable`。
  /// 此函式為 public，讓上層（如 RevLookup 視窗）可在使用者開啟視窗前預先載入索引。
  public func ensureReverseLookupIndex() {
    guard !reverseLookupReady else { return }
    let owners = Self.buildLineOwnerIndex(
      keyEntries: keyEntries,
      valueLineCount: valuesLineOffsets.count
    )
    valueLineToKeyEntryIndex = owners
    reverseLookupTable = Self.buildReverseLookupTable(
      in: rawData,
      keyEntries: keyEntries,
      valueLineOffsets: valuesLineOffsets,
      valuesEndOffset: valuesEndOffset,
      valueLineToKeyEntryIndex: owners,
      isTyping: isTyping,
      defaultProbs: defaultProbs,
      separator: readingSeparator
    )
    reverseLookupReady = true
  }

  private func resolveKey(for keyEntry: KeyEntry) -> String {
    TrieStringPool.shared.internKey(
      Self.extractString(from: rawData, start: Int(keyEntry.keyStart), end: Int(keyEntry.keyEnd))
    )
  }

  private func resolveKeyArray(for keyEntry: KeyEntry) -> [String] {
    TrieStringOperationCache.shared.getCachedSplit(
      resolveKey(for: keyEntry),
      separator: readingSeparator
    )
  }

  private func extractValueLine(at lineIndex: Int) -> String {
    guard lineIndex >= 0, lineIndex < valuesLineOffsets.count else { return "" }
    let start = Int(valuesLineOffsets[lineIndex])
    var end = lineIndex + 1 < valuesLineOffsets.count
      ? Int(valuesLineOffsets[lineIndex + 1])
      : valuesEndOffset
    while end > start, rawData[end - 1] == 0x0A || rawData[end - 1] == 0x0D {
      end -= 1
    }
    guard end > start else { return "" }
    return Self.extractString(from: rawData, start: start, end: end)
  }

  private func parsedEntries(for keyEntryIndex: Int, entryLimit: Int? = nil) -> [Entry] {
    guard keyEntryIndex >= 0, keyEntryIndex < keyEntries.count else { return [] }
    let keyEntry = keyEntries[keyEntryIndex]
    if let limit = entryLimit {
      // 限量解析須繞過全量快取：同一讀音之完整查詢仍可能要求全部詞條。
      let endLine = Swift.min(Int(keyEntry.startLine) + Int(keyEntry.count), valuesLineOffsets.count)
      var limited: [Entry] = []
      limited.reserveCapacity(limit)
      for lineIndex in Int(keyEntry.startLine) ..< endLine {
        for entry in VanguardTrie.TrieIO.parseValueLine(
          extractValueLine(at: lineIndex),
          isTyping: isTyping,
          defaultProbs: defaultProbs
        ) {
          if limited.count >= limit { break }
          limited.append(entry)
        }
        if limited.count >= limit { break }
      }
      return limited
    }
    let cacheKey = Int(keyEntry.keyStart)
    if let cached = cachedEntries[cacheKey] {
      // Promote to MRU position.
      if let idx = cachedEntriesLRUOrder.firstIndex(of: cacheKey) {
        cachedEntriesLRUOrder.remove(at: idx)
        cachedEntriesLRUOrder.append(cacheKey)
      }
      return cached
    }

    var result: [Entry] = []
    result.reserveCapacity(Int(keyEntry.count))
    let endLine = Swift.min(Int(keyEntry.startLine) + Int(keyEntry.count), valuesLineOffsets.count)
    for lineIndex in Int(keyEntry.startLine) ..< endLine {
      result.append(contentsOf: VanguardTrie.TrieIO.parseValueLine(
        extractValueLine(at: lineIndex),
        isTyping: isTyping,
        defaultProbs: defaultProbs
      ))
    }

    // Evict LRU entry when at capacity.
    if cachedEntriesLRUOrder.count >= Self.cacheLimit {
      let lruKey = cachedEntriesLRUOrder.removeFirst()
      cachedEntries.removeValue(forKey: lruKey)
    }
    cachedEntries[cacheKey] = result
    cachedEntriesLRUOrder.append(cacheKey)
    return result
  }

  private func filteredEntryGroup(
    for keyEntryIndex: Int,
    filterType: VanguardTrie.Trie.EntryType,
    entryLimit: Int? = nil
  )
    -> EntryGroup? {
    guard keyEntryIndex >= 0, keyEntryIndex < keyEntries.count else { return nil }
    let filteredEntries = switch filterType.isEmpty {
    case true: parsedEntries(for: keyEntryIndex, entryLimit: entryLimit)
    case false: parsedEntries(for: keyEntryIndex, entryLimit: entryLimit).filter {
        filterMatches(
          entryType: $0.typeID,
          filter: filterType
        )
      }
    }
    guard !filteredEntries.isEmpty else { return nil }
    return (resolveKeyArray(for: keyEntries[keyEntryIndex]), filteredEntries)
  }

  private func binarySearchIndex(for key: String) -> Int? {
    let keyUTF8 = Array(key.utf8)
    var lowerBound = 0
    var upperBound = keyEntries.count - 1
    while lowerBound <= upperBound {
      let middle = lowerBound + (upperBound - lowerBound) / 2
      let middleEntry = keyEntries[middle]
      let comparison = rawData.compareUTF8Range(
        Int(middleEntry.keyStart) ..< Int(middleEntry.keyEnd),
        with: keyUTF8
      )
      if comparison < 0 {
        lowerBound = middle + 1
      } else if comparison > 0 {
        upperBound = middle - 1
      } else {
        return middle
      }
    }
    return nil
  }

  private func lowerBoundIndex(for keyPrefix: [UInt8]) -> Int {
    var lowerBound = 0
    var upperBound = keyEntries.count
    while lowerBound < upperBound {
      let middle = lowerBound + (upperBound - lowerBound) / 2
      let middleEntry = keyEntries[middle]
      let comparison = rawData.compareUTF8Range(
        Int(middleEntry.keyStart) ..< Int(middleEntry.keyEnd),
        with: keyPrefix
      )
      if comparison < 0 {
        lowerBound = middle + 1
      } else {
        upperBound = middle
      }
    }
    return lowerBound
  }

  private func reverseLookupIndex(for key: String) -> Int? {
    guard let scalar = key.unicodeScalars.first, key.unicodeScalars.count == 1 else { return nil }
    ensureReverseLookupIndex()
    let scalarValue = scalar.value
    let keys = reverseLookupTable.keys
    var lowerBound = 0
    var upperBound = keys.count - 1
    while lowerBound <= upperBound {
      let middle = lowerBound + (upperBound - lowerBound) / 2
      let current = keys[middle]
      if current < scalarValue {
        lowerBound = middle + 1
      } else if current > scalarValue {
        upperBound = middle - 1
      } else {
        return middle
      }
    }
    return nil
  }

  private func parsedReadings<S: Sequence>(from lineIndices: S) -> [String]
    where S.Element == UInt32 {
    var readings: [String] = []
    var handledReadings = Set<String>()
    for lineIndex in lineIndices {
      let li = Int(lineIndex)
      guard li >= 0, li < valueLineToKeyEntryIndex.count else { continue }
      let keyEntryIndex = Int(valueLineToKeyEntryIndex[li])
      guard keyEntryIndex >= 0, keyEntryIndex < keyEntries.count else { continue }
      let reading = resolveKey(for: keyEntries[keyEntryIndex])
      if handledReadings.insert(reading).inserted {
        readings.append(reading)
      }
    }
    return readings
  }

  private func reverseLookupEntryGroup(for key: String) -> EntryGroup? {
    guard let readings = reverseLookup(for: key), !readings.isEmpty else { return nil }
    return (
      keyArray: [key],
      entries: [
        Entry(
          value: readings.joined(separator: "\t"),
          typeID: Self.revLookupEntryType,
          probability: 0,
          previous: nil
        ),
      ]
    )
  }

  private func exactEntryGroups(
    keyArray: [String],
    filterType: VanguardTrie.Trie.EntryType,
    entryLimit: Int? = nil
  )
    -> [EntryGroup] {
    let key = keyArray.joined(separator: String(readingSeparator))
    guard let index = binarySearchIndex(for: key),
          let group = filteredEntryGroup(for: index, filterType: filterType, entryLimit: entryLimit)
    else {
      return []
    }
    return [group]
  }

  private func supersetEntryGroups(
    prefixing keyArray: [String],
    filterType: VanguardTrie.Trie.EntryType,
    entryLimit: Int? = nil
  )
    -> [EntryGroup] {
    let prefixKey = keyArray.joined(separator: String(readingSeparator))
    guard !prefixKey.isEmpty else { return [] }

    let prefixBytes = Array((prefixKey + String(readingSeparator)).utf8)
    let startIndex = lowerBoundIndex(for: prefixBytes)
    guard startIndex < keyEntries.count else { return [] }

    var result: [EntryGroup] = []
    for currentIndex in startIndex ..< keyEntries.count {
      let keyEntry = keyEntries[currentIndex]
      guard rawData.hasUTF8Prefix(
        Int(keyEntry.keyStart) ..< Int(keyEntry.keyEnd),
        prefixBytes
      ) else { break }
      if let group = filteredEntryGroup(
        for: currentIndex,
        filterType: filterType,
        entryLimit: entryLimit
      ) {
        result.append(group)
      }
    }
    return result
  }

  private func partiallyMatchedEntryGroups(
    keyArray: [String],
    filterType: VanguardTrie.Trie.EntryType,
    longerSegment: Bool,
    entryLimit: Int? = nil
  )
    -> [EntryGroup] {
    let matchedNodeIDs = getNodeIDsForKeyArray(keyArray, longerSegment: longerSegment)
    guard !matchedNodeIDs.isEmpty else { return [] }

    var result: [EntryGroup] = []
    result.reserveCapacity(matchedNodeIDs.count)
    let firstTokenUTF8 = Array(keyArray[0].utf8)
    for nodeID in matchedNodeIDs {
      guard prefilterFirstToken(nodeID, firstTokenUTF8) else { continue }
      guard nodeID >= 0, nodeID < keyEntries.count else { continue }
      let keyEntry = keyEntries[nodeID]
      let currentKeyArray = resolveKeyArray(for: keyEntry)

      var matched = longerSegment
        ? currentKeyArray.count > keyArray.count
        : currentKeyArray.count == keyArray.count
      guard matched else { continue }

      matched = zip(currentKeyArray, keyArray).allSatisfy { $0.hasPrefix($1) }
      guard matched,
            let group = filteredEntryGroup(
              for: nodeID,
              filterType: filterType,
              entryLimit: entryLimit
            )
      else {
        continue
      }
      result.append(group)
    }
    return result
  }

  private func parseNodeEntries(_ nodeID: Int) -> VanguardTrie.Trie.TNode? {
    guard nodeID >= 0, nodeID < keyEntries.count else { return nil }
    let entries = parsedEntries(for: nodeID)
    guard !entries.isEmpty else { return nil }
    let node = VanguardTrie.Trie.TNode(id: nodeID, readingKey: resolveKey(for: keyEntries[nodeID]))
    node.entries.append(contentsOf: entries)
    return node
  }

  private func parseReverseLookupNode(_ reverseLookupIndex: Int) -> VanguardTrie.Trie.TNode? {
    guard reverseLookupIndex >= 0 else { return nil }
    ensureReverseLookupIndex()
    let table = reverseLookupTable
    guard reverseLookupIndex < table.keys.count else { return nil }
    let start = Int(table.lineIndexOffsets[reverseLookupIndex])
    let end = Int(table.lineIndexOffsets[reverseLookupIndex + 1])
    let readingValues = parsedReadings(from: table.lineIndexValues[start ..< end])
    guard !readingValues.isEmpty else { return nil }

    guard let scalar = Unicode.Scalar(table.keys[reverseLookupIndex]) else { return nil }
    let node = VanguardTrie.Trie.TNode(
      id: reverseLookupNodeIDOffset + reverseLookupIndex,
      readingKey: TrieStringPool.shared.internKey(String(scalar))
    )
    node.entries.append(
      Entry(
        value: readingValues.joined(separator: "\t"),
        typeID: Self.revLookupEntryType,
        probability: 0,
        previous: nil
      )
    )
    return node
  }
}

// MARK: - Initials Bucket Helpers

extension VanguardTrie.TextMapTrie {
  private func exactBucketIndex(for initialsUTF8: [UInt8]) -> Int? {
    var lower = 0
    var upper = keyInitialsBuckets.count - 1
    while lower <= upper {
      let middle = lower + (upper - lower) / 2
      let comparison = Self.compareInitialsUTF8(
        keyInitialsBuckets[middle].initialsUTF8,
        initialsUTF8
      )
      if comparison < 0 {
        lower = middle + 1
      } else if comparison > 0 {
        upper = middle - 1
      } else {
        return middle
      }
    }
    return nil
  }

  private func lowerBoundBucketIndex(for initialsUTF8: [UInt8]) -> Int {
    var lower = 0
    var upper = keyInitialsBuckets.count
    while lower < upper {
      let middle = lower + (upper - lower) / 2
      let comparison = Self.compareInitialsUTF8(
        keyInitialsBuckets[middle].initialsUTF8,
        initialsUTF8
      )
      if comparison < 0 {
        lower = middle + 1
      } else {
        upper = middle
      }
    }
    return lower
  }

  private static func compareInitialsUTF8(
    _ lhs: UnsafeBufferPointer<UInt8>,
    _ rhs: [UInt8]
  )
    -> Int {
    compareUTF8(lhs, rhs)
  }

  private func hasBucketUTF8Prefix(_ source: UnsafeBufferPointer<UInt8>, _ prefix: [UInt8]) -> Bool {
    guard source.count >= prefix.count else { return false }
    for index in 0 ..< prefix.count where source[index] != prefix[index] {
      return false
    }
    return true
  }

  /// 取出 `initialsUTF8` 的第一個 Unicode Scalar 值（供首 scalar 索引使用）。
  private static func firstScalarValue(of initialsUTF8: UnsafeBufferPointer<UInt8>) -> UInt32? {
    guard let firstByte = initialsUTF8.first else { return nil }
    let len = Self.utf8SequenceLength(firstByte)
    guard len > 0, len <= initialsUTF8.count else { return nil }
    return Self.decodeUTF8ScalarValue(from: initialsUTF8, at: 0, length: len)
  }

  /// 排序陣列二元搜尋——取代 `Set<Unicode.Scalar>` 的 SipHash 成員測試
  /// （狂拼大讀音桶的 `initialsMatch` 每桶成員測試皆 SipHash、佔 ~8% 總打字 CPU）。
  private static func sortedScalarArrayContains(
    _ array: [Unicode.Scalar], _ target: Unicode.Scalar
  )
    -> Bool {
    var lower = 0
    var upper = array.count
    while lower < upper {
      let mid = (lower + upper) >> 1
      if array[mid] < target {
        lower = mid + 1
      } else {
        upper = mid
      }
    }
    return lower < array.count && array[lower] == target
  }

  private func initialsMatch(
    _ bucket: InitialsBucket,
    scalarArrays: [[Unicode.Scalar]]
  )
    -> Bool {
    let buffer = bucket.initialsUTF8
    var byteIndex = 0
    var setIndex = 0
    while byteIndex < buffer.count {
      guard setIndex < scalarArrays.count else { return false }
      let len = Self.utf8SequenceLength(buffer[byteIndex])
      guard len > 0, byteIndex + len <= buffer.count else { return false }
      let scalarValue = Self.decodeUTF8ScalarValue(from: buffer, at: byteIndex, length: len)
      guard let scalar = Unicode.Scalar(scalarValue),
            Self.sortedScalarArrayContains(scalarArrays[setIndex], scalar)
      else {
        return false
      }
      byteIndex += len
      setIndex += 1
    }
    return setIndex == scalarArrays.count
  }
}

// MARK: - VanguardTrie.TextMapTrie + VanguardTrieProtocol

extension VanguardTrie.TextMapTrie: VanguardTrieProtocol {
  public func getNodes(
    keysChopped: [String],
    filterType: EntryType,
    partiallyMatch: Bool
  )
    -> [VanguardTrie.Trie.TNode] {
    getEntryGroups(
      keysChopped: keysChopped,
      filterType: filterType,
      partiallyMatch: partiallyMatch
    ).compactMap { group in
      let keyChain = group.keyArray.joined(separator: String(readingSeparator))
      return exactNodeByReadingKey(keyChain)
    }
  }

  /// 以「首詞」之 UTF-8 前綴預篩節點 ID：桶內同初聲之無關讀音不必先解析再丟棄。
  ///
  /// 與完整比對之第一位置條件等價（`nodeKeyArray[0].hasPrefix(keyArray[0])`），
  /// 故只是把既有的丟棄提前到解析之前。
  private func prefilterFirstToken(_ nodeID: Int, _ firstTokenUTF8: [UInt8]) -> Bool {
    guard nodeID >= 0, nodeID < keyEntries.count else { return false }
    let entry = keyEntries[nodeID]
    return rawData.hasUTF8Prefix(
      Int(entry.keyStart) ..< Int(entry.keyEnd),
      firstTokenUTF8
    )
  }

  public func getEntryGroups(
    keysChopped: [String],
    filterType: EntryType,
    partiallyMatch: Bool,
    perKeyEntryLimit: Int? = nil
  )
    -> [(keyArray: [String], entries: [VanguardTrie.Trie.Entry])] {
    guard keysChopped.joined().contains(chopCaseSeparator) else {
      return getEntryGroups(
        keyArray: keysChopped,
        filterType: filterType,
        partiallyMatch: partiallyMatch,
        longerSegment: false,
        perKeyEntryLimit: perKeyEntryLimit
      )
    }

    let cacheKey: Int = {
      var hasher = Hasher()
      hasher.combine(keysChopped)
      hasher.combine(filterType)
      hasher.combine(partiallyMatch)
      hasher.combine("CHOPPED")
      return hasher.finalize()
    }()
    if perKeyEntryLimit == nil, let cached = queryBuffer4EntryGroups.get(hashKey: cacheKey) {
      return cached
    }

    let choppedColumns = parseChoppedColumns(keysChopped)
    guard !choppedColumns.isEmpty else {
      queryBuffer4EntryGroups.set(hashKey: cacheKey, value: [])
      return []
    }

    let candidateNodeIDs = candidateNodeIDsForChoppedColumns(choppedColumns)
    guard !candidateNodeIDs.isEmpty else {
      queryBuffer4EntryGroups.set(hashKey: cacheKey, value: [])
      return []
    }

    var handledNodeIDs = Set<Int>()
    var results: [EntryGroup] = []
    results.reserveCapacity(candidateNodeIDs.count)

    for nodeID in candidateNodeIDs {
      let node: VanguardTrie.Trie.TNode? = if let perKeyEntryLimit {
        getNodeLimited(nodeID, entryLimit: perKeyEntryLimit)
      } else {
        getNode(nodeID)
      }
      guard let node else { continue }
      guard handledNodeIDs.insert(node.id).inserted else { continue }
      let nodeKeyArray = TrieStringOperationCache.shared.getCachedSplit(
        node.readingKey,
        separator: readingSeparator
      )
      guard nodeKeyArray.count == choppedColumns.count else { continue }
      guard nodeMatchesChoppedColumns(
        nodeKeyArray,
        choppedColumns: choppedColumns,
        partiallyMatch: partiallyMatch
      )
      else { continue }

      let filteredEntries = filterType.isEmpty
        ? node.entries
        : node.entries.filter { filterMatches(entryType: $0.typeID, filter: filterType) }
      guard !filteredEntries.isEmpty else { continue }
      results.append((nodeKeyArray, filteredEntries))
    }

    queryBuffer4EntryGroups.set(hashKey: cacheKey, value: results)
    return results
  }

  public func getNodeIDsForKeyArray(
    _ keyArray: [String],
    longerSegment: Bool
  )
    -> [Int] {
    guard !keyArray.isEmpty, keyArray.allSatisfy({ !$0.isEmpty }) else { return [] }
    let keyInitials = keyArray.compactMap { $0.first?.description }.joined()

    let cacheKey: Int = {
      var hasher = Hasher()
      hasher.combine(keyInitials)
      hasher.combine(longerSegment)
      return hasher.finalize()
    }()
    if let cached = queryBuffer4NodeIDs.get(hashKey: cacheKey) {
      return cached
    }

    scratchNodeIDs.removeAll(keepingCapacity: true)
    let prefixBytes = Array(keyInitials.utf8)
    if longerSegment {
      let startIndex = lowerBoundBucketIndex(for: prefixBytes)
      for index in startIndex ..< keyInitialsBuckets.count {
        guard hasBucketUTF8Prefix(keyInitialsBuckets[index].initialsUTF8, prefixBytes)
        else { break }
        scratchNodeIDs.append(contentsOf: keyInitialsBuckets[index].nodeIDs.map(Int.init))
      }
      scratchNodeIDs.sort()
    } else {
      if let index = exactBucketIndex(for: prefixBytes) {
        scratchNodeIDs.append(contentsOf: keyInitialsBuckets[index].nodeIDs.map(Int.init))
      }
    }

    let result = Array(scratchNodeIDs)
    queryBuffer4NodeIDs.set(hashKey: cacheKey, value: result)
    return result
  }

  /// 限量版節點解析：只取該讀音前 `entryLimit` 筆詞條；不進全量快取。
  public func getNodeLimited(_ nodeID: Int, entryLimit: Int) -> VanguardTrie.Trie.TNode? {
    guard nodeID >= 0, nodeID < keyEntries.count else { return nil }
    let entries = parsedEntries(for: nodeID, entryLimit: entryLimit)
    guard !entries.isEmpty else { return nil }
    let node = VanguardTrie.Trie.TNode(id: nodeID, readingKey: resolveKey(for: keyEntries[nodeID]))
    node.entries.append(contentsOf: entries)
    return node
  }

  public func getNode(_ nodeID: Int) -> VanguardTrie.Trie.TNode? {
    if let cached = queryBuffer4Node.get(hashKey: nodeID) {
      return cached
    }

    let result = if nodeID >= reverseLookupNodeIDOffset {
      parseReverseLookupNode(nodeID - reverseLookupNodeIDOffset)
    } else {
      parseNodeEntries(nodeID)
    }

    queryBuffer4Node.set(hashKey: nodeID, value: result)
    return result
  }

  public func getNodes(
    keyArray: [String],
    filterType: EntryType,
    partiallyMatch: Bool,
    longerSegment: Bool
  )
    -> [VanguardTrie.Trie.TNode] {
    if filterType == Self.revLookupEntryType {
      guard !partiallyMatch, !longerSegment, keyArray.count == 1,
            let matchedIndex = reverseLookupIndex(for: keyArray[0])
      else {
        return []
      }
      return getNode(reverseLookupNodeIDOffset + matchedIndex).map { [$0] } ?? []
    }

    let cacheKey: Int = {
      var hasher = Hasher()
      hasher.combine(keyArray)
      hasher.combine(filterType)
      hasher.combine(partiallyMatch)
      hasher.combine(longerSegment)
      return hasher.finalize()
    }()
    if let cached = queryBuffer4Nodes.get(hashKey: cacheKey) {
      return cached
    }

    // 精確查詢（無前綴、無長段）直接以完整讀音鍵二分搜尋，只取該鍵之節點。
    // 舊制走「首字初聲桶」：桶內含同初聲之所有讀音，`getNodes` 再逐一解析、比對、
    // 丟棄——單一讀音之冷查詢因此解析數十個無關節點（實測 ㄕˋ 一次 66 個節點、
    // 22,369 條 entry），是首次打字凍結的主因。
    let matchedNodeIDs: [Int] = if partiallyMatch || longerSegment {
      getNodeIDsForKeyArray(keyArray, longerSegment: longerSegment)
    } else if let index = binarySearchIndex(for: keyArray.joined(separator: String(readingSeparator))) {
      [index]
    } else {
      []
    }
    guard !matchedNodeIDs.isEmpty else {
      queryBuffer4Nodes.set(hashKey: cacheKey, value: [])
      return []
    }

    var handledNodeIDs = Set<Int>()
    let firstTokenUTF8 = Array(keyArray[0].utf8)
    let matchedNodes = matchedNodeIDs.compactMap { currentNodeID -> VanguardTrie.Trie.TNode? in
      guard prefilterFirstToken(currentNodeID, firstTokenUTF8) else { return nil }
      guard let node = getNode(currentNodeID) else { return nil }
      guard handledNodeIDs.insert(node.id).inserted else { return nil }
      let nodeKeyArray = TrieStringOperationCache.shared.getCachedSplit(
        node.readingKey,
        separator: readingSeparator
      )
      guard nodeMeetsFilter(node, filter: filterType) else { return nil }

      var matched = longerSegment
        ? nodeKeyArray.count > keyArray.count
        : nodeKeyArray.count == keyArray.count
      switch partiallyMatch {
      case true:
        matched = matched && zip(nodeKeyArray, keyArray).allSatisfy { $0.hasPrefix($1) }
      case false:
        matched = matched && zip(nodeKeyArray, keyArray).allSatisfy(==)
      }
      return matched ? node : nil
    }

    queryBuffer4Nodes.set(hashKey: cacheKey, value: matchedNodes)
    return matchedNodes
  }

  public func getEntryGroups(
    keyArray: [String],
    filterType: EntryType,
    partiallyMatch: Bool,
    longerSegment: Bool,
    perKeyEntryLimit: Int? = nil
  )
    -> [(keyArray: [String], entries: [VanguardTrie.Trie.Entry])] {
    guard !keyArray.isEmpty, keyArray.allSatisfy({ !$0.isEmpty }) else { return [] }

    if filterType == Self.revLookupEntryType {
      guard !partiallyMatch, !longerSegment, keyArray.count == 1,
            let group = reverseLookupEntryGroup(for: keyArray[0])
      else {
        return []
      }
      return [group]
    }

    let cacheKey: Int = {
      var hasher = Hasher()
      hasher.combine(keyArray)
      hasher.combine(filterType)
      hasher.combine(partiallyMatch)
      hasher.combine(longerSegment)
      return hasher.finalize()
    }()
    if perKeyEntryLimit == nil, let cached = queryBuffer4EntryGroups.get(hashKey: cacheKey) {
      return cached
    }

    let result: [EntryGroup] = switch (partiallyMatch, longerSegment) {
    case (false, false):
      exactEntryGroups(keyArray: keyArray, filterType: filterType, entryLimit: perKeyEntryLimit)
    case (false, true):
      supersetEntryGroups(prefixing: keyArray, filterType: filterType, entryLimit: perKeyEntryLimit)
    case (true, _):
      partiallyMatchedEntryGroups(
        keyArray: keyArray,
        filterType: filterType,
        longerSegment: longerSegment,
        entryLimit: perKeyEntryLimit
      )
    }

    if perKeyEntryLimit == nil {
      queryBuffer4EntryGroups.set(hashKey: cacheKey, value: result)
    }
    return result
  }

  private func parseChoppedColumns(_ keysChopped: [String]) -> [ChoppedColumn] {
    let sep = UInt8(ascii: "&")
    return keysChopped.compactMap { currentCell in
      let utf8 = currentCell.utf8
      var substrings: [Substring] = []
      var byteStart = utf8.startIndex
      var idx = utf8.startIndex
      while idx < utf8.endIndex {
        if utf8[idx] == sep {
          let charStart = byteStart.samePosition(in: currentCell) ?? currentCell.startIndex
          let charEnd = idx.samePosition(in: currentCell) ?? currentCell.endIndex
          substrings.append(currentCell[charStart ..< charEnd])
          utf8.formIndex(after: &idx)
          byteStart = idx
        } else {
          utf8.formIndex(after: &idx)
        }
      }
      let charStart = byteStart.samePosition(in: currentCell) ?? currentCell.startIndex
      substrings.append(currentCell[charStart...])
      guard !substrings.isEmpty else { return nil }
      let candidates = substrings.map { current in
        ChoppedColumnCandidate(text: String(current), bytes: Array(current.utf8))
      }
      let firstBytes = Set(candidates.compactMap { $0.bytes.first })
      guard !firstBytes.isEmpty else { return nil }
      return ChoppedColumn(candidates: candidates, firstBytes: firstBytes)
    }
  }

  private func candidateNodeIDsForChoppedColumns(_ choppedColumns: [ChoppedColumn]) -> [Int] {
    // 每 column 的候選首 scalar 排序去重陣列（取代 Set——查詢首建一次、逐桶二元搜尋）。
    let initialScalarArrays: [[Unicode.Scalar]] = choppedColumns.map { column in
      Array(Set(column.candidates.compactMap { $0.text.unicodeScalars.first })).sorted()
    }
    guard initialScalarArrays.allSatisfy({ !$0.isEmpty }) else { return [] }

    var matchedNodeIDs = [Int]()
    // 只掃描「首 scalar 命中 column-0」的桶（取代全量 `keyInitialsBuckets` 掃描——
    // 狂拼「sh」類 95 讀音桶的 column-0 首 scalar 僅 ㄕ/ㄙ 等少數值、命中桶從數百降至十餘）。
    for scalar in initialScalarArrays[0] {
      guard let bucketIndices = keyInitialsBucketsByFirstScalar[scalar.value] else { continue }
      for bucketIndex in bucketIndices {
        let bucket = keyInitialsBuckets[bucketIndex]
        if initialsMatch(bucket, scalarArrays: initialScalarArrays) {
          matchedNodeIDs.append(contentsOf: bucket.nodeIDs.map(Int.init))
        }
      }
    }
    matchedNodeIDs.sort()
    return matchedNodeIDs
  }

  private func nodeMatchesChoppedColumns(
    _ nodeKeyArray: [String],
    choppedColumns: [ChoppedColumn],
    partiallyMatch: Bool
  )
    -> Bool {
    var nodeCellBytesCache: [String: [UInt8]] = [:]
    for index in nodeKeyArray.indices {
      let nodeCell = nodeKeyArray[index]
      let nodeBytes = nodeCellBytesCache[nodeCell] ?? {
        let bytes = Array(nodeCell.utf8)
        nodeCellBytesCache[nodeCell] = bytes
        return bytes
      }()

      var matched = false
      for candidate in choppedColumns[index].candidates {
        if candidate.bytes.isEmpty {
          matched = partiallyMatch ? nodeCell
            .hasPrefix(candidate.text) : (nodeCell == candidate.text)
        } else if partiallyMatch {
          matched = hasUTF8Prefix(nodeBytes, prefix: candidate.bytes)
        } else {
          matched = nodeBytes == candidate.bytes
        }
        if matched { break }
      }
      if !matched { return false }
    }
    return true
  }

  private func exactNodeByReadingKey(_ readingKey: String) -> VanguardTrie.Trie.TNode? {
    let keyBytes = Array(readingKey.utf8)
    let totalCount = keyEntries.count
    var lower = 0
    var upper = totalCount

    while lower < upper {
      let mid = (lower + upper) / 2
      let keyEntry = keyEntries[mid]
      let compared: Int = rawData.withUnsafeBytes { rawBuffer in
        let buffer = rawBuffer.bindMemory(to: UInt8.self)
        let range = Int(keyEntry.keyStart) ..< Int(keyEntry.keyEnd)
        let slice = UnsafeBufferPointer(rebasing: buffer[range])
        return compareUTF8(slice, keyBytes)
      }
      if compared < 0 {
        lower = mid + 1
      } else {
        upper = mid
      }
    }

    guard lower < totalCount else { return nil }
    let keyEntry = keyEntries[lower]
    let isExactMatch: Bool = rawData.withUnsafeBytes { rawBuffer in
      let buffer = rawBuffer.bindMemory(to: UInt8.self)
      let range = Int(keyEntry.keyStart) ..< Int(keyEntry.keyEnd)
      let slice = UnsafeBufferPointer(rebasing: buffer[range])
      return compareUTF8(slice, keyBytes) == 0
    }
    guard isExactMatch else { return nil }
    return getNode(lower + 1)
  }
}

// MARK: - UTF-8 Helpers

private func compareUTF8(_ lhs: UnsafeBufferPointer<UInt8>, _ rhs: [UInt8]) -> Int {
  let count = Swift.min(lhs.count, rhs.count)
  for index in 0 ..< count {
    if lhs[index] < rhs[index] { return -1 }
    if lhs[index] > rhs[index] { return 1 }
  }
  if lhs.count < rhs.count { return -1 }
  if lhs.count > rhs.count { return 1 }
  return 0
}

private func hasUTF8Prefix(_ source: [UInt8], prefix: [UInt8]) -> Bool {
  guard source.count >= prefix.count else { return false }
  for index in 0 ..< prefix.count where source[index] != prefix[index] {
    return false
  }
  return true
}

private func compareUTF8Buffers(
  _ lhs: UnsafeBufferPointer<UInt8>,
  _ rhs: UnsafeBufferPointer<UInt8>
)
  -> Int {
  let count = Swift.min(lhs.count, rhs.count)
  for index in 0 ..< count {
    if lhs[index] < rhs[index] { return -1 }
    if lhs[index] > rhs[index] { return 1 }
  }
  if lhs.count < rhs.count { return -1 }
  if lhs.count > rhs.count { return 1 }
  return 0
}

extension Data {
  fileprivate func compareUTF8Range(_ range: Range<Int>, with rhs: [UInt8]) -> Int {
    let lhsCount = range.count
    let count = Swift.min(lhsCount, rhs.count)
    for index in 0 ..< count {
      let lhsByte = self[range.lowerBound + index]
      if lhsByte < rhs[index] { return -1 }
      if lhsByte > rhs[index] { return 1 }
    }
    if lhsCount < rhs.count { return -1 }
    if lhsCount > rhs.count { return 1 }
    return 0
  }

  fileprivate func compareUTF8Ranges(_ lhs: Range<Int>, _ rhs: Range<Int>) -> Int {
    let lhsCount = lhs.count
    let rhsCount = rhs.count
    let count = Swift.min(lhsCount, rhsCount)
    for index in 0 ..< count {
      let lhsByte = self[lhs.lowerBound + index]
      let rhsByte = self[rhs.lowerBound + index]
      if lhsByte < rhsByte { return -1 }
      if lhsByte > rhsByte { return 1 }
    }
    if lhsCount < rhsCount { return -1 }
    if lhsCount > rhsCount { return 1 }
    return 0
  }

  fileprivate func hasUTF8Prefix(_ range: Range<Int>, _ prefix: [UInt8]) -> Bool {
    guard range.count >= prefix.count else { return false }
    for index in 0 ..< prefix.count where self[range.lowerBound + index] != prefix[index] {
      return false
    }
    return true
  }
}
