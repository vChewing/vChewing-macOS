// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import Homa
import Shared
import SwiftExtension
import TrieKit

extension LXAssembly {
  typealias ScoreAssigner = (CandidateInState?) -> Double

  /// 空白鍵插入內文組字區時所使用之虛擬索引鍵。
  ///
  /// 這兩把鍵不由辭典供給，而是由 `LXFacade` 就地合成對應的單元圖
  /// （見 `LXFacade.unigramsFor(keyArray:partiallyMatch:)`）。之所以不讓呼叫方
  /// 直接把空白字元塞進組字區，而另行取用虛擬鍵，是為了讓組字區內的空白字元
  /// 享有與其它節點完全相同的組字器語義：可被游標移動、可與前後文一同遞交、
  /// 且不會被誤認為「用於分隔讀音的實際空格」。
  ///
  /// - Remark: 這兩把鍵與 `_punct_list` 同屬「保留給輸入法內部使用的虛擬鍵」，
  ///   但在資料來源上不同：`_punct_list` 由原廠核心辭典實際持有，
  ///   而 `_SPACE_HW` / `_SPACE_FW` 純粹由程式就地合成、辭典內查無此鍵。
  public enum VirtualSpaceKey: String, CaseIterable, Sendable {
    /// 半形空白：由 `Space` 鍵插入。
    case halfWidth = "_SPACE_HW"
    /// 全形空白：由 `Shift` + `Space` 鍵插入。
    case fullWidth = "_SPACE_FW"

    // MARK: Public

    /// 該虛擬鍵所對應的實際空白字元。
    public var charValue: String {
      switch self {
      case .halfWidth: " "
      case .fullWidth: "　"
      }
    }
  }

  /// 語言模組副本化模組（LXFacade）自身統籌且整理來自
  /// 其它子模組的資料（包括使用者片語、繪文字模組、語彙濾除表、原廠語言模組等）。
  ///
  /// LXFacade 型別為與輸入法輸入調度模組直接溝通之唯一語言模組。當組字器開始根據給定的
  /// 讀音鏈構築語句時，LXFacade 會接收來自組字器的讀音、輪流檢查自身是否有可以匹配到的
  /// 單元圖結果，然後將結果整理為陣列、再回饋給組字器。
  ///
  /// LXFacade 還會在將單元圖結果整理成陣列時做出下述處理轉換步驟：
  ///
  /// 1. 獲取原始結果陣列。
  /// 2. 如果有原始結果也出現在濾除表當中的話，則自結果陣列丟棄這類結果。
  /// 3. 如果啟用了語彙置換的話，則對目前經過處理的結果陣列套用語彙置換。
  /// 4. 擁有相同讀音與詞語資料值的單元圖只會留下權重最大的那一筆，其餘重複值會被丟棄。
  ///
  /// LXFacade 會根據需要分別載入原廠語言模組和其他個別的子語言模組。LXFacade 本身不會記錄這些
  /// 語言模組的相關資料的存放位置，僅藉由參數來讀取相關訊息。
  public final class LXFacade {
    // MARK: Lifecycle

    // 這句需要留著，不然無法被 package 外界存取。
    public init(
      isCHS: Bool = false,
      pomDataURL: URL? = nil,
      locator: any UserDataLocator = LXAssembly.userDataLocator,
      prefs: (any PrefMgrProtocol)? = nil,
      factory: FactoryDictionary = .shared
    ) {
      self.isCHS = isCHS
      self.locator = locator
      self.injectedPrefs = prefs
      self.factory = factory
      self.lxPerceptor = LXPerceptor(dataURL: pomDataURL, locator: locator)
      // 五個使用者語言模組一律沿用本副本化模組之儲存後端：注入專屬後端即可整批脫離硬碟。
      lxUserPhrases.locator = locator
      lxFiltered.locator = locator
      lxUserSymbols.locator = locator
      lxAssociates.locator = locator
      lxReplacements.locator = locator
      lxCandidateSequence.locator = locator
    }

    // MARK: Public

    public struct Config: Hashable {
      /// 如果設定為 nil 的話，則不產生任何詞頻資料。
      /// true = 全形，false = 半形。
      public var numPadFWHWStatus: Bool?

      public var isCassetteEnabled = false
      public var isPhraseReplacementEnabled = false
      public var isCNSEnabled = false
      public var isSymbolEnabled = false
      public var isSCPCEnabled = false

      /// 消歧義：
      /// - 「倚天中文系統 Unigrams」特指倚天中文系統的輸入法所能敲的漢字、以及其特有的候選字排序。
      /// 台澎金馬有固定的一兩代人對這些順序都有終生無法扭轉的肌肉記憶。這也就是為什麼唯音輸入法單獨提供了這種 lexicon 的支援。
      /// - 「倚天傳統注音鍵盤佈局」是電腦鍵盤上的按鍵與注音符號的映射。「倚天26」也是這種映射。這些都是與 Tekkon Composer 有關的內容。
      public var alwaysSupplyETenDOSUnigrams = true

      /// 是否讓漸退記憶（POM）向組字引擎提供 n-gram（bigram／trigram，可能含 unigram）
      /// 統計資料——鏡像 `kFetchSuggestionsFromPerceptionOverrideModel` 主開關（P182 起
      /// POM 對組句的所有影響皆由此把守）。
      public var fetchSuggestionsFromPerceptionOverrideModel = true

      public var partialMatchEnabled = false
      public var filterNonCNSReadings = false
      public var filterFactoryKanjisOfNonCurrentInputMode = false
      public var deltaOfCalendarYears: Int = -2_000
      public var allowRescoringSingleKanjiCandidates = false
      public var bypassUserPhrasesData = false
      public var suppressFactoryUnigramsOfKanaSyllables = false
      /// 是否抑制來自原廠核心辭典（TextMapTrie）的注音文（zhuyinwen）資料。
      ///
      /// 語意為「**狂打確實生效中**」——三個維度之合取（模式 ∧ 當前打字方式所屬那一側 ∧
      /// 該側之狂打開關）。模式維度即「磁帶與逐字選字（SCPC）下狂打不生效 ⇒ 不抑制」，
      /// 與 `typingMode` 之定義一致。唯一寫入端為 `syncPrefs()`；該判斷可續留本模組之
      /// 理由見該函式內之註。
      public var shouldSuppressFactoryZhuyinwenData = false

      /// 是否以 MMAP（檔案映射）讀取原廠核心辭典。
      ///
      /// 交由各子語言模組集中讀取之 config variable（鏡像偏好 `kCoreLexiconMMAPEnabled`，
      /// 預設 `true`）。語義涵蓋兩處：讀入 `.txtMap` 時之 `Data` 映射、以及解析出來之索引
      /// 所住之 `MappedArena`。載入係行程級動作（寫入 `FactoryDictionary.shared`），
      /// 故兩支核心辭典連線 API 以 `makeCoreLexiconConfig(from:)` 取得同一份值。
      ///
      /// - Note: 本項語義只影響「怎麼載入」，不影響任何查詢結果；惟既有之實例要改用它，
      ///   必須重新載入核心辭典（`LXMgr.connectCoreDB()`），因為索引已按舊值建好。
      public var coreLexiconMMAPEnabled = true
    }

    public enum SupplementalLookupStrategy {
      /// Route through the backend's current default lookup path.
      case configuredLookup
      /// Force exact-key lookup only.
      case exactMatch
      /// Force prefix-based partial lookup.
      case partialMatch
    }

    /// 將收斂後的 lookup facade 集中到單一掛點。
    /// 這讓下游呼叫端可比照 TrieHub 風格使用同一個 hub，而不是直接散落在 LXFacade 根型別上。
    public struct LXQuerier {
      // MARK: Lifecycle

      init(lxFacade: LXFacade) {
        self.lxFacade = lxFacade
      }

      // MARK: Public

      /// 目前已掛載的「額外」語言模組來源，依掛載順序。
      /// 原廠核心辭典與各使用者子模組不在此列——它們由 `LXFacade` 自身直接供給。
      public var mountedGramSuppliers: [any LexiconGramSupplierProtocol] {
        lxFacade.mountedGramSuppliers
      }

      public func associatedCandidates(forPairs pairs: [Homa.CandidatePair]) -> [Homa.CandidatePairRAW] {
        var inserted = Set<String>()
        var result: [Homa.CandidatePairRAW] = []
        pairs.forEach { pair in
          lxFacade.associatedPhrasesFor(pair: pair).forEach { current in
            guard inserted.insert(current).inserted else { return }
            result.append((keyArray: [""], value: current))
          }
        }
        return result
      }

      public func associatedCandidates(forPair pair: Homa.CandidatePair) -> [Homa.CandidatePairRAW] {
        var pairs = [Homa.CandidatePair]()
        var keyArray = pair.keyArray
        var value = pair.value
        while !keyArray.isEmpty {
          if keyArray.count == value.count { pairs.append(.init(keyArray: keyArray, value: value)) }
          pairs.append(.init(keyArray: [], value: value))
          keyArray = Array(keyArray.dropFirst())
          value = value.dropFirst().description
        }
        return associatedCandidates(forPairs: pairs)
      }

      /// 給定讀音之使用者自訂候選序；無此讀音之自訂序時回傳空陣列。
      ///
      /// 語義為「該讀音下、使用者想要優先陳列之候選字詞（依序）」。此表不新增候選，
      /// 只調整辭典既有候選之次序；其優先權高於倚天中文 DOS 候選序。
      public func candidateSequenceValues(for reading: String) -> [String] {
        lxFacade.candidateSequenceValues(for: reading)
      }

      public func supplementalValues(
        for reading: String,
        strategy: SupplementalLookupStrategy
      )
        -> [String] {
        switch strategy {
        case .configuredLookup:
          if lxFacade.config.partialMatchEnabled {
            return lxFacade.factory.plainBopomofo.partiallyMatchedValuesFor(prefix: reading, isCHS: lxFacade.isCHS)
          }
          return lxFacade.factory.plainBopomofo.valuesFor(key: reading, isCHS: lxFacade.isCHS)
        case .exactMatch:
          return lxFacade.factory.plainBopomofo.valuesFor(key: reading, isCHS: lxFacade.isCHS)
        case .partialMatch:
          return lxFacade.factory.plainBopomofo.partiallyMatchedValuesFor(prefix: reading, isCHS: lxFacade.isCHS)
        }
      }

      public func grams(for keyArray: [Homa.PossibleKey]) -> [Homa.Gram] {
        lxFacade.unigramsFor(keyArray: keyArray, partiallyMatch: lxFacade.config.partialMatchEnabled)
      }

      /// 附「補充供給上限」之版本：CNS／GBEX 之取用至多各 `supplyLimit` 筆，其餘來源不受限。
      ///
      /// 消費者是狂打之 copilot 候選窗——該窗以「未完成讀音之全體補全」為桶（20–300 鍵），
      /// 每鍵再各取全字庫之全部字時，單一按鍵即得數千至近萬格候選，而同一批元圖每拍還要
      /// 被重排三次。CNS 元圖之權重恆為 −11（原廠核心多在 −5…−9.9），只落在清單尾端。
      /// **本參數不是全域閘**：不寫入 `config`（那會進快取指紋、每次切換即清空整個 LRU），
      /// 而係逐查詢之維度並進入快取鍵；未傳者語義與既有呼叫端完全相同。
      public func grams(
        for keyArray: [Homa.PossibleKey],
        supplyLimit: Int,
        perKeyEntryLimit: Int? = nil
      )
        -> [Homa.Gram] {
        lxFacade.unigramsFor(
          keyArray: keyArray,
          partiallyMatch: lxFacade.config.partialMatchEnabled,
          supplyLimit: supplyLimit,
          perKeyEntryLimit: perKeyEntryLimit
        )
      }

      /// 給定讀音索引鍵陣列（相容舊版 `[String]` 介面），回傳經處理的單元圖陣列。
      ///
      /// 與 `grams(for: [Homa.PossibleKey])` 的差異：本重載接受顯式的 `partiallyMatch` 參數，
      /// **不會**自動代入 `config.partialMatchEnabled`；預設 `false`（僅精確匹配）。
      public func grams(for keyArray: [String], partiallyMatch: Bool = false) -> [Homa.Gram] {
        lxFacade.unigramsFor(keyArray: keyArray, partiallyMatch: partiallyMatch)
      }

      /// 狂拼整詞簡拼查詢（R2-α）：給定「每位置的 & 連接前綴候選」，回傳整詞候選。
      ///
      /// 原廠核心辭典走「&」連讀有界路徑（逐位置 byte 前綴比對，恆為 partial 語義、與偏好無關）；
      /// 使用者片語走多位置前綴交集掃描（有界、訪問鍵數與乘積無關）。
      /// 依分數降冪排序、依詞值去重（保留分數最高者）。
      public func abbreviatedWordCandidates(keysChopped: [String]) -> [Homa.Gram] {
        lxFacade.abbreviatedWordCandidates(keysChopped: keysChopped)
      }

