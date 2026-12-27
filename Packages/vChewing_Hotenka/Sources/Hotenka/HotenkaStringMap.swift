// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import Foundation

extension Hotenka {
  public struct StringMap: Sendable {
    // MARK: Lifecycle

    public init(fileURL: URL) throws {
      try self.init(data: try Data(contentsOf: fileURL, options: [.mappedIfSafe]))
    }

    public init(data: Data) throws {
      let normalizedData = Self.normalizeLineEndings(in: data)
      guard let headerSeparator = normalizedData.range(of: Self.headerSeparator) else {
        throw StringMapError.invalidHeader
      }
      let headerEnd = headerSeparator.lowerBound
      let bodyStart = headerSeparator.upperBound
      guard let header = String(data: normalizedData.prefix(headerEnd), encoding: .utf8) else {
        throw StringMapError.invalidHeader
      }

      let headerLines = header.split(separator: "\n").map(String.init)
      guard headerLines.count >= 2 else {
        throw StringMapError.invalidHeader
      }

      let magicFields = try Self.parseHeaderFields(headerLines[0], expectedCount: 2)
      guard magicFields[0] == Self.magic else {
        throw StringMapError.invalidMagic
      }
      let version = try Self.decodeHexField(magicFields[1])
      guard version == Self.version else {
        throw StringMapError.unsupportedVersion
      }

      let dictFields = try Self.parseHeaderFields(headerLines[1], expectedCount: 2)
      guard dictFields[0] == "DICTS" else {
        throw StringMapError.invalidHeader
      }
      let dictCount = try Self.decodeHexField(dictFields[1])
      guard dictCount == DictType.allCases.count else {
        throw StringMapError.unexpectedDictionaryCount
      }
      guard headerLines.count == dictCount + 2 else {
        throw StringMapError.invalidHeader
      }

      var parsedDescriptors: [String: DictDescriptor] = [:]
      parsedDescriptors.reserveCapacity(dictCount)

      for descriptorLine in headerLines.dropFirst(2) {
        let fields = try Self.parseHeaderFields(descriptorLine, expectedCount: 6)
        let dictKey = fields[0]
        guard DictType.match(rawKeyString: dictKey) != nil else {
          throw StringMapError.invalidDictionaryKey
        }
        parsedDescriptors[dictKey] = DictDescriptor(
          entryCount: try Self.decodeHexField(fields[1]),
          maximumKeyLength: try Self.decodeHexField(fields[2]),
          indexStart: try Self.decodeHexField(fields[3]),
          dataStart: try Self.decodeHexField(fields[4]),
          dataEnd: try Self.decodeHexField(fields[5])
        )
      }

      guard parsedDescriptors.count == dictCount else {
        throw StringMapError.invalidHeader
      }

      let orderedDescriptors = try DictType.allCases.map { dictType in
        guard let descriptor = parsedDescriptors[dictType.rawKeyString] else {
          throw StringMapError.invalidHeader
        }

        let indexLength = descriptor.entryCount * Self.offsetLineWidth
        guard descriptor.indexStart >= bodyStart else {
          throw StringMapError.invalidDescriptor
        }
        guard descriptor.dataStart == descriptor.indexStart + indexLength else {
          throw StringMapError.invalidDescriptor
        }
        guard descriptor.dataStart <= descriptor.dataEnd else {
          throw StringMapError.invalidDescriptor
        }
        guard descriptor.dataEnd <= normalizedData.count else {
          throw StringMapError.invalidDescriptor
        }
        return descriptor
      }

      let prefixIndices = try Self.buildPrefixIndices(
        storage: normalizedData,
        descriptors: orderedDescriptors
      )
      self.storage = normalizedData
      self.descriptors = orderedDescriptors
      self.indices = prefixIndices
    }

    // MARK: Public

    public enum StringMapError: Error, Sendable {
      case fileTooLarge
      case invalidMagic
      case invalidHeader
      case unsupportedVersion
      case unexpectedDictionaryCount
      case invalidDictionaryKey
      case invalidDescriptor
      case invalidOffsetLine
      case unsupportedControlCharacter
    }

