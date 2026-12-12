// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation

// MARK: - IMEStateProtocol

public typealias CandidateInState = (keyArray: [String], value: String)

// MARK: - IMEStateProtocol

// 所有 IMEState 均遵守該協定：
public protocol IMEStateProtocol {
  init(_ data: IMEStateData, type: StateType)
  init(_ data: IMEStateData, type: StateType, node: CandidateNode)
  var type: StateType { get }
  var data: IMEStateData { get set }
  var displayedTextConverted: String { get }
  var markedTargetIsCurrentlyFiltered: Bool { get }
  var node: CandidateNode { get set }

  // Factory methods are no longer protocol requirements.
  // They are provided as protocol extension methods so that Darwin-specific
  // implementations (MainAssembly) can override the baseline (Shared) versions
  // without being shadowed by concrete struct implementations.
}

// MARK: - Factory Methods (protocol extension, baseline implementations)

extension IMEStateProtocol {
  public static func ofDeactivated() -> Self { .init(type: .ofDeactivated) }

  /// 生成「空」狀態。
  /// - Parameter isProvisional: 該狀態是否為**暫定**者（見 `IMEStateData.isProvisional`）。
  public static func ofEmpty(isProvisional: Bool = false) -> Self {
    var result = Self(type: .ofEmpty)
    result.data.isProvisional = isProvisional
    return result
  }

  /// 生成「作廢」狀態。
  /// - Parameter isProvisional: 該狀態是否為**暫定**者（見 `IMEStateData.isProvisional`）。
  public static func ofAbortion(isProvisional: Bool = false) -> Self {
    var result = Self(type: .ofAbortion)
    result.data.isProvisional = isProvisional
    return result
  }

  public static func ofCommitting(textToCommit: String) -> Self {
    var result = Self(type: .ofCommitting)
    result.textToCommit = textToCommit
    return result
  }

  public static func ofAssociates(candidates: [CandidateInState]) -> Self {
    var result = Self(type: .ofAssociates)
    result.candidates = candidates
    result.data.candidatePanelRole = .ofAssociates
    return result
  }

  public static func ofInputting(
    displayTextSegments: [String],
    cursor: Int,
    highlightAt highlightAtSegment: Int? = nil
  )
    -> Self {
    var result = Self(.init(), type: .ofInputting)
    result.data.displayTextSegments = displayTextSegments
    result.data.cursor = cursor
    result.data.marker = cursor
    if let seg = highlightAtSegment { result.data.highlightAtSegment = seg }
    return result
  }

  public static func ofMarking(
    displayTextSegments: [String],
    markedReadings: [String],
    cursor: Int,
    marker: Int,
    rawDisplayTextSegments: [String]? = nil
  )
    -> Self {
    var result = Self(.init(), type: .ofMarking)
    result.data.displayTextSegments = displayTextSegments
    result.data.cursor = cursor
    result.data.marker = marker
    result.data.markedReadings = markedReadings
    result.data.rawDisplayTextSegments = rawDisplayTextSegments
    return result
  }

  public static func ofCandidates(
    candidates: [CandidateInState],
    displayTextSegments: [String],
    cursor: Int
  )
    -> Self {
    var result = Self(.init(), type: .ofCandidates)
    result.data.displayTextSegments = displayTextSegments
    result.data.cursor = cursor
    result.data.marker = cursor
    result.data.candidates = candidates
    result.data.candidatePanelRole = .ofCandidates
    return result
  }

  public static func ofSymbolTable(node: CandidateNode) -> Self {
    .init(IMEStateData(), type: .ofSymbolTable, node: node)
  }
}

extension IMEStateProtocol {
  public init(
    _ data: IMEStateData = .init(),
    type: StateType = .ofEmpty
  ) {
    self.init(data, type: type)
  }

  public var isMarkedLengthValid: Bool { data.isMarkedLengthValid }
  public var displayedText: String { data.displayedText }
  public var displayTextSegments: [String] { data.displayTextSegments }
  public var markedRange: Range<Int> { data.markedRange }
  public var u16MarkedRange: Range<Int> { data.u16MarkedRange }
  public var u16Cursor: Int { data.u16Cursor }

  public var cursor: Int {
    get { data.cursor }
    set { data.cursor = newValue }
  }

  public var marker: Int {
    get { data.marker }
    set { data.marker = newValue }
  }

