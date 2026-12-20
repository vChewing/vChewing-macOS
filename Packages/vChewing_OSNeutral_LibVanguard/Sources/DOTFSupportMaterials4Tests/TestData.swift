// (c) 2026 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation

public enum DOTFSupportTestsData {
  public static let manifestURL: URL = fixtureURL("manifest.json")
  public static let dotfModelURL: URL = fixtureURL("model/dotf.bin")
  public static let sjtlTestdataURL: URL = fixtureURL("sjtl")
  public static let pksmTestdataURL: URL = fixtureURL("pksm")

  public static var resourceRootURL: URL {
    guard let resourceURL = Bundle.module.resourceURL else {
      fatalError("DOTFSupportMaterials4Tests resource bundle is unavailable.")
    }
    let nestedURL = resourceURL.appendingPathComponent("Resources", isDirectory: true)
    if FileManager.default.fileExists(atPath: nestedURL.appendingPathComponent("manifest.json").path) {
      return nestedURL
    }
    return resourceURL
  }

  public static func fixtureURL(_ relativePath: String) -> URL {
    resourceRootURL.appendingPathComponent(relativePath)
  }
}
