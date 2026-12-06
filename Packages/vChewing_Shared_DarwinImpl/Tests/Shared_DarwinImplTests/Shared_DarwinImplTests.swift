// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

@testable import Shared
@testable import Shared_DarwinImpl
import Testing

/// PrefMgr().dumpShellScriptBackup()
///
/// 一併持有 `IsolatedDefaultsScope` 租約：本用例亦經 `PrefMgr.sharedSansDidSetOps` 讀寫行程級
/// 偏好容器，須與同目標之各 suite 共用同一道閘門，否則會替他人之容器補上預設值。
@Test(IsolatedDefaultsScope())
func testDumpedPrefs() async throws {
  let prefs = PrefMgr.sharedSansDidSetOps
  let fetched = prefs.dumpShellScriptBackup() ?? ""
  #expect(!fetched.isEmpty)
}
