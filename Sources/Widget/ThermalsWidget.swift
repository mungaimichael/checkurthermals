import SwiftUI
import WidgetKit
import WidgetShared

// The desktop / Notification Center widget. It runs as a sandboxed extension, so
// it never touches the sensors: the app writes a snapshot (WidgetSnapshot) and
// the widget draws whatever the latest one says.

@main
struct CheckUrThermalsWidgets: WidgetBundle {
  var body: some Widget {
    ThermalsWidget()
  }
}

struct ThermalsWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: WidgetStore.kind, provider: SnapshotProvider()) { entry in
      ThermalsWidgetView(entry: entry)
    }
    .configurationDisplayName("Thermals")
    .description("CPU and GPU temperature, fans and thermal pressure.")
    .supportedFamilies([.systemSmall, .systemMedium])
  }
}

// MARK: - Timeline

struct SnapshotEntry: TimelineEntry {
  let date: Date
  let snapshot: WidgetSnapshot?
}

struct SnapshotProvider: TimelineProvider {
  func placeholder(in context: Context) -> SnapshotEntry {
    SnapshotEntry(date: Date(), snapshot: .preview)
  }

  func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
    // The widget gallery shows sample readings until the app has written real ones.
    let snapshot = WidgetStore.read() ?? (context.isPreview ? .preview : nil)
    completion(SnapshotEntry(date: Date(), snapshot: snapshot))
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
    let now = Date()
    let entry = SnapshotEntry(date: now, snapshot: WidgetStore.read())
    // The app asks for a redraw when the readings change noticeably; this is only
    // the fallback, so a widget whose app has quit still notices it's out of date.
    completion(Timeline(entries: [entry], policy: .after(now.addingTimeInterval(15 * 60))))
  }
}

// MARK: - Views

struct ThermalsWidgetView: View {
  let entry: SnapshotEntry
  @Environment(\.widgetFamily) private var family
  @Environment(\.widgetRenderingMode) private var renderingMode
  @Environment(\.colorScheme) private var systemScheme

  var body: some View {
    // In full colour the widget takes the app's Light or Dark choice. When macOS
    // dims desktop widgets (vibrant) or tints them (accented), it draws the
    // background itself to match the desktop, so the widget follows the system there.
    let scheme =
      renderingMode == .fullColor
      ? Thermals.colorScheme(entry.snapshot?.appearance) ?? systemScheme
      : systemScheme

    Group {
      if let snapshot = entry.snapshot {
        if family == .systemMedium {
          MediumThermals(snapshot: snapshot, now: entry.date)
        } else {
          SmallThermals(snapshot: snapshot, now: entry.date)
        }
      } else {
        NoReadings()
      }
    }
    .environment(\.colorScheme, scheme)
    // Passed explicitly: the container background sits outside the override above.
    .containerBackground(WidgetPalette.card(scheme), for: .widget)
  }
}

/// CPU dial with the GPU temperature and fans underneath.
private struct SmallThermals: View {
  let snapshot: WidgetSnapshot
  let now: Date

  var body: some View {
    let stale = Thermals.isStale(snapshot, at: now)

    VStack(spacing: 8) {
      TemperatureRing(
        label: "CPU", celsius: snapshot.cpuTemp, fahrenheit: snapshot.fahrenheit,
        lineWidth: 8, numeralSize: 34)
      .opacity(stale ? 0.45 : 1)

      HStack(spacing: 5) {
        if stale {
          AsOf(date: snapshot.date)
          Spacer(minLength: 0)
        } else {
          PressureDot(level: snapshot.pressure)
          Text("GPU \(Thermals.degrees(snapshot.gpuTemp, fahrenheit: snapshot.fahrenheit))")
          Spacer(minLength: 4)
          Text(Thermals.fans(snapshot))
        }
      }
      .font(.system(size: 11))
      .foregroundStyle(.secondary)
      .monospacedDigit()
      .lineLimit(1)
      .minimumScaleFactor(0.8)
    }
  }
}

