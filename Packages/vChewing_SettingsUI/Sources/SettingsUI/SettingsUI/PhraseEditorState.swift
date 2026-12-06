// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

#if compiler(>=6.2)

  import Foundation
  import Observation

  // MARK: - PhraseEditorState

  /// 語彙編輯頁之共用狀態。
  ///
  /// 設定視窗自 P386 起只建當前分頁；切頁會把語彙編輯器整個卸載。若把未存檔的內容
  /// 留在 `@State` 或靜態暫存，卸載時就被清掉。故把「內容緩衝」與「是否已有未存檔之
  /// 編輯」上移到本物件，掛在 `SettingsUIViewModel` 同層、隨視窗建立與釋放：
  /// 切頁只卸載視圖、內容仍在；關窗才 `reset()`。
  @available(macOS 14, *)
  @Observable
  public final class PhraseEditorState {
    // MARK: Lifecycle

    public init() {}

    // MARK: Public

    public static let shared = PhraseEditorState()

    /// 編輯器之文字緩衝（含尚未存檔之編輯）。
    public var txtContent: String = "i18n:PhraseEditor.SelectModeFirst".i18n

    /// 使用者是否動過文字；true 時再入頁不得以檔案內容覆蓋。
    public var hasUnsavedEdits: Bool = false

    /// 關窗時清空。
    public func reset() {
      txtContent = "i18n:PhraseEditor.SelectModeFirst".i18n
      hasUnsavedEdits = false
    }
  }

#endif
