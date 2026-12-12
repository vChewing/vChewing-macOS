// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Musl)
  import Musl
#endif
import Foundation

// MARK: - VanguardTrie.MappedArena

extension VanguardTrie {
  /// 定長、以檔案映射為底之記憶體區域。
  ///
  /// 用途：把「由 TextMap 解析出來、初始化期間寫定而後唯讀」的索引放進檔案頁，而非匿名堆。
  /// 檔案於映射後立即 `unlink`，故行程結束即消失、不留殘骸；頁面本身仍是可回收之
  /// 檔案頁，故不計入行程之 dirty footprint（實測 20MB 之映射區僅佔 0.06MB footprint，
  /// 而同量之匿名配置則全額計入）。
  ///
  /// 無法建立映射時（唯讀沙盒、非 POSIX 平台、磁碟已滿、暫存目錄不可寫）自動退回
  /// 匿名記憶體：行為與純堆積版本相同，只是不吃這項好處。呼叫端亦得**主動**要求退回
  /// 匿名（`useFileBackedMapping: false`），供偏好設定關閉 MMAP 時使用。
  final class MappedArena {
    // MARK: Lifecycle

    /// - Parameters:
    ///   - capacity: 需求位元組數之上界。各段配置按 16 bytes 對齊，
    ///     故實際映射長度另加對齊餘裕；呼叫端不必自行計入。
    ///   - useFileBackedMapping: 是否把索引放進檔案映射區域。傳 `false` 者逕用匿名記憶體、
    ///     完全不碰暫存檔——供「停用 MMAP」時使用：慢速儲存裝置上，映射頁之寫回會拖長
    ///     載入時間；代價是索引改計入行程之 dirty footprint。
    init(capacity: Int, useFileBackedMapping: Bool = true) {
      let rounded = Swift.max(capacity, 0) + Self.alignmentSlack
      self.capacity = rounded
      if useFileBackedMapping, let mapping = Self.makeFileBackedMapping(capacity: rounded) {
        self.base = mapping
        self.isFileBacked = true
      } else {
        self.base = UnsafeMutableRawPointer.allocate(byteCount: rounded, alignment: 16)
        self.isFileBacked = false
      }
    }

    deinit {
      #if canImport(Darwin) || canImport(Glibc) || canImport(Musl)
        if isFileBacked {
          munmap(base, capacity)
          return
        }
      #endif
      base.deallocate()
    }

    // MARK: Internal

    /// 本區域是否真的住檔案頁（而非退回匿名記憶體）。
    private(set) var isFileBacked: Bool

    /// 自區域內切出一段可容 `count` 個 `T` 之連續空間。
    ///
    /// 配置只進不退（bump allocator）：本區域之壽命與其持有者相同，
    /// 而所有區塊皆於初始化期間一次算定、故無須回收。
    func allocate<T>(_ type: T.Type, count: Int, alignment: Int = 16) -> UnsafeMutablePointer<T> {
      precondition(count >= 0)
      let boundary = Swift.max(alignment, MemoryLayout<T>.alignment)
      let aligned = (cursor + boundary - 1) / boundary * boundary
      let byteCount = count * MemoryLayout<T>.stride
      precondition(aligned + byteCount <= capacity, "MappedArena: capacity exhausted")
      cursor = aligned + byteCount
      guard count > 0 else { return base.advanced(by: aligned).bindMemory(to: T.self, capacity: 1) }
      return base.advanced(by: aligned).bindMemory(to: T.self, capacity: count)
    }

    // MARK: Private

    /// 每次配置最多浪費 15 bytes 之對齊間隙；索引最多分八段，1KB 已遠遠足夠。
    private static let alignmentSlack = 1_024

    private let base: UnsafeMutableRawPointer
    private let capacity: Int
    private var cursor: Int = 0

    /// 建立檔案映射：`mkstemp` → `ftruncate` → `mmap(MAP_SHARED)` → `unlink`。
    ///
    /// `MAP_SHARED` 係必要條件：`MAP_PRIVATE` 之寫入會觸發 copy-on-write、
    /// 令整段變成匿名頁，反而與純堆積版無異。
    private static func makeFileBackedMapping(capacity: Int) -> UnsafeMutableRawPointer? {
      #if canImport(Darwin) || canImport(Glibc) || canImport(Musl)
        let directory = NSTemporaryDirectory()
        guard !directory.isEmpty else { return nil }
        let template = directory + "vchewing-trie-arena.XXXXXX"
        guard let path = strdup(template) else { return nil }
        defer { free(path) }
        let descriptor = mkstemp(path)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        guard ftruncate(descriptor, off_t(capacity)) == 0 else {
          unlink(path)
          return nil
        }
        let mapped: UnsafeMutableRawPointer? = mmap(
          nil,
          capacity,
          PROT_READ | PROT_WRITE,
          MAP_SHARED,
          descriptor,
          0
        )
        guard let mapped, mapped != MAP_FAILED else {
          unlink(path)
          return nil
        }
        // 映射已成立，檔名即無用：先解除連結，行程結束時核心自行釋放。
        unlink(path)
        return mapped
      #else
        return nil
      #endif
    }
  }
}

// MARK: - VanguardTrie.ArenaArray

extension VanguardTrie {
  /// 住 `MappedArena` 之定長連續陣列。
  ///
  /// 對外表現為 `RandomAccessCollection`，故 `count`、`indices`、下標、`enumerated()`
  /// 皆與 `Array` 同形；差別只在儲存體不是匿名堆，且建立後（以 `let` 持有時）不可變。
  struct ArenaArray<Element> {
    // MARK: Lifecycle

    init(base: UnsafeMutablePointer<Element>, capacity: Int) {
      self.base = base
      self.capacity = capacity
      self.count = 0
    }

    init(base: UnsafeMutablePointer<Element>, count: Int) {
      self.base = base
      self.capacity = count
      self.count = count
    }

    // MARK: Internal

    private(set) var count: Int
    let capacity: Int

    /// 追加一筆；容量由初始化時一次算定之前置條件守住。
    mutating func append(_ element: Element) {
      precondition(count < capacity, "ArenaArray: capacity exhausted")
      (base + count).initialize(to: element)
      count += 1
    }

    mutating func sort(by areInIncreasingOrder: (Element, Element) throws -> Bool) rethrows {
      try withUnsafeMutableBufferPointer { try $0.sort(by: areInIncreasingOrder) }
    }

    func withUnsafeMutableBufferPointer<R>(
      _ body: (inout UnsafeMutableBufferPointer<Element>) throws -> R
    )
      rethrows
      -> R {
      var buffer = UnsafeMutableBufferPointer(start: base, count: count)
      return try body(&buffer)
    }

    func withUnsafeBufferPointer<R>(
      _ body: (UnsafeBufferPointer<Element>) throws -> R
    )
      rethrows
      -> R {
      try body(.init(start: base, count: count))
    }

    // MARK: Private

    private let base: UnsafeMutablePointer<Element>
  }
}

// MARK: - VanguardTrie.ArenaArray + RandomAccessCollection

extension VanguardTrie.ArenaArray: RandomAccessCollection {
  var startIndex: Int { 0 }
  var endIndex: Int { count }

  subscript(index: Int) -> Element {
    precondition(index >= 0 && index < count, "ArenaArray: index out of range")
    return base[index]
  }
}