    public static func serialize(from dictionaryStore: [String: [String: String]]) throws -> Data {
      let orderedEntries = DictType.allCases.map { dictType in
        let normalizedDictionary = (dictionaryStore[dictType.rawKeyString] ?? [:]).reduce(
          into: [String: String]()
        ) { partialResult, entry in
          partialResult[entry.key.precomposedStringWithCanonicalMapping] = entry.value
        }

        return normalizedDictionary.sorted { lhs, rhs in
          lhs.key.utf8.lexicographicallyPrecedes(rhs.key.utf8)
        }
      }

      let blocks = try orderedEntries.map { entries in
        try makeBlock(entries: entries)
      }

      let placeholderHeader = makeHeader(
        descriptors: zip(DictType.allCases, blocks).map { dictType, block in
          HeaderDescriptor(
            dictKey: dictType.rawKeyString,
            entryCount: block.entryCount,
            maximumKeyLength: block.maximumKeyLength,
            indexStart: 0,
            dataStart: 0,
            dataEnd: 0
          )
        }
      )

      var descriptors: [HeaderDescriptor] = []
      descriptors.reserveCapacity(DictType.allCases.count)
      var cursor = placeholderHeader.count

      for (dictType, block) in zip(DictType.allCases, blocks) {
        let indexStart = cursor
        cursor += block.indexData.count
        let dataStart = cursor
        cursor += block.dataBlock.count
        let dataEnd = cursor

        descriptors.append(
          HeaderDescriptor(
            dictKey: dictType.rawKeyString,
            entryCount: block.entryCount,
            maximumKeyLength: block.maximumKeyLength,
            indexStart: indexStart,
            dataStart: dataStart,
            dataEnd: dataEnd
          )
        )
      }

      var data = makeHeader(descriptors: descriptors)
      for block in blocks {
        data.append(block.indexData)
        data.append(block.dataBlock)
      }
      return data
    }

    public func query(dict dictType: DictType, key searchKey: String) -> String? {
      let index = indices[dictType.rawValue]
      guard !index.isEmpty else { return nil }

      var valueStart = PrefixIndex.noTerminal
      let processed: ()? = searchKey.utf8.withContiguousStorageIfAvailable { buffer in
        valueStart = Self.lookupValueStart(in: buffer, index: index)
      }
      if processed == nil {
        let bytes = Array(searchKey.utf8)
        valueStart = bytes.withUnsafeBufferPointer {
          Self.lookupValueStart(in: $0, index: index)
        }
      }
      guard valueStart != PrefixIndex.noTerminal else { return nil }

      return storage.withUnsafeBytes { rawBytes -> String? in
        guard let baseAddress = rawBytes.bindMemory(to: UInt8.self).baseAddress else {
          return nil
        }
        return Self.decodeValue(
          baseAddress: baseAddress,
          storageCount: rawBytes.count,
          valueStart: Int(valueStart)
        )
      }
    }

    public func maximumKeyLength(for dictType: DictType) -> Int {
      descriptors[dictType.rawValue].maximumKeyLength
    }

    // MARK: Internal

    struct ValueSlice {
      let start: Int
      let end: Int
    }

    var storageByteCount: Int {
      storage.count
    }

    var prefixIndexByteCount: Int {
      indices.reduce(0) { $0 + $1.byteCount }
    }

    func convert(normalizedInput: String, to dictType: DictType) -> String {
      let index = indices[dictType.rawValue]
      guard !index.isEmpty else { return normalizedInput }
      let inputUTF8 = normalizedInput.utf8
      if inputUTF8.isEmpty { return normalizedInput }

      var output: [UInt8] = []
      output.reserveCapacity(inputUTF8.count + inputUTF8.count / 5)
      let processed: ()? = inputUTF8.withContiguousStorageIfAvailable { inputBuffer in
        storage.withUnsafeBytes { rawBytes in
          guard let storageBase = rawBytes.bindMemory(to: UInt8.self).baseAddress else {
            output.append(contentsOf: inputBuffer)
            return
          }
          Self.convert(
            input: inputBuffer,
            index: index,
            storageBase: storageBase,
            storageCount: rawBytes.count,
            output: &output
          )
        }
      }
      if processed == nil {
        let inputBytes = Array(inputUTF8)
        inputBytes.withUnsafeBufferPointer { inputBuffer in
          storage.withUnsafeBytes { rawBytes in
            guard let storageBase = rawBytes.bindMemory(to: UInt8.self).baseAddress else {
              output.append(contentsOf: inputBuffer)
              return
            }
            Self.convert(
              input: inputBuffer,
              index: index,
              storageBase: storageBase,
              storageCount: rawBytes.count,
              output: &output
            )
          }
        }
      }
      return String(decoding: output, as: UTF8.self)
    }

