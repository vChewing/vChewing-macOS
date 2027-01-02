// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import LexiconAssembly
import SwiftExtension

#if canImport(Carbon)
  import Carbon
#endif

// MARK: - InputSession

public final class InputSession: SessionProtocol, Sendable {
  // MARK: Lifecycle

  /// 預配置 session（會話池用）：不繫結任何 controller/client，僅初始化內部引擎。
  /// 後續經由 `reassign(toAddr:)` 與具體 controller 綁定。
  public init(
    preallocated: (),
    manuallyAssignedClientProxy: (any SessionClientProxy)? = nil,
    controllerAddr: UInt? = nil,
    host: SessionHost = .shared
  ) {
    self.host = host
    if let controllerAddr {
      self.inputControllerAssignedAddr = controllerAddr
    }
    if let manuallyAssignedClientProxy {
      let obj = manuallyAssignedClientProxy as AnyObject
      let controllerAddr = UInt(bitPattern: Unmanaged.passUnretained(obj).toOpaque())
      self.inputControllerAssignedAddr = controllerAddr
      construct(clientProxy: manuallyAssignedClientProxy)
    }
    adoptHostDefaults()
    initInputHandler()
    synchronizer4LMPrefs?()
    self.inputMode = .init(rawValue: prefs.mostRecentInputMode) ?? .imeModeNULL
    vCLog("InputSession preallocated. ID: \(id.uuidString)")
  }

  deinit {
    mainSync {
      vCLog("InputSession deconstructing. ID: \(id.uuidString)")
    }
  }

  // MARK: Public

  public typealias State = IMEState
  public typealias Handler = InputHandler

  /// 標記狀態來聲明目前新增的詞彙是否需要賦以非常低的權重。
  public static var areWeNerfing: Bool = false

  /// 給所有副本共用的 isASCIIMode 追蹤用餐數。
  public static var isASCIIModeForAllClients = false
  /// 一個共用辭典，專門用來給每個副本用的 isASCIIMode 追蹤用餐數。
  public static var isASCIIModeForEachClient: [String: Bool] = [:]

  public static var current: InputSession? {
    get { _current }
    set { _current = newValue }
  }

  /// 用以記錄最近存取過的十個客體（亂序），相關內容會在客體管理器當中用得到。
  public static var recentClientBundleIdentifiers = [String: Int]() {
    didSet {
      if recentClientBundleIdentifiers.count < 20 { return }
      if recentClientBundleIdentifiers.isEmpty { return }
      let x = recentClientBundleIdentifiers.sorted(by: { $0.value < $1.value }).first?.key
      guard let x = x else { return }
      recentClientBundleIdentifiers[x] = nil
    }
  }

  public let id: UUID = .init()

  public var clientProxyObjectIdentifier: ObjectIdentifier?

  public var buzzer: (() -> ())? = { mainSync { SessionHost.shared.buzz() } }

  public var synchronizer4LMPrefs: (() -> ())? = { SessionHost.shared.syncLMPrefs() }

  public var trieCacheFlushHandler: (() -> ())? = { SessionHost.shared.flushTrieCaches() }

  public var ui: (any SessionUIProtocol)? = SessionHost.shared.ui()

  public var prefs: any PrefMgrProtocol = SessionHost.shared.prefs()

  /// 本會話所屬之宿主。非共享宿主之場合，於 `init` 內以 `adoptHostDefaults()` 改綁所有動作依賴。
  public let host: SessionHost

  /// 上一個被處理過的鍵盤事件。
  public var previouslyHandledEvents = [KBEvent]()

  /// 當前副本的客體是否是輸入法本體？
  public var isServingIMEItself: Bool = false

  /// 輸入調度模組的副本。
  public var inputHandler: Handler?

  /// 本 session 的 rerank 排程器；首次合格排程時才建立（關閉時保持 nil）。
  public internal(set) var rerankCoordinator: LXAssembly.RerankCoordinator?

  /// 最近一個被 set 的 marked text。
  public var recentMarkedText = RecentMarkedTextState()

  /// 是否正處於 IMK 伺服器回呼（`performServerActivation`／`performServerDeactivation`／
  /// `commitComposition`／`inputControllerWillClose`）之同步段內。此期間客體正等待本輸入法
  /// 回覆，不得同步反問客體（例：`clientMarkedRange`），否則兩邊互等，客體卡至逾時。
  public var isInServerLifecycleCallback = false

  /// marked text 派送世代計數器。
  public var markedTextDeliveryGeneration: UInt64 = 0

  /// 當前客體應用是否採用 Web 技術構築（例：Electron）。
  public var isClientElectronBased = false
  /// 當前客體之已解析 traits 快照（內建目錄＋使用者規則；Electron suite 於讀取時併入）。
  public var resolvedClientTraits = ClientTraits()

