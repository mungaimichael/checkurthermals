import AppKit
import SwiftUI
import ThermalSensors

@main
struct CheckUrThermalsApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
  // Observed here only so the menu bar item appears and disappears with its setting;
  // the sample stream is observed by the views that show it.
  @StateObject private var settings = AppController.shared.settings
  private let sensors = AppController.shared.sensors
  private let fans = AppController.shared.fans

  var body: some Scene {
    Window("CheckUrThermals", id: WindowID.dashboard) {
      DashboardWindow()
        .environmentObject(settings)
        .environmentObject(sensors)
        .environmentObject(fans)
    }
    .defaultSize(width: 1100, height: 800)
    .windowToolbarStyle(.unified(showsTitle: true))

    Settings {
      SettingsView()
        .environmentObject(settings)
        .environmentObject(sensors)
        .environmentObject(fans)
    }

    MenuBarExtra(isInserted: settings.binding(\.showMenuBarIcon)) {
      MenuBarPanel()
        .environmentObject(settings)
        .environmentObject(sensors)
        .environmentObject(fans)
    } label: {
      MenuBarLabel()
        .environmentObject(settings)
        .environmentObject(sensors)
    }
    .menuBarExtraStyle(.window)
  }
}

enum WindowID {
  static let dashboard = "dashboard"
}

final class AppDelegate: NSObject, NSApplicationDelegate {
  func applicationDidFinishLaunching(_ notification: Notification) {
    AppController.shared.start()
  }

  func applicationWillTerminate(_ notification: Notification) {
    AppController.shared.shutdown()
  }

  /// The menu bar readout keeps running after the dashboard is closed.
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    false
  }
}

/// Owns the long-lived stores and routes changes between them.
final class AppController {
  static let shared = AppController()

  let settings = SettingsStore()
  let sensors = SensorStore()
  let fans = FanControlService()

  private var started = false
  private var activity: NSObjectProtocol?

  func start() {
    guard !started else { return }
    started = true

    // Keep sampling and the fan helper keep-alive on schedule with no visible window
    // (App Nap would otherwise coalesce the timer and let the helper time out).
    activity = ProcessInfo.processInfo.beginActivity(
      options: [.userInitiatedAllowingIdleSystemSleep],
      reason: "Live sensor readings and fan control")

    applyAppearance(settings.settings.appearance)

    settings.onChange = { [weak self] previous, current in
      self?.settingsChanged(from: previous, to: current)
    }
    sensors.onInfo = { [weak self] info in
      guard let self else { return }
      self.fans.start(hasFans: info.hasFans, settings: self.settings.settings)
    }
    sensors.onSample = { [weak self] sample in
      guard let self else { return }
      self.fans.handle(sample: sample, settings: self.settings.settings)
    }
    fans.onRequireAutomatic = { [weak self] in
      self?.settings.update { $0.fanMode = .auto }
    }

    sensors.start(intervalMs: settings.settings.intervalMs)
  }

  func shutdown() {
    fans.shutdown()
    sensors.stop()
    if let activity { ProcessInfo.processInfo.endActivity(activity) }
  }

  private func settingsChanged(from previous: AppSettings, to current: AppSettings) {
    if current.intervalMs != previous.intervalMs {
      sensors.setInterval(current.intervalMs)
    }
    if current.appearance != previous.appearance {
      applyAppearance(current.appearance)
    }
    if current.fanMode != previous.fanMode
      || current.fanManualPercent != previous.fanManualPercent
      || current.fanCurve != previous.fanCurve
    {
      // Re-evaluate now instead of waiting for the next sample.
      fans.handle(sample: sensors.sample, settings: current)
    }
  }

  private func applyAppearance(_ appearance: Appearance) {
    switch appearance {
    case .system: NSApp.appearance = nil
    case .light: NSApp.appearance = NSAppearance(named: .aqua)
    case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
    }
  }
}
