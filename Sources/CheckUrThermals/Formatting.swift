import Foundation
import ThermalSensors

// MARK: - Numbers

enum Format {
  static func fixed(_ value: Double, _ digits: Int) -> String {
    String(format: "%.\(max(0, digits))f", value)
  }

  static func temperature(_ celsius: Double?, _ unit: TemperatureUnit, digits: Int = 0) -> String {
    guard let celsius else { return "--" }
    return "\(fixed(unit.convert(celsius), digits))°"
  }

  static func watts(_ watts: Double?, digits: Int = 2) -> String {
    guard let watts else { return "--" }
    return fixed(watts, digits)
  }

  static func percent(_ value: Double?, digits: Int = 0) -> String {
    guard let value else { return "--" }
    return fixed(value, digits)
  }

  static func bytes(_ bytes: Double) -> String {
    guard bytes.isFinite, bytes > 0 else { return "0 B" }
    let units = ["B", "KB", "MB", "GB", "TB"]
    let exponent = max(0, min(Int(floor(log(bytes) / log(1024))), units.count - 1))
    let value = bytes / pow(1024, Double(exponent))
    return "\(fixed(value, value >= 100 || exponent == 0 ? 0 : 1)) \(units[exponent])"
  }

  static func rate(_ bytesPerSecond: Double) -> String {
    "\(bytes(bytesPerSecond))/s"
  }

  static func frequency(_ mhz: Double?) -> String {
    guard let mhz else { return "--" }
    return mhz >= 1000 ? "\(fixed(mhz / 1000, 2)) GHz" : "\(Int(mhz.rounded())) MHz"
  }

  private static let groupedInteger: NumberFormatter = {
    let formatter = NumberFormatter()
    formatter.numberStyle = .decimal
    formatter.maximumFractionDigits = 0
    return formatter
  }()

  static func rpm(_ rpm: Double) -> String {
    let rounded = rpm.rounded()
    let text = groupedInteger.string(from: NSNumber(value: rounded)) ?? "\(Int(rounded))"
    return "\(text) rpm"
  }

  static func uptime(_ seconds: Double) -> String {
    let total = Int(max(0, seconds))
    let days = total / 86_400
    let hours = (total % 86_400) / 3600
    let minutes = (total % 3600) / 60
    if days > 0 { return "\(days)d \(hours)h \(minutes)m" }
    if hours > 0 { return "\(hours)h \(minutes)m" }
    return "\(minutes)m"
  }

  static func wholeNumber(_ value: Double) -> String {
    "\(Int(value.rounded()))"
  }

  static func powerNumeral(_ watts: Double) -> String {
    watts < 10 ? fixed(watts, 1) : "\(Int(watts.rounded()))"
  }
}

func hardwareLine(_ info: StaticInfo?) -> String {
  guard let info else { return "Reading hardware…" }
  let cores = "\(info.performanceCores)P + \(info.efficiencyCores)E CPU"
  let gpu = info.gpuCores.map { " · \($0)-core GPU" } ?? ""
  return "\(cores)\(gpu) · \(Format.bytes(info.memoryBytes)) memory"
}

// MARK: - Scales and ranges

/// Dial span for temperatures, in °C.
enum TemperatureScale {
  static let min: Double = 20
  static let max: Double = 105
}

/// Rounds a dial maximum up to a readable scale value.
func niceCeiling(_ value: Double) -> Double {
  let steps: [Double] = [10, 15, 20, 30, 40, 60, 80, 100, 120, 160, 200, 300]
  return steps.first { $0 >= value } ?? (value / 100).rounded(.up) * 100
}

struct ValueRange: Equatable {
  let low: Double
  let high: Double
}

func valueRange(_ values: [Double?]) -> ValueRange? {
  let numbers = values.compactMap { $0 }.filter { $0.isFinite }
  guard let low = numbers.min(), let high = numbers.max() else { return nil }
  return ValueRange(low: low, high: high)
}

/// Span of the in-memory history, in whole minutes.
func historyMinutes(_ history: [HistoryPoint]) -> Int {
  guard history.count >= 2, let first = history.first, let last = history.last else { return 0 }
  return max(1, Int(((last.time - first.time) / 60_000).rounded()))
}

// MARK: - Throttling

enum BadgeTone {
  case secondary, green, yellow, orange, red
}

struct PressureInfo {
  let label: String
  let tone: BadgeTone
  let summary: String
}

