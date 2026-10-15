// swift-tools-version:5.9
import PackageDescription

let package = Package(
  name: "CheckUrThermals",
  platforms: [.macOS(.v14)],
  products: [
    .executable(name: "CheckUrThermals", targets: ["CheckUrThermals"]),
    .executable(name: "CheckUrThermalsFanHelper", targets: ["CheckUrThermalsFanHelper"]),
    .executable(name: "CheckUrThermalsWidget", targets: ["CheckUrThermalsWidget"]),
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
    // The snapshot the app hands to the widget, and where it's stored.
    .target(name: "WidgetShared", path: "Sources/WidgetShared"),
    // WidgetKit extension. build-app.sh packages it as
    // CheckUrThermals.app/Contents/PlugIns/CheckUrThermalsWidget.appex.
    .executableTarget(
      name: "CheckUrThermalsWidget",
      dependencies: ["WidgetShared"],
      path: "Sources/Widget",
      linkerSettings: [
        // App extensions start in Foundation's extension runtime, which then finds
        // the @main WidgetBundle. Xcode adds this for extension targets; without it
        // the process runs main(), returns at once, and macOS never sees the widget.
        .unsafeFlags(["-Xlinker", "-e", "-Xlinker", "_NSExtensionMain"])
      ]
    ),
    // The SwiftUI app: dashboard window, menu bar extra, settings.
    .executableTarget(
      name: "CheckUrThermals",
      dependencies: ["ThermalSensors", "WidgetShared"],
      path: "Sources/CheckUrThermals"
    ),
  ]
)