      /// 輕量版存在性檢查：跳過濾除表、語彙置換、InputToken 展開、DateTime、倚天排序等後處理。
      ///
      /// 語義關係：`hasGrams(for:) == false` ⇒ `hasUnigrams(for:) == false` 且 `grams(for:)` 必為空；
      /// 反之不必然（完整版可能在後處理階段把結果濾光）。
      public func hasGrams(for keyArray: [String]) -> Bool {
        lxFacade.hasUnigramsForFast(keyArray: keyArray)
      }

      /// 完整版存在性檢查：走完整查詢管線（含濾除表與語彙置換）。
      public func hasUnigrams(for keyArray: [String]) -> Bool {
        lxFacade.hasUnigramsFor(keyArray: keyArray)
      }

      /// 掛載額外的語言模組來源（多來源掛載）；其元圖會併入一般查詢結果。
      public func mountGramSupplier(_ supplier: any LexiconGramSupplierProtocol) {
        lxFacade.mountGramSupplier(supplier)
      }

      /// 卸載所有額外掛載的語言模組來源。
      public func unmountAllGramSuppliers() {
        lxFacade.unmountAllGramSuppliers()
      }

      // MARK: 使用者資料查詢

      /// 查詢語彙置換表對應的值。
      public func replacementValue(for key: String) -> String? {
        lxFacade.queryReplacementValue(key: key)
      }

      /// 該詞對是否落在使用者濾除表內。
      public func isPairFiltered(pair: Homa.CandidatePair) -> Bool {
        lxFacade.isPairFiltered(pair: pair)
      }

      /// 確認某具體詞對是否在庫。
      public func hasKeyValuePairFor(
        keyArray: [String],
        value: String,
        factoryDictionaryOnly: Bool = false
      )
        -> Bool {
        lxFacade.hasKeyValuePairFor(
          keyArray: keyArray,
          value: value,
          factoryDictionaryOnly: factoryDictionaryOnly
        )
      }

      /// 統計某索引鍵在庫的詞對筆數。
      public func countKeyValuePairs(keyArray: [String], factoryDictionaryOnly: Bool = false) -> Int {
        lxFacade.countKeyValuePairs(keyArray: keyArray, factoryDictionaryOnly: factoryDictionaryOnly)
      }

      // MARK: Internal

      let lxFacade: LXFacade
    }

    /// 類別層之載入策略初值（生產執行緒恆為 true；單元測試可暫時關閉）。
    public static var asyncLoadingUserData: Bool = true
    // 與關聯詞語有關的惰性載入器，可由外部登記。
    public static var associatesLazyLoader: (() -> ())?

    public static var isFactoryDictionaryLoaded: Bool { factoryTrie != nil }

    /// 本副本化模組之儲存後端。生產環境即行程級之 `LXAssembly.userDataLocator`（磁碟）；
    /// 測試可注入專屬之後端，使整個實例之使用者資料讀寫一概不落地。
    public let locator: any UserDataLocator

    /// 原廠核心辭典／磁帶／注音文三項資源之持有者（P316）。預設為行程級共享者；
    /// 注入專屬者即可令本實例之辭典狀態與他處無涉（測試即藉此並行）。
    public let factory: FactoryDictionary

    // 簡體中文模型？
    public let isCHS: Bool

    // 在函式內部用以記錄狀態的開關。
    public private(set) var config = Config()

    public internal(set) var inputTokenHashesArray: Set<Int> = []

    /// 本實例是否以非同步方式載入使用者資料。預設取類別層之策略（見 `asyncLoadingUserData`）。
    /// 未經個別指定時，恆反映類別層之策略（`asyncLoadingUserData`）。
    /// 個別指定後即固定於該值：`ensureAssociatesLoaded()` 之暫時關閉亦然。
    public var asyncLoadingUserData: Bool {
      get { asyncLoadingOverride ?? Self.asyncLoadingUserData }
      set { asyncLoadingOverride = newValue }
    }

    public var lxQuerier: LXQuerier { .init(lxFacade: self) }

    public var isCassetteDataLoaded: Bool { factory.cassette.isLoaded }

    public static func setCassetCandidateKeyValidator(_ validator: @Sendable @escaping (String) -> Bool) {
      FactoryDictionary.shared.cassette.candidateKeysValidator = validator
    }

    /// 載入磁帶資料至行程級共享之辭典物件（歷史入口）。
    public static func loadCassetteData(path: String) {
      loadCassetteData(
        path: path,
        into: FactoryDictionary.shared,
        useAsyncStrategy: asyncLoadingUserData,
        locator: LXAssembly.userDataLocator
      )
    }

    public static func resetSharedResources(restoreAsyncLoadingStrategy: Bool = true) {
      disconnectFactoryDictionary()
      FactoryDictionary.shared.cassette = LXCassette()
      FactoryDictionary.shared.plainBopomofo = LXPlainBopomofo()
      guard restoreAsyncLoadingStrategy else { return }
      asyncLoadingUserData = !OSUtils.isRunningUnitTests
    }

    /// 清除原廠核心辭典（兩份實例）的所有 QueryBuffer 快取。
    /// 應在適當的時機呼叫，避免舊查詢結果污染新的查詢。
    public static func flushTrieCaches() {
      FactoryDictionary.shared.trie?.flushCaches()
      FactoryDictionary.shared.aftermarketTrie?.flushCaches()
    }

    /// 釋放原廠核心辭典（兩份實例）反查索引佔用的記憶體。
    /// 關閉獨立 RevLookup 視窗後可呼叫；下次反查會自動重新建立。
    public static func flushFactoryReverseLookupIndex() {
      FactoryDictionary.shared.trie?.flushReverseLookupIndex()
      FactoryDictionary.shared.aftermarketTrie?.flushReverseLookupIndex()
    }

    /// 預先建立原廠核心辭典（兩份實例）之反查索引。
    /// 在 RevLookup 視窗顯示時呼叫，使首次查詢無需等待 lazy build。
    public static func preloadFactoryReverseLookupIndex() {
      FactoryDictionary.shared.trie?.ensureReverseLookupIndex()
      FactoryDictionary.shared.aftermarketTrie?.ensureReverseLookupIndex()
    }

    public func setCassetCandidateKeyValidator(_ validator: @Sendable @escaping (String) -> Bool) {
      factory.cassette.candidateKeysValidator = validator
    }

    /// 載入磁帶資料至**本實例**所持之辭典物件。
    public func loadCassetteData(path: String) {
      Self.loadCassetteData(
        path: path,
        into: factory,
        useAsyncStrategy: asyncLoadingUserData,
        locator: locator
      )
    }

    // MARK: Shared Resource Lifecycle

    /// 重置**本實例**所持之辭典資源。
    public func resetResources() {
      disconnectFactoryDictionary()
      factory.cassette = LXCassette()
      factory.plainBopomofo = LXPlainBopomofo()
    }

    @discardableResult
    public func setOptions(handler: (inout Config) -> ()) -> LXFacade {
      handler(&config)
      return self
    }

    public func syncPrefs() {
      config.isPhraseReplacementEnabled = prefs.phraseReplacementEnabled
      config.isCNSEnabled = prefs.cns11643Enabled
      config.isSymbolEnabled = prefs.symbolInputEnabled
      config.isSCPCEnabled = prefs.useSCPCTypingMode
      config.isCassetteEnabled = prefs.cassetteEnabled
      config.filterNonCNSReadings = prefs.filterNonCNSReadingsForCHTInput
      config.filterFactoryKanjisOfNonCurrentInputMode = prefs.filterFactoryKanjisOfNonCurrentInputMode
      config.deltaOfCalendarYears = prefs.deltaOfCalendarYears
      config.allowRescoringSingleKanjiCandidates = prefs.allowRescoringSingleKanjiCandidates
      config.alwaysSupplyETenDOSUnigrams = prefs.enforceETenDOSCandidateSequence || prefs.useSCPCTypingMode
      config.fetchSuggestionsFromPerceptionOverrideModel = prefs.fetchSuggestionsFromPerceptionOverrideModel
      config.bypassUserPhrasesData = prefs.userPhrasesDatabaseBypassed
      config.suppressFactoryUnigramsOfKanaSyllables = prefs.suppressFactoryUnigramsOfKanaSyllables
      // 核心辭典之 MMAP 讀取：本開關不影響查詢、只影響載入方式。載入係行程級動作，
      // 故兩支連線 API 由呼叫端傳入一份 `Config`（`makeCoreLexiconConfig(from:)` 即其取值處）；
      // 此處之鏡像供持有本實例 `config` 之側讀到同一值。
      config.coreLexiconMMAPEnabled = prefs.coreLexiconMMAPEnabled
      // 注音文抑制：語意為「**狂打確實生效中**」。四個維度：
      // ① 模式——磁帶與逐字選字（SCPC）下狂打**不生效**（`typingMode` 之定義即如此：
      //    磁帶優先於一切、SCPC 使狂打退回 keyblock 模式）⇒ 該二模式下不得抑制。
      //    （本函式所見之「打字方法」僅及於 vChewingFactory 系；內碼／羅馬數字等
      //    打字方法不看讀音鍵、與本旗標無涉，故無須在此設閘。）
      // ② 當前打字方式所屬那一側——以 `pinyinTypingEnabled` 為依據、而非
      //    `typingMode`／`composer.isPinyinMode`，理由有三：
      //    (a) 打字方式之熱鍵動作即 `pinyinTypingEnabled.toggle()` 後接
      //        `ensureKeyboardParser()`（`IMEMenuSputnik` 之選單項）⇒ 本偏好即
      //        「使用者所宣告之打字方式」之真源，而注拼槽之鍵盤家族係由其**導出**；
      //    (b) 兩顆鍵盤排列槽（`keyboardParser4Pinyin`／`4Zhuyin`）不受該熱鍵影響；
      //    (c) 本函式於**每一次分診之頂端**被呼叫（`InputHandler_TriageInput.swift`）
      //        ⇒ 熱鍵之效果必然在下一拍按鍵被處理之前反映進來。
      // ③ 該側之狂打開關。兩側各自獨立判斷 ⇒ 非狂打側之開關不影響此處。
      // ④ **注音側之中英混合輸入回退**（P265 立、P273 撤）：P265–P272 期間回退啟用即令
      //    注音狂打不生效（`typingMode` 之注音臂如此判定）⇒ 本旗標同步為假。**P273 起該
      //    否決撤除**：兩者並存時混打緩衝區即狂打之讀音素材（copilot 候選窗據以顯示），
      //    故「狂打確實生效中」為真 ⇒ 注音文照常抑制（否則 copilot 窗會被注音文條目灌滿）。
      //    **本維度必須與 `typingMode` 逐字同步**：本判斷即「狂打確實生效中」之就地複製品
      //    （§8.8），漏一維即出現「模式非狂打、抑制卻仍開」之第五態——違反 P257 之四態裁定。
      // 故本判斷無須改由 Handler 以 `typingMode` 推入（§8.8；模式閘已在此就地補齊）。
      let furiousModeInEffect = !prefs.cassetteEnabled && !prefs.useSCPCTypingMode
      let furiousSideEnabled = prefs.pinyinTypingEnabled
        ? prefs.furiousTypingEnabled4Pinyin
        : prefs.furiousTypingEnabled4Zhuyin
      config.shouldSuppressFactoryZhuyinwenData = furiousModeInEffect && furiousSideEnabled
    }

    /// 判斷該「詞值＋讀音」配對是否為**控頻覆寫**之對象（使用辭典與原廠核心辭典同值同音）。
    ///
    /// 供狂拼 α 之自動套用把關：控頻係使用者為「候選陳列排序」所設之權重偏好，不足以作為
    /// 「輸入明確」之證據——否則一經控頻之詞即會在鍵入其簡拼時被靜默套用、連候選窗都不出現
    /// （實錄見 P266）。使用者**專有**之詞（原廠無此配對）不受此限，其自動套用語義照舊。
    public func isFrequencyControlledPair(_ pair: (keyArray: [String], value: String)) -> Bool {
      guard !pair.value.isEmpty, !pair.keyArray.isEmpty else { return false }
      guard !config.bypassUserPhrasesData else { return false }
      let userGrams = lxUserPhrases.unigramsFor(
        key: pair.keyArray.joined(separator: "-"),
        keyArray: pair.keyArray,
        omitNonTemporarySingleCharNonSymbolUnigrams: false
      )
      // 只認單元圖：一條純 n-gram 列係「語境偏好」，不是「頻率已釘」——若算作控頻，
      // 該字之狂拼 α 自動套用會被無故關掉（P266 之閘門語義見 `autoApplyFurious…`）。
      guard userGrams.contains(where: { $0.isUnigram && $0.current == pair.value }) else { return false }
      let entryType: VanguardTrie.Trie.EntryType = isCHS ? .chs : .cht
      let factoryGrams = factoryChoppedUnigramsFor(
        keyArray: pair.keyArray, entryType: entryType, partiallyMatch: false
      )
      return factoryGrams.contains(where: { $0.current == pair.value })
    }

