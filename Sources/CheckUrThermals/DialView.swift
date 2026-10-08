import SwiftUI

/// Circular gauge modelled on a thermostat dial: a cool-to-hot gradient arc with
/// a knob at the current value, and an inner tick band that highlights the recent
/// min–max range. Everything is laid out in a 200 × 200 design space and scaled.
struct DialView: View {
  /// Current value in display units; nil while unavailable.
  let value: Double?
  let lower: Double
  let upper: Double
  var rangeLow: Double? = nil
  var rangeHigh: Double? = nil
  /// Formats the animated value for the centre numeral, so it counts with the knob.
  var format: (Double) -> String = Format.wholeNumber
  /// "°" sits inline at full size; anything else renders as a smaller suffix.
  var unit: String = "°"
  var caption: String? = nil
  /// Sweep in from the bottom of the scale on first appearance. The menu bar panel
  /// turns this off so its readings are there the moment it opens.
  var sweepIn: Bool = true
  /// Pulse a halo around the knob near the top of the scale. The menu bar panel
  /// turns this off: its content can stay alive while hidden, and a pulse there
  /// would keep redrawing out of sight.
  var pulsesWhenHot: Bool = true

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var appeared = false

  init(
    value: Double?,
    lower: Double,
    upper: Double,
    rangeLow: Double? = nil,
    rangeHigh: Double? = nil,
    format: @escaping (Double) -> String = Format.wholeNumber,
    unit: String = "°",
    caption: String? = nil,
    sweepIn: Bool = true,
    pulsesWhenHot: Bool = true
  ) {
    self.value = value
    self.lower = lower
    self.upper = upper
    self.rangeLow = rangeLow
    self.rangeHigh = rangeHigh
    self.format = format
    self.unit = unit
    self.caption = caption
    self.sweepIn = sweepIn
    self.pulsesWhenHot = pulsesWhenHot
  }

  private struct Targets: Equatable {
    var fraction: Double
    var value: Double
    var rangeFrom: Double
    var rangeTo: Double
  }

  private func fraction(_ input: Double) -> Double {
    let span = upper - lower
    return clamp((input - lower) / (span == 0 ? 1 : span), 0, 1)
  }

  private var targets: Targets {
    let hasRange = rangeLow != nil && rangeHigh != nil
    return Targets(
      fraction: value.map(fraction) ?? 0,
      value: value ?? lower,
      rangeFrom: hasRange ? fraction(rangeLow ?? lower) : 0,
      rangeTo: hasRange ? fraction(rangeHigh ?? lower) : 0
    )
  }

  var body: some View {
    let target = targets
    // Sweep in from the start of the scale on first appearance.
    let shown = appeared || !sweepIn ? target : Targets(fraction: 0, value: lower, rangeFrom: 0, rangeTo: 0)

    DialFace(
      fraction: shown.fraction,
      numeralValue: shown.value,
      rangeFrom: shown.rangeFrom,
      rangeTo: shown.rangeTo,
      hasValue: value != nil,
      hasRange: rangeLow != nil && rangeHigh != nil,
      isHot: value != nil && target.fraction >= 0.8,
      pulses: pulsesWhenHot && !reduceMotion,
      format: format,
      unit: unit,
      caption: caption
    )
    .aspectRatio(1, contentMode: .fit)
    .animation(reduceMotion ? nil : Timing.dial, value: target)
    .onAppear {
      guard sweepIn, !appeared else { return }
      if reduceMotion {
        appeared = true
      } else {
        withAnimation(.smooth(duration: 0.5)) { appeared = true }
      }
    }
    .accessibilityElement()
    .accessibilityLabel(value.map { "\(format($0))\(unit == "°" ? "°" : " \(unit)")" } ?? "--")
  }
}

/// The drawing itself. Conforms to `Animatable` so SwiftUI interpolates the knob,
/// arc, range band and counting numeral together.
private struct DialFace: View, Animatable {
  var fraction: Double
  var numeralValue: Double
  var rangeFrom: Double
  var rangeTo: Double
  let hasValue: Bool
  let hasRange: Bool
  let isHot: Bool
  /// Animate the hot halo. Off under Reduce Motion, where the halo stays still.
  let pulses: Bool
  let format: (Double) -> String
  let unit: String
  let caption: String?

