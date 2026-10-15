import Combine
import Foundation
import ThermalSensors

/// One compact point of history per sample, for ranges and sparklines.
struct HistoryPoint {
  let time: Double
  let cpuTemp: Double?
  let gpuTemp: Double?
  let maxTemp: Double?
  let cpuUsage: Double
  let gpuUsage: Double?
  let cpuPower: Double?
  let gpuPower: Double?
  let packagePower: Double?
  let systemPower: Double?
  let memoryUsed: Double
  let fanRpm: Double?
  let throttled: Bool

  init(_ sample: Sample) {
    time = sample.timestamp
    cpuTemp = sample.temps["cpu"]
    gpuTemp = sample.temps["gpu"]
    maxTemp = sample.temps["max"]
    cpuUsage = sample.cpu.usage
    gpuUsage = sample.gpu.usage
    cpuPower = sample.power.cpu
    gpuPower = sample.power.gpu
    packagePower = sample.power.package
    systemPower = sample.power.system
    memoryUsed = sample.memory.used
    fanRpm = sample.fans.map(\.rpm).max()
    throttled = sample.isThrottled
  }
}

extension Sample {
  /// Any pressure level above nominal means macOS is holding performance back for heat.
  var isThrottled: Bool {
    throttle.pressureLevel != "nominal" && throttle.pressureLevel != "unknown"
  }
}

/// Reads the hardware on a background queue and publishes each sample on the main thread.
///
/// The `Monitor` (and the IOKit clients it owns) lives for the whole app session:
/// releasing the HID event-system client while its services are in use corrupts
/// IOKit's internal locks.
final class SensorStore: ObservableObject {
  static let historyLimit = 300
  /// While no window shows the readings, sampling slows to this (or the chosen
  /// interval, if that's slower) and skips the dashboard-only counters. The menu bar
  /// readout, the widget and fan control keep updating.
  static let backgroundIntervalMs = 3000

  @Published private(set) var info: StaticInfo?
  // Not @Published: `receive` announces both in a single change per sample, so every
  // observing view redraws once per tick instead of twice.
  private(set) var sample: Sample?
  private(set) var history: [HistoryPoint] = []

  /// Main-thread callbacks for the fan controller and anything else that follows samples.
  var onSample: ((Sample) -> Void)?
  var onInfo: ((StaticInfo) -> Void)?
  /// Asked on the main thread before each sample is announced: is any window that
  /// shows readings on screen? Views in closed, hidden or covered windows are left
  /// alone instead of being redrawn every second.
  var shouldUpdateViews: () -> Bool = { true }

  var isLive: Bool { sample != nil }

  private let queue = DispatchQueue(label: "app.checkurthermals.sensors", qos: .utility)
  // Owned by `queue`.
  private var monitor: Monitor?
  private var timer: DispatchSourceTimer?
  private var chosenIntervalMs = 1000
  private var foreground = true
  private var started = false

  func start(intervalMs: Int) {
    queue.async { [weak self] in
      guard let self else { return }
      if self.monitor == nil {
        let monitor = Monitor()
        self.monitor = monitor
        let info = monitor.staticInfo()
        DispatchQueue.main.async {
          self.info = info
          self.onInfo?(info)
        }
      }
      self.chosenIntervalMs = intervalMs
      self.started = true
      // Counters need a short warm-up before the first delta is meaningful.
      self.schedule(firstDelay: 0.35)
    }
  }

  func setInterval(_ intervalMs: Int) {
    queue.async { [weak self] in
      guard let self else { return }
      self.chosenIntervalMs = intervalMs
      if self.started { self.schedule(firstDelay: nil) }
    }
  }

  /// Full-speed sampling while a window or the menu bar panel shows the readings;
  /// the slower, lighter background rate otherwise.
  func setForeground(_ value: Bool) {
    queue.async { [weak self] in
      guard let self, self.foreground != value else { return }
      self.foreground = value
      // Coming forward, take a fresh reading almost at once rather than waiting out
      // the slow interval.
      if self.started { self.schedule(firstDelay: value ? 0.15 : nil) }
    }
  }

  /// Redraws the views with the latest reading, e.g. when a window comes back on screen.
  func refreshViews() {
    objectWillChange.send()
  }

  func stop() {
    queue.sync {
      timer?.cancel()
      timer = nil
    }
  }

  private func schedule(firstDelay: Double?) {
    timer?.cancel()
    let chosen = max(250, min(10_000, chosenIntervalMs))
    let milliseconds = foreground ? chosen : max(chosen, Self.backgroundIntervalMs)
    let interval = Double(milliseconds) / 1000
    let source = DispatchSource.makeTimerSource(queue: queue)
    source.schedule(
      deadline: .now() + min(interval, firstDelay ?? interval),
      repeating: interval,
      // A tenth of the interval of leeway lets macOS fold these wake-ups into
      // others it's already doing.
      leeway: .milliseconds(max(50, milliseconds / 10))
    )
    source.setEventHandler { [weak self] in self?.tick() }
    source.resume()
    timer = source
  }

  private func tick() {
    guard let monitor else { return }
    let sample = monitor.sample(detail: foreground ? .full : .light)
    DispatchQueue.main.async { [weak self] in self?.receive(sample) }
  }

  private func receive(_ sample: Sample) {
    if shouldUpdateViews() {
      objectWillChange.send()
    }
    self.sample = sample
    history.append(HistoryPoint(sample))
    if history.count > Self.historyLimit {
      history.removeFirst(history.count - Self.historyLimit)
    }
    onSample?(sample)
  }
}
