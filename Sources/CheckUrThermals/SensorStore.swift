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

  @Published private(set) var info: StaticInfo?
  // Not @Published: `receive` announces both in a single change per sample, so every
  // observing view redraws once per tick instead of twice.
  private(set) var sample: Sample?
  private(set) var history: [HistoryPoint] = []

  /// Main-thread callbacks for the fan controller and anything else that follows samples.
  var onSample: ((Sample) -> Void)?
  var onInfo: ((StaticInfo) -> Void)?

  var isLive: Bool { sample != nil }

  private let queue = DispatchQueue(label: "app.checkurthermals.sensors", qos: .utility)
  // Owned by `queue`.
  private var monitor: Monitor?
  private var timer: DispatchSourceTimer?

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
      // Counters need a short warm-up before the first delta is meaningful.
      self.schedule(intervalMs: intervalMs, firstDelay: 0.35)
    }
  }

  func setInterval(_ intervalMs: Int) {
    queue.async { [weak self] in
      self?.schedule(intervalMs: intervalMs, firstDelay: nil)
    }
  }

  func stop() {
    queue.sync {
      timer?.cancel()
      timer = nil
    }
  }

  private func schedule(intervalMs: Int, firstDelay: Double?) {
    timer?.cancel()
    let interval = Double(max(250, min(10_000, intervalMs))) / 1000
    let source = DispatchSource.makeTimerSource(queue: queue)
    source.schedule(
      deadline: .now() + min(interval, firstDelay ?? interval),
      repeating: interval,
      leeway: .milliseconds(50)
    )
    source.setEventHandler { [weak self] in self?.tick() }
    source.resume()
    timer = source
  }

  private func tick() {
    guard let monitor else { return }
    let sample = monitor.sample()
    DispatchQueue.main.async { [weak self] in self?.receive(sample) }
  }

  private func receive(_ sample: Sample) {
    objectWillChange.send()
    self.sample = sample
    history.append(HistoryPoint(sample))
    if history.count > Self.historyLimit {
      history.removeFirst(history.count - Self.historyLimit)
    }
    onSample?(sample)
  }
}
