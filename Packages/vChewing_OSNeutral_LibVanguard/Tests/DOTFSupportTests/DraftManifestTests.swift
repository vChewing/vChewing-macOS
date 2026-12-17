// (c) 2026 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

@testable import DOTFSupport
import DOTFSupportMaterials4Tests
import Foundation
import Testing

private let hasLingxiPackage = FileManager.default.fileExists(
  atPath: "/tmp/lingxi_pkg/model.onnx"
)

// MARK: - DraftManifestTests

@Suite
struct DraftManifestTests {
  @Test
  func testDOTFDraftManifest() throws {
    let target = DOTFSupportTestsData.dotfModelURL.path
    let m = try buildDraftManifest(
      targetPath: target,
      baseDir: DOTFSupportTestsData.resourceRootURL.appendingPathComponent("tmp").path
    )
    #expect((m.schema) == "vchewing-rerank-v1")
    #expect((m.identifier) == "org.vchewing.rerank.dotf.draft")
    #expect((m.modelCRC32) == "68f00060")
    #expect((m.model) == "../model/dotf.bin")
    #expect((m.entrypoint) == "bin/reranker")
    #expect((m.scoreBase) == "log10")
  }

  @Test
  func testSJTLDraftManifestAndOutput() throws {
    let fixture = DOTFSupportTestsData.sjtlTestdataURL.appendingPathComponent("synthetic-v6-int8.sjtl")
    let m = try buildDraftManifest(
      targetPath: fixture.path,
      baseDir: DOTFSupportTestsData.resourceRootURL.path
    )
    #expect((m.identifier) == "org.vchewing.rerank.sjtl.draft")
    #expect((m.modelCRC32.count) == 8)

    let output = FileManager.default.temporaryDirectory.appendingPathComponent("manifest-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: output) }
    try writeDraftManifest(targetPath: fixture.path, outputPath: output.path)
    let decoded = try JSONDecoder().decode(RerankManifest.self, from: Data(contentsOf: output))
    #expect((decoded.identifier) == "org.vchewing.rerank.sjtl.draft")
    #expect(decoded.model.hasSuffix("synthetic-v6-int8.sjtl"))
    #expect(throws: (any Error).self) { try buildDraftManifest(
      targetPath: DOTFSupportTestsData.fixtureURL("sjtl/items.tsv").path,
      baseDir: DOTFSupportTestsData.resourceRootURL.path
    )
    }
  }

  @Test(.enabled(if: hasLingxiPackage))
  func testLingxiDraftManifestIfPackagePresent() throws {
    let m = try buildDraftManifest(targetPath: "/tmp/lingxi_pkg", baseDir: "/tmp")
    #expect((m.identifier) == "org.vchewing.rerank.lingxi.draft")
    #expect((m.model) == "lingxi_pkg/model.onnx")
    #expect((m.minSyllables) == 1)
    #expect((m.weight) > 0)
    #expect((m.maxCandidates) >= 1)
  }
}