    func string(for valueSlice: ValueSlice) -> String {
      storage.withUnsafeBytes { rawBytes in
        guard let baseAddress = rawBytes.bindMemory(to: UInt8.self).baseAddress else {
          return ""
        }

        return String(
          decoding: UnsafeBufferPointer(
            start: baseAddress.advanced(by: valueSlice.start),
            count: valueSlice.end - valueSlice.start
          ),
          as: UTF8.self
        )
      }
    }

    func forEachEntry(dict dictType: DictType, _ body: (String, String) -> ()) {
      let descriptor = descriptors[dictType.rawValue]
      guard descriptor.entryCount > 0 else { return }

      storage.withUnsafeBytes { rawBytes in
        guard let baseAddress = rawBytes.bindMemory(to: UInt8.self).baseAddress else {
          return
        }

        for entryIndex in 0 ..< descriptor.entryCount {
          guard let entryStart = Self.entryOffset(
            for: entryIndex,
            descriptor: descriptor,
            baseAddress: baseAddress
          )
          else {
            return
          }

          let entryEnd: Int
          if entryIndex + 1 < descriptor.entryCount {
            guard let nextEntryStart = Self.entryOffset(
              for: entryIndex + 1,
              descriptor: descriptor,
              baseAddress: baseAddress
            )
            else {
              return
            }
            entryEnd = nextEntryStart
          } else {
            entryEnd = descriptor.dataEnd
          }

          guard let entry = Self.decodeEntry(
            baseAddress: baseAddress,
            entryStart: entryStart,
            entryEnd: entryEnd
          ) else {
            return
          }
          body(entry.key, entry.value)
        }
      }
    }

    func forEachEntrySlice(dict dictType: DictType, _ body: (String, ValueSlice) -> ()) {
      let descriptor = descriptors[dictType.rawValue]
      guard descriptor.entryCount > 0 else { return }

      storage.withUnsafeBytes { rawBytes in
        guard let baseAddress = rawBytes.bindMemory(to: UInt8.self).baseAddress else {
          return
        }

        for entryIndex in 0 ..< descriptor.entryCount {
          guard let entryStart = Self.entryOffset(
            for: entryIndex,
            descriptor: descriptor,
            baseAddress: baseAddress
          )
          else {
            return
          }

          let entryEnd: Int
          if entryIndex + 1 < descriptor.entryCount {
            guard let nextEntryStart = Self.entryOffset(
              for: entryIndex + 1,
              descriptor: descriptor,
              baseAddress: baseAddress
            )
            else {
              return
            }
            entryEnd = nextEntryStart
          } else {
            entryEnd = descriptor.dataEnd
          }

          guard let key = Self.decodeKey(
            baseAddress: baseAddress,
            entryStart: entryStart,
            entryEnd: entryEnd
          ),
            let valueSlice = Self.decodeValueSlice(
              entryStart: entryStart,
              entryEnd: entryEnd,
              baseAddress: baseAddress
            )
          else {
            return
          }

          body(key, valueSlice)
        }
      }
    }

    // MARK: Private

    private struct DictDescriptor {
      let entryCount: Int
      let maximumKeyLength: Int
      let indexStart: Int
      let dataStart: Int
      let dataEnd: Int
    }

    private struct Block {
      let entryCount: Int
      let maximumKeyLength: Int
      let indexData: Data
      let dataBlock: Data
    }

    private struct HeaderDescriptor {
      let dictKey: String
      let entryCount: Int
      let maximumKeyLength: Int
      let indexStart: Int
      let dataStart: Int
      let dataEnd: Int
    }