/// CPU and GPU dials beside power, fans and thermal pressure.
private struct MediumThermals: View {
  let snapshot: WidgetSnapshot
  let now: Date

  var body: some View {
    let stale = Thermals.isStale(snapshot, at: now)
    let pressure = Thermals.pressure(snapshot.pressure)

    HStack(spacing: 14) {
      HStack(spacing: 10) {
        TemperatureRing(label: "CPU", celsius: snapshot.cpuTemp, fahrenheit: snapshot.fahrenheit)
        TemperatureRing(label: "GPU", celsius: snapshot.gpuTemp, fahrenheit: snapshot.fahrenheit)
      }
      .opacity(stale ? 0.45 : 1)

      VStack(alignment: .leading, spacing: 7) {
        Reading(label: "Power", value: Thermals.watts(snapshot.packageWatts))
        Reading(label: "Fans", value: Thermals.fans(snapshot))
        HStack(spacing: 5) {
          PressureDot(level: snapshot.pressure)
          Text(pressure.label)
            .font(.system(size: 12, weight: .medium))
        }
        Spacer(minLength: 0)
        AsOf(date: snapshot.date)
          .font(.system(size: 10))
          .foregroundStyle(stale ? HierarchicalShapeStyle.secondary : HierarchicalShapeStyle.tertiary)
      }
      // A fixed column, so the two dials take whatever width is left and stay round.
      .frame(width: 96, alignment: .leading)
    }
  }
}

private struct NoReadings: View {
  var body: some View {
    VStack(spacing: 6) {
      Image(systemName: "thermometer.medium")
        .font(.system(size: 22))
        .foregroundStyle(.secondary)
      Text("Open CheckUrThermals to see live readings")
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
    }
  }
}

/// A thermostat-style ring like the app's dials: a 270° track open at the bottom,
/// a cool-to-hot arc up to the reading, the number in the middle and the label in
/// the gap.
private struct TemperatureRing: View {
  let label: String
  let celsius: Double?
  let fahrenheit: Bool
  var lineWidth: CGFloat = 7
  var numeralSize: CGFloat = 26
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    let text = Thermals.degrees(celsius, fahrenheit: fahrenheit)

    ZStack {
      RingGauge(fraction: celsius.map(Thermals.fraction), lineWidth: lineWidth)

      Text(text)
        .font(.system(size: numeralSize, weight: .light))
        .monospacedDigit()
        .foregroundStyle(Thermals.isHot(celsius) ? WidgetPalette.hot(scheme) : Color.primary)
        .contentTransition(.numericText(value: celsius ?? 0))
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .padding(.horizontal, lineWidth * 1.8)

      VStack {
        Spacer(minLength: 0)
        Text(label)
          .font(.system(size: 10, weight: .semibold))
          .foregroundStyle(.secondary)
      }
    }
    .aspectRatio(1, contentMode: .fit)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("\(label) \(text)")
  }
}

private struct RingGauge: View {
  /// 0...1 along the scale, or nil while there's no reading.
  let fraction: Double?
  let lineWidth: CGFloat
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    let style = StrokeStyle(lineWidth: lineWidth, lineCap: .round)
    ZStack {
      Circle()
        .trim(from: 0, to: 0.75)
        .stroke(Color.primary.opacity(0.1), style: style)
      if let fraction {
        Circle()
          .trim(from: 0, to: 0.75 * max(0.015, fraction))
          .stroke(gradient, style: style)
          .widgetAccentable()
      }
    }
    // Trim runs clockwise from 3 o'clock; turn it so the gap sits at the bottom.
    .rotationEffect(.degrees(135))
    .padding(lineWidth / 2)
  }

  /// Starts a little before 0° so the round cap at the start stays blue.
  private var gradient: AngularGradient {
    AngularGradient(
      colors: [WidgetPalette.cool(scheme), WidgetPalette.mid(scheme), WidgetPalette.hot(scheme)],
      center: .center, startAngle: .degrees(-15), endAngle: .degrees(270))
  }
}

private struct Reading: View {
  let label: String
  let value: String

