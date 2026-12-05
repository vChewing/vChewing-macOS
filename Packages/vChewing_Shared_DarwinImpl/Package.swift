// swift-tools-version: 6.4
import PackageDescription

let package = Package(
  name: "Shared_DarwinImpl",
  platforms: [
    .macOS(.v12),
  ],
  products: [
    .library(
      name: "Shared_DarwinImpl",
      targets: ["Shared_DarwinImpl"]
    ),
  ],
  dependencies: [
    .package(path: "../vChewing_OSFrameworkImpl"),
    .package(path: "../vChewing_OSNeutral_LibVanguard"),
    .package(path: "../vChewing_IMKUtils"),
  ],
  targets: [
    .target(
      name: "AppKitCrafted",
      swiftSettings: [
        .defaultIsolation(MainActor.self),
      ]
    ),
    .target(
      name: "Shared_DarwinImpl",
      dependencies: [
        .product(name: "OSFrameworkImpl", package: "vChewing_OSFrameworkImpl"),
        .product(name: "Vanguard", package: "vChewing_OSNeutral_LibVanguard"),
        .product(name: "IMKUtils", package: "vChewing_IMKUtils"),
        "AppKitCrafted",
      ],
      swiftSettings: [
        .defaultIsolation(MainActor.self), // set Default Actor Isolation
      ]
    ),
    .testTarget(
      name: "AppKitCraftedTests",
      dependencies: [
        "AppKitCrafted",
      ],
      swiftSettings: [
        .defaultIsolation(MainActor.self),
      ]
    ),
    .testTarget(
      name: "Shared_DarwinImplTests",
      dependencies: [
        "Shared_DarwinImpl",
        .product(name: "OSFrameworkImpl", package: "vChewing_OSFrameworkImpl"),
        .product(name: "Vanguard", package: "vChewing_OSNeutral_LibVanguard"),
        .product(name: "IMKUtils", package: "vChewing_IMKUtils"),
      ],
      swiftSettings: [
        .defaultIsolation(MainActor.self), // set Default Actor Isolation
      ]
    ),
  ]
)
