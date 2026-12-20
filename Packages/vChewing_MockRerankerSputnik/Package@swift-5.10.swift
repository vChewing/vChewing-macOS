// swift-tools-version: 5.10
import PackageDescription

// Swift 5.10 對位版：與 `Package.swift` 同一份原始碼，供 legacy 工具鏈作編譯性檢查。
// 本套件只依賴 Foundation，不使用 Swift concurrency；測試目標只存在於 6.4 manifest。

let package = Package(
  name: "MockRerankerSputnik",
  platforms: nil,
  products: [
    .executable(
      name: "MockRerankerSputnik",
      targets: ["MockRerankerSputnik"]
    ),
  ],
  targets: [
    .target(
      name: "MockRerankerSputnikCore",
      path: "Sources/MockRerankerSputnikCore"
    ),
    .executableTarget(
      name: "MockRerankerSputnik",
      dependencies: ["MockRerankerSputnikCore"],
      path: "Sources/MockRerankerSputnik"
    ),
  ],
  swiftLanguageVersions: [.v5]
)
