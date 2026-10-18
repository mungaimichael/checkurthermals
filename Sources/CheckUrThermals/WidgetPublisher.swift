import Foundation
import ThermalSensors
import WidgetKit
import WidgetShared

/// Keeps the desktop widget fed (see WidgetSnapshot).
///
/// macOS only redraws a widget when asked, and it rations those requests, so the
/// snapshot file is rewritten every few seconds (cheap) but a redraw is requested
/// only when something the widget shows has visibly changed, and not more often
/// than every couple of minutes.
final class WidgetPublisher {
  private static let writeInterval: TimeInterval = 10
  private static let reloadInterval: TimeInterval = 120

  private let queue = DispatchQueue(label: "app.checkurthermals.widget", qos: .utility)
  private var lastWrite = Date.distantPast
  private var lastReload = Date.distantPast
  private var lastShown: Shown?

  /// What the widget displays, coarsened so small wobbles don't count as a change.
  private struct Shown: Equatable {
    var cpu: Int?
    var gpu: Int?
    var fans: Int?
    var pressure: String
    var fahrenheit: Bool
    var appearance: String?
  }

  /// Call on the main thread with each new sample. `immediately` skips the write
  /// and redraw spacing, for settings the widget shows (unit, appearance): those
  /// are rare and the person is looking for the change.
  func publish(_ sample: Sample, chip: String?, settings: AppSettings, immediately: Bool = false) {
    let now = Date()
    guard immediately || now.timeIntervalSince(lastWrite) >= Self.writeInterval else { return }
    lastWrite = now

    let fastest = sample.fans.max { $0.rpm < $1.rpm }
    let snapshot = WidgetSnapshot(
      date: now,
      chip: chip ?? "This Mac",
      cpuTemp: sample.temps["cpu"],
      gpuTemp: sample.temps["gpu"],
      cpuUsage: sample.cpu.usage,
      gpuUsage: sample.gpu.usage,
      packageWatts: sample.power.package,
      fanRpm: fastest?.rpm,
      fanMaxRpm: fastest?.maxRpm,
      pressure: sample.throttle.pressureLevel,
      fahrenheit: settings.temperatureUnit == .fahrenheit,
      appearance: settings.appearance == .system ? nil : settings.appearance.rawValue)

    let shown = Shown(
      cpu: snapshot.cpuTemp.map { Int(($0 / 3).rounded()) },  // 3 °C steps
      gpu: snapshot.gpuTemp.map { Int(($0 / 3).rounded()) },
      fans: snapshot.fanRpm.map { $0 < 1 ? 0 : 1 + Int(($0 / 500).rounded()) },
      pressure: snapshot.pressure,
      fahrenheit: snapshot.fahrenheit,
      appearance: snapshot.appearance)
    let reload =
      shown != lastShown
      && (immediately || now.timeIntervalSince(lastReload) >= Self.reloadInterval)
    if reload {
      lastShown = shown
      lastReload = now
    }

    queue.async {
      do {
        try WidgetStore.write(snapshot)
      } catch {
        return
      }
      if reload {
        DispatchQueue.main.async {
          WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.kind)
        }
      }
    }
  }
}