    /// 清除 InputToken HashMap。
    /// 注意：此 HashMap 僅記錄由 InputToken（以 "MACRO@" 開頭的特殊標記）生成的 Unigram。
    public func purgeInputTokenHashMap() {
      inputTokenHashesArray.removeAll()
    }

    /// 清除所有使用者來源的資料（片語、濾除表、符號、關聯詞、置換表、LRU 快取、InputToken 雜湊）。
    /// 不影響原廠核心辭典（`factoryTrie` 與副廠實例）與漸退記憶模組（lxPerceptor）。
    /// 在切換使用者片語辭典目錄時必須呼叫此方法，以確保舊目錄的資料不會殘留。
    public func purgeUserData() {
      lxUserPhrases.clear()
      lxFiltered.clear()
      lxUserSymbols.clear()
      lxAssociates.clear()
      lxReplacements.clear()
      lxCandidateSequence.clear()
      unigramLRUCache.removeAll(keepingCapacity: true)
      inputTokenHashesArray.removeAll(keepingCapacity: true)
    }

    public func loadUserPhrasesData(path: String, filterPath: String?, async: Bool? = nil) {
      let shouldAsync = async ?? asyncLoadingUserData

      // 舊資料的清除時機：同步載入者逕行清除；非同步載入者延後——成功時由 `replaceData` 全量取代
      // （臨時資料亦於該處一併清除），失敗時由失敗回呼清除。
      // 之所以不在非同步路徑的此處逕行清除：那會造出「舊資料已清空、新資料尚未讀入」的空窗期，
      // 而就地加詞的組字器熱重載（見 `InputHandler.updateUnigramData()`）若落入該空窗期，
      // 就會把組字器重建成既沒有使用者詞語、也沒有臨時資料的狀態——就地加詞於是無從立即生效。
      // 另：只清除「本次將重新載入」的資料來源：`filterPath` 為 nil 時不得動 `lxFiltered`。
      if !shouldAsync {
        lxUserPhrases.clear()
        if filterPath != nil { lxFiltered.clear() }
      }
      unigramLRUCache.removeAll(keepingCapacity: true)

      func loadMain() {
        if locator.exists(at: URL(fileURLWithPath: path)) {
          lxUserPhrases.open(path)
          vCLMLog("lxUserPhrases: \(lxUserPhrases.count) entries of data loaded from: \(path)")
        } else {
          vCLMLog("lxUserPhrases: File access failure: \(path)")
        }
      }
      if !shouldAsync {
        loadMain()
      } else {
        LXAssembly.readFileContentAsync(
          path: path,
          shouldConsolidate: lxUserPhrases.allowConsolidation,
          completion: { [weak self] content in
            guard let self else { return }
            LXAssembly.withFileHandleQueueSync {
              self.lxUserPhrases.replaceData(textData: content)
            }
            self.lxUserPhrases.filePath = path
            // 新資料已就位：即時令查詢快取失效，避免空窗期內產生的條目殘留。
            self.unigramLRUCache.removeAll(keepingCapacity: true)
            vCLMLog("lxUserPhrases: \(self.lxUserPhrases.count) entries of data loaded from: \(path)")
          },
          onFailure: { [weak self] in
            // 與同步路徑同語義：新檔案不可讀時，不保留舊資料。
            self?.lxUserPhrases.clear()
            self?.unigramLRUCache.removeAll(keepingCapacity: true)
          }
        )
      }
      guard let filterPath = filterPath else { return }
      func loadFilter() {
        if locator.exists(at: URL(fileURLWithPath: filterPath)) {
          lxFiltered.open(filterPath)
          vCLMLog("lxFiltered: \(lxFiltered.count) entries of data loaded from: \(path)")
        } else {
          vCLMLog("lxFiltered: File access failure: \(path)")
        }
      }
      if !shouldAsync {
        loadFilter()
      } else {
        LXAssembly.readFileContentAsync(
          path: filterPath,
          shouldConsolidate: lxFiltered.allowConsolidation,
          completion: { [weak self] content in
            guard let self else { return }
            LXAssembly.withFileHandleQueueSync {
              self.lxFiltered.replaceData(textData: content)
            }
            self.lxFiltered.filePath = filterPath
            // 新資料已就位：即時令查詢快取失效，避免空窗期內產生的條目殘留。
            self.unigramLRUCache.removeAll(keepingCapacity: true)
            vCLMLog("lxFiltered: \(self.lxFiltered.count) entries of data loaded from: \(filterPath)")
          },
          onFailure: { [weak self] in
            self?.lxFiltered.clear()
            self?.unigramLRUCache.removeAll(keepingCapacity: true)
          }
        )
      }
    }

    /// 這個函式不用 GCD。
    /// - Important: 本函式於**呼叫端所在執行緒**上讀檔（通常是主執行緒）。凡因輸入事件而起之
    ///   濾除清單重載，一律改用 ``reloadUserFilterData(path:)``——那條路徑把讀檔丟到使用者資料
    ///   寫入巷、只把「套用結果」帶回主執行緒（P345，GH Issue #625）。
    public func reloadUserFilterDirectly(path: String) {
      // 無論新檔案是否可讀，都必須先清除舊資料。
      lxFiltered.clear()
      unigramLRUCache.removeAll(keepingCapacity: true)

      if locator.exists(at: URL(fileURLWithPath: path)) {
        lxFiltered.open(path)
        vCLMLog("lxFiltered: \(lxFiltered.count) entries of data loaded from: \(path)")
      } else {
        vCLMLog("lxFiltered: File access failure: \(path)")
      }
    }

    /// 非同步重載濾除清單：讀檔與格式整理在使用者資料寫入巷上完成，
    /// 解析結果（`replaceData`）才回到主執行緒套用。
    ///
    /// 與 ``reloadUserFilterDirectly(path:)`` 的語義差別僅在「讀檔在何處執行」：兩者最終都令
    /// `lxFiltered` 之內容等於該檔之當下內容（讀檔失敗則清空）。之所有必要另立此路徑，是因為
    /// 濾除清單可能很大、且所在之卷可能極慢——在主執行緒上讀它即等於卡住整個輸入法。
    public func reloadUserFilterData(path: String) {
      // 舊資料不先清：非同步路徑之「空窗期」由 `replaceData` 之全量取代收口（與 P315 對
      // `loadUserPhrasesData` 之處理同一理由）。
      unigramLRUCache.removeAll(keepingCapacity: true)
      LXAssembly.readFileContentAsync(
        path: path,
        shouldConsolidate: lxFiltered.allowConsolidation,
        using: locator,
        completion: { [weak self] content in
          guard let self else { return }
          LXAssembly.withFileHandleQueueSync {
            self.lxFiltered.replaceData(textData: content)
          }
          self.lxFiltered.filePath = path
          // 新資料已就位：即時令查詢快取失效，避免空窗期內產生的條目殘留。
          self.unigramLRUCache.removeAll(keepingCapacity: true)
          vCLMLog("lxFiltered: \(self.lxFiltered.count) entries of data loaded from: \(path)")
        },
        onFailure: { [weak self] in
          self?.lxFiltered.clear()
          self?.unigramLRUCache.removeAll(keepingCapacity: true)
        }
      )
    }

    public func loadUserSymbolData(path: String) {
      // 無論新檔案是否可讀，都必須先清除舊資料。
      lxUserSymbols.clear()
      // LRU cache 必須在符號資料變更時失效，否則後續查詢會返回過時結果。
      unigramLRUCache.removeAll(keepingCapacity: true)

      func load() {
        if locator.exists(at: URL(fileURLWithPath: path)) {
          lxUserSymbols.open(path)
          vCLMLog("lxUserSymbol: \(lxUserSymbols.count) entries of data loaded from: \(path)")
        } else {
          vCLMLog("lxUserSymbol: File access failure: \(path)")
        }
      }
      if !asyncLoadingUserData {
        load()
      } else {
        LXAssembly.readFileContentAsync(
          path: path, shouldConsolidate: lxUserSymbols.allowConsolidation
        ) { [weak self] content in
          guard let self else { return }
          LXAssembly.withFileHandleQueueSync {
            self.lxUserSymbols.replaceData(textData: content)
          }
          self.unigramLRUCache.removeAll(keepingCapacity: true)
          self.lxUserSymbols.filePath = path
          vCLMLog("lxUserSymbol: \(self.lxUserSymbols.count) entries of data loaded from: \(path)")
        }
      }
    }

    /// 載入使用者自訂候選字詞排序表。
    ///
    /// 與其他使用者資料不同，本表只影響候選窗之陳列次序、不參與組句，故一律同步讀入
    /// （檔案甚小、且必須在下一拍按鍵之前就緒）。舊資料一律先清除：檔案不存在時即為空表。
    public func loadCandidateSequenceData(path: String) {
      lxCandidateSequence.clear()
      if locator.exists(at: URL(fileURLWithPath: path)) {
        lxCandidateSequence.open(path)
        vCLMLog("lxCandidateSequence: \(lxCandidateSequence.count) entries of data loaded from: \(path)")
      } else {
        vCLMLog("lxCandidateSequence: File access failure: \(path)")
      }
    }

    /// 熱置換候選字詞排序表（不落盤）：供單元測試與宿主就地注入。
    public func replaceCandidateSequenceData(textData: String) {
      lxCandidateSequence.replaceData(textData: textData)
    }

    /// 給定讀音之使用者自訂候選序；無此讀音之自訂序時回傳空陣列。
    public func candidateSequenceValues(for reading: String) -> [String] {
      lxCandidateSequence.values(for: reading)
    }

    public func loadUserAssociatesData(path: String) {
      // 無論新檔案是否可讀，都必須先清除舊資料。
      lxAssociates.clear()

      func load() {
        if locator.exists(at: URL(fileURLWithPath: path)) {
          lxAssociates.open(path)
          vCLMLog("lxAssociates: \(lxAssociates.count) entries of data loaded from: \(path)")
        } else {
          vCLMLog("lxAssociates: File access failure: \(path)")
        }
      }
      if !asyncLoadingUserData {
        load()
      } else {
        loadUserAssociatesDataAsync(path: path)
      }
    }

    /// 非同步讀取關聯詞語資料（懶載入路徑）。
    public func loadUserAssociatesDataAsync(path: String) {
      // LXAssociates.open() 一律 consolidate。
      LXAssembly.readFileContentAsync(
        path: path, shouldConsolidate: true
      ) { [weak self] content in
        guard let self else { return }
        LXAssembly.withFileHandleQueueSync {
          self.lxAssociates.replaceData(textData: content)
        }
        self.lxAssociates.filePath = path
        vCLMLog("lxAssociates: \(self.lxAssociates.count) entries of data loaded from: \(path)")
      }
    }

    public func loadReplacementsData(path: String) {
      // 無論新檔案是否可讀，都必須先清除舊資料。
      lxReplacements.clear()

      func load() {
        if locator.exists(at: URL(fileURLWithPath: path)) {
          lxReplacements.open(path)
          vCLMLog("lxReplacements: \(lxReplacements.count) entries of data loaded from: \(path)")
        } else {
          vCLMLog("lxReplacements: File access failure: \(path)")
        }
      }
      if !asyncLoadingUserData {
        load()
      } else {
        // LXReplacements.open() 一律 consolidate，故 shouldConsolidate: true。
        LXAssembly.readFileContentAsync(
          path: path, shouldConsolidate: true
        ) { [weak self] content in
          guard let self else { return }
          LXAssembly.withFileHandleQueueSync {
            self.lxReplacements.replaceData(textData: content)
          }
          self.lxReplacements.filePath = path
          vCLMLog("lxReplacements: \(self.lxReplacements.count) entries of data loaded from: \(path)")
        }
      }
    }

    /// 插入臨時資料。
    /// - Parameters:
    ///   - key: 索引鍵陣列。
    ///   - unigram: 要插入的單元圖。
    ///   - isFiltering: 是否有在過濾內容。
    public func insertTemporaryData(
      unigram: Homa.Gram,
      isFiltering: Bool
    ) {
      let keyChain = unigram.keyArray.joined(separator: "-")
      let stored = isFiltering ? unigram : unigram.markedAsUserDictionary()
      _ =
        isFiltering
          ? lxFiltered.temporaryMap[keyChain, default: []].append(stored)
          : lxUserPhrases.temporaryMap[keyChain, default: []].append(stored)
      // LRU cache 必須在暫時資料變更時失效，否則後續查詢會返回過時結果。
      // 逕行全量失效：查詢快取除 `keyChain\tPM0`／`PM1` 兩種變體之外，
      // 替代讀音路徑另有以完整鍵陣列雜湊值定址的條目（`ALT\t…`），無法以 keyChain 枚舉；
      // 臨時資料變更屬人肉操作頻率，全面作廢的代價可忽略。
      unigramLRUCache.removeAll(keepingCapacity: true)
    }

