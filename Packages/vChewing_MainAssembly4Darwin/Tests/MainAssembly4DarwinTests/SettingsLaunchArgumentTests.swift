// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import Testing

@testable import MainAssembly4Darwin

// MARK: - SettingsLaunchArgumentTests

/// `--show-settings [分頁]` 分頁引數解析。
@Suite(.serialized)
final class SettingsLaunchArgumentTests {
  @Test
  func resolvedSettingsTabAcceptsNamesAndFallback() {
    #expect(MainSputnik4IME.resolvedSettingsTab(nil) == .tabGeneral)
    #expect(MainSputnik4IME.resolvedSettingsTab("") == .tabGeneral)
    #expect(MainSputnik4IME.resolvedSettingsTab("clients") == .tabClients)
    #expect(MainSputnik4IME.resolvedSettingsTab("Clients") == .tabClients)
    #expect(MainSputnik4IME.resolvedSettingsTab("tabClients") == .tabClients)
    #expect(MainSputnik4IME.resolvedSettingsTab("devzone") == .tabDevZone)
    #expect(MainSputnik4IME.resolvedSettingsTab("not-a-tab") == .tabGeneral)
  }
}