  public var convertedToInputting: Self {
    if type == .ofInputting { return self }
    var result = Self.ofInputting(
      displayTextSegments: data.displayTextSegments,
      cursor: data.cursor,
      highlightAt: nil
    )
    result.data.rawDisplayTextSegments = data.rawDisplayTextSegments
    result.tooltip = data.tooltipBackupForInputting
    return result
  }

  public var candidates: [CandidateInState] {
    get { data.candidates }
    set { data.candidates = newValue }
  }

  public var currentCandidate: CandidateInState? {
    data.currentCandidate
  }

  public var textToCommit: String {
    get { data.textToCommit }
    set { data.textToCommit = newValue }
  }

  public var tooltip: String {
    get { data.tooltip }
    set { data.tooltip = newValue }
  }

  /// 該參數僅用作輔助判斷。在 InputHandler 內使用的話，必須再檢查 !compositor.isEmpty。
  public var hasComposition: Bool {
    switch type {
    case .ofCandidates, .ofInputting, .ofMarking: return true
    default: return false
    }
  }

  public var isCandidateContainer: Bool {
    switch type {
    case .ofSymbolTable: return !node.members.isEmpty
    case .ofAssociates, .ofCandidates, .ofInputting: return !candidates.isEmpty
    default: return false
    }
  }

  /// 本狀態所對應之選字窗角色（含符號選單／服務選單之細分）。
  ///
  /// 選字窗只問此一項，其餘頁面契約由 ``CandidatePanelRole`` 之導出表查得。角色之**正本**
  /// 住 `data`（由候選之產生端寫入），本屬性只做兩件不能住 `data` 的事：
  ///
  /// 1. **與 `isCandidateContainer` 收斂**（不變式 I1）：非候選容器者一律 `.ofNone`。
  ///    窗之可見性本就取 `isCandidateContainer`，故「窗開著卻沒有角色」在此不可能出現。
  /// 2. **細分服務選單**：服務選單是符號選單之一種，其分別住在 `node`（節點自身資訊）、
  ///    不在 `data`。故 `data` 只存「可由候選與 `StateType` 決定」的部分，`node` 於此補判。
  public var candidatePanelRole: CandidatePanelRole {
    let stored = data.candidatePanelRole
    guard stored != .ofNone, isCandidateContainer else { return .ofNone }
    guard stored == .ofSymbolMenu, type == .ofSymbolTable, node.containsCandidateServices else {
      return stored
    }
    return .ofServiceMenu
  }

  public var highlightedCandidateIndex: Int? {
    get { data.highlightedCandidateIndex }
    set { data.highlightedCandidateIndex = newValue }
  }

  public var tooltipBackupForInputting: String {
    get { data.tooltipBackupForInputting }
    set { data.tooltipBackupForInputting = newValue }
  }

  public var tooltipDuration: Double {
    get { type == .ofMarking ? 0 : data.tooltipDuration }
    set { data.tooltipDuration = newValue }
  }
}

// MARK: - IMEState

/// 輸入會話當下的狀態快照。
///
/// `type` 標明語境（見 `StateType`），`data` 承載顯示文字、游標、候選清單與提示
/// 等資料，`node` 則指向符號表／候選樹的節點。狀態一經生成即不再就地改寫；
/// `switchState(_:)` 以新副本取代舊副本，既有副本可留存供測試或比較。
///
/// 各語境的建構器（`ofEmpty`、`ofInputting`、`ofMarking`、`ofCommitting` 等）
/// 集中處理該語境必備的欄位；`IMEStateData` 只存資料，顯示樣式與 UTF-16 投影
/// 由其擴充方法導出。`CandidateNode` 仍為參考型別，與會話層共用，不隨狀態副本
/// 複製。
public struct IMEState: IMEStateProtocol {
  // MARK: Lifecycle

  public init(
    _ data: IMEStateData = IMEStateData(),
    type: StateType = .ofEmpty
  ) {
    self.data = data
    self.type = type
  }

  /// 泛用初期化函式。
  /// - Parameters:
  ///   - data: 資料載體。
  ///   - type: 狀態類型。
  ///   - node: 節點。
  public init(
    _ data: IMEStateData,
    type: StateType = .ofSymbolTable,
    node: CandidateNode
  ) {
    self.data = data
    self.type = type
    self.node = node
    self.data.candidates = node.members.map { ([""], $0.name) }
    if type == .ofSymbolTable { self.data.candidatePanelRole = .ofSymbolMenu }
    if node.members.isEmpty {
      let newDisplayTextSegments = [node.name]
      // hardenVerticalPunctuationsIfNeeded 已移至 IMEStateParsed
      // factory method 的 call site 會在構造 state 之後手動呼叫
      self.data.displayTextSegments = newDisplayTextSegments
      self.data.cursor = self.data.displayTextSegments.first?.count ?? node.name.count
      self.data.marker = self.data.cursor
    } else {
      self.data.displayTextSegments.removeAll()
      self.data.cursor = 0
      self.data.marker = 0
    }
  }