    /// 就地在記憶體索引內追加一列使用者資料：**不重讀整檔、不重解析既有列**。
    ///
    /// 供「就地加詞／濾除」之落盤成功後即時套用：落盤端已把同一列寫進檔案，此處把同一列收進
    /// 記憶體索引，故不必再整檔重載。整檔重載原本會在主執行緒上重解析上萬列——那正是使用者
    /// 資料一大就卡頓的原因；增量收列只解析新的一列。
    /// - Parameters:
    ///   - row: 該列之內容（`值 讀音 [權重] …`，與檔案內者相同）。
    ///   - isFiltering: 該列是否屬濾除清單。
    /// - Returns: 是否已套用。不合格時回傳假，呼叫端應退回整檔重載。
    @discardableResult
    public func insertUserDataRow(_ row: String, isFiltering: Bool) -> Bool {
      let didInsert = isFiltering ? lxFiltered.insertRow(row) : lxUserPhrases.insertRow(row)
      guard didInsert else { return false }
      // 該列已成為正式資料：把先前為「即時生效」而插入之同值臨時記錄移出，免得查詢結果重複
      // （整檔重載本會一併清空臨時記錄，增量收列須自行補做）。
      removeTemporaryDuplicate(ofRow: row, isFiltering: isFiltering)
      unigramLRUCache.removeAll(keepingCapacity: true)
      return true
    }

    /// 就地在記憶體索引內移除一列濾除清單資料：與落盤端之 NUL 覆寫同語義。
    /// - Parameter row: 該列之前兩格（`值 讀音`），以空白分隔。
    /// - Returns: 是否確有一列被移除。
    @discardableResult
    public func removeFilteredUserDataRow(_ row: String) -> Bool {
      let cells = row.split(separator: " ").prefix(2).map(String.init)
      guard cells.count == 2, lxFiltered.removeRow(matching: cells) else { return false }
      unigramLRUCache.removeAll(keepingCapacity: true)
      return true
    }

    /// 該函式主要供單元測試所用。
    public func clearTemporaryData(isFiltering: Bool) {
      _ = isFiltering ? lxFiltered.clear() : lxUserPhrases.clear()
      // LRU cache 必須在暫時資料變更時失效，否則後續查詢會返回過時結果。
      unigramLRUCache.removeAll(keepingCapacity: true)
    }

    /// 自當前記憶體取得指定使用者子語言模組內的原始資料體。
    /// - Parameters:
    ///   - targetType: 操作對象。
    public func retrieveData(from targetType: ReplaceableUserDataType) -> String {
      switch targetType {
      case .thePhrases: return lxUserPhrases.strData
      case .theFilter: return lxFiltered.strData
      case .theReplacements: return lxReplacements.strData
      case .theAssociates: return lxAssociates.strData
      case .theSymbols: return lxUserSymbols.strData
      case .theCandidateSequence: return lxCandidateSequence.rawText
      }
    }

    /// 熱置換指定使用者子語言模組內的資料，且會在熱置換之後存檔。
    /// - Parameters:
    ///   - rawStrData: 新的資料。
    ///   - targetType: 操作對象。
    public func replaceData(
      textData rawStrData: String,
      for targetType: ReplaceableUserDataType,
      save: Bool = true
    ) {
      var rawText = rawStrData
      LXConsolidator.consolidate(text: &rawText, pragma: true)
      switch targetType {
      case .theAssociates:
        lxAssociates.replaceData(textData: rawText)
        if save { lxAssociates.saveData() }
      case .theFilter:
        lxFiltered.replaceData(textData: rawText)
        if save { lxFiltered.saveData() }
      case .theReplacements:
        lxReplacements.replaceData(textData: rawText)
        if save { lxReplacements.saveData() }
      case .thePhrases:
        lxUserPhrases.replaceData(textData: rawText)
        if save { lxUserPhrases.saveData() }
      case .theSymbols:
        lxUserSymbols.replaceData(textData: rawText)
        if save { lxUserSymbols.saveData() }
      case .theCandidateSequence:
        lxCandidateSequence.replaceData(textData: rawText)
        if save { lxCandidateSequence.saveData() }
      }
      // LRU cache 必須在熱置換之後失效，否則後續查詢會返回置換前的結果。
      // 逕行全量失效：各目標之中僅 `.thePhrases` 與 `.theSymbols` 會餵入 `unigramsFor`，
      // 但逐項列舉一旦日後新增目標即會漏掉，且熱置換屬人肉操作頻率、全量作廢的代價可忽略。
      unigramLRUCache.removeAll(keepingCapacity: true)
    }

    // MARK: Internal

    /// 介紹一下幾個通用的語言模組型別：
    /// ----------------------
    /// LXCoreEX 是全功能通用型的模組，每一筆辭典記錄以 key 為注音、以 [Unigram] 陣列作為記錄內容。
    /// 比較適合那種每筆記錄都有不同的權重數值的語言模組，雖然也可以強制施加權重數值就是了。
    /// LXCoreEX 的辭典陣列不承載 Unigram 本體、而是承載索引範圍，這樣可以節約記憶體。
    /// 一個 LXCoreEX 就可以滿足唯音幾乎所有語言模組副本的需求，當然也有這兩個例外：
    /// LXReplacements 與 LXAssociates 分別擔當語彙置換表資料與使用者關聯詞語的資料承載工作。
    /// 但是，LXCoreEX 對 2010-2013 年等舊 mac 機種而言，讀取速度異常緩慢。
    /// 於是 LXCoreJSON 就出場了，專門用來讀取原廠的 JSON 格式的辭典。

    // MARK: 舊制靜態入口（轉發至 `FactoryDictionary.shared`）

    /// 歷史遺留之靜態入口：一律落在 `FactoryDictionary.shared`。
    /// 新碼請改走逐實例之 `factory`，否則「換一份辭典」仍會波及所有實例。
    static var lxCassette: LXCassette {
      get { FactoryDictionary.shared.cassette }
      set { FactoryDictionary.shared.cassette = newValue }
    }

    static var lxPlainBopomofo: LXPlainBopomofo {
      get { FactoryDictionary.shared.plainBopomofo }
      set { FactoryDictionary.shared.plainBopomofo = newValue }
    }

    static var factoryGeneration: Int { FactoryDictionary.shared.dictionaryGeneration }

    static var cassetteGeneration: Int { FactoryDictionary.shared.cassetteGeneration }

    /// 內建（同捆）原廠核心辭典之轉發入口（`FactoryDictionary.shared.trie`）。
    /// 副廠核心辭典住 `FactoryDictionary.shared.aftermarketTrie`，不經此入口。
    static var factoryTrie: VanguardTrie.TextMapTrie? {
      get { FactoryDictionary.shared.trie }
      set { FactoryDictionary.shared.trie = newValue }
    }

    /// 漸退記憶（POM）之世代計數器：影響 `unigramsFor` 快取之有效性。
    /// POM 係逐實例之資源，故計數器亦逐實例（舊制為全域，任何一份實例動了記憶，
    /// 其他實例之快取亦一併作廢——無害、但屬無謂）。
    var pomGeneration: Int = 0

    // 聲明使用者語言模組。
    // 使用者語言模組使用多執行緒的話，可能會導致一些問題。有時間再仔細排查看看。
    var lxUserPhrases = LXCoreEX(
      reverse: true,
      consolidate: true,
      defaultScore: { _ in
        0
      },
      forceDefaultScore: false
    )
    var lxFiltered = LXCoreEX(
      reverse: true,
      consolidate: true,
      defaultScore: { _ in 0 },
      forceDefaultScore: true
    )
    var lxUserSymbols = LXCoreEX(
      reverse: true,
      consolidate: true,
      defaultScore: { _ in -12.0 },
      forceDefaultScore: true
    )
    var lxReplacements = LXReplacements()
    var lxAssociates = LXAssociates()
    /// 原廠標點子模組（資料已自原廠核心辭典抽離，見 P359）。
    var lxFactoryPunctuation = FactoryPunctuation.shared
    /// 使用者自訂候選字詞排序表（只影響候選窗之陳列次序、不參與組句）。
    var lxCandidateSequence = LXCandidateSequence()

    /// 額外掛載的語言模組來源中樞（多來源掛載）。
    /// 預設為空，故對既有行為零影響；宿主可經由 `mountGramSupplier(_:)` 追加來源。
    let gramSupplyHub = LXGramSupplyHub()

    /// 漸退記憶模組。全體已回歸 MainActor，故直接以 stored property 承載。
    var lxPerceptor: LXPerceptor

    /// 針對虛擬空白鍵就地合成單元圖；給定的索引鍵陣列不是虛擬空白鍵時回傳 `nil`。
    ///
    /// 合成的單元圖不進入 LRU 快取、亦不走濾除表等後處理步驟：它與
    /// `flatKeyArray == [" "]` 的既有特例同屬「由程式直接指定輸出值」的情形。
    static func virtualSpaceGram(forKeyArray keyArray: [String]) -> Homa.Gram? {
      guard keyArray.count == 1, let theKey = keyArray.first,
            let virtualSpaceKey = LXAssembly.VirtualSpaceKey(rawValue: theKey)
      else { return nil }
      return .init(keyArray: keyArray, value: virtualSpaceKey.charValue)
    }

    // MARK: - 核心函式（對外）

    func hasAssociatedPhrasesFor(pair: Homa.CandidatePair) -> Bool {
      lxAssociates.hasValuesFor(pair: pair)
    }

    func associatedPhrasesFor(pair: Homa.CandidatePair) -> [String] {
      lxAssociates.valuesFor(pair: pair)
    }

    func queryReplacementValue(key: String) -> String? {
      let result = lxReplacements.valuesFor(key: key)
      return result.isEmpty ? nil : result
    }

    func isPairFiltered(pair: Homa.CandidatePair) -> Bool {
      lxFiltered
        .unigramsFor(key: pair.joinedKey(), keyArray: pair.keyArray)
        .map(\.current)
        .contains(pair.value)
    }

    /// 根據給定的索引鍵來確認各個資料庫陣列內是否存在對應的資料。
    /// - Parameter key: 索引鍵陣列。
    /// - Returns: 是否在庫。
    func hasUnigramsFor(keyArray: [String]) -> Bool {
      let keyChain = keyArray.joined(separator: "-")
      // 因為涉及到對濾除清單的檢查，所以這裡必須走一遍 .unigramsFor()。
      // 以 2010 年的電腦效能作為基準參考來看的話，這方面的效能壓力可以忽略不計。
      return keyChain == " " || (!unigramsFor(keyArray: keyArray).isEmpty && !keyChain.isEmpty)
    }

    /// 輕量版 `hasUnigramsFor`，專供 Homa.Assembler 與 LibVanguard 層快速判定讀音是否存在。
    ///
    /// 與完整版 `hasUnigramsFor` 的差異：
    /// - 跳過濾除表、語彙置換、InputToken 展開、DateTime、倚天排序等「後處理」步驟。
    /// - user phrases / symbols / cassette 僅做 `hasUnigramsFor(key:)` hash lookup。
    ///
    /// 語義保證：若 `hasUnigramsForFast` 回傳 `false`，則 `hasUnigramsFor` / `unigramsFor` 必定也回傳空陣列；
    /// 若回傳 `true`，則 `unigramsFor` 至少會有一筆結果（可能在後處理階段被濾除，但 availability 意義上「存在」）。
    func hasUnigramsForFast(keyArray: [String]) -> Bool {
      let keyChain = keyArray.joined(separator: "-")
      guard keyChain != " ", !keyChain.isEmpty else { return keyChain == " " }
      let noEmptyKey = !keyArray.isEmpty && keyArray.allSatisfy { !$0.isEmpty }
      guard noEmptyKey else { return false }

      // 虛擬空白鍵（`_SPACE_HW` / `_SPACE_FW`）的單元圖由本層就地合成，辭典內查無此鍵，
      // 故在此直接承認其存在——否則 Homa.Assembler.insertKey() 會以 givenKeyHasNoResults 落空。
      if LXAssembly.VirtualSpaceKey(rawValue: keyChain) != nil { return true }

      // MARK: 原廠核心辭典快速檢查

      if !config.isCassetteEnabled
        || (config.isCassetteEnabled && (keyArray.first?.hasPrefix("_") ?? false)) {
        // lxPlainBopomofo 包含所有合法 BPMF 讀音，此檢查與 alwaysSupplyETenDOSUnigrams 無關：
        // 該旗標控制的是候選字排序，而非讀音有效性。
        if keyArray.count == 1,
           let firstKey = keyArray.first,
           factory.plainBopomofo.hasValuesFor(key: firstKey) {
          return true
        }

        if hasFactoryCoreUnigramsFor(keyArray: keyArray) { return true }

        // nonKanji: 若啟用假名抑制，須走完整查詢以正確過濾
        if config.suppressFactoryUnigramsOfKanaSyllables {
          if !factoryUnigramsFor(key: keyChain, keyArray: keyArray, entryType: .nonKanji).isEmpty {
            return true
          }
        } else if hasFactoryUnigramsFor(keyArray: keyArray, entryType: .nonKanji) {
          return true
        }

        if keyChain.hasPrefix("_"), keyChain.count > 1 {
          if hasFactoryChoppedUnigramsFor(keyArray: keyArray, entryType: .letterPunctuations) {
            return true
          }
          if lxFactoryPunctuation.hasUnigramsFor(keyArray: keyArray) { return true }
        }

        if config.isCNSEnabled,
           hasFactoryChoppedUnigramsFor(keyArray: keyArray, entryType: .cns)
           || hasFactoryChoppedUnigramsFor(keyArray: keyArray, entryType: .gbex) {
          return true
        }

        if !config.bypassUserPhrasesData, config.isSymbolEnabled,
           !config.isCassetteEnabled,
           hasFactoryChoppedUnigramsFor(keyArray: keyArray, entryType: .symbolPhrases) {
          return true
        }

        // 額外掛載的語言模組來源（多來源掛載）：預設為空，故對既有行為零影響。
        if mountedSuppliersHasGrams(keyArray: keyArray, partiallyMatch: config.partialMatchEnabled) {
          return true
        }
      }

      // MARK: User data / cassette 檢查

      if !config.bypassUserPhrasesData {
        if lxUserPhrases.hasUnigramsFor(key: keyChain) { return true }
        if config.isSymbolEnabled, lxUserSymbols.hasUnigramsFor(key: keyChain) { return true }
      }
      if config.isCassetteEnabled, factory.cassette.hasUnigramsFor(key: keyChain) { return true }

      // NumPad keys are dynamically generated by supplyNumPadUnigrams.
      if keyChain.hasPrefix("_NumPad_"), config.numPadFWHWStatus != nil { return true }

      return false
    }

