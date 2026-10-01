import AppKit
import SwiftUI

extension NSColor {
  /// A colour that follows the window's light/dark appearance.
  static func dynamic(light: NSColor, dark: NSColor) -> NSColor {
    NSColor(name: nil) { appearance in
      appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
    }
  }

  convenience init(hex: UInt32, alpha: CGFloat = 1) {
    self.init(
      srgbRed: CGFloat((hex >> 16) & 0xff) / 255,
      green: CGFloat((hex >> 8) & 0xff) / 255,
      blue: CGFloat(hex & 0xff) / 255,
      alpha: alpha
    )
  }
}

enum Palette {
  // Surfaces
  static let windowBackground = Color(
    nsColor: .dynamic(light: .white, dark: NSColor(hex: 0x161616)))
  /// Card background ("well") for sections and dial cards.
  static let well = Color(
    nsColor: .dynamic(light: NSColor(hex: 0xF7F7F7), dark: NSColor(hex: 0x1C1C1C)))
  /// Inset areas inside a card (helper prompt, sparkline placeholder).
  static let wellInset = Color.primary.opacity(0.045)
  /// Track behind bars and meters.
  static let track = Color.primary.opacity(0.08)

  static let fg5 = Color.primary.opacity(0.05)
  static let fg10 = Color.primary.opacity(0.10)
  static let fg20 = Color.primary.opacity(0.20)
  static let fg40 = Color.primary.opacity(0.40)
  static let fg60 = Color.primary.opacity(0.60)

  // System accents used for data
  static let blue = Color(nsColor: .systemBlue)
  static let purple = Color(nsColor: .systemPurple)
  static let magenta = Color(nsColor: .systemPink)
  static let green = Color(nsColor: .systemGreen)
  static let yellow = Color(nsColor: .systemYellow)
  static let orange = Color(nsColor: .systemOrange)
  static let red = Color(nsColor: .systemRed)

  // Thermostat dial: cool → hot gradient, pale range band and white knob.
  static let dialCool = Color(nsColor: .systemBlue)
  static let dialMid = Color(
    nsColor: .dynamic(light: NSColor(hex: 0x9061C2), dark: NSColor(hex: 0xA57AD6)))
  static let dialHot = Color(
    nsColor: .dynamic(light: NSColor(hex: 0xF0443A), dark: NSColor(hex: 0xFF5A4F)))
  static let dialBand = Color(
    nsColor: .dynamic(
      light: NSColor(hex: 0xFBE29A), dark: NSColor(hex: 0xFBE29A, alpha: 0.28)))
  static let dialKnob = Color(
    nsColor: .dynamic(light: .white, dark: NSColor(hex: 0xECECF1)))
}

enum Tone {
  case blue, purple, magenta, green, yellow, orange, red

  var color: Color {
    switch self {
    case .blue: return Palette.blue
    case .purple: return Palette.purple
    case .magenta: return Palette.magenta
    case .green: return Palette.green
    case .yellow: return Palette.yellow
    case .orange: return Palette.orange
    case .red: return Palette.red
    }
  }

  static func load(_ percent: Double?) -> Tone {
    guard let percent else { return .blue }
    if percent >= 90 { return .red }
    if percent >= 70 { return .orange }
    return .blue
  }
}

/// Colour for a temperature reading in tables.
func temperatureColor(_ celsius: Double) -> Color {
  if celsius >= 95 { return Palette.red }
  if celsius >= 80 { return Palette.orange }
  return .primary
}

extension BadgeTone {
  var foreground: Color {
    switch self {
    case .secondary: return .secondary
    case .green: return Color(nsColor: .dynamic(light: NSColor(hex: 0x1E7B45), dark: NSColor(hex: 0x5FD38D)))
    case .yellow: return Color(nsColor: .dynamic(light: NSColor(hex: 0x8A6A00), dark: NSColor(hex: 0xF2CF4A)))
    case .orange: return Color(nsColor: .dynamic(light: NSColor(hex: 0xC2560C), dark: NSColor(hex: 0xFFA050)))
    case .red: return Color(nsColor: .dynamic(light: NSColor(hex: 0xC4281E), dark: NSColor(hex: 0xFF6B60)))
    }
  }

  var background: Color {
    switch self {
    case .secondary: return Color.primary.opacity(0.07)
    case .green: return Palette.green.opacity(0.14)
    case .yellow: return Palette.yellow.opacity(0.18)
    case .orange: return Palette.orange.opacity(0.14)
    case .red: return Palette.red.opacity(0.14)
    }
  }
}

/// Numeral colour along the dial's blue → purple → red gradient.
func dialColor(_ fraction: Double, in environment: EnvironmentValues) -> Color {
  let f = clamp(fraction, 0, 1)
  let cool = Palette.dialCool.resolve(in: environment)
  let mid = Palette.dialMid.resolve(in: environment)
  let hot = Palette.dialHot.resolve(in: environment)
  if f <= 0.5 { return mix(cool, mid, f / 0.5) }
  return mix(mid, hot, (f - 0.5) / 0.5)
}

private func mix(_ a: Color.Resolved, _ b: Color.Resolved, _ t: Double) -> Color {
  let share = Float(clamp(t, 0, 1))
  return Color(
    Color.Resolved(
      red: a.red + (b.red - a.red) * share,
      green: a.green + (b.green - a.green) * share,
      blue: a.blue + (b.blue - a.blue) * share,
      opacity: a.opacity + (b.opacity - a.opacity) * share
    )
  )
}
