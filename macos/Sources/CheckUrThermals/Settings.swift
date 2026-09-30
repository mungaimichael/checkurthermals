import Foundation
import SwiftUI

// MARK: - Preference types

enum TemperatureUnit: String, Codable, CaseIterable {
  case celsius = "C"
  case fahrenheit = "F"

  /// Converts a Celsius reading to this unit.
  func convert(_ celsius: Double) -> Double {
    self == .fahrenheit ? celsius * 1.8 + 32 : celsius
  }

  var label: String { self == .fahrenheit ? "Fahrenheit" : "Celsius" }
  var symbol: String { self == .fahrenheit ? "°F" : "°C" }
}

enum Appearance: String, Codable, CaseIterable {
  case system, light, dark

  var label: String {
    switch self {
    case .system: return "System"
    case .light: return "Light"
    case .dark: return "Dark"
    }
  }
}

enum MenuBarMetric: String, Codable, CaseIterable {
  case cpuTemp, maxTemp, cpuUsage, cpuPower, packagePower, fanRpm, memory, none

  var label: String {
    switch self {
    case .cpuTemp: return "CPU temperature"
    case .maxTemp: return "Hottest sensor"
    case .cpuUsage: return "CPU load"
    case .cpuPower: return "CPU power"
    case .packagePower: return "Package power"
    case .fanRpm: return "Fan speed"
    case .memory: return "Memory used"
    case .none: return "Icon only"
    }
  }
}

enum FanMode: String, Codable, CaseIterable {
  case auto, manual, curve

  var label: String {
    switch self {
    case .auto: return "Automatic"
    case .manual: return "Manual"
    case .curve: return "Curve"
    }
  }
}

/// One point of the fan curve: at `temp` °C, run at `percent` of each fan's min–max range.
struct FanCurvePoint: Codable, Hashable {
  var temp: Double
  var percent: Double
}

// MARK: - Fan curve rules

struct FanCurvePreset: Identifiable {
  let name: String
  let curve: [FanCurvePoint]
  var id: String { name }
}

enum FanCurve {
  static let pointCount = 5
  static let minTemp: Double = 30
  static let maxTemp: Double = 100
  static let minGap: Double = 2
  /// At or above this temperature the curve is ignored and fans run flat out.
  static let safetyTemp: Double = 95

  static let balanced: [FanCurvePoint] = [
    FanCurvePoint(temp: 40, percent: 0),
    FanCurvePoint(temp: 55, percent: 20),
    FanCurvePoint(temp: 70, percent: 45),
    FanCurvePoint(temp: 80, percent: 70),
    FanCurvePoint(temp: 90, percent: 100),
  ]

  static let presets: [FanCurvePreset] = [
    FanCurvePreset(
      name: "Quiet",
      curve: [
        FanCurvePoint(temp: 45, percent: 0),
        FanCurvePoint(temp: 62, percent: 10),
        FanCurvePoint(temp: 75, percent: 35),
        FanCurvePoint(temp: 85, percent: 65),
        FanCurvePoint(temp: 94, percent: 100),
      ]),
    FanCurvePreset(name: "Balanced", curve: balanced),
    FanCurvePreset(
      name: "Cool",
      curve: [
        FanCurvePoint(temp: 35, percent: 10),
        FanCurvePoint(temp: 50, percent: 35),
        FanCurvePoint(temp: 60, percent: 60),
        FanCurvePoint(temp: 70, percent: 85),
        FanCurvePoint(temp: 80, percent: 100),
      ]),
  ]

  /// Sorted, spaced, never-decreasing curve, or nil if the input can't be one.
  static func coerce(_ raw: [FanCurvePoint]) -> [FanCurvePoint]? {
    guard raw.count == pointCount else { return nil }
    guard raw.allSatisfy({ $0.temp.isFinite && $0.percent.isFinite }) else { return nil }

    var points = raw.map {
      FanCurvePoint(
        temp: clamp($0.temp.rounded(), minTemp, maxTemp),
        percent: clamp($0.percent.rounded(), 0, 100)
      )
    }
    points.sort { $0.temp < $1.temp }
    for index in 1..<points.count {
      points[index].temp = max(points[index].temp, points[index - 1].temp + minGap)
      points[index].percent = max(points[index].percent, points[index - 1].percent)
    }
    guard let last = points.last, last.temp <= maxTemp else { return nil }
    return points
  }

  /// Linear interpolation along the curve, flat beyond its ends.
  static func percent(_ curve: [FanCurvePoint], at temp: Double) -> Double {
    guard let first = curve.first, let last = curve.last else { return 100 }
    if temp <= first.temp { return first.percent }
    for index in 1..<curve.count {
      let previous = curve[index - 1]
      let next = curve[index]
      if temp <= next.temp {
        let width = next.temp - previous.temp
        let share = (temp - previous.temp) / (width == 0 ? 1 : width)
        return previous.percent + share * (next.percent - previous.percent)
      }
    }
    return last.percent
  }

