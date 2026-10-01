// swift-tools-version:5.9
import PackageDescription

let package = Package(
  name: "CheckUrThermals",
  platforms: [.macOS(.v14)],
  products: [
    .executable(name: "CheckUrThermals", targets: ["CheckUrThermals"]),
    .executable(name: "CheckUrThermalsFanHelper", targets: ["CheckUrThermalsFanHelper"]),
  ],
  targets: [
    // Hardware counters: HID thermal sensors, IOReport energy/DVFS, SMC fans, system stats.
    .target(name: "ThermalSensors", path: "Sources/ThermalSensors"),
    // Root LaunchDaemon that writes fan speeds; installed on demand by the app.
    .executableTarget(
      name: "CheckUrThermalsFanHelper",
      dependencies: ["ThermalSensors"],
      path: "Sources/FanHelper"
    ),
    // The SwiftUI app: dashboard window, menu bar extra, settings.
    .executableTarget(
      name: "CheckUrThermals",
      dependencies: ["ThermalSensors"],
      path: "Sources/CheckUrThermals"
    ),
  ]
)