    private struct PrefixIndex {
      static let noTerminal = UInt32.max

      static let empty = Self(
        childStart: [],
        edgeSymbol: [],
        edgeTarget: [],
        terminalValueStart: []
      )

      let childStart: [UInt32]
      let edgeSymbol: [UInt32]
      let edgeTarget: [UInt32]
      let terminalValueStart: [UInt32]

      var isEmpty: Bool {
        terminalValueStart.isEmpty
      }

      var byteCount: Int {
        childStart.count * MemoryLayout<UInt32>.stride
          + edgeSymbol.count * MemoryLayout<UInt32>.stride
          + edgeTarget.count * MemoryLayout<UInt32>.stride
          + terminalValueStart.count * MemoryLayout<UInt32>.stride
      }

      @inline(__always)
      func nextNode(from node: Int, scalar: UInt32) -> Int? {
        var low = Int(childStart[node])
        var high = Int(childStart[node + 1]) - 1
        while low <= high {
          let mid = (low + high) >> 1
          let symbol = edgeSymbol[mid]
          if symbol == scalar { return Int(edgeTarget[mid]) }
          if symbol < scalar {
            low = mid + 1
          } else {
            high = mid - 1
          }
        }
        return nil
      }
    }

    private static let headerSeparator = Data("\n\n".utf8)
    private static let magic = "HTSMAPTXT"
    private static let version: Int = 1
    private static let offsetHexWidth = 8
    private static let offsetLineWidth = offsetHexWidth + 1

    private let descriptors: [DictDescriptor]
    private let storage: Data
    private let indices: [PrefixIndex]

    private static func buildPrefixIndices(
      storage: Data,
      descriptors: [DictDescriptor]
    ) throws
      -> [PrefixIndex] {
      try storage.withUnsafeBytes { rawBytes in
        guard let baseAddress = rawBytes.bindMemory(to: UInt8.self).baseAddress else {
          return [PrefixIndex](repeating: .empty, count: descriptors.count)
        }
        return try descriptors.map { descriptor in
          guard descriptor.entryCount > 0 else { return PrefixIndex.empty }
          return try buildPrefixIndex(
            descriptor: descriptor,
            baseAddress: baseAddress
          )
        }
      }
    }