  /// Moves one point while keeping temperatures ordered and speeds non-decreasing.
  static func move(
    _ curve: [FanCurvePoint], index: Int, temp: Double, percent: Double
  ) -> [FanCurvePoint] {
    guard curve.indices.contains(index) else { return curve }
    let previous = index > 0 ? curve[index - 1] : nil
    let next = index + 1 < curve.count ? curve[index + 1] : nil
    let low = previous.map { $0.temp + minGap } ?? minTemp
    let high = next.map { $0.temp - minGap } ?? maxTemp

    var result = curve
    result[index] = FanCurvePoint(
      temp: clamp(temp.rounded(), low, high),
      percent: clamp(percent.rounded(), previous?.percent ?? 0, next?.percent ?? 100)
    )
    return result
  }
}

func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double {
  min(high, max(low, value))
}

// MARK: - Settings

struct AppSettings: Codable, Equatable {
  static let allowedIntervals = [500, 1000, 2000, 3000, 5000]

  var intervalMs: Int = 1000
  var temperatureUnit: TemperatureUnit = .celsius
  var appearance: Appearance = .light
  var menuBarMetric: MenuBarMetric = .cpuTemp
  var showMenuBarIcon: Bool = true
  var fanMode: FanMode = .auto
  var fanManualPercent: Double = 50
  var fanCurve: [FanCurvePoint] = FanCurve.balanced
  /// Set once the first-run welcome and permission screens are dismissed.
  var onboardingComplete: Bool = false

  enum CodingKeys: String, CodingKey {
    case intervalMs, temperatureUnit, appearance, menuBarMetric, showMenuBarIcon
    case fanMode, fanManualPercent, fanCurve, onboardingComplete
  }

  init() {}

  /// Lenient decoding: anything missing or invalid falls back to its default.
  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    func value<T: Decodable>(_ type: T.Type, _ key: CodingKeys) -> T? {
      (try? container.decodeIfPresent(type, forKey: key)) ?? nil
    }

    if let interval = value(Int.self, .intervalMs) { intervalMs = interval }
    if let unit = value(TemperatureUnit.self, .temperatureUnit) { temperatureUnit = unit }
    if let appearance = value(Appearance.self, .appearance) { self.appearance = appearance }
    if let metric = value(MenuBarMetric.self, .menuBarMetric) { menuBarMetric = metric }
    if let show = value(Bool.self, .showMenuBarIcon) { showMenuBarIcon = show }
    if let mode = value(FanMode.self, .fanMode) { fanMode = mode }
    if let percent = value(Double.self, .fanManualPercent) { fanManualPercent = percent }
    if let curve = value([FanCurvePoint].self, .fanCurve) { fanCurve = curve }
    if let done = value(Bool.self, .onboardingComplete) { onboardingComplete = done }
    self = validated()
  }

  func validated() -> AppSettings {
    var next = self
    if !Self.allowedIntervals.contains(next.intervalMs) { next.intervalMs = 1000 }
    next.fanManualPercent =
      next.fanManualPercent.isFinite ? clamp(next.fanManualPercent.rounded(), 0, 100) : 50
    next.fanCurve = FanCurve.coerce(next.fanCurve) ?? FanCurve.balanced
    return next
  }
}

/// Persisted preferences, shared by the dashboard, the menu bar panel and Settings.
final class SettingsStore: ObservableObject {
  @Published private(set) var settings: AppSettings

  /// Called on the main thread after every change with (previous, current).
  var onChange: ((AppSettings, AppSettings) -> Void)?

  private let defaults: UserDefaults
  private static let key = "settings.v1"

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    if let data = defaults.data(forKey: Self.key),
      let saved = try? JSONDecoder().decode(AppSettings.self, from: data)
    {
      settings = saved
    } else {
      settings = AppSettings()
    }
  }

  func update(_ change: (inout AppSettings) -> Void) {
    var next = settings
    change(&next)
    next = next.validated()
    guard next != settings else { return }

    let previous = settings
    settings = next
    if let data = try? JSONEncoder().encode(next) {
      defaults.set(data, forKey: Self.key)
    }
    onChange?(previous, next)
  }

  /// A two-way binding to one setting, for pickers and toggles.
  func binding<Value>(_ keyPath: WritableKeyPath<AppSettings, Value>) -> Binding<Value> {
    Binding(
      get: { self.settings[keyPath: keyPath] },
      set: { newValue in self.update { $0[keyPath: keyPath] = newValue } }
    )
  }
}