  // MARK: Public

  public var type: StateType = .ofEmpty
  public var data: IMEStateData = .init()
  public var node: CandidateNode = .init(name: "")

  // MARK: - Protocol conformance (Shared baseline; Darwin overrides in IMEState.swift)

  /// 預設實作：回傳原始顯示文字。Darwin 端可覆蓋為經 ChineseConverter 轉換後的文字。
  public var displayedTextConverted: String { data.displayedText }

  /// 預設實作：Darwin 端可覆蓋為實際的 LXMgr 查詢結果。
  public var markedTargetIsCurrentlyFiltered: Bool { false }
}

// MARK: - IMEStateData

public struct IMEStateData {
  // MARK: Lifecycle

  public init() {}

  // MARK: Public

  public var highlightAtSegment: Int?
  public var reading: String = ""
  public var markedReadings = [String]()
  public var candidates = [CandidateInState]()
  public var textToCommit: String = ""

  public var tooltip: String = ""
  public var tooltipDuration: Double = 1.0
  public var tooltipBackupForInputting: String = ""
  public var tooltipColorState: TooltipColorState = .normal

  /// 本狀態所對應之選字窗角色（見 ``CandidatePanelRole``）：由候選之**產生端**寫入。
  ///
  /// 角色是狀態之資料、不是 UI 之資料：它決定「這扇窗現在該長什麼樣」，正如 `candidates`
  /// 決定「該顯示什麼」。存進狀態即可快照、可斷言——測試以一個 `IMEState` 值即足以斷言
  /// 「這一拍究竟屬於哪種窗」，無須在當下的 inputHandler 副作用中求值。
  ///
  /// - Important: 本值只是**基底**角色。符號選單與服務選單之分別住在 `node`，故讀取一律
  ///   經 ``IMEStateProtocol/candidatePanelRole``，不得直呼本欄位。
  /// - Important: 本值不得自成第二套真相。繞過 `switchState` 之直接賦值僅改顯示欄位、
  ///   沿用舊 `data`，故角色不變——這正是「角色貼在狀態上」而非「貼在會話上」之好處。
  public var candidatePanelRole: CandidatePanelRole = .ofNone

  /// 本狀態是否為「暫定」者：即輸入法已決定其內容、但尚未知會客體者。
  ///
  /// `switchState(_:caller:line:)` 對暫定狀態不寫入客體之組字區顯示，而留待本輪事件派送
  /// 結束時之結算（`settleProvisionalStateIfNeeded()`）一次寫足。同一輪事件內「先作廢、
  /// 後落本鍵」之場合（見 `Typewriter_Dualpin.delegateToBPMF`），客體遂免於見到「組字
  /// 結束旋即重新開始」之閃爍。本標記係狀態自身之資料，故任何非暫定之新狀態皆自然將其
  /// 洗去；反之，被正規化為 `.ofEmpty()` 者須一併帶上本標記，否則客體將永遠留著殘影。
  public var isProvisional: Bool = false

  /// 永遠儲存原始（未經 BPMFVS 投影）的文字資料。
  /// 當為 nil 時，退回至 displayTextSegments（即後者亦為原始資料）。
  public var rawDisplayTextSegments: [String]?

  /// 游標位置：恰在「未完成的讀音」的後方——亦即該讀音於內文組字區內之插入處的索引。
  ///
  /// 「未完成的讀音」指尚未固化的讀音：注拼槽內正在組裝的讀音，或混輸模式下尚待辨識的
  /// ASCII 緩衝區。該讀音以「讀音」的身分插進組字區，故其起始處即本值（讀音本身佔
  /// [本值, 本值＋讀音長度)）；未完成讀音為空時，本值直接繼承當前輸入游標位置。
  /// 用語遵循護摩引擎之術語體系：與文字輸入方向相反的方向為「後方」（Rear）。
  /// 凡由 `generateStateOfInputting()` 生成之 `.ofInputting` 狀態一律帶有本值，故消費端
  /// （如 Tooltip 之錨定）無須分辨「有無未完成讀音」。
  /// 本值係「拉平前之 `marker`」（＝未完成讀音之插入處），不能用 `min(cursor, marker)`
  /// （即 `markedRange` 之起點）代勞：`getMitigatedState(_:)` 於 `clientMitigationLevel < 2`
  /// 時會把 `.ofInputting` 狀態的 `marker` 拉平至 `cursor`（IMK 要求 selectionRange 之長度
  /// 為 0），而 `switchState()` 所存下者即拉平後之狀態（`state = next`），故該際
  /// `min(cursor, marker)` 退化為 `cursor`——未完成讀音之末端；該讀音之插入處遂唯本值承載。
  /// 級別 ≥ 2 時不拉平（該際兩者同值），惟彼時客體之內文組字區僅剩佔位字元、座標量測本
  /// 無從進行，故本值之主要用場仍在級別 < 2 之客體。
  public var cursorPosRightBehindTheUnfinishedReading: Int?

