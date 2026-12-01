// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

extension LXAssembly {
  /// 狂打 copilot 之供給上限。
  public enum FuriousCopilotLimits {
    /// 對照量測用之行程內覆寫；nil 表示採預設。
    nonisolated(unsafe) public static var perKeyEntryLimitOverride: Int?

    /// 狂打 copilot 每個讀音最多解析之詞條數；依詞庫既有排序（單字塊按機率降冪）。
    ///
    /// 只作用於 copilot 之 core 部分匹配；主組字器與罕見字查詢不受影響。
    public static var perKeyEntryLimit: Int { perKeyEntryLimitOverride ?? 20 }
  }
}
