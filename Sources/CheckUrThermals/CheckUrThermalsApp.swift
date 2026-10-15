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
  private var windowObservers: [NSObjectProtocol] = []

  func applicationDidFinishLaunching(_ notification: Notification) {
    AppController.shared.start()

    // Show the Dock icon only while a window is open; otherwise run from the menu bar.
    let center = NotificationCenter.default
    let events: [Notification.Name] = [
      NSWindow.didBecomeKeyNotification,
      NSWindow.willCloseNotification,
      NSWindow.didMiniaturizeNotification,
      NSWindow.didDeminiaturizeNotification,
    ]
    for name in events {
      windowObservers.append(
        center.addObserver(forName: name, object: nil, queue: .main) { notification in
          // The menu bar panel becomes key every time it opens; it must never touch the Dock.
          guard let window = notification.object as? NSWindow,
            AppController.isDockWindow(window)
          else { return }
          // A closing window is still on screen during willClose; check on the next turn.
          DispatchQueue.main.async { AppController.shared.updateDockPresence() }
        })
    }

    // Settle once after launch, in case no window opened (for example after a
    // restore with the dashboard closed).
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
      AppController.shared.updateDockPresence()
    }
  }

  func applicationWillTerminate(_ notification: Notification) {
    AppController.shared.shutdown()
  }

  /// The menu bar readout keeps running after the dashboard is closed (and the
  /// app leaves the Dock; see AppController.updateDockPresence).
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
  let widgets = WidgetPublisher()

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
      self.widgets.publish(sample, chip: self.sensors.info?.chip, settings: self.settings.settings)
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

  /// Runs as a regular app (Dock icon, app menu) while the dashboard or Settings is
  /// open, and as a menu bar–only accessory app once they're closed. Sampling, the
  /// menu bar readout and fan control keep running either way.
  func updateDockPresence() {
    let hasWindow = NSApp.windows.contains { window in
      // Minimized windows still need the Dock to come back.
      Self.isDockWindow(window) && (window.isVisible || window.isMiniaturized)
    }
    // Without the menu bar item, the Dock icon is the only way back into the app.
    let wantsDock = hasWindow || !settings.settings.showMenuBarIcon
    let policy: NSApplication.ActivationPolicy = wantsDock ? .regular : .accessory
    guard NSApp.activationPolicy() != policy else { return }

    NSApp.setActivationPolicy(policy)
    if policy == .regular {
      // Switching back from accessory doesn't bring the app menu forward by itself.
      NSApp.activate()
    }
  }

  /// True for the windows that keep the app in the Dock: the dashboard and Settings.
  /// The menu bar panel (an NSPanel floating above the menu bar) and the status item
  /// (borderless, at status-bar level) are excluded. Counting the panel used to switch
  /// the app into the Dock, and re-activate it, every time the panel opened.
  static func isDockWindow(_ window: NSWindow) -> Bool {
    !(window is NSPanel)
      && window.level == .normal
      && window.styleMask.contains(.titled)
  }

  private func settingsChanged(from previous: AppSettings, to current: AppSettings) {
    if current.showMenuBarIcon != previous.showMenuBarIcon {
      updateDockPresence()
    }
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