    /// 根據給定的索引鍵和資料值，確認是否有該具體的資料值在庫。
    /// - Parameters:
    ///   - keyArray: 索引鍵陣列。
    ///   - value: 資料值。
    ///   - factoryDictionaryOnly: 是否僅自原廠核心辭典確認在庫。
    /// - Returns: 是否在庫。
    func hasKeyValuePairFor(
      keyArray: [String],
      value: String,
      factoryDictionaryOnly: Bool = false
    )
      -> Bool {
      factoryDictionaryOnly
        ? factoryCoreUnigramsFor(
          key: keyArray.joined(separator: "-"),
          keyArray: keyArray
        )
        .map(\.current)
        .contains(value)
        : unigramsFor(keyArray: keyArray).map(\.current).contains(value)
    }

    /// 根據給定的索引鍵，確認有多少筆資料值在庫。
    /// - Parameters:
    ///   - keyArray: 索引鍵陣列。
    ///   - factoryDictionaryOnly: 是否僅統計原廠核心辭典。
    /// - Returns: 是否在庫。
    func countKeyValuePairs(keyArray: [String], factoryDictionaryOnly: Bool = false) -> Int {
      factoryDictionaryOnly
        ? factoryCoreUnigramsFor(key: keyArray.joined(separator: "-"), keyArray: keyArray).count
        : unigramsFor(keyArray: keyArray).count
    }

    /// 給定讀音索引鍵陣列，讓 LXFacade 給出對應的經過處理的單元圖陣列。
    /// - Parameters:
    ///   - keyArray: 給定的讀音索引鍵陣列（相容舊版 [String] 介面）。
    ///   - partiallyMatch: 是否對使用者片語啟用前綴部分匹配。
    ///   - supplyLimit: CNS／GBEX 之補充供給上限（每查詢、每來源）；nil＝不限。
    /// - Returns: 對應的經過處理的單元圖陣列。
    func unigramsFor(
      keyArray: [String],
      partiallyMatch: Bool = false,
      supplyLimit: Int? = nil,
      perKeyEntryLimit: Int? = nil
    )
      -> [Homa.Gram] {
      unigramsFor(
        keyArray: keyArray.map { Homa.PossibleKey.singleKey($0) },
        partiallyMatch: partiallyMatch,
        supplyLimit: supplyLimit,
        perKeyEntryLimit: perKeyEntryLimit
      )
    }

    /// 給定讀音索引鍵陣列，讓 LXFacade 給出對應的經過處理的單元圖陣列。
    /// - Parameters:
    ///   - keyArray: 給定的讀音索引鍵陣列。
    ///   - partiallyMatch: 是否對使用者片語啟用前綴部分匹配。
    ///   - supplyLimit: CNS／GBEX 之補充供給上限（每查詢、每來源）；nil＝不限。
    ///     只截「補充資料」之供給，不動原廠核心、使用者片語、符號等其餘來源。
    ///     此值係查詢語義之一維，故一併進入快取鍵（見 `cacheKeyTaggingSupplyLimit`）。
    /// - Returns: 對應的經過處理的單元圖陣列。
    func unigramsFor(
      keyArray: [Homa.PossibleKey],
      partiallyMatch: Bool,
      supplyLimit: Int? = nil,
      perKeyEntryLimit: Int? = nil
    )
      -> [Homa.Gram] {
      let hasAlternatives = keyArray.contains { $0.count > 1 }

      if hasAlternatives {
        return unigramsForWithAlternatives(
          keyArray: keyArray,
          partiallyMatch: partiallyMatch,
          supplyLimit: supplyLimit,
          perKeyEntryLimit: perKeyEntryLimit
        )
      }

      // Fast path: single key per position — use existing logic unchanged
      let flatKeyArray = keyArray.map(\.first)
      let keyChain = flatKeyArray.joined(separator: "-")
      let cacheKey = Self.cacheKeyTaggingSupplyLimit(
        partiallyMatch ? "\(keyChain)\tPM1" : "\(keyChain)\tPM0",
        supplyLimit
      )
      let noEmptyKey = !flatKeyArray.isEmpty && flatKeyArray.allSatisfy { !$0.isEmpty }
      guard noEmptyKey else { return [] }
      /// 給空白鍵指定輸出值。
      let asciiSpace = " "
      if flatKeyArray == [asciiSpace] { return [.init(keyArray: flatKeyArray, value: asciiSpace)] }
      /// 給虛擬空白鍵指定輸出值：`_SPACE_HW` ⇒ 半形空白、`_SPACE_FW` ⇒ 全形空白。
      if let virtualSpaceGram = Self.virtualSpaceGram(forKeyArray: flatKeyArray) {
        return [virtualSpaceGram]
      }
      // 檢查 LRU 快取
      let fingerprint = currentGramCacheFingerprint
      if fingerprint != unigramCacheFingerprint {
        unigramLRUCache.removeAll(keepingCapacity: true)
        unigramCacheFingerprint = fingerprint
      }
      if let cached = cachedGrams(forCacheKey: cacheKey) {
        return cached
      }
      // 先取分鐘桶、再進行任何 Token 求值：跨分鐘之長查詢因此只會提早作廢。
      let queryMinuteBucket = LXAssembly.dateTimeTokenMinuteBucket
      // `config.bypassUserPhrasesData` 啟用時，除了 Associated Phrases 以外的資料全部忽略。
      /// 準備不同的語言模組容器，開始逐漸往容器陣列內塞入資料。
      var rawAllUnigrams: [Homa.Gram] = []
      rawAllUnigrams.reserveCapacity(Swift.max(16, flatKeyArray.count * 8))
      var factoryCoreUnigramsResult: [Homa.Gram] = []

      if !config.isCassetteEnabled
        || config.isCassetteEnabled && (flatKeyArray.first?.hasPrefix("_") ?? false) {
        // 先給出 NumPad 的結果。
        rawAllUnigrams += supplyNumPadUnigrams(key: keyChain, keyArray: flatKeyArray)
        // 注音文資料等雜項資料。LXMisc 與 LXCore 的 score 在 (-10.0, 0.0) 這個區間內。
        rawAllUnigrams += factoryUnigramsFor(
          key: keyChain,
          keyArray: flatKeyArray,
          entryType: .zhuyinwen
        )
        // nonKanji 內容（假名、鴨蛋零等）對應普通讀音。
        rawAllUnigrams += factoryUnigramsFor(
          key: keyChain,
          keyArray: flatKeyArray,
          entryType: .nonKanji
        )
        // `_` 開頭的特殊 key（標點、半形標點、特殊符號）存放在 MISC 欄位。
        if keyChain.hasPrefix("_"), keyChain.count > 1 {
          let factoryPunctuation = factoryUnigramsFor(
            key: keyChain,
            keyArray: flatKeyArray,
            entryType: .letterPunctuations
          )
          rawAllUnigrams += factoryPunctuation
          // P359：標點資料已移出原廠核心辭典；僅在辭典未供給時由子模組補上。
          if factoryPunctuation.isEmpty {
            rawAllUnigrams += lxFactoryPunctuation.unigramsFor(keyArray: flatKeyArray)
          }
        }
        // 原廠核心辭典內容。
        factoryCoreUnigramsResult = factoryCoreUnigramsFor(
          key: keyChain,
          keyArray: flatKeyArray,
          perKeyEntryLimit: perKeyEntryLimit
        )
        // 與替代讀音路徑共用同一出口（判準取元圖自身之讀音）：單音節 demote、多讀音剔除。
        if config.filterNonCNSReadings, !isCHS {
          factoryCoreUnigramsResult = factoryCoreUnigramsResult.compactMap(cnsReadingFiltered)
        }
        if config.filterFactoryKanjisOfNonCurrentInputMode, flatKeyArray.count == 1 {
          factoryCoreUnigramsResult.removeAll { thisUnigram in
            guard let firstChar = thisUnigram.current.first else { return false }
            // 查 contradictory mode（與當前模式相反）的特有字：
            //   CHT 模式 (isCHS=false) → 查簡體特有 (isCHS: true)
            //   CHS 模式 (isCHS=true)  → 查繁體特有 (isCHS: false)
            return factory.plainBopomofo.isExclusive(
              isCHS: !isCHS,
              reading: keyChain,
              target: firstChar
            ) == true
          }
        }
        // 正式追加原廠核心辭典檢索結果。
        rawAllUnigrams += factoryCoreUnigramsResult

        if config.isCNSEnabled {
          rawAllUnigrams += supplementalCNSAndGBEXUnigramsFor(
            key: keyChain,
            keyArray: flatKeyArray,
            supplyLimit: supplyLimit
          )
        }
        // 額外掛載的語言模組來源（多來源掛載）：預設為空，故對既有行為零影響。
        rawAllUnigrams += mountedSupplierGrams(keyArray: flatKeyArray, partiallyMatch: partiallyMatch)
      }

      if !config.bypassUserPhrasesData, config.isSymbolEnabled {
        rawAllUnigrams += lxUserSymbols.unigramsFor(key: keyChain, keyArray: flatKeyArray)
        if !config.isCassetteEnabled {
          rawAllUnigrams += factoryUnigramsFor(
            key: keyChain,
            keyArray: flatKeyArray,
            entryType: .symbolPhrases
          )
        }
      }

      if !config.bypassUserPhrasesData {
        let allowBoostingSingleKanji = config.allowRescoringSingleKanjiCandidates
        let factorySingleReadingValueHashes: Set<Int> = factoryCoreUnigramsResult.reduce(into: []) {
          if $1.keyArray.count == 1 { $0.insert($1.hashValue) }
        }
        var allUserPhraseUnigrams: [Homa.Gram] = []
        var userPhraseUnigrams: [Homa.Gram]
        if partiallyMatch {
          userPhraseUnigrams = Array(
            lxUserPhrases.unigramsFor(
              keyPrefix: keyChain,
              omitNonTemporarySingleCharNonSymbolUnigrams: !allowBoostingSingleKanji,
              factorySingleReadingValueHashes: factorySingleReadingValueHashes
            ).reversed()
          )
        } else {
          userPhraseUnigrams = Array(
            lxUserPhrases.unigramsFor(
              key: keyChain,
              keyArray: flatKeyArray,
              omitNonTemporarySingleCharNonSymbolUnigrams: !allowBoostingSingleKanji,
              factorySingleReadingValueHashes: factorySingleReadingValueHashes
            ).reversed()
          )
        }
        userPhraseUnigrams = userPhraseUnigrams.map { $0.markedAsUserDictionary() }
        if flatKeyArray.count == 1, let topScore = rawAllUnigrams.lazy.map(\.probability).max() {
          userPhraseUnigrams = userPhraseUnigrams.map { currentUnigram in
            // 加冕只及於單元圖：n-gram 列之分數係作者所寫之條件機率，改寫它會令
            // 「p > 單元圖基線」那道閘門失效（該列於是變成「有語境即必勝」）。
            guard currentUnigram.keyArray.count == 1, currentUnigram.isUnigram else {
              return currentUnigram
            }
            return Homa.Gram(
              keyArray: currentUnigram.keyArray,
              value: currentUnigram.current,
              score: Swift.min(topScore + 0.000114514, currentUnigram.probability),
              isFromUserDictionary: true
            )
          }
        }
        allUserPhraseUnigrams = userPhraseUnigrams
        rawAllUnigrams = allUserPhraseUnigrams + rawAllUnigrams
      }

      // 定期清理 InputToken HashMap 以防止記憶體洩漏
      cleanupInputTokenHashMapIfNeeded()

      // 本查詢所含日期時間 Token 之身分雜湊；非空即令此快取條目以分鐘為界。
      var tokenHashes: Set<Int> = []

      // 分析且處理可能存在的 InputToken（in-place 展開，避免双重陣列）。
      var expandedUnigrams: [Homa.Gram] = []
      expandedUnigrams.reserveCapacity(rawAllUnigrams.count)
      for unigram in rawAllUnigrams {
        let convertedValues = unigram.current.parseAsInputToken(isCHS: isCHS)
        if convertedValues.isEmpty {
          expandedUnigrams.append(unigram)
        } else {
          for (absDelta, value) in convertedValues.enumerated() {
            let newScore: Double = -80 - Double(absDelta) * 0.01
            expandedUnigrams.append(.init(keyArray: flatKeyArray, value: value, score: newScore))
            let hashKey = "\(keyChain)\t\(value)".hashValue
            tokenHashes.insert(hashKey)
            inputTokenHashesArray.insert(hashKey)
          }
        }
      }
      rawAllUnigrams = expandedUnigrams

      if config.isCassetteEnabled {
        rawAllUnigrams.insert(
          contentsOf: factory.cassette.unigramsFor(key: keyChain, keyArray: flatKeyArray),
          at: 0
        )
      } else if config.isSCPCEnabled || config.alwaysSupplyETenDOSUnigrams {
        rawAllUnigrams += factory.plainBopomofo.valuesFor(key: keyChain, isCHS: isCHS).map {
          Homa.Gram(
            keyArray: flatKeyArray,
            value: $0,
            score: config.isSCPCEnabled ? 0 : -9.5
          )
        }
      } else if rawAllUnigrams.isEmpty,
                keyArray.count == 1,
                factory.plainBopomofo.hasValuesFor(key: keyChain) {
        // 原廠核心辭典查無此讀音、但 lxPlainBopomofo 確認為合法 BPMF 讀音時，
        // 附加低權重候選以履行 hasUnigramsForFast 的語義保證。
        rawAllUnigrams += factory.plainBopomofo.valuesFor(key: keyChain, isCHS: isCHS).map {
          Homa.Gram(keyArray: flatKeyArray, value: $0, score: -9.5)
        }
      }

      let dateTimeUnigrams = queryDateTimeUnigrams(with: keyChain, keyArray: flatKeyArray)
      if !dateTimeUnigrams.isEmpty {
        dateTimeUnigrams.forEach { tokenHashes.insert("\(keyChain)\t\($0.current)".hashValue) }
        rawAllUnigrams.append(contentsOf: dateTimeUnigrams)
      }

      if keyChain == "_punct_list" {
        rawAllUnigrams.append(contentsOf: getHaninSymbolMenuUnigrams())
      }

      // 提前處理語彙置換。
      if !config.bypassUserPhrasesData, config.isPhraseReplacementEnabled {
        for i in 0 ..< rawAllUnigrams.count {
          let oldUnigram = rawAllUnigrams[i]
          let newValue = lxReplacements.valuesFor(key: oldUnigram.current)
          guard !newValue.isEmpty else { continue }
          // 語彙置換不改動前驗詞鏈：multigram 條目的前文語境仍屬有效。
          let newUnigram = Homa.Gram(
            keyArray: oldUnigram.keyArray,
            value: newValue,
            score: oldUnigram.probability,
            previous: oldUnigram.previous,
            anterior: oldUnigram.anterior
          )
          rawAllUnigrams[i] = newUnigram
        }
      }

      let dataAsFilter: Set<String> = config.bypassUserPhrasesData
        ? []
        : .init(
          lxFiltered.unigramsFor(key: keyChain, keyArray: flatKeyArray).lazy.map(\.current)
        )
      rawAllUnigrams.consolidate(filter: dataAsFilter)
      // 同分者一律維持既有次序。SE-0372 自 Swift 5.8 起保證 `sort`／`sorted` 為穩定排序，
      // 故 `stableSort` 與直接 `sort(by:)` 等價（`stableSort` 仍保留：其為序列擴充、意圖外顯）。
      // 此處次序即語義：使用者片語先於原廠（見上方 `allUserPhraseUnigrams + rawAllUnigrams`），
      // 而使用者片語本身已反轉為「新列在前」。故同分時「最近一次寫入者」勝出——升權／降權
      // 之列因此恆能壓過同一讀音底下既有的 `#Override` 列（控頻查核以此序為判準）。
      rawAllUnigrams = rawAllUnigrams.stableSort { $0.probability > $1.probability }
      // POM 記憶作為 n-gram 統計來源（S2）：附加於 unigram 之後、不經 consolidate
      // （避免與同名 unigram 去重互擾）。僅餵「帶前後文」的 contextual 記憶——bare unigram
      // 記憶對 DP 無貢獻（節點 unigramScore 取陣列首筆、不選中尾端注入）且會污染選字窗
      // 原始候選清單（fetchCandidates 僅排除 contextual grams）；unigram 記憶改由
      // LibVanguard 建議通道浮現（受 fetch／「固定順序」等把守）。
      // 分數＝POM 自身的對數分數（見 `pomContextualGrams`）：剛生成者近 0、隨時間下探。
      if config.fetchSuggestionsFromPerceptionOverrideModel {
        rawAllUnigrams.append(
          contentsOf: pomContextualGrams(
            headReading: keyChain,
            timestamp: Date().timeIntervalSince1970,
            matchMode: .exact
          )
        )
      }
      // Store in LRU cache with size limit
      storeGrams(
        rawAllUnigrams,
        forCacheKey: cacheKey,
        tokenHashes: tokenHashes,
        minuteBucket: queryMinuteBucket
      )
      return rawAllUnigrams
    }

