// swift-tools-version: 6.4
import PackageDescription

let package = Package(
  name: "Hotenka",
  platforms: [
    .macOS(.v12),
  ],
  products: [
    .library(
      name: "Hotenka",
      targets: ["Hotenka"]
    ),
  ],
  dependencies: [],
  targets: [
    .target(
      name: "Hotenka",
      dependencies: []
    ),
    .testTarget(
      name: "HotenkaTests",
      dependencies: [
        "Hotenka",
      ]
    ),
  ]
)
