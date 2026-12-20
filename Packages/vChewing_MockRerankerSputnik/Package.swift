// swift-tools-version: 6.4
import PackageDescription

let package = Package(
  name: "MockRerankerSputnik",
  platforms: [
    .macOS(.v12),
  ],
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
    .testTarget(
      name: "MockRerankerSputnikCoreTests",
      dependencies: ["MockRerankerSputnikCore"],
      path: "Tests/MockRerankerSputnikCoreTests"
    ),
  ]
)
