import Foundation

/// The readings the desktop widget shows, handed over by the app.
///
/// The widget runs in a sandbox and can't read the sensors itself, so the app
/// writes this small JSON file every few seconds and the widget reads it whenever
/// WidgetKit asks for a new timeline. Temperatures are always in Celsius;
/// `fahrenheit` says how the user wants them shown.
public struct WidgetSnapshot: Codable, Equatable {
  public var date: Date
  public var chip: String
  public var cpuTemp: Double?
  public var gpuTemp: Double?
  public var cpuUsage: Double?
  public var gpuUsage: Double?
  /// Package (CPU + GPU + ANE + DRAM) power, in watts.
  public var packageWatts: Double?
  /// The fastest fan; nil on Macs without fans.
  public var fanRpm: Double?
  public var fanMaxRpm: Double?
  /// OSThermalPressureLevel: nominal, moderate, heavy, trapping, sleeping or unknown.
  public var pressure: String
  public var fahrenheit: Bool
  /// The app's Appearance setting: "light" or "dark", or nil to follow macOS.
  /// Optional so snapshots written by older builds still read.
  public var appearance: String?

  public init(
    date: Date, chip: String, cpuTemp: Double?, gpuTemp: Double?, cpuUsage: Double?,
    gpuUsage: Double?, packageWatts: Double?, fanRpm: Double?, fanMaxRpm: Double?,
    pressure: String, fahrenheit: Bool, appearance: String? = nil
  ) {
    self.date = date
    self.chip = chip
    self.cpuTemp = cpuTemp
    self.gpuTemp = gpuTemp
    self.cpuUsage = cpuUsage
    self.gpuUsage = gpuUsage
    self.packageWatts = packageWatts
    self.fanRpm = fanRpm
    self.fanMaxRpm = fanMaxRpm
    self.pressure = pressure
    self.fahrenheit = fahrenheit
    self.appearance = appearance
  }

  /// What a sensible widget looks like before the app has ever run.
  public static let preview = WidgetSnapshot(
    date: Date(), chip: "Apple M1 Max", cpuTemp: 54, gpuTemp: 47, cpuUsage: 18, gpuUsage: 6,
    packageWatts: 6.4, fanRpm: 1_850, fanMaxRpm: 5_800, pressure: "nominal", fahrenheit: false)
}

/// Where the snapshot lives: `~/Library/Application Support/CheckUrThermals/`.
///
/// The widget's sandbox has a read-only exception for exactly this folder (see
/// Resources/Widget/Widget.entitlements). Inside the sandbox `NSHomeDirectory()`
/// points at the widget's container, so the real home folder comes from the user
/// database instead.
public enum WidgetStore {
  public static let kind = "app.checkurthermals.widget.thermals"

  public static var directory: URL {
    URL(fileURLWithPath: realHomeDirectory, isDirectory: true)
      .appendingPathComponent("Library/Application Support/CheckUrThermals", isDirectory: true)
  }

  public static var fileURL: URL {
    directory.appendingPathComponent("widget-snapshot.json")
  }

  public static func read() -> WidgetSnapshot? {
    guard let data = try? Data(contentsOf: fileURL) else { return nil }
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .secondsSince1970
    return try? decoder.decode(WidgetSnapshot.self, from: data)
  }

  /// Writes atomically, so the widget never reads a half-written file.
  public static func write(_ snapshot: WidgetSnapshot) throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .secondsSince1970
    try encoder.encode(snapshot).write(to: fileURL, options: .atomic)
  }

  private static var realHomeDirectory: String {
    if let entry = getpwuid(getuid()), let home = entry.pointee.pw_dir {
      return String(cString: home)
    }
    return NSHomeDirectory()
  }
}
