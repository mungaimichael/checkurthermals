// swift-tools-version:6.0
import PackageDescription

let package = Package(
  name: "sensors",
  platforms: [.macOS(.v13)],
  targets: [
    .executableTarget(
      name: "sensors",
      swiftSettings: [.swiftLanguageMode(.v5)]
    )
  ]
)