    private static func buildPrefixIndex(
      descriptor: DictDescriptor,
      baseAddress: UnsafePointer<UInt8>
    ) throws
      -> PrefixIndex {
      let estimatedNodes = descriptor.entryCount * 2 + 1
      var nodeFirstChild = [Int32](repeating: -1, count: 1)
      var nodeLastChild = [Int32](repeating: -1, count: 1)
      var nodeNextSibling = [Int32](repeating: -1, count: 1)
      var nodeSymbol = [UInt32](repeating: 0, count: 1)
      var nodeTerminal = [UInt32](repeating: PrefixIndex.noTerminal, count: 1)
      nodeFirstChild.reserveCapacity(estimatedNodes)
      nodeLastChild.reserveCapacity(estimatedNodes)
      nodeNextSibling.reserveCapacity(estimatedNodes)
      nodeSymbol.reserveCapacity(estimatedNodes)
      nodeTerminal.reserveCapacity(estimatedNodes)

      var stack: [Int32] = [0]
      stack.reserveCapacity(64)
      var previousScalars: [UInt32] = []
      previousScalars.reserveCapacity(64)
      var currentScalars: [UInt32] = []
      currentScalars.reserveCapacity(64)

      for entryIndex in 0 ..< descriptor.entryCount {
        guard let entryStart = Self.entryOffset(
          for: entryIndex,
          descriptor: descriptor,
          baseAddress: baseAddress
        )
        else {
          throw StringMapError.invalidOffsetLine
        }
        let entryEnd: Int
        if entryIndex + 1 < descriptor.entryCount {
          guard let nextStart = Self.entryOffset(
            for: entryIndex + 1,
            descriptor: descriptor,
            baseAddress: baseAddress
          )
          else {
            throw StringMapError.invalidOffsetLine
          }
          entryEnd = nextStart
        } else {
          entryEnd = descriptor.dataEnd
        }

        var keyEnd = entryStart
        while keyEnd < entryEnd, baseAddress[keyEnd] != 0x09 {
          keyEnd += 1
        }
        guard keyEnd < entryEnd else {
          throw StringMapError.invalidDescriptor
        }
        guard let valueStart = UInt32(exactly: keyEnd + 1) else {
          throw StringMapError.fileTooLarge
        }

        currentScalars.removeAll(keepingCapacity: true)
        var cursor = entryStart
        while cursor < keyEnd {
          guard let decoded = decodeScalar(
            baseAddress: baseAddress,
            offset: cursor,
            end: keyEnd
          ) else {
            throw StringMapError.invalidDescriptor
          }
          currentScalars.append(decoded.scalar)
          cursor += decoded.length
        }

        var commonLength = 0
        let sharedLimit = min(previousScalars.count, currentScalars.count)
        while commonLength < sharedLimit,
              previousScalars[commonLength] == currentScalars[commonLength] {
          commonLength += 1
        }
        if stack.count > commonLength + 1 {
          stack.removeLast(stack.count - (commonLength + 1))
        }
        var parent = stack[commonLength]
        if commonLength < currentScalars.count {
          for scalar in currentScalars[commonLength...] {
            let newNode = Int32(nodeSymbol.count)
            nodeSymbol.append(scalar)
            nodeNextSibling.append(-1)
            nodeFirstChild.append(-1)
            nodeLastChild.append(-1)
            nodeTerminal.append(PrefixIndex.noTerminal)
            let parentIndex = Int(parent)
            if nodeLastChild[parentIndex] == -1 {
              nodeFirstChild[parentIndex] = newNode
            } else {
              nodeNextSibling[Int(nodeLastChild[parentIndex])] = newNode
            }
            nodeLastChild[parentIndex] = newNode
            parent = newNode
            stack.append(newNode)
          }
        }
        nodeTerminal[Int(parent)] = valueStart

        previousScalars.removeAll(keepingCapacity: true)
        previousScalars.append(contentsOf: currentScalars)
      }

      let nodeCount = nodeTerminal.count
      let edgeCount = nodeCount - 1
      var childStart = [UInt32](repeating: 0, count: nodeCount + 1)
      var edgeSymbol = [UInt32](repeating: 0, count: edgeCount)
      var edgeTarget = [UInt32](repeating: 0, count: edgeCount)
      var edgeCursor = 0
      for node in 0 ..< nodeCount {
        childStart[node] = UInt32(edgeCursor)
        var child = nodeFirstChild[node]
        while child >= 0 {
          edgeSymbol[edgeCursor] = nodeSymbol[Int(child)]
          edgeTarget[edgeCursor] = UInt32(child)
          edgeCursor += 1
          child = nodeNextSibling[Int(child)]
        }
      }
      childStart[nodeCount] = UInt32(edgeCursor)

      let terminalValueStart = [UInt32](nodeTerminal)
      return PrefixIndex(
        childStart: childStart,
        edgeSymbol: edgeSymbol,
        edgeTarget: edgeTarget,
        terminalValueStart: terminalValueStart
      )
    }

    @inline(__always)
    private static func decodeScalarUnchecked(
      baseAddress: UnsafePointer<UInt8>,
      offset: Int
    )
      -> (scalar: UInt32, length: Int) {
      let byte0 = baseAddress[offset]
      if byte0 < 0x80 {
        return (UInt32(byte0), 1)
      }
      let b0 = UInt32(byte0)
      if byte0 < 0xE0 {
        let b1 = UInt32(baseAddress[offset + 1])
        return (((b0 & 0x1F) << 6) | (b1 & 0x3F), 2)
      }
      if byte0 < 0xF0 {
        let b1 = UInt32(baseAddress[offset + 1])
        let b2 = UInt32(baseAddress[offset + 2])
        return (((b0 & 0x0F) << 12) | ((b1 & 0x3F) << 6) | (b2 & 0x3F), 3)
      }
      let b1 = UInt32(baseAddress[offset + 1])
      let b2 = UInt32(baseAddress[offset + 2])
      let b3 = UInt32(baseAddress[offset + 3])
      return (
        ((b0 & 0x07) << 18) | ((b1 & 0x3F) << 12) | ((b2 & 0x3F) << 6) | (b3 & 0x3F),
        4
      )
    }