  public var isVerticalTyping: Bool = false

  /// 用來標記當前副本是否已處於活動狀態。
  public var isActivated: Bool = false

  /// 上次實際套用至 client 的鍵盤佈局名稱，用以跳過重複的 overrideKeyboard() 呼叫。
  public var lastAppliedKeyboardLayout: String?

  /// IMKInputController 副本（記憶體位址）。
  public var inputControllerAssignedAddr: UInt?

  /// 宿主可注入的 replacementRange 提供器（Darwin 端會綁定至 IMK controller）。
  public var replacementRangeProvider: () -> NSRange = {
    .init(location: NSNotFound, length: NSNotFound)
  }

  /// 供 rerank 取用的前文；Secure Input 為真時當場清空並回空字串。
  public var rerankContext: String {
    guard !isSecureEventInputEnabledProvider() else {
      rerankContextBuffer.removeAll(keepingCapacity: true)
      pendingRerankCompositionText.removeAll(keepingCapacity: true)
      return ""
    }
    return rerankContextBuffer
  }

  /// 用以透過 ObjC proxy 安全存取 IMKTextInput（避免 Swift ARC 干擾 IMKTextInput Client 物件）。
  /// 生產環境：從 `inputControllerAssignedAddr` 解析 IMKInputSessionController；
  /// 測試環境：從 `manuallyAssignedClientProxy` 解析 FakeClient。
  public var clientProxy: (any SessionClientProxy)? {
    guard let addr = inputControllerAssignedAddr,
          let opaque = UnsafeRawPointer(bitPattern: addr)
    else { return nil }
    if !OSUtils.isRunningUnitTests {
      guard host.isControllerAddressAlive(addr) else { return nil }
    }
    let obj = Unmanaged<AnyObject>.fromOpaque(opaque).takeUnretainedValue()
    return obj as? any SessionClientProxy
  }

  /// 用以存儲客體的 bundleIdentifier。
  /// 由於每次動態獲取都會耗時，所以這裡直接靜態記載之。
  public var clientBundleIdentifier: String = "" {
    willSet {
      if newValue.isEmpty { return }
      Self.recentClientBundleIdentifiers[newValue] = Int(Date().timeIntervalSince1970)
    }
    didSet {
      if oldValue != clientBundleIdentifier {
        isClientElectronBased = false
      }
      refreshClientTraits()
    }
  }

  /// 用以記錄當前輸入法狀態的變數。
  public var state: State = .ofEmpty() {
    didSet {
      guard oldValue.type != state.type else { return }
      // 狀態型別變更即跨過一次可重排邊界：作廢 overlay 並讓在途 rerank 過期。
      if !preservesRerankOverlayForNextStateSwitch {
        inputHandler?.assembler.invalidateRerankOverlay()
        rerankCoordinator?.cancel()
      }
      if prefs.isDebugModeEnabled {
        var stateDescription = state.type.rawValue
        if state.type == .ofCommitting { stateDescription += "(\(state.textToCommit))" }
        vCLog("Current State: \(stateDescription), client: \(clientBundleIdentifier)")
      }
      // 因鍵盤訊號翻譯機制存在，故禁用下文。
      // guard state.isCandidateContainer != oldValue.isCandidateContainer else { return }
      // if state.isCandidateContainer || oldValue.isCandidateContainer { setKeyLayout() }
    }
  }

  /// InputMode 需要在每次出現內容變更的時候都連帶重設組字器與各項語言模組，
  /// 順帶更新 IME 模組及 UserPrefs 當中對於當前語言模式的記載。
  ///
  /// 在 parity 雙緩衝 singleton pair 體制下，兩個 Session 實例共用同一個 `prefs` 引用。
  /// `willSet` 將新模式寫入 `prefs.mostRecentInputMode`（全局唯一），另一方在
  /// `performServerActivation()` 啟動時自動從 `IMEApp.currentInputMode` 同步，
  /// 確保簡繁模式在各會話格之間一致。
  public var inputMode: Shared.InputMode = .imeModeNULL {
    willSet {
      /// 將新的簡繁輸入模式提報給 Prefs 模組。IMEApp 模組會據此計算正確的資料值。
      prefs.mostRecentInputMode = newValue.rawValue
    }
    didSet {
      /// 原廠核心辭典（TextMap）在 AppDelegate 階段就已初始化，此處無需 lazy-load。
      if oldValue != inputMode, inputMode != .imeModeNULL {
        /// 先重置輸入調度模組，不然會因為之後的命令而導致該命令無法正常執行。
        resetInputHandler()
        // ----------------------------
        /// 重設所有語言模組。這裡不需要做按需重設，因為對運算量沒有影響。
        inputHandler?.currentLM = currentLexicon // 會自動更新組字引擎內的模組。
        /// 清空注拼槽＋同步最新的注拼槽排列設定。
        inputHandler?.ensureKeyboardParser()
        /// 將輸入法偏好設定同步至語言模組內。
        synchronizer4LMPrefs?()
      }
    }
  }