    // 確保關聯詞語資料在首次剛需時得以即時載入。
    internal func ensureAssociatesLoaded() {
      if !lxAssociates.isLoaded {
        let wasAsync = asyncLoadingUserData
        asyncLoadingUserData = false
        Self.associatesLazyLoader?()
        asyncLoadingUserData = wasAsync
      }
    }

    /// Allows unit tests to mutate individual sub-language models without exposing them publicly.
    /// The provided closures receive mutable references to the backing instances; pass `nil` to leave a store untouched.
    ///
    /// Dev notes: Switching that guard to `#if canImport(Testing) || canImport(XCTest)`
    /// would actually compile the block out in this target: the LexiconAssembly
    /// product doesn’t link either framework, so canImport evaluates to false and
    /// the helper disappears—tests wouldn’t see injectTestData at all.
    /// Keeping `#if DEBUG` (or introducing a dedicated -D flag you enable for tests)
    /// is safer: it remains available when you build in the debug/test configuration,
    /// but it still drops out of release binaries.
    /// - Parameters:
    ///   - userPhrases: Mutator for the user phrases store.
    ///   - userFilter: Mutator for the exclusion list store.
    ///   - userSymbols: Mutator for the symbol menu store.
    ///   - replacements: Mutator for the user replacements store.
    ///   - associates: Mutator for the associates store.
    ///   - lxPerceptor: Mutator for the LXPerceptor memory.
    func injectTestData(
      userPhrases: ((inout LXCoreEX) -> ())? = nil,
      userFilter: ((inout LXCoreEX) -> ())? = nil,
      userSymbols: ((inout LXCoreEX) -> ())? = nil,
      replacements: ((inout LXReplacements) -> ())? = nil,
      associates: ((inout LXAssociates) -> ())? = nil,
      lxPerceptor: ((inout LXPerceptor) -> ())? = nil
    ) {
      if let mutator = userPhrases {
        mutator(&lxUserPhrases)
      }
      if let mutator = userFilter {
        mutator(&lxFiltered)
      }
      if let mutator = userSymbols {
        mutator(&lxUserSymbols)
      }
      if let mutator = replacements {
        mutator(&lxReplacements)
      }
      if let mutator = associates {
        mutator(&lxAssociates)
      }
      if let mutator = lxPerceptor {
        mutator(&self.lxPerceptor)
      }
      // injectTestData 直接修改 sub-LM，必須使 LRU cache 失效。
      unigramLRUCache.removeAll(keepingCapacity: true)
    }

    /// 狂拼整詞簡拼查詢（R2-α）。
    ///
    /// 給定「每位置的 & 連接前綴候選」（如 `["ㄧ&ㄩ","ㄕ&ㄙ","ㄒ","ㄅ"]`），
    /// 回傳可能的整詞候選——**候選段數不得多於格數**（見下）。
    /// 候選來源有二：factory「&」命中詞（逐位置 byte 前綴、恆為 partial 語義、與
    /// `partialMatchEnabled` 偏好無關）與 user-phrase 命中詞（多位置前綴交集掃描、有界）。
    /// 兩者依詞值去重（保留先出現者＝factory 側之讀音優先）、長於格數者一律剔除，
    /// 末了**一律按分數降冪**（同分者維持 factory 側在前）——即回傳序即名次序，
    /// **不得**再現「原廠區塊先、使用者片語區塊後」之分區陳列（見下）。
    /// **雷同之詞音配對（同值同讀音）者，其權重以使用者辭典者為最優先**（見下）。
    ///
    /// - Important: **「不得長於格數」即本查詢之上界**。原廠側本即等段
    ///   （`getEntryGroups(keysChopped:…)` 內定 `longerSegment: false` ⇒ 節點讀音段數
    ///   須與查詢格數相等）；使用者片語側所走的多位置前綴掃描則是通用前綴 API、**刻意
    ///   忽略多出的段**（`lxCoreEX.keyMatchesCells`；其兄弟 `keys(matchingPrefix:)`
    ///   同此語義）。故若不在此收斂，「兩格」之查詢會撈回三音節之詞（實錄：使用者片語
    ///   「科技獎」ㄎㄜ-ㄐㄧˋ-ㄐㄧㄤˇ 會被「ㄎㄐ」／`kj` 撈出），而消費者（狂打 copilot 窗
    ///   之簡拼整詞候選）會把使用者從未敲下之音節一併寫進組字器。
    ///   收斂為**上界**而非等段：短於格數者不在本查詢之拒絕範圍內（今日之兩分區掃描皆要求
    ///   覆蓋全部格，故實際輸出恆等段；「不短於格數」之要求由需要整詞完全匹配之消費端
    ///   自行把守，見 `autoApplyFuriousAbbreviationIfClearWinner`）。
    ///
    /// - Note: **控頻**：通用查詢路徑以「使用者片語置前 ＋ `consolidate` 先插入者勝」令使用者
    ///   辭典之權重優先；本查詢不搬「置前」之形式（那會連**讀音**一併改由使用者側決定），
    ///   改以使用者側之條目**就地取代**同配對之原廠條目——權重與讀音皆取使用者側，而
    ///   非雷同者（同值而異讀音）不在覆寫之列。因末了按分數排序，權重之升降**直接反映於
    ///   名次**：被降頻之原廠配對會沉到分數更高之使用者片語命中之後。
    func abbreviatedWordCandidates(keysChopped: [String]) -> [Homa.Gram] {
      guard !keysChopped.isEmpty, keysChopped.allSatisfy({ !$0.isEmpty }) else { return [] }
      var factoryGrams: [Homa.Gram] = []
      var userGrams: [Homa.Gram] = []
      let entryType: VanguardTrie.Trie.EntryType = isCHS ? .chs : .cht
      // 原廠核心辭典：「&」連讀、逐位置 byte 前綴（恆為 partial 語義）。
      factoryGrams = factoryChoppedUnigramsFor(
        keyArray: keysChopped, entryType: entryType, partiallyMatch: true
      )
      // 使用者片語：多位置前綴交集掃描（有界、訪問鍵數與乘積無關）。
      if !config.bypassUserPhrasesData {
        let prefixCells = keysChopped.map { cell in cell.split(separator: "&").map(String.init) }
        if prefixCells.allSatisfy({ !$0.isEmpty }) {
          let factorySingleReadingValueHashes: Set<Int> = factoryGrams.reduce(into: []) {
            if $1.keyArray.count == 1 { $0.insert($1.hashValue) }
          }
          userGrams = lxUserPhrases.unigramsFor(
            keyPrefixesByPosition: prefixCells,
            omitNonTemporarySingleCharNonSymbolUnigrams: !config.allowRescoringSingleKanjiCandidates,
            factorySingleReadingValueHashes: factorySingleReadingValueHashes
          ).map { $0.markedAsUserDictionary() }
        }
      }
      // 控頻：雷同之詞音配對（同值同讀音）者，其權重以使用者辭典者為最優先——見本函式之
      // `- Note:`。同一配對在使用者辭典內出現多筆時取其中最高分者。
      if !userGrams.isEmpty {
        var userGramByPair: [Homa.CandidatePair: Homa.Gram] = [:]
        for gram in userGrams {
          let pair = Homa.CandidatePair(keyArray: gram.keyArray, value: gram.current)
          if let existing = userGramByPair[pair], existing.probability >= gram.probability { continue }
          userGramByPair[pair] = gram
        }
        factoryGrams = factoryGrams.map { gram in
          userGramByPair[Homa.CandidatePair(keyArray: gram.keyArray, value: gram.current)] ?? gram
        }
      }
      // 依詞值去重（保留先出現者＝factory 側之讀音優先；長於格數者剔除——多出的段即使用者
      // 從未敲下之音節），末了按分數降冪穩定排序：回傳序即名次序，令控頻之升降得以跨來源生效。
      var seenValues = Set<String>()
      var result: [Homa.Gram] = []
      for gram in factoryGrams + userGrams {
        guard gram.keyArray.count <= keysChopped.count else { continue }
        guard !gram.current.isEmpty else { continue }
        // 本查詢無語境：帶前驗詞鏈之條目（bigram／trigram／缺口列）一律不得進入。
        // 其分數係條件機率 P(詞｜前文)，在無前文之處無從求值；若放行，等於把條件機率
        // 當無條件分數用，既會抬高名次、亦可能令「明勝」之自動套用失去語境依據。
        guard gram.isUnigram else { continue }
        guard seenValues.insert(gram.current).inserted else { continue }
        result.append(gram)
      }
      return result.stableSort { $0.probability > $1.probability }
    }