func pressureInfo(_ level: String?) -> PressureInfo {
  switch level ?? "unknown" {
  case "nominal":
    return PressureInfo(
      label: "Nominal", tone: .green,
      summary: "Running at full performance. macOS isn't limiting the chip for heat.")
  case "moderate":
    return PressureInfo(
      label: "Moderate", tone: .yellow,
      summary: "macOS has started trimming performance to keep temperatures in check.")
  case "heavy":
    return PressureInfo(
      label: "Heavy", tone: .orange,
      summary: "Performance is being reduced noticeably so the chip can cool down.")
  case "trapping":
    return PressureInfo(
      label: "Trapping", tone: .red, summary: "Severe thermal limiting is in effect.")
  case "sleeping":
    return PressureInfo(
      label: "Sleeping", tone: .red,
      summary: "The system is at its thermal limit and may sleep to protect itself.")
  default:
    return PressureInfo(
      label: "Unknown", tone: .secondary,
      summary: "The thermal pressure level isn't available right now.")
  }
}

func thermalStateLabel(_ state: String?) -> String {
  switch state {
  case nil: return "--"
  case "nominal": return "Nominal"
  case "fair": return "Fair"
  case "serious": return "Serious"
  case "critical": return "Critical"
  default: return "Unknown"
  }
}

func clusterLabel(_ cluster: ClusterReading) -> String {
  switch cluster.name {
  case "ecpu": return "E-cores"
  case "pcpu": return "P-cores"
  default: return cluster.label
  }
}

struct ClockHeadroom: Identifiable {
  let label: String
  let freqMHz: Double?
  let maxFreqMHz: Double?
  let ratio: Double?
  let limited: Bool

  var id: String { label }

  /// Low clocks at light load are ordinary power saving, so a cluster only counts as
  /// limited when it is busy yet well below peak. E-cores are never flagged: macOS
  /// deliberately parks them at lower frequencies.
  init(
    label: String, freqMHz: Double?, maxFreqMHz: Double?, activeRatio: Double,
    canBeLimited: Bool
  ) {
    self.label = label
    self.freqMHz = freqMHz
    self.maxFreqMHz = maxFreqMHz
    var share: Double?
    if let freqMHz, let maxFreqMHz, maxFreqMHz > 0 {
      share = min(1, freqMHz / maxFreqMHz)
    }
    self.ratio = share
    self.limited = canBeLimited && activeRatio >= 0.7 && (share ?? 1) < 0.75
  }
}

// MARK: - Sensors

func sensorGroupLabel(_ group: String) -> String {
  let labels: [String: String] = [
    "pcpu": "P-cores", "ecpu": "E-cores", "cpuDie": "CPU die", "gpu": "GPU", "soc": "SoC",
    "ane": "Neural", "ssd": "Storage", "battery": "Battery", "wifi": "Wi-Fi",
    "display": "Display", "pmu": "PMU", "cal": "Calibration", "other": "Other",
  ]
  return labels[group] ?? group
}

struct AggregatedSensor: Identifiable {
  let name: String
  let group: String
  let value: Double
  var id: String { name }
}

/// Several probes share a name; show one averaged row per name, hottest first.
func aggregateSensors(_ sensors: [SensorReading]) -> [AggregatedSensor] {
  var order: [String] = []
  var groups: [String: String] = [:]
  var totals: [String: (sum: Double, count: Int)] = [:]
  for sensor in sensors {
    if totals[sensor.name] == nil {
      order.append(sensor.name)
      groups[sensor.name] = sensor.group
      totals[sensor.name] = (0, 0)
    }
    totals[sensor.name]!.sum += sensor.value
    totals[sensor.name]!.count += 1
  }
  return order.compactMap { name in
    guard let total = totals[name], total.count > 0 else { return nil }
    return AggregatedSensor(
      name: name, group: groups[name] ?? "other", value: total.sum / Double(total.count))
  }
  .sorted { $0.value > $1.value }
}

// MARK: - Menu bar

func menuBarReadout(_ sample: Sample?, _ settings: AppSettings) -> String {
  guard let sample else { return settings.menuBarMetric == .none ? "" : "--" }
  let unit = settings.temperatureUnit

  switch settings.menuBarMetric {
  case .cpuTemp:
    guard let value = sample.temps["cpu"] else { return "--" }
    return "\(Int(unit.convert(value).rounded()))\(unit.symbol)"
  case .maxTemp:
    guard let value = sample.temps["max"] else { return "--" }
    return "\(Int(unit.convert(value).rounded()))\(unit.symbol)"
  case .cpuUsage:
    return "\(Int(sample.cpu.usage.rounded()))%"
  case .cpuPower:
    return sample.power.cpu.map { "\(Format.fixed($0, 1))W" } ?? "--"
  case .packagePower:
    return sample.power.package.map { "\(Format.fixed($0, 1))W" } ?? "--"
  case .fanRpm:
    guard let rpm = sample.fans.map(\.rpm).max() else { return "--" }
    return rpm < 1 ? "Fans off" : Format.rpm(rpm)
  case .memory:
    guard sample.memory.total > 0 else { return "--" }
    return "\(Int((sample.memory.used / sample.memory.total * 100).rounded()))%"
  case .none:
    return ""
  }
}