  /// 跨入下一個可見 IMEState（例如標點後的候選窗）時保留 rerank overlay。
  /// 僅供 `handlePunctuation` 這類已在同一次改動中驗證過 overlay 的情形呼叫。
  public func switchStatePreservingRerankOverlay(
    _ newState: IMEState,
    caller: StaticString,
    line: Int
  ) {
    preservesRerankOverlayForNextStateSwitch = true
    defer { preservesRerankOverlayForNextStateSwitch = false }
    switchState(newState, caller: caller, line: line)
  }

  public func clearRerankContext() {
    rerankContextBuffer.removeAll(keepingCapacity: true)
    pendingRerankCompositionText.removeAll(keepingCapacity: true)
  }

  /// 丟棄尚未結算的 PCB 溢出遞交，但保留既有的前文。
  public func discardPendingRerankContext() {
    pendingRerankCompositionText.removeAll(keepingCapacity: true)
  }

  /// 記入一次遞交文字。組字中的溢出遞交先暫存，等最終遞交才一次寫入前文。
  public func recordRerankCommittedText(_ text: String, isIntermediate: Bool) {
    guard !isSecureEventInputEnabledProvider() else {
      clearRerankContext()
      return
    }
    if isIntermediate {
      guard !text.isEmpty else { return }
      pendingRerankCompositionText.append(text)
      let overflow = pendingRerankCompositionText.count - 256
      if overflow > 0 { pendingRerankCompositionText.removeFirst(overflow) }
      return
    }
    let committed = pendingRerankCompositionText + text
    pendingRerankCompositionText.removeAll(keepingCapacity: true)
    appendRerankContext(committed)
  }

  public func appendRerankContext(_ text: String) {
    guard !text.isEmpty else { return }
    guard !isSecureEventInputEnabledProvider() else {
      clearRerankContext()
      return
    }
    rerankContextBuffer.append(text)
    let overflow = rerankContextBuffer.count - 256
    guard overflow > 0 else { return }
    rerankContextBuffer.removeFirst(overflow)
  }

  public func initInputHandler() {
    if let inputHandler {
      inputHandler.currentLM = host.lexicon(for: inputMode)
      inputHandler.prefs = host.prefs()
      inputHandler.errorCallback = { [weak self] msg in self?.callError(msg) }
      inputHandler.filterabilityChecker = host.isStateDataFilterableForMarked
      inputHandler.notificationCallback = host.notify
      inputHandler.pomSaveCallback = { self.host.savePerceptionOverrideModelData() }
      inputHandler.assembler.maxSegLength = prefs.maxCandidateLength
      inputHandler.ensureKeyboardParser()
    } else {
      inputHandler = InputHandler(
        lx: host.lexicon(for: inputMode),
        pref: host.prefs(),
        errorCallback: { [weak self] msg in self?.callError(msg) },
        filterabilityChecker: host.isStateDataFilterableForMarked,
        notificationCallback: host.notify,
        pomSaveCallback: { self.host.savePerceptionOverrideModelData() }
      )
    }
    if host !== SessionHost.shared, let handler = inputHandler {
      let theHost = host
      handler.isJISKeyboard = { [weak theHost] in theHost?.isKeyboardJIS() ?? false }
      handler.narrator = theHost.narrator()
    }
    inputHandler?.markingTooltipGenerator = { state in
      let result = IMEStateParsed(state).generateTooltipForMarking()
      var colorState = result.colorState
      var tooltip = result.tooltip
      if self.host.prefs().phraseReplacementEnabled {
        colorState = .warning
        tooltip += "\n" + "i18n:PhraseOperation.PhraseReplacementInterfering".i18n
      }
      return (tooltip, colorState)
    }
    inputHandler?.session = self
  }

  /// 重新綁定至新的 controller 位址。
  public func reassign(toAddr newAddr: UInt) {
    inputControllerAssignedAddr = newAddr
    recentMarkedText = RecentMarkedTextState()
  }

  /// 令觸發本次回呼的 controller 成為本會話之客體綁定正本。
  ///
  /// 會話格會被不同 controller 先後（甚至同時）使用；`inputControllerAssignedAddr` 若只在
  /// `activateServer` 時更新，則 IMK 之排程交錯（A 退場 → A 之副本延遲拆除 → B 接手）會把它
  /// 留在已撕裂的值上：或為 nil、或指向客體已遭終止的副本。凡帶 controller 位址之回呼皆先
  /// 呼叫本函式，撕裂即不可能跨過一次回呼——因為下一次回呼一定會把正本拉回觸發者。
  ///
  /// - Returns: 是否真的發生了重綁（已一致時為 `false`，故可無條件逐回呼呼叫）。
  @discardableResult
  public func adoptClientAddr(_ controllerAddr: UInt) -> Bool {
    guard inputControllerAssignedAddr != controllerAddr else { return false }
    reassign(toAddr: controllerAddr)
    return true
  }