    // MARK: Private

    /// 檢索快取之一筆。
    ///
    /// `minuteBucket` 非 nil 者表示該結果含日期時間 Token：其壽命不得跨過產製當下之分鐘，
    /// 故命中前須比對分鐘桶。`tokenHashes` 係該結果所含 Token 之身分雜湊——`InputHandler`
    /// 於每次 `clear()` 會清空 `inputTokenHashesArray`，故命中快取時須把這些身分補回，
    /// 否則同一分鐘內重打同一 Token 時，候選雖仍是 Token 卻不再被認出。
    private struct GramCacheEntry {
      let grams: [Homa.Gram]
      let minuteBucket: Int?
      let tokenHashes: Set<Int>

      var isExpired: Bool {
        guard let minuteBucket else { return false }
        return minuteBucket != LXAssembly.dateTimeTokenMinuteBucket
      }
    }

    /// 笛卡爾積爆炸防禦預算上限。
    ///
    /// 當一個查詢的展開組合數量超過此值時，放棄逐組合展開、只保留原廠核心辭典的
    /// "&" 連讀查詢路徑，以避免在查詢過程中被笛卡爾積卡死（例如狂拼模式下的
    /// 不完全拼寫）。此閾值與 Homa 組字器的防禦閾值一致（625，P167 依末代
    /// Intel 硬體實測再校準：4,000 仍卡、625（=5⁴）順暢——維持免聲調 4 音節查詢）。
    private static let kCartesianProductBudgetLimit = 625

    private var asyncLoadingOverride: Bool?

    // LRU cache for unigramsFor
    private var unigramCacheFingerprint: Int = 0
    private var unigramLRUCache: [String: GramCacheEntry] = [:]

    // MARK: - 工具函式

    /// 本實例所使用之偏好來源。未注入時，逐次向 `PrefMgr.sharedSansDidSetOps` 索取
    /// （其本身即依當前 `OSUtils.defaultsStore` 解析）；注入之後則固定使用注入者。
    private let injectedPrefs: (any PrefMgrProtocol)?

    private var prefs: any PrefMgrProtocol { injectedPrefs ?? PrefMgr.sharedSansDidSetOps }

    /// 檢索快取（`unigramLRUCache`；其內容為 gram——含 POM 供應之 bigram／trigram——
    /// 故不以 unigram 名之）的世代指紋。**此為「哪些資料異動會令快取失效」的單一真源**：
    /// 任何會改變 `unigramsFor` 結果的狀態都必須併入此算式，否則舊查詢結果會殘留。
    /// 之所以收斂為單一處：本算式原先在 `unigramsFor` 與 `unigramsForWithAlternatives`
    /// 各抄一份，兩份一旦漂移即會出現「同一份資料、兩條查詢路徑對快取是否有效看法不一」。
    private var currentGramCacheFingerprint: Int {
      var hasher = Hasher()
      hasher.combine(config)
      hasher.combine(factory.dictionaryGeneration)
      hasher.combine(pomGeneration)
      hasher.combine(factory.cassetteGeneration)
      hasher.combine(gramSupplyHub.generation)
      return hasher.finalize()
    }

    private static func loadCassetteData(
      path: String,
      into factory: FactoryDictionary,
      useAsyncStrategy: Bool,
      locator: any UserDataLocator
    ) {
      func load() {
        if FileManager.default.isReadableFile(atPath: path) {
          factory.cassette.clear()
          factory.cassette.locator = locator
          factory.cassette.open(path)
          factory.bumpCassetteGeneration()
          vCLMLog("lxCassette: \(factory.cassette.count) entries of data loaded from: \(path)")
        } else {
          // 載入失敗時磁帶內容未變，故不動世代計數器（非同步路徑亦同此語義）。
          vCLMLog("lxCassette: File access failure: \(path)")
        }
      }
      if !useAsyncStrategy {
        load()
      } else {
        // CIN 解析經背景佇列調度、實際仍在 MainActor 上完成。
        let validator = factory.cassette.candidateKeysValidator
        LXAssembly.fileHandleQueue.async {
          mainSync {
            guard FileManager.default.isReadableFile(atPath: path) else {
              vCLMLog("lxCassette: File access failure: \(path)")
              return
            }
            var newCassette = LXCassette()
            newCassette.candidateKeysValidator = validator
            newCassette.locator = locator
            newCassette.open(path)
            let count = newCassette.count
            asyncOnMain {
              factory.cassette = newCassette
              vCLMLog("lxCassette: \(count) entries of data loaded from: \(path)")
            }
          }
        }
      }
    }

    /// 計算給定 PossibleKey 陣列的笛卡爾積展開總數（飽和計算、超過預算即早停）。
    private static func cartesianProductBudget(_ keyArray: [Homa.PossibleKey]) -> Int {
      var product = 1
      for pk in keyArray {
        let count = pk.count
        guard count > 1 else { continue }
        if product > Self.kCartesianProductBudgetLimit / count {
          return Self.kCartesianProductBudgetLimit + 1
        }
        product *= count
      }
      return product
    }

    /// 展開含有替代讀音的 PossibleKey 陣列為個別鍵陣列組合。
    /// 例如 [.multipleKeys(["ㄕ","ㄙ"]), .singleKey("ㄨ")] → [["ㄕ","ㄨ"], ["ㄙ","ㄨ"]]
    private static func expandPossibleKeyArrays(_ keyArray: [Homa.PossibleKey]) -> [[String]] {
      var result: [[String]] = [[]]
      for pk in keyArray {
        let alts = pk.allValues
        var newResult: [[String]] = []
        newResult.reserveCapacity(result.count * alts.count)
        for prefix in result {
          for alt in alts {
            newResult.append(prefix + [alt])
          }
        }
        result = newResult
      }
      return result
    }

    /// 為查詢快取之鍵補上「補充供給上限」這一維。
    ///
    /// 同一讀音可能一次以「上限 N」取（copilot 窗）、一次以「不限」取（標準選字窗），
    /// 兩者之結果不同，故不得共用快取條目。不限者回傳原鍵——既有條目之鍵形因此不變，
    /// 亦省去為既有呼叫端重算一次。
    private static func cacheKeyTaggingSupplyLimit(_ base: String, _ supplyLimit: Int?) -> String {
      guard let supplyLimit else { return base }
      return "\(base)\tSL\(supplyLimit)"
    }

    /// 自檢索快取取用一筆結果。含日期時間 Token 者跨分鐘即作廢、不另回傳。
    private func cachedGrams(forCacheKey key: String) -> [Homa.Gram]? {
      guard let entry = unigramLRUCache[key] else { return nil }
      guard !entry.isExpired else {
        unigramLRUCache.removeValue(forKey: key)
        return nil
      }
      if !entry.tokenHashes.isEmpty {
        // Token 身分不隨快取存活：`InputHandler.clear()` 會清空該集合，命中時須補回。
        inputTokenHashesArray.formUnion(entry.tokenHashes)
      }
      return entry.grams
    }

    /// 存入檢索快取。`tokenHashes` 非空者即含日期時間 Token，其壽命以分鐘桶為界。
    /// - Parameter minuteBucket: 查詢開始時之分鐘桶。須早於任何 Token 求值取得，
    ///   如此跨分鐘之長查詢只會使條目提早作廢，絕不會以舊值冒充新一分鐘之結果。
    private func storeGrams(
      _ grams: [Homa.Gram],
      forCacheKey key: String,
      tokenHashes: Set<Int>,
      minuteBucket: Int
    ) {
      unigramLRUCache[key] = GramCacheEntry(
        grams: grams,
        minuteBucket: tokenHashes.isEmpty ? nil : minuteBucket,
        tokenHashes: tokenHashes
      )
      if unigramLRUCache.count > 1_024 {
        let half = unigramLRUCache.count / 2
        let keysToRemove = Array(unigramLRUCache.keys.prefix(half))
        keysToRemove.forEach { unigramLRUCache.removeValue(forKey: $0) }
      }
    }

    /// 移出與該列同值之臨時記錄（整檔重載本會清空整個臨時表，增量路徑只清這一筆）。
    private func removeTemporaryDuplicate(ofRow row: String, isFiltering: Bool) {
      let cells = row.split(separator: " ").prefix(2).map(String.init)
      guard cells.count == 2 else { return }
      let keyChain = cells[1]
      let value = cells[0]
      var tempMap = isFiltering ? lxFiltered.temporaryMap : lxUserPhrases.temporaryMap
      guard var grams = tempMap[keyChain] else { return }
      grams.removeAll { $0.current == value }
      tempMap[keyChain] = grams.isEmpty ? nil : grams
      if isFiltering {
        lxFiltered.temporaryMap = tempMap
      } else {
        lxUserPhrases.temporaryMap = tempMap
      }
    }

    /// 把 POM 的 contextual 記憶接成 gram（S2）。
    ///
    /// POM 之分數與語料側同為「對數分數」語義（見 `LXPerceptor.calculateWeight`）：
    /// 剛生成者近 0（永遠壓過語料），隨時間單調下探至淘汰閾值（老記憶可能輸給語料）。
    /// 故此處直接以其分數為 gram 機率，不做任何換算或補正——`Node` 與 DP 只比數值，
    /// 兩者因而落在同一數線上，且不需「同值語料分數」作底。
    private func pomContextualGrams(
      headReading: String,
      timestamp: Double,
      matchMode: LXAssembly.POMQueryMode
    )
      -> [Homa.Gram] {
      lxPerceptor.perceptionsFor(
        headReading: headReading,
        timestamp: timestamp,
        matchMode: matchMode
      ).compactMap { pom -> Homa.Gram? in
        guard pom.previous != nil || pom.anterior != nil else { return nil }
        return Homa.Gram(
          keyArray: pom.headReading.split(separator: "-").map(String.init),
          current: pom.candidate,
          previous: pom.previous, anterior: pom.anterior,
          probability: pom.probability
        )
      }
    }

