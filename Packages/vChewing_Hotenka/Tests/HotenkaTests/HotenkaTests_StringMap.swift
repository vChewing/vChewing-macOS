// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import Foundation
import Testing

@testable import Hotenka

@Suite
struct HotenkaTests {
  // MARK: Internal

  @Test
  func generatingStringMap() throws {
    let url = try HotenkaTestSupport.ensureStringMapFixture()
    #expect(FileManager.default.fileExists(atPath: url.path))
  }

  @Test
  func generatedStringMapIsTextBased() throws {
    let data = try HotenkaTestSupport.stringMapFixtureData()
    let rendered = try #require(String(data: data, encoding: .utf8))
    #expect(rendered.hasPrefix("HTSMAPTXT\t00000001\n"))
    #expect(!data.contains(0x00))
  }

  @Test
  func generatedStringMapAcceptsCRLFInput() throws {
    let lfData = try HotenkaTestSupport.stringMapFixtureData()
    var crlfData = Data()
    crlfData.reserveCapacity(lfData.count * 2)
    for byte in lfData {
      if byte == 0x0A { crlfData.append(0x0D) }
      crlfData.append(byte)
    }
    let stringMap = try Hotenka.StringMap(data: crlfData)
    #expect(stringMap.query(dict: .zhHantTW, key: "一丝不挂") == "一絲不掛")
  }

  @Test
  func sampleConversion() throws {
    let url = try HotenkaTestSupport.ensureStringMapFixture()
    let converter = try HotenkaChineseConverter(stringMapPath: url.path)
    HotenkaTestSupport.verifySampleConversion(using: converter)
  }

  @Test
  func exactQuery() throws {
    let url = try HotenkaTestSupport.ensureStringMapFixture()
    let converter = try HotenkaChineseConverter(stringMapPath: url.path)
    #expect(converter.query(dict: .zhHantTW, key: "一丝不挂") == "一絲不掛")
  }

  @Test
  func generatedFixturesAreDeterministic() throws {
    #expect(
      try HotenkaTestSupport.stringMapFixtureData()
        == HotenkaTestSupport.stringMapFixtureData()
    )
  }

  @Test
  func canonicalEquivalentQueryAndConvert() throws {
    let decomposed = "e\u{301}"
    let composed = "\u{00E9}"

    var dictionaryStore = makeEmptyDictionaryStore()
    dictionaryStore[DictType.zhHantTW.rawKeyString] = [decomposed: "E_ACUTE"]

    let stringMap = try Hotenka.StringMap(
      data: Hotenka.StringMap.serialize(from: dictionaryStore)
    )
    let converter = HotenkaChineseConverter(stringMap: stringMap)

    #expect(converter.query(dict: .zhHantTW, key: composed) == "E_ACUTE")
    #expect(converter.convert(composed, to: .zhHantTW) == "E_ACUTE")
  }

  @Test
  func retainedIndexFootprintStaysBelowStringMapStorage() throws {
    let url = try HotenkaTestSupport.ensureStringMapFixture()
    let converter = try HotenkaChineseConverter(stringMapPath: url.path)

    HotenkaTestSupport.verifySampleConversion(using: converter)

    let profile = converter.debugProfile()

    #expect(profile.stringMapStorageBytes > 0)
    #expect(profile.prefixIndexBytes > 0)
    #expect(profile.retainedIndexBytes > profile.maximumKeyLengthTableBytes)
    #expect(
      profile.retainedIndexBytes
        == profile.maximumKeyLengthTableBytes + profile.prefixIndexBytes
    )
    #expect(profile.retainedIndexBytes < profile.stringMapStorageBytes)
  }

  @Test
  func exactQueryAndConvertMatchEveryStoredEntry() throws {
    let data = try HotenkaTestSupport.stringMapFixtureData()
    let stringMap = try Hotenka.StringMap(data: data)
    let converter = HotenkaChineseConverter(stringMap: stringMap)

    var checkedCount = 0
    var mismatchCount = 0
    for dictType in DictType.allCases {
      stringMap.forEachEntry(dict: dictType) { key, value in
        checkedCount += 1
        if stringMap.query(dict: dictType, key: key) != value {
          mismatchCount += 1
        }
        if converter.convert(key, to: dictType) != value {
          mismatchCount += 1
        }
      }
    }

    #expect(checkedCount > 0)
    #expect(mismatchCount == 0)
  }

  @Test
  func longestMatchAndUnmatchedFallback() throws {
    var dictionaryStore = makeEmptyDictionaryStore()
    dictionaryStore[DictType.zhHantTW.rawKeyString] = [
      "a": "A",
      "ab": "AB",
      "abc": "ABC",
      "abd": "ABD",
      "中": "中1",
      "中華": "中2",
      "中華文": "中3",
      "🙂": "S",
      "x🙂": "X",
    ]
    let stringMap = try Hotenka.StringMap(
      data: Hotenka.StringMap.serialize(from: dictionaryStore)
    )
    let converter = HotenkaChineseConverter(stringMap: stringMap)

    #expect(converter.convert("abcxab", to: .zhHantTW) == "ABCxAB")
    #expect(converter.convert("abcd", to: .zhHantTW) == "ABCd")
    #expect(converter.convert("abx", to: .zhHantTW) == "ABx")
    #expect(converter.convert("中華文字", to: .zhHantTW) == "中3字")
    #expect(converter.convert("中華人", to: .zhHantTW) == "中2人")
    #expect(converter.convert("🙂x🙂", to: .zhHantTW) == "SX")
    #expect(converter.convert("Hello 世界!", to: .zhHantTW) == "Hello 世界!")
  }

  @Test
  func longTextConversionWithMixedScripts() throws {
    let url = try HotenkaTestSupport.ensureStringMapFixture()
    let converter = try HotenkaChineseConverter(stringMapPath: url.path)
    let unit = "一丝不挂。Hello🙂\n"
    let expectedUnit = "一絲不掛。Hello🙂\n"
    let repetitions = 256

    let input = String(repeating: unit, count: repetitions)
    let expected = String(repeating: expectedUnit, count: repetitions)
    #expect(converter.convert(input, to: .zhHantTW) == expected)
  }

  @Test
  func concurrentConversionAndQueryAreSafeFromBackgroundTasks() async throws {
    let url = try HotenkaTestSupport.ensureStringMapFixture()
    let converter = try HotenkaChineseConverter(stringMapPath: url.path)
    let results = try await withThrowingTaskGroup(
      of: (String, String?).self,
      returning: [(String, String?)].self
    ) { group in
      for _ in 0 ..< 32 {
        group.addTask {
          let converted = converter.convert(
            HotenkaTestSupport.sampleInput,
            to: .zhHantTW
          )
          let queried = converter.query(dict: .zhHantTW, key: "一丝不挂")
          return (converted, queried)
        }
      }
      var collected: [(String, String?)] = []
      for try await result in group {
        collected.append(result)
      }
      return collected
    }
    #expect(results.count == 32)
    #expect(
      results.allSatisfy {
        $0.0 == "為家國命運而讀書" && $0.1 == "一絲不掛"
      }
    )
  }

  // MARK: Private

  private func makeEmptyDictionaryStore() -> [String: [String: String]] {
    Dictionary(
      uniqueKeysWithValues: DictType.allCases.map { ($0.rawKeyString, [:]) }
    )
  }
}