  var animatableData: AnimatablePair<AnimatablePair<Double, Double>, AnimatablePair<Double, Double>> {
    get {
      AnimatablePair(AnimatablePair(fraction, numeralValue), AnimatablePair(rangeFrom, rangeTo))
    }
    set {
      fraction = newValue.first.first
      numeralValue = newValue.first.second
      rangeFrom = newValue.second.first
      rangeTo = newValue.second.second
    }
  }

  // Angles in screen space (0° = east, clockwise). The dial opens at the bottom.
  private static let startAngle: Double = 135
  private static let sweep: Double = 270
  private static let ticks = 36
  private static let outerRadius: CGFloat = 84
  private static let outerWidth: CGFloat = 8
  private static let bandRadius: CGFloat = 64
  private static let bandWidth: CGFloat = 14

  // Geometry that never changes, built once instead of on every animation frame.
  private static let bandPath: Path = {
    let radius = DialFace.bandRadius
    return Path(ellipseIn: CGRect(x: 100 - radius, y: 100 - radius, width: radius * 2, height: radius * 2))
  }()
  private static let trackPath: Path = DialFace.arc(
    DialFace.outerRadius, from: DialFace.startAngle, to: DialFace.startAngle + DialFace.sweep)
  private static let tickPaths: [Path] = (0...DialFace.ticks).map { index in
    let degrees = DialFace.angle(Double(index) / Double(DialFace.ticks))
    var line = Path()
    line.move(to: DialFace.point(DialFace.bandRadius - 3.5, degrees))
    line.addLine(to: DialFace.point(DialFace.bandRadius + 3.5, degrees))
    return line
  }
  private static let majorTick = StrokeStyle(lineWidth: 1.4, lineCap: .round)
  private static let minorTick = StrokeStyle(lineWidth: 0.9, lineCap: .round)

