// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

// 本檔為 SwiftUI 專屬，legacy 倉庫（＝本倉的「子集 ＋ Swift 5.10 Dialect」，砍掉了 SwiftUI）無對位模組可繼承；
// 依「SwiftUI 之任何內容不得裸露於 5.10 可編的路徑上」整段圈進 compiler condition，<6.2 分支不提供替代實作。
#if compiler(>=6.2)

  import SwiftUI

  // MARK: - CtlSettingsUI

  // InputMethodServerPreferencesWindowControllerClass 非必需。

  @available(macOS 14, *)
  public final class CtlSettingsUI: NSWindowController, NSWindowDelegate {
    // MARK: Lifecycle

    nonisolated deinit {
      #if DEBUG
        NSLog("[CtlSettingsUI] deinit called")
      #endif
    }

    public init() {
      super.init(
        window: .init(
          // 寬度取「側欄欄位 ＋ 表單最小寬」之實需總和，不取任意種子值：
          // 種子值較窄時，SwiftUI 之 `NavigationSplitView` 仍以其兩欄實需寬排版，
          // 而其是否上報為視窗之 `contentMinSize` 隨 macOS 版本而異（見 `windowWidth`）。
          contentRect: CGRect(x: 401, y: 295, width: Self.windowWidth, height: Self.contentMaxHeight),
          styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
          backing: .buffered,
          defer: true
        )
      )
      window?.titlebarAppearsTransparent = false
    }

    required init?(coder: NSCoder) {
      super.init(coder: coder)
    }

    // MARK: Public

    public static var shared: CtlSettingsUI?

    override public func windowDidLoad() {
      super.windowDidLoad()
      let viewModel = SettingsUIViewModel()
      window?.contentView = NSHostingView(
        rootView: VwrSettingsUI()
          .environment(viewModel)
          .ignoresSafeArea()
      )
      // `NSHostingView` 是否把內容之最小寬回報為視窗之 `contentMinSize` 隨 macOS 版本而異
      // （macOS 26 之終末版本即不再回報，遂見內容左右裁切）。故於內容安裝之後顯式釘住，
      // 使視窗之最小寬恆為兩欄之實需總和。
      window?.contentMinSize = NSSize(width: Self.windowWidth, height: 0)
      // 全螢幕之客體在前時，設定窗須跟到當前 Space，否則會被排到別的 Space、看似「叫不出來」。
      window?.collectionBehavior = [.moveToActiveSpace]
      var preferencesTitleName = "i18n:Menu.vChewingSettings".i18n
      preferencesTitleName.removeLast()
      window?.title = preferencesTitleName
      asyncOnMain { [weak self] in
        self?.window?.setPosition(vertical: .top, horizontal: .right, padding: 20)
      }
    }

    override public func close() {
      // 由於我們使用靜態 `shared` 變數保留 window controller，
      // 因此每次關閉都要把它清掉，無論 CPU 架構為何。
      // 另外必須把 contentView 從 window 抽離，
      // 否則它會被 NSWindow 仍然持有，導致記憶體不會即時回收。
      autoreleasepool {
        // 先行斷開 delegate 與內容，避免循環引用
        window?.delegate = nil
        // 此舉抽離 contentView。
        window?.contentView = nil
        // 關窗才清空語彙編輯器之共用內容狀態（P386：切頁不再清）。
        PhraseEditorState.shared.reset()
        super.close()
        Self.shared = nil
      }
    }

    @objc
    public static func show() {
      // 避免在先前已關閉視窗的 controller 上誤觸復活；
      // `shared` 會在 `close()` 或下方的 `windowWillClose(_:)`
      // 中被清空。
      autoreleasepool {
        if shared == nil {
          let newInstance = CtlSettingsUI()
          shared = newInstance
        }
        guard let shared = shared, let sharedWindow = shared.window else { return }
        sharedWindow.delegate = shared
        if !sharedWindow.isVisible {
          shared.windowDidLoad()
        }
        sharedWindow.setPosition(vertical: .top, horizontal: .right, padding: 20)
        // 單元測試／診斷宿主（pendingUnitTests）下略過「強制置前＋強迫視窗層級」，
        // 避免測試或 Instruments 錄製期間視窗搶焦點。
        if !OSUtils.isRunningUnitTests {
          // 先啟用本行程：背景行程未啟用時，視窗無法成為 key window（使用者會覺得它不是
          // 「當前視窗」）。層級留在 `.normal`：此窗是一般視窗，不得凌駕於 Spotlight 與選單
          // 內嵌搜尋欄之上——能浮在兩者之上的只有「面板」（選字窗、浮動組字窗、注音反查等）。
          NSApp.activateForSettingsWindow()
          sharedWindow.level = .normal
          // 同層級之最前——即使本行程非最前（全螢幕客體在前時尤需此步）。
          sharedWindow.orderFrontRegardless()
          // 行程已啟用，故可成為 key window。
          sharedWindow.makeKeyAndOrderFront(nil)
        }
        shared.showWindow(shared)
        if !OSUtils.isRunningUnitTests {
          NSApp.popup()
        }
      }
    }

    // MARK: - NSWindowDelegate helpers

    public func windowWillClose(_ notification: Notification) {
      // 使用者按紅色關閉按鈕或 ⌘W 時走的是這條路徑，
      // 不會觸發 NSWindowController.close() override，
      // 因此必須在此處做同等的清理。
      window?.delegate = nil
      window?.contentView = nil
      // 關窗才清空語彙編輯器之共用內容狀態（P386：切頁不再清）。
      PhraseEditorState.shared.reset()
      Self.shared = nil
    }
  }

  // MARK: - Shared Static Variables and Constants

  @available(macOS 14, *)
  extension CtlSettingsUI {
    public static let sentenceSeparator: String = {
      let lang = PrefMgr.shared.effectiveAppleLanguage
      switch lang {
      case "ja":
        return ""
      default:
        if lang.contains("zh-Han") {
          return ""
        } else {
          return " "
        }
      }
    }()

    /// 自 650 增至 685（+35pt）。分頁增至 13 頁（含 DOTF）後，側欄在英文介面下之搜尋欄
    /// 會因文字換行而佔用雙倍高度，原 650pt 容不下全部側欄項目。
    public static let contentMaxHeight: Double = 685

    /// 側欄之理想欄寬（`NavigationSplitView` 之 `.navigationSplitViewColumnWidth`）。
    public static let sidebarWidth: Double = 173

    /// 側欄欄位之實測外溢量：宣告 173 時欄位實得 175（另有 1 點分隔線）。
    public static let sidebarGutterWidth: Double = 3

    /// 表單（詳情欄）之最小寬；各 pane 之 `Form` 皆以之為 `.frame(minWidth:)`。
    public static let formWidth: Double = 614

    /// 視窗內容之總寬＝側欄欄位（含分隔線）＋表單最小寬。
    ///
    /// SwiftUI 之 `NavigationSplitView` 以兩欄之 ideal／min 寬定其 fitting 寬（本設定下為
    /// 175 ＋ 1 ＋ 614 ＝ 790），而 `NSHostingView` 是否把該值回報成視窗之 `contentMinSize`
    /// 隨 macOS 版本而異。故視窗之寬於此處**顯式**宣告，不依賴該回報；
    /// `CtlSettingsUITests` 會以 `NSSplitView` 之 fitting 寬複驗此值不短於實需。
    public static var windowWidth: Double { sidebarWidth + sidebarGutterWidth + formWidth }

    public static var isCJKInterface: Bool {
      let lang = PrefMgr.shared.effectiveAppleLanguage
      return lang.contains("zh-Han") || lang == "ja"
    }
  }

  @available(macOS 10.15, *)
  extension View {
    public func settingsDescription(maxWidth: CGFloat? = .infinity) -> some View {
      controlSize(.small)
        .multilineTextAlignment(.leading)
        .frame(maxWidth: maxWidth, alignment: .leading)
        // TODO: Use `.foregroundStyle` when targeting macOS 12.
        .foregroundColor(.secondary)
    }
  }

  @available(macOS 10.15, *)
  extension View {
    public func formStyled() -> some View {
      if #available(macOS 14, *) { return self.formStyle(.grouped) }
      return padding()
    }
  }

#endif