  public func hidePalettes() {
    asyncOnMain {
      self.host.postEventForClosingAllPanels()
    }
  }

  public func replacementRange() -> NSRange {
    replacementRangeProvider()
  }

  public func setValue(_ value: Any?, forTag tag: Int) {
    if isCurrentSession {
      hidePalettes()
    }
    let newMode: Shared.InputMode = .init(
      rawValue: value as? String ?? prefs.mostRecentInputMode
    ) ?? .imeModeNULL
    if inputMode != newMode {
      inputMode = newMode
    }
  }

  public func selectionRange() -> NSRange {
    attributedStringSecured.range
  }

  /// 輸入法要被換掉或關掉的時候，要做的事情。
  /// 不過好像因為 IMK 的 Bug 而並不會被執行。
  public func inputControllerWillClose() {
    let wasInServerLifecycleCallback = isInServerLifecycleCallback
    isInServerLifecycleCallback = true
    defer { isInServerLifecycleCallback = wasInServerLifecycleCallback }
    // 防止尚未完成拼寫的注音內容被遞交出去。
    rerankCoordinator?.cancel()
    resetInputHandler()
  }

  /// 指定輸入法要遞交出去的內容（個別 IMKInputClient 會呼叫這個函式）。
  /// - Parameter sender: 呼叫了該函式的客體（無須使用）。
  /// - Returns: 字串內容，或者 nil。
  public func composedString() -> Any? {
    guard let inputHandler else { return "" }
    var textToCommit = ""
    // 過濾掉尚未完成拼寫的注音。
    let sansReading: Bool = state.type == .ofInputting
    if state.hasComposition {
      textToCommit = IMEStateParsed(
        inputHandler
          .generateStateOfInputting(sansReading: sansReading)
      ).displayedTextConverted
    }
    return textToCommit
  }

  /// 有時會出現某些 App 攔截輸入法的 Ctrl+Enter / Shift+Enter 熱鍵的情況。
  /// 也就是說 handle(event:) 完全抓不到這個 Event。
  /// 這時需要在 commitComposition 這一關做一些收尾處理。
  /// - Parameter sender: 呼叫了該函式的客體（無須使用）。
  public func commitComposition() {
    let wasInServerLifecycleCallback = isInServerLifecycleCallback
    isInServerLifecycleCallback = true
    defer { isInServerLifecycleCallback = wasInServerLifecycleCallback }
    rerankCoordinator?.cancel()
    discardPendingRerankContext()
    resetInputHandler()
    clearInlineDisplay()
  }

  // MARK: Internal

  /// 測試注入點：非同步 setMarkedText 派送之排程器；nil 時走 `asyncOnMain`。
  var markedTextAsyncScheduler: ((@escaping () -> ()) -> ())?

  /// 測試注入點；生產環境直接問 Carbon。Secure Input 為真時不累積、不送出。
  var isSecureEventInputEnabledProvider: () -> Bool = {
    // 測試與 Debuggable 掛具以合成事件驅動，不應受螢幕鎖定等全域 Secure Input 狀態影響。
    guard !OSUtils.isRunningUnitTests else { return false }
    #if canImport(Carbon)
      return IsSecureEventInputEnabled()
    #else
      return false
    #endif
  }

  /// 尚未結算的 PCB 溢出遞交是否存在；供挑選客體／自記前文的診斷路徑。
  var hasPendingRerankCompositionText: Bool {
    !pendingRerankCompositionText.isEmpty
  }

  // MARK: Private

  private static var _current: InputSession?

  /// 在同一次可見改動中切換 IMEState 時，允許保留已套用的 rerank overlay。
  private var preservesRerankOverlayForNextStateSwitch = false

  /// 本會話已送出之前文。只收本輸入法實際 commit 的文字，上限 256 graphemes。
  private var rerankContextBuffer = ""
  /// 本次組字尚未結算的 PCB 溢出遞交文字。
  private var pendingRerankCompositionText = ""

  /// 依 `host` 改綁所有動作依賴（含偏好設定與辭典副本）。
  private func adoptHostDefaults() {
    guard host !== SessionHost.shared else { return }
    prefs = host.prefs()
    ui = host.ui()
    buzzer = { [weak host] in mainSync { host?.buzz() } }
    synchronizer4LMPrefs = { [weak host] in host?.syncLMPrefs() }
    trieCacheFlushHandler = { [weak host] in host?.flushTrieCaches() }
  }
}
