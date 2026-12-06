// swift-tools-version: 6.4
import PackageDescription

let package = Package(
  name: "OSFrameworkImpl",
  platforms: [
    .macOS(.v12),
  ],
  products: [
    .library(
      name: "OSFrameworkImpl",
      targets: ["OSFrameworkImpl"]
    ),
    .library(
      name: "AppKitCrafted",
      targets: ["AppKitCrafted"]
    ),
  ],
  dependencies: [
    .package(path: "../vChewing_OSNeutral_LibVanguard/Deps/VanguardSwiftExtension"),
  ],
  targets: [
    .target(
      name: "AppKitCrafted",
      dependencies: [
        .product(name: "VanguardSwiftExtension", package: "VanguardSwiftExtension"),
      ],
      swiftSettings: [
        .defaultIsolation(MainActor.self),
      ]
    ),
    .target(
      name: "OSFrameworkImplViaObjC",
      cSettings: [
        .unsafeFlags(["-fno-objc-arc"]),
      ]
    ),
    .target(
      name: "OSFrameworkImpl",
      dependencies: [
        "AppKitCrafted",
        "OSFrameworkImplViaObjC",
        .product(name: "VanguardSwiftExtension", package: "VanguardSwiftExtension"),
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
      name: "OSFrameworkImplTests",
      dependencies: ["OSFrameworkImpl"],
      swiftSettings: [
        .defaultIsolation(MainActor.self), // set Default Actor Isolation
      ]
    ),
  ]
)