    private static func decodeScalar(
      baseAddress: UnsafePointer<UInt8>,
      offset: Int,
      end: Int
    )
      -> (scalar: UInt32, length: Int)? {
      guard offset < end else { return nil }
      let byte0 = baseAddress[offset]
      if byte0 < 0x80 {
        return (UInt32(byte0), 1)
      }
      if byte0 < 0xC0 {
        return nil
      }
      let b0 = UInt32(byte0)
      if byte0 < 0xE0 {
        guard offset + 1 < end else { return nil }
        let b1 = UInt32(baseAddress[offset + 1])
        guard b1 & 0xC0 == 0x80 else { return nil }
        return (((b0 & 0x1F) << 6) | (b1 & 0x3F), 2)
      }
      if byte0 < 0xF0 {
        guard offset + 2 < end else { return nil }
        let b1 = UInt32(baseAddress[offset + 1])
        let b2 = UInt32(baseAddress[offset + 2])
        guard b1 & 0xC0 == 0x80, b2 & 0xC0 == 0x80 else { return nil }
        return (((b0 & 0x0F) << 12) | ((b1 & 0x3F) << 6) | (b2 & 0x3F), 3)
      }
      guard byte0 < 0xF8, offset + 3 < end else { return nil }
      let b1 = UInt32(baseAddress[offset + 1])
      let b2 = UInt32(baseAddress[offset + 2])
      let b3 = UInt32(baseAddress[offset + 3])
      guard b1 & 0xC0 == 0x80, b2 & 0xC0 == 0x80, b3 & 0xC0 == 0x80 else {
        return nil
      }
      return (
        ((b0 & 0x07) << 18) | ((b1 & 0x3F) << 12) | ((b2 & 0x3F) << 6) | (b3 & 0x3F),
        4
      )
    }

    private static func lookupValueStart(
      in key: UnsafeBufferPointer<UInt8>,
      index: PrefixIndex
    )
      -> UInt32 {
      guard let keyBase = key.baseAddress, !key.isEmpty else {
        return index.terminalValueStart.first ?? PrefixIndex.noTerminal
      }
      var node = 0
      var offset = 0
      let count = key.count
      while offset < count {
        let decoded = decodeScalarUnchecked(baseAddress: keyBase, offset: offset)
        guard let next = index.nextNode(from: node, scalar: decoded.scalar) else {
          return PrefixIndex.noTerminal
        }
        node = next
        offset += decoded.length
      }
      return index.terminalValueStart[node]
    }

    private static func convert(
      input: UnsafeBufferPointer<UInt8>,
      index: PrefixIndex,
      storageBase: UnsafePointer<UInt8>,
      storageCount: Int,
      output: inout [UInt8]
    ) {
      guard let inputBase = input.baseAddress else { return }
      let count = input.count
      var offset = 0
      while offset < count {
        let firstDecoded = decodeScalarUnchecked(baseAddress: inputBase, offset: offset)
        var node = 0
        var scalar = firstDecoded.scalar
        var scalarLength = firstDecoded.length
        var scalarOffset = offset
        var bestValueStart = PrefixIndex.noTerminal
        var bestEnd = offset

        while true {
          guard let nextNode = index.nextNode(from: node, scalar: scalar) else { break }
          node = nextNode
          scalarOffset += scalarLength
          let terminal = index.terminalValueStart[node]
          if terminal != PrefixIndex.noTerminal {
            bestValueStart = terminal
            bestEnd = scalarOffset
          }
          if scalarOffset >= count { break }
          let nextDecoded = decodeScalarUnchecked(baseAddress: inputBase, offset: scalarOffset)
          scalar = nextDecoded.scalar
          scalarLength = nextDecoded.length
        }

        if bestValueStart != PrefixIndex.noTerminal {
          var valueEnd = Int(bestValueStart)
          while valueEnd < storageCount, storageBase[valueEnd] != 0x0A {
            valueEnd += 1
          }
          if valueEnd > Int(bestValueStart), storageBase[valueEnd - 1] == 0x0D {
            valueEnd -= 1
          }
          var index = Int(bestValueStart)
          while index < valueEnd {
            output.append(storageBase[index])
            index += 1
          }
          offset = bestEnd
        } else {
          var index = offset
          let end = offset + firstDecoded.length
          while index < end {
            output.append(inputBase[index])
            index += 1
          }
          offset = end
        }
      }
    }