  public var highlightedCandidateIndex: Int? {
    didSet {
      guard let newValue = highlightedCandidateIndex else { return }
      // SymbolTable 的 members 會自動給 candidates 鏡照一份內容。
      if candidates.isEmpty || !candidates.indices.contains(newValue) {
        highlightedCandidateIndex = nil
      }
    }
  }

  public var currentCandidate: CandidateInState? {
    guard let idxCandidate = highlightedCandidateIndex else { return nil }
    guard !candidates.isEmpty else { return nil }
    guard candidates.indices.contains(idxCandidate) else { return nil }
    return candidates[idxCandidate]
  }

  public var cursor: Int = 0 {
    didSet {
      cursor = min(max(cursor, 0), displayedText.count)
    }
  }

  public var marker: Int = 0 {
    didSet {
      marker = min(max(marker, 0), displayedText.count)
    }
  }

  public var displayTextSegments = [String]() {
    didSet {
      displayedText = displayTextSegments.joined()
    }
  }

  public var displayedText: String = "" {
    didSet {
      if displayedText.rangeOfCharacter(from: .newlines) != nil {
        displayedText = displayedText.trimmingCharacters(in: .newlines)
      }
    }
  }

  /// 保證回傳未經 BPMFVS 投影的原始文字。
  public var rawDisplayedText: String {
    rawDisplayTextSegments?.joined() ?? displayedText
  }
}

extension IMEStateData {
  // MARK: Cursor & Marker & Range for UTF8

  public var markedRange: Range<Int> {
    min(cursor, marker) ..< max(cursor, marker)
  }

  // MARK: Cursor & Marker & Range for UTF16 (Read-Only)

  /// IMK 協定的內文組字區的游標長度與游標位置無法正確統計 UTF8 高萬字（比如 emoji）的長度，
  /// 所以在這裡必須做糾偏處理。因為在用 Swift，所以可以用「.utf16」取代「NSString.length()」。
  /// 這樣就可以免除不必要的類型轉換。
  public var u16Cursor: Int {
    let upperBound = max(0, min(cursor, displayedText.count))
    return displayedText.map(\.description)[0 ..< upperBound].joined().utf16.count
  }

  public var u16Marker: Int {
    let upperBound = max(0, min(marker, displayedText.count))
    return displayedText.map(\.description)[0 ..< upperBound].joined().utf16.count
  }

  public var u16MarkedRange: Range<Int> {
    min(u16Cursor, u16Marker) ..< max(u16Cursor, u16Marker)
  }

  /// 「未完成讀音後方之游標位置」的 UTF-16 座標（唯讀）。未記錄該位置時為 nil。
  public var u16CursorPosRightBehindTheUnfinishedReading: Int? {
    guard let cursorPosRightBehindTheUnfinishedReading else { return nil }
    let upperBound = max(0, min(cursorPosRightBehindTheUnfinishedReading, displayedText.count))
    return displayedText.map(\.description)[0 ..< upperBound].joined().utf16.count
  }

  public var isMarkedLengthValid: Bool {
    Self.allowedMarkLengthRange.contains(markedRange.count)
  }

  public var userPhraseKVPair: CandidateInState {
    let key = markedReadings
    let value = rawDisplayedText.map(\.description)[markedRange].joined()
    return (key, value)
  }

  public static var allowedMarkLengthRange: ClosedRange<Int> {
    Self.minCandidateLength ... PrefMgr.sharedSansDidSetOps.maxCandidateLength
  }

  public static var minCandidateLength: Int {
    PrefMgr.sharedSansDidSetOps.allowRescoringSingleKanjiCandidates ? 1 : 2
  }
}