  var body: some View {
    VStack(alignment: .leading, spacing: 1) {
      Text(label)
        .font(.system(size: 10, weight: .medium))
        .foregroundStyle(.secondary)
      Text(value)
        .font(.system(size: 13, weight: .semibold))
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
  }
}

private struct PressureDot: View {
  let level: String

  var body: some View {
    Circle()
      .fill(Thermals.pressure(level).color)
      .frame(width: 7, height: 7)
      .accessibilityLabel("Thermal pressure \(Thermals.pressure(level).label)")
  }
}

private struct AsOf: View {
  let date: Date

  var body: some View {
    (Text("As of ") + Text(date, style: .time))
  }
}

// MARK: - Formatting and colours

enum Thermals {
  /// The app's dial scale (TemperatureScale), in °C.
  static let minCelsius = 20.0
  static let maxCelsius = 105.0

  static func fraction(_ celsius: Double) -> Double {
    min(1, max(0, (celsius - minCelsius) / (maxCelsius - minCelsius)))
  }

  /// Top fifth of the scale, where the app's dials glow.
  static func isHot(_ celsius: Double?) -> Bool {
    (celsius.map(fraction) ?? 0) >= 0.8
  }

  static func degrees(_ celsius: Double?, fahrenheit: Bool) -> String {
    guard let celsius else { return "--" }
    let value = fahrenheit ? celsius * 1.8 + 32 : celsius
    return "\(Int(value.rounded()))°"
  }

  static func fans(_ snapshot: WidgetSnapshot) -> String {
    guard let rpm = snapshot.fanRpm else { return "No fans" }
    if rpm < 1 { return "Fans off" }
    return "\(Int(rpm.rounded()).formatted()) rpm"
  }

  static func watts(_ watts: Double?) -> String {
    guard let watts else { return "--" }
    return String(format: "%.1f W", watts)
  }

  static func pressure(_ level: String) -> (label: String, color: Color) {
    switch level {
    case "nominal": return ("Nominal", Color.green)
    case "moderate": return ("Moderate", Color.yellow)
    case "heavy": return ("Heavy", Color.orange)
    case "trapping": return ("Trapping", Color.red)
    case "sleeping": return ("Sleeping", Color.red)
    default: return ("Unknown", Color.secondary)
    }
  }

  /// The app's Appearance setting, as the snapshot carries it.
  static func colorScheme(_ appearance: String?) -> ColorScheme? {
    switch appearance {
    case "light": return .light
    case "dark": return .dark
    default: return nil
    }
  }

  /// The app writes every few seconds while it runs, so anything older than ten
  /// minutes means it has quit.
  static func isStale(_ snapshot: WidgetSnapshot, at date: Date) -> Bool {
    date.timeIntervalSince(snapshot.date) > 10 * 60
  }
}

/// The app's dial colours (Palette.dialCool / dialMid / dialHot in Theme.swift),
/// picked for the scheme the widget is drawn in, so they follow the app's Light /
/// Dark choice too instead of depending on how a dynamic NSColor resolves inside
/// a widget.
enum WidgetPalette {
  static func cool(_ scheme: ColorScheme) -> Color { srgb(scheme == .dark ? 0x0A84FF : 0x007AFF) }
  static func mid(_ scheme: ColorScheme) -> Color { srgb(scheme == .dark ? 0xA57AD6 : 0x9061C2) }
  static func hot(_ scheme: ColorScheme) -> Color { srgb(scheme == .dark ? 0xFF5A4F : 0xF0443A) }

  /// The widget card: near-white, or charcoal in dark mode.
  static func card(_ scheme: ColorScheme) -> Color { srgb(scheme == .dark ? 0x1E1E21 : 0xFBFBFD) }

  private static func srgb(_ hex: UInt32) -> Color {
    Color(
      .sRGB,
      red: Double((hex >> 16) & 0xff) / 255,
      green: Double((hex >> 8) & 0xff) / 255,
      blue: Double(hex & 0xff) / 255)
  }
}