  var body: some View {
    TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !(isHot && pulses))) { timeline in
      Canvas { context, size in
        draw(in: &context, size: size, time: timeline.date.timeIntervalSinceReferenceDate)
      }
    }
  }

  private static func angle(_ fraction: Double) -> Double {
    startAngle + fraction * sweep
  }

  private static func point(_ radius: CGFloat, _ degrees: Double) -> CGPoint {
    let radians = degrees * .pi / 180
    return CGPoint(x: 100 + radius * CGFloat(cos(radians)), y: 100 + radius * CGFloat(sin(radians)))
  }

  /// Arc built from short segments, so direction and flipped coordinates never matter.
  private static func arc(_ radius: CGFloat, from: Double, to: Double) -> Path {
    var path = Path()
    let steps = max(2, Int((to - from) / 2))
    for step in 0...steps {
      let degrees = from + (to - from) * Double(step) / Double(steps)
      let location = point(radius, degrees)
      if step == 0 { path.move(to: location) } else { path.addLine(to: location) }
    }
    return path
  }

  private func draw(in context: inout GraphicsContext, size: CGSize, time: TimeInterval) {
    let side = min(size.width, size.height)
    guard side > 0 else { return }
    let scale = side / 200
    let origin = CGPoint(x: (size.width - side) / 2, y: (size.height - side) / 2)

    // Shapes are drawn in the 200-unit design space.
    var shapes = context
    shapes.translateBy(x: origin.x, y: origin.y)
    shapes.scaleBy(x: scale, y: scale)

    let rangeStart = clamp(rangeFrom, 0, 1)
    // Keep a sliver visible when the range has not moved yet.
    let rangeEnd = max(clamp(rangeTo, 0, 1), min(1, rangeStart + 0.012))
    let value = clamp(fraction, 0, 1)

    // Inner band, recent range and ticks.
    shapes.stroke(Self.bandPath, with: .color(Palette.fg5), lineWidth: Self.bandWidth)

    if hasRange {
      shapes.stroke(
        Self.arc(Self.bandRadius, from: Self.angle(rangeStart), to: Self.angle(rangeEnd)),
        with: .color(Palette.dialBand),
        lineWidth: Self.bandWidth)
    }

    let tickHot = Palette.dialHot.opacity(0.7)
    for (index, line) in Self.tickPaths.enumerated() {
      let tick = Double(index) / Double(Self.ticks)
      let inRange = hasRange && tick >= rangeStart - 0.001 && tick <= rangeEnd + 0.001
      shapes.stroke(
        line,
        with: .color(inRange ? tickHot : Palette.fg20),
        style: index % 6 == 0 ? Self.majorTick : Self.minorTick)
    }

    // Outer track and gradient value arc.
    shapes.stroke(
      Self.trackPath,
      with: .color(Palette.fg10),
      style: StrokeStyle(lineWidth: Self.outerWidth, lineCap: .round))

    if hasValue, value > 0.004 {
      shapes.stroke(
        Self.arc(Self.outerRadius, from: Self.startAngle, to: Self.angle(value)),
        with: .linearGradient(
          Gradient(colors: [Palette.dialCool, Palette.dialMid, Palette.dialHot]),
          startPoint: CGPoint(x: 16, y: 100),
          endPoint: CGPoint(x: 184, y: 100)),
        style: StrokeStyle(lineWidth: Self.outerWidth, lineCap: .round))
    }

    if hasValue {
      let knob = Self.point(Self.outerRadius, Self.angle(value))

      if isHot {
        // Soft pulsing halo once the reading is in the top fifth of the scale.
        let pulse = pulses ? 0.5 + 0.5 * sin(time * 2 * .pi / 1.6) : 0.5
        let radius = CGFloat(13 + 3 * pulse)
        shapes.fill(
          Path(ellipseIn: CGRect(x: knob.x - radius, y: knob.y - radius, width: radius * 2, height: radius * 2)),
          with: .color(Palette.dialHot.opacity(0.14 + 0.16 * pulse)))
      }

      // Soft drop shadow from two offset discs. A shadow filter would blur an
      // offscreen copy of the dial on every animation frame.
      shapes.fill(
        Path(ellipseIn: CGRect(x: knob.x - 10.5, y: knob.y - 9, width: 21, height: 21)),
        with: .color(.black.opacity(0.08)))
      shapes.fill(
        Path(ellipseIn: CGRect(x: knob.x - 9.6, y: knob.y - 8.4, width: 19.2, height: 19.2)),
        with: .color(.black.opacity(0.14)))
      shapes.fill(
        Path(ellipseIn: CGRect(x: knob.x - 9, y: knob.y - 9, width: 18, height: 18)),
        with: .color(Palette.dialKnob))
    }

    // Centre readout, drawn unscaled so text stays crisp.
    func place(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
      CGPoint(x: origin.x + x * scale, y: origin.y + y * scale)
    }

    let numeralColor =
      hasValue ? dialColor(value, in: context.environment) : Color.secondary.opacity(0.6)
    let numeral = hasValue ? format(numeralValue) : "--"
    let bigFont = Font.system(size: 46 * scale, weight: .light)

    var readout = Text(numeral).font(bigFont).tracking(-0.9 * scale)
    if unit == "°" {
      readout = readout + Text("°").font(bigFont)
    } else {
      readout = readout
        + Text(" \(unit)")
        .font(.system(size: 18 * scale, weight: .regular))
        .baselineOffset(15 * scale)
    }
    context.draw(
      readout.foregroundColor(numeralColor).monospacedDigit(),
      at: place(100, caption == nil ? 102 : 96),
      anchor: .center)

    if let caption {
      context.draw(
        Text(caption)
          .font(.system(size: 10 * scale, weight: .medium))
          .tracking(0.8 * scale)
          .foregroundColor(Color.secondary.opacity(0.75)),
        at: place(100, 130),
        anchor: .center)
    }
  }
}