    private static func makeBlock(entries: [(key: String, value: String)]) throws -> Block {
      var offsets: [Int] = []
      offsets.reserveCapacity(entries.count)

      var dataBlock = Data()
      for (key, value) in entries {
        guard !containsUnsupportedControlCharacter(key) else {
          throw StringMapError.unsupportedControlCharacter
        }
        guard !containsUnsupportedControlCharacter(value) else {
          throw StringMapError.unsupportedControlCharacter
        }

        offsets.append(dataBlock.count)
        dataBlock.append(contentsOf: key.utf8)
        dataBlock.append(0x09)
        dataBlock.append(contentsOf: value.utf8)
        dataBlock.append(0x0A)
      }

      var indexData = Data()
      indexData.reserveCapacity(offsets.count * offsetLineWidth)
      for offset in offsets {
        indexData.append(contentsOf: try encodeHexField(offset).utf8)
        indexData.append(0x0A)
      }

      return Block(
        entryCount: entries.count,
        maximumKeyLength: entries.map { $0.key.count }.max() ?? 0,
        indexData: indexData,
        dataBlock: dataBlock
      )
    }

    private static func makeHeader(descriptors: [HeaderDescriptor]) -> Data {
      var lines: [String] = []
      lines.reserveCapacity(descriptors.count + 3)
      lines.append("\(magic)\t\(unsafeHexField(version))")
      lines.append("DICTS\t\(unsafeHexField(descriptors.count))")
      for descriptor in descriptors {
        lines.append(
          [
            descriptor.dictKey,
            unsafeHexField(descriptor.entryCount),
            unsafeHexField(descriptor.maximumKeyLength),
            unsafeHexField(descriptor.indexStart),
            unsafeHexField(descriptor.dataStart),
            unsafeHexField(descriptor.dataEnd),
          ].joined(separator: "\t")
        )
      }

      var output = Data(lines.joined(separator: "\n").utf8)
      output.append(Self.headerSeparator)
      return output
    }

    private static func parseHeaderFields(
      _ line: String,
      expectedCount: Int
    ) throws
      -> [String] {
      let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
      guard fields.count == expectedCount else {
        throw StringMapError.invalidHeader
      }
      return fields
    }

    private static func containsUnsupportedControlCharacter(_ value: String) -> Bool {
      value.contains("\t") || value.contains("\n") || value.contains("\r")
    }

    private static func normalizeLineEndings(in data: Data) -> Data {
      guard data.contains(0x0D) else { return data }

      var output = Data()
      output.reserveCapacity(data.count)
      var index = data.startIndex

      while index < data.endIndex {
        let byte = data[index]
        if byte == 0x0D {
          let nextIndex = data.index(after: index)
          if nextIndex < data.endIndex, data[nextIndex] == 0x0A {
            index = nextIndex
            continue
          }
        }

        output.append(byte)
        index = data.index(after: index)
      }

      return output
    }

    private static func encodeHexField(_ value: Int) throws -> String {
      guard let exactValue = UInt32(exactly: value) else {
        throw StringMapError.fileTooLarge
      }
      return String(format: "%08X", exactValue)
    }

    private static func unsafeHexField(_ value: Int) -> String {
      String(format: "%08X", UInt32(truncatingIfNeeded: value))
    }

    private static func decodeHexField(_ value: String) throws -> Int {
      guard value.count == offsetHexWidth else {
        throw StringMapError.invalidHeader
      }
      guard let decoded = Int(value, radix: 16) else {
        throw StringMapError.invalidHeader
      }
      return decoded
    }

    private static func decodeHexField(
      at offset: Int,
      baseAddress: UnsafePointer<UInt8>
    )
      -> Int? {
      var value = 0
      for index in 0 ..< offsetHexWidth {
        guard let nibble = hexNibble(baseAddress[offset + index]) else {
          return nil
        }
        value = (value << 4) | nibble
      }
      return value
    }