    /// 處理含替代讀音的鍵陣列查詢。
    /// 對原廠核心辭典 trie 使用 chopped（"&" 連接）路徑，對使用者資料使用展開路徑。
    /// - Parameter supplyLimit: CNS／GBEX 之補充供給上限（每查詢、每來源）；nil＝不限。
    private func unigramsForWithAlternatives(
      keyArray: [Homa.PossibleKey],
      partiallyMatch: Bool,
      supplyLimit: Int? = nil,
      perKeyEntryLimit: Int? = nil
    )
      -> [Homa.Gram] {
      let flatKeyArray = keyArray.map(\.first)
      let keyChain = flatKeyArray.joined(separator: "-")
      let cacheKey = Self.cacheKeyTaggingSupplyLimit(
        "ALT\t\(keyArray.hashValue)\tPL\(perKeyEntryLimit ?? -1)",
        supplyLimit
      )
      let noEmptyKey = !flatKeyArray.isEmpty && flatKeyArray.allSatisfy { !$0.isEmpty }
      guard noEmptyKey else { return [] }
      // 檢查 LRU 快取
      let fingerprint = currentGramCacheFingerprint
      if fingerprint != unigramCacheFingerprint {
        unigramLRUCache.removeAll(keepingCapacity: true)
        unigramCacheFingerprint = fingerprint
      }
      if let cached = cachedGrams(forCacheKey: cacheKey) {
        return cached
      }
      // 先取分鐘桶、再進行任何 Token 求值：跨分鐘之長查詢因此只會提早作廢。
      let queryMinuteBucket = LXAssembly.dateTimeTokenMinuteBucket
      // 展開替代讀音陣列（供非原廠核心辭典查詢使用）。
      // 若笛卡爾積展開總量超過預算，則放棄展開、只保留原廠核心辭典的 "&" 連讀查詢路徑，
      // 以免在查詢過程中被笛卡爾積卡死（例如狂拼模式下的不完全拼寫）。
      let cartesianBudgetExceeded = Self.cartesianProductBudget(keyArray) > Self.kCartesianProductBudgetLimit
      let expandedKeyArrays = cartesianBudgetExceeded ? [] : Self.expandPossibleKeyArrays(keyArray)
      // 原廠核心辭典使用 chopped 路徑（"&" 連接，發生在這裡，一次查詢）
      let choppedKeyArray = keyArray.map { $0.allValues.joined(separator: "&") }

      var rawAllUnigrams: [Homa.Gram] = []
      var factoryCoreUnigramsResult: [Homa.Gram] = []

      if !config.isCassetteEnabled
        || config.isCassetteEnabled && (flatKeyArray.first?.hasPrefix("_") ?? false) {
        rawAllUnigrams += supplyNumPadUnigrams(key: keyChain, keyArray: flatKeyArray)
        rawAllUnigrams += factoryChoppedUnigramsFor(keyArray: choppedKeyArray, entryType: .zhuyinwen)
        rawAllUnigrams += factoryChoppedUnigramsFor(keyArray: choppedKeyArray, entryType: .nonKanji)
        if keyChain.hasPrefix("_"), keyChain.count > 1 {
          rawAllUnigrams += factoryChoppedUnigramsFor(keyArray: choppedKeyArray, entryType: .letterPunctuations)
        }
        factoryCoreUnigramsResult = factoryChoppedCoreUnigramsFor(
          keyArray: choppedKeyArray,
          strategy: .configuredLookup,
          perKeyEntryLimit: perKeyEntryLimit
        )
        // 判準一律以**元圖自身之讀音**為準（P369）。舊制以「查詢之任一展開變體符合即放行」：
        // 桶查詢（單一注音前綴之全體補全）因此幾乎不可能 demote；而該式又須先展開笛卡爾積
        // ⇒ 預算超閾時整段過濾被靜默略過（`!cartesianBudgetExceeded` 之守衛即其補丁）。
        // 改以自身讀音之後，兩者一併收口，且不再依賴展開。
        if config.filterNonCNSReadings, !isCHS {
          factoryCoreUnigramsResult = factoryCoreUnigramsResult.compactMap(cnsReadingFiltered)
        }
        // 同型之第二處（P369 順帶收口）：原以「全部展開變體皆為反側特有」判之，超預算時
        // `expandedKeyArrays` 為空 ⇒ `allSatisfy` 對空集合恆真 ⇒ 整批核心元圖被清空。
        // 改以元圖自身之讀音判之，既不依賴展開、亦不再有空的空集合語義。
        if config.filterFactoryKanjisOfNonCurrentInputMode, flatKeyArray.count == 1 {
          factoryCoreUnigramsResult.removeAll { thisUnigram in
            guard let firstChar = thisUnigram.current.first else { return false }
            return factory.plainBopomofo.isExclusive(
              isCHS: !isCHS,
              reading: thisUnigram.keyArray.joined(separator: "-"),
              target: firstChar
            ) == true
          }
        }
        rawAllUnigrams += factoryCoreUnigramsResult
        if config.isCNSEnabled {
          rawAllUnigrams += supplementalChoppedCNSAndGBEXUnigramsFor(
            keyArray: choppedKeyArray,
            supplyLimit: supplyLimit
          )
        }
        // 額外掛載的語言模組來源（多來源掛載）：預設為空，故對既有行為零影響。
        // 替代讀音路徑以 "&" 連讀鍵詢問，與原廠核心辭典的 chopped 路徑一致。
        rawAllUnigrams += mountedSupplierGrams(keyArray: choppedKeyArray, partiallyMatch: partiallyMatch)
      }

      if !config.bypassUserPhrasesData, config.isSymbolEnabled {
        for subKeyArray in expandedKeyArrays {
          let subKeyChain = subKeyArray.joined(separator: "-")
          rawAllUnigrams += lxUserSymbols.unigramsFor(key: subKeyChain, keyArray: subKeyArray)
        }
        if !config.isCassetteEnabled {
          rawAllUnigrams += factoryChoppedUnigramsFor(keyArray: choppedKeyArray, entryType: .symbolPhrases)
        }
      }

      if !config.bypassUserPhrasesData {
        let allowBoostingSingleKanji = config.allowRescoringSingleKanjiCandidates
        let factorySingleReadingValueHashes: Set<Int> = factoryCoreUnigramsResult.reduce(into: []) {
          if $1.keyArray.count == 1 { $0.insert($1.hashValue) }
        }
        var allUserPhraseUnigrams: [Homa.Gram] = []
        if partiallyMatch {
          // 多位置前綴交集掃描：一次掃描取代「逐 combo 各做一次前綴查詢」。
          // 訪問鍵數與笛卡爾乘積無關，避免 `ysxb` 類查詢把詞庫查詢展開成天文數字。
          allUserPhraseUnigrams = Array(
            lxUserPhrases.unigramsFor(
              keyPrefixesByPosition: keyArray.map(\.allValues),
              omitNonTemporarySingleCharNonSymbolUnigrams: !allowBoostingSingleKanji,
              factorySingleReadingValueHashes: factorySingleReadingValueHashes
            ).reversed()
          )
        } else {
          for subKeyArray in expandedKeyArrays {
            let subKeyChain = subKeyArray.joined(separator: "-")
            allUserPhraseUnigrams += Array(
              lxUserPhrases.unigramsFor(
                key: subKeyChain,
                keyArray: subKeyArray,
                omitNonTemporarySingleCharNonSymbolUnigrams: !allowBoostingSingleKanji,
                factorySingleReadingValueHashes: factorySingleReadingValueHashes
              ).reversed()
            )
          }
        }
        allUserPhraseUnigrams = allUserPhraseUnigrams.map { $0.markedAsUserDictionary() }
        if flatKeyArray.count == 1, let topScore = rawAllUnigrams.lazy.map(\.probability).max() {
          allUserPhraseUnigrams = allUserPhraseUnigrams.map { currentUnigram in
            guard currentUnigram.keyArray.count == 1 else { return currentUnigram }
            return Homa.Gram(
              keyArray: currentUnigram.keyArray,
              value: currentUnigram.current,
              score: Swift.min(topScore + 0.000114514, currentUnigram.probability),
              isFromUserDictionary: true
            )
          }
        }
        rawAllUnigrams = allUserPhraseUnigrams + rawAllUnigrams
      }

      cleanupInputTokenHashMapIfNeeded()

      // 本查詢所含日期時間 Token 之身分雜湊；非空即令此快取條目以分鐘為界。
      var tokenHashes: Set<Int> = []

      var expandedUnigrams: [Homa.Gram] = []
      expandedUnigrams.reserveCapacity(rawAllUnigrams.count)
      for unigram in rawAllUnigrams {
        let convertedValues = unigram.current.parseAsInputToken(isCHS: isCHS)
        if convertedValues.isEmpty {
          expandedUnigrams.append(unigram)
        } else {
          for (absDelta, value) in convertedValues.enumerated() {
            let newScore: Double = -80 - Double(absDelta) * 0.01
            expandedUnigrams.append(.init(keyArray: flatKeyArray, value: value, score: newScore))
            let hashKey = "\(keyChain)\t\(value)".hashValue
            tokenHashes.insert(hashKey)
            inputTokenHashesArray.insert(hashKey)
          }
        }
      }
      rawAllUnigrams = expandedUnigrams

      if config.isCassetteEnabled {
        for subKeyArray in expandedKeyArrays {
          let subKeyChain = subKeyArray.joined(separator: "-")
          rawAllUnigrams.insert(
            contentsOf: factory.cassette.unigramsFor(key: subKeyChain, keyArray: subKeyArray),
            at: 0
          )
        }
      } else if config.isSCPCEnabled || config.alwaysSupplyETenDOSUnigrams {
        for subKeyArray in expandedKeyArrays {
          let subKeyChain = subKeyArray.joined(separator: "-")
          rawAllUnigrams += factory.plainBopomofo.valuesFor(key: subKeyChain, isCHS: isCHS).map {
            Homa.Gram(
              keyArray: flatKeyArray,
              value: $0,
              score: config.isSCPCEnabled ? 0 : -9.5
            )
          }
        }
      } else if rawAllUnigrams.isEmpty {
        for subKeyArray in expandedKeyArrays {
          let subKeyChain = subKeyArray.joined(separator: "-")
          if factory.plainBopomofo.hasValuesFor(key: subKeyChain) {
            rawAllUnigrams += factory.plainBopomofo.valuesFor(key: subKeyChain, isCHS: isCHS).map {
              Homa.Gram(keyArray: flatKeyArray, value: $0, score: -9.5)
            }
          }
        }
      }

      for subKeyArray in expandedKeyArrays {
        let subKeyChain = subKeyArray.joined(separator: "-")
        let dateTimeUnigrams = queryDateTimeUnigrams(with: subKeyChain, keyArray: subKeyArray)
        if !dateTimeUnigrams.isEmpty {
          dateTimeUnigrams.forEach {
            tokenHashes.insert("\(subKeyChain)\t\($0.current)".hashValue)
          }
          rawAllUnigrams.append(contentsOf: dateTimeUnigrams)
        }
      }

      if keyChain == "_punct_list" {
        rawAllUnigrams.append(contentsOf: getHaninSymbolMenuUnigrams())
      }

      if !config.bypassUserPhrasesData, config.isPhraseReplacementEnabled {
        for i in 0 ..< rawAllUnigrams.count {
          let oldUnigram = rawAllUnigrams[i]
          let newValue = lxReplacements.valuesFor(key: oldUnigram.current)
          guard !newValue.isEmpty else { continue }
          // 語彙置換不改動前驗詞鏈：multigram 條目的前文語境仍屬有效。
          let newUnigram = Homa.Gram(
            keyArray: oldUnigram.keyArray,
            value: newValue,
            score: oldUnigram.probability,
            previous: oldUnigram.previous,
            anterior: oldUnigram.anterior
          )
          rawAllUnigrams[i] = newUnigram
        }
      }

      let dataAsFilter: Set<String> = config.bypassUserPhrasesData
        ? []
        : Set(
          expandedKeyArrays.flatMap { subKeyArray in
            lxFiltered.unigramsFor(key: subKeyArray.joined(separator: "-"), keyArray: subKeyArray)
          }.map(\.current)
        )
      rawAllUnigrams.consolidate(filter: dataAsFilter)
      // 同分者一律維持既有次序。SE-0372 自 Swift 5.8 起保證 `sort`／`sorted` 為穩定排序，
      // 故 `stableSort` 與直接 `sort(by:)` 等價（`stableSort` 仍保留：其為序列擴充、意圖外顯）。
      // 此處次序即語義：使用者片語先於原廠（見上方 `allUserPhraseUnigrams + rawAllUnigrams`），
      // 而使用者片語本身已反轉為「新列在前」。故同分時「最近一次寫入者」勝出——升權／降權
      // 之列因此恆能壓過同一讀音底下既有的 `#Override` 列（控頻查核以此序為判準）。
      rawAllUnigrams = rawAllUnigrams.stableSort { $0.probability > $1.probability }
      // POM 記憶作為 n-gram 統計來源——同 fast path：僅餵「帶前後文」的 contextual 記憶。
      // 此為聲調桶（[PossibleKey] alternatives）路徑，keyChain 為各位置代表鍵（無調字形），
      // 故 POM head 比對**顯式**以 `.toneInsensitivePrefix`（去聲調等值）進行——桶查詢本就不能
      // 釘定聲調；fast path 的單鍵具體讀音（含第一聲）則維持 `.exact` 逐字等值。
      if config.fetchSuggestionsFromPerceptionOverrideModel {
        rawAllUnigrams.append(
          contentsOf: pomContextualGrams(
            headReading: keyChain,
            timestamp: Date().timeIntervalSince1970,
            matchMode: .toneInsensitivePrefix
          )
        )
      }
      storeGrams(
        rawAllUnigrams,
        forCacheKey: cacheKey,
        tokenHashes: tokenHashes,
        minuteBucket: queryMinuteBucket
      )
      return rawAllUnigrams
    }

    /// 當 HashMap 過大時自動清理
    private func cleanupInputTokenHashMapIfNeeded() {
      // 超過 3000 條目就直接清空（Set 無法保留插入順序，故不做部分截斷）。
      if inputTokenHashesArray.count > 3_000 {
        inputTokenHashesArray.removeAll(keepingCapacity: true)
      }
    }
  }
}
