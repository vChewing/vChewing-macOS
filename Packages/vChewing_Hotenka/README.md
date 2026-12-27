# Hotenka Engine 步天歌引擎

- Gitee: [Swift](https://gitee.com/vChewing/Hotenka)
- GitHub: [Swift](https://github.com/vChewing/Hotenka)

步天歌引擎是一套簡繁轉換模組。簡繁轉換資料使用 OpenCC 的轉換資料（Apache License 2.0）且有做了一些修改。

Hotenka Engine is a module for converting between Simplified Chinese and Traditional Chinese. This module uses the translation data from OpenCC (Apache License 2.0).

## 使用說明

```swift
import Hotenka

let converter = try HotenkaChineseConverter(stringMapPath: "path/to/convdict.stringmap")
let converted = converter.convert("为家国命运而读书", to: .zhHantTW)
print(converted) // 為家國命運而讀書
```

`StringMap` 是 Hotenka 的緊湊文字格式：檔案本身是 UTF-8 純文字，Git 會把它當成一般 text file。載入時會先正規化 CRLF，並由資料建立以 Unicode scalar 為鍵的 compact 前綴索引；對現行內建辭典，索引常駐體積仍小於 `StringMap` 本體。`convert` 會先做 canonical normalization，接著以 UTF-8 byte 單趟掃描搭配該索引做 longest-match，命中值直接以 UTF-8 byte 附加至輸出。

`HotenkaChineseConverter` 與 `StringMap` 於建構後皆為唯讀且 `Sendable`，`convert`／`query` 為 nonisolated 入口，可安全由背景工作執行緒呼叫。`StringMap` 載入後不再可變，轉換本身不持有共享可變狀態。測試會自動重建 `Tests/HotenkaTestDictData/convdict.stringmap`。

## 著作權 (Credits)

- (c) 2026 and onwards The vChewing Project (MulanPSL-2.0 License).
  - Programmer: Shiki Suen
- Translation data from OpenCC (Apache License 2.0).

> The previous 2022-2025 version was a Swift rewrite of Nick Chen's Obj-C library "NCChineseConverter" (MIT License). The current implementation (since April 2026) is a complete rewrite with no backward compatibility.
