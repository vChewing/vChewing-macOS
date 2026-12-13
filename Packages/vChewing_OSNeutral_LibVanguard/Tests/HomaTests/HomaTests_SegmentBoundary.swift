// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation
import HomaSharedTestComponents
import Testing

@testable import Homa

// MARK: - HomaTestsRoot.HomaTests_SegmentBoundary

extension HomaTestsRoot {
  /// P403：邊界只含游標、explicit 與字面符號；一般節點不切。
  struct HomaTests_SegmentBoundary: HomaTestSuite {
    // MARK: Internal

    @Test("SegmentBoundary normalizes and keeps endpoints")
    func normalizes() {
      let boundary = Homa.SegmentBoundary(
        keyCount: 4,
        cursor: 99,
        boundaries: [-1, 2, 9]
      )
      #expect(boundary.keyCount == 4)
      #expect(boundary.cursor == 4)
      #expect(boundary.boundaries == [0, 2, 4])
      #expect(boundary.ranges == [0 ..< 2, 2 ..< 4])
    }

    @Test("Only explicit and literal nodes add boundaries")
    func resolveFiltersNodes() {
      let config = Homa.Config(
        keys: (0 ..< 6).map { .singleKey("k\($0)") },
        segments: [
          [1: makeNode(keyArray: ["a"], explicit: true)],
          [1: makeNode(keyArray: ["b"])],
          [1: makeNode(keyArray: ["_sym"])],
          [1: makeNode(keyArray: ["d"])],
          [1: makeNode(keyArray: ["e"])],
          [1: makeNode(keyArray: ["f"])],
        ],
        cursor: 1
      )
      let boundary = Homa.SegmentBoundary.resolve(config: config)
      #expect(boundary.boundaries == [0, 1, 2, 3, 6])
      #expect(!boundary.boundaries.contains(4))
      #expect(boundary.ranges == [0 ..< 1, 1 ..< 2, 2 ..< 3, 3 ..< 6])
    }

    // MARK: Private

    private func makeNode(keyArray: [String], explicit: Bool = false) -> Homa.Node {
      var node = Homa.Node(
        keyArray: keyArray,
        grams: [
          Homa.Gram(keyArray: keyArray, current: "字", probability: -1),
        ]
      )
      if explicit {
        node.overrideStatus = .init(
          currentOverrideType: .withSpecified,
          isExplicitlyOverridden: true
        )
      }
      return node
    }
  }
}