    private static func hexNibble(_ byte: UInt8) -> Int? {
      switch byte {
      case 48 ... 57:
        return Int(byte - 48)
      case 65 ... 70:
        return Int(byte - 55)
      default:
        return nil
      }
    }

    private static func decodeValue(
      baseAddress: UnsafePointer<UInt8>,
      storageCount: Int,
      valueStart: Int
    )
      -> String? {
      guard valueStart <= storageCount else { return nil }
      var valueEnd = valueStart
      while valueEnd < storageCount, baseAddress[valueEnd] != 0x0A {
        valueEnd += 1
      }
      if valueEnd > valueStart, baseAddress[valueEnd - 1] == 0x0D {
        valueEnd -= 1
      }
      return String(
        decoding: UnsafeBufferPointer(
          start: baseAddress.advanced(by: valueStart),
          count: valueEnd - valueStart
        ),
        as: UTF8.self
      )
    }

    private static func decodeValue(
      baseAddress: UnsafePointer<UInt8>,
      entryStart: Int,
      entryEnd: Int
    )
      -> String? {
      guard let valueSlice = decodeValueSlice(
        entryStart: entryStart,
        entryEnd: entryEnd,
        baseAddress: baseAddress
      ) else {
        return nil
      }

      return String(
        decoding: UnsafeBufferPointer(
          start: baseAddress.advanced(by: valueSlice.start),
          count: valueSlice.end - valueSlice.start
        ),
        as: UTF8.self
      )
    }

    private static func decodeKey(
      baseAddress: UnsafePointer<UInt8>,
      entryStart: Int,
      entryEnd: Int
    )
      -> String? {
      var tabIndex = entryStart
      while tabIndex < entryEnd, baseAddress[tabIndex] != 0x09 {
        tabIndex += 1
      }
      guard tabIndex < entryEnd else { return nil }

      return String(
        decoding: UnsafeBufferPointer(
          start: baseAddress.advanced(by: entryStart),
          count: tabIndex - entryStart
        ),
        as: UTF8.self
      )
    }

    private static func decodeValueSlice(
      entryStart: Int,
      entryEnd: Int,
      baseAddress: UnsafePointer<UInt8>
    )
      -> ValueSlice? {
      var tabIndex = entryStart
      while tabIndex < entryEnd, baseAddress[tabIndex] != 0x09 {
        tabIndex += 1
      }
      guard tabIndex < entryEnd else { return nil }

      let valueStart = tabIndex + 1
      var valueEnd = entryEnd
      if valueEnd > valueStart, baseAddress[valueEnd - 1] == 0x0A {
        valueEnd -= 1
      }
      if valueEnd > valueStart, baseAddress[valueEnd - 1] == 0x0D {
        valueEnd -= 1
      }
      guard valueStart <= valueEnd else { return nil }

      return ValueSlice(start: valueStart, end: valueEnd)
    }

    private static func decodeEntry(
      baseAddress: UnsafePointer<UInt8>,
      entryStart: Int,
      entryEnd: Int
    )
      -> (key: String, value: String)? {
      guard let key = decodeKey(
        baseAddress: baseAddress,
        entryStart: entryStart,
        entryEnd: entryEnd
      ) else {
        return nil
      }

      guard let value = decodeValue(
        baseAddress: baseAddress,
        entryStart: entryStart,
        entryEnd: entryEnd
      ) else {
        return nil
      }

      return (key, value)
    }

    private static func entryOffset(
      for index: Int,
      descriptor: DictDescriptor,
      baseAddress: UnsafePointer<UInt8>
    )
      -> Int? {
      let lineStart = descriptor.indexStart + index * offsetLineWidth
      guard lineStart + offsetLineWidth <= descriptor.dataStart else {
        return nil
      }
      guard baseAddress[lineStart + offsetHexWidth] == 0x0A else {
        return nil
      }
      return decodeHexField(at: lineStart, baseAddress: baseAddress).map {
        descriptor.dataStart + $0
      }
    }
  }
}
