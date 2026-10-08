import SwiftUI

// MARK: - Typography

enum TextStyle {
  static let body = Font.system(size: 13)
  static let strong = Font.system(size: 13, weight: .semibold)
  static let small = Font.system(size: 11)
  static let smallStrong = Font.system(size: 11, weight: .semibold)
  static let large = Font.system(size: 15, weight: .semibold)
}

// MARK: - Motion

/// Shared timings, kept short: this is a tool you glance at, so readings should
/// land quickly rather than drift. Everything that shows the same sample uses the
/// same curve so numbers, bars and markers move as one.
enum Timing {
  /// A live reading easing to the next sample (bars, numbers, curve marker).
  static let reading = Animation.smooth(duration: 0.35)
  /// Dial knobs travel further than bars, so they take a touch longer.
  static let dial = Animation.smooth(duration: 0.4)
}

extension View {
  /// `.animation(_:value:)` that switches itself off under Reduce Motion, so every
  /// animated element respects the setting without repeating the check.
  func motion<Value: Equatable>(_ animation: Animation?, value: Value) -> some View {
    modifier(ReducibleAnimation(animation: animation, value: value))
  }
}

private struct ReducibleAnimation<Value: Equatable>: ViewModifier {
  let animation: Animation?
  let value: Value
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func body(content: Content) -> some View {
    content.animation(reduceMotion ? nil : animation, value: value)
  }
}

// MARK: - Entrance

/// Fades a card up once on first appearance, staggered by `order`.
private struct EnterModifier: ViewModifier {
  let order: Int?
  @State private var shown = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  init(order: Int?) {
    self.order = order
  }

  func body(content: Content) -> some View {
    let visible = shown || order == nil
    content
      .opacity(visible ? 1 : 0)
      .offset(y: visible ? 0 : 6)
      .onAppear {
        guard let order, !shown else { return }
        if reduceMotion {
          shown = true
        } else {
          withAnimation(.easeOut(duration: 0.25).delay(Double(order) * 0.03)) { shown = true }
        }
      }
  }
}

extension View {
  func enter(_ order: Int?) -> some View {
    modifier(EnterModifier(order: order))
  }

  /// Rounded "well" background used by every card.
  func card(padding: CGFloat = 16) -> some View {
    self
      .padding(padding)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.well)
      )
  }
}

// MARK: - Animatable vector

/// A list of numbers SwiftUI can interpolate, for shapes whose geometry is a
/// variable set of values (like the fan curve's points).
struct AnimatableVector: VectorArithmetic {
  var values: [Double]

  static var zero: AnimatableVector { AnimatableVector(values: []) }

  static func + (lhs: AnimatableVector, rhs: AnimatableVector) -> AnimatableVector {
    combine(lhs, rhs, +)
  }

  static func - (lhs: AnimatableVector, rhs: AnimatableVector) -> AnimatableVector {
    combine(lhs, rhs, -)
  }

  mutating func scale(by rhs: Double) {
    values = values.map { $0 * rhs }
  }

  var magnitudeSquared: Double {
    values.reduce(0) { $0 + $1 * $1 }
  }

  private static func combine(
    _ lhs: AnimatableVector, _ rhs: AnimatableVector, _ operation: (Double, Double) -> Double
  ) -> AnimatableVector {
    let count = max(lhs.values.count, rhs.values.count)
    var result = [Double](repeating: 0, count: count)
    for index in 0..<count {
      let left = index < lhs.values.count ? lhs.values[index] : 0
      let right = index < rhs.values.count ? rhs.values[index] : 0
      result[index] = operation(left, right)
    }
    return AnimatableVector(values: result)
  }
}

// MARK: - Animated height

private struct ContentHeightKey: PreferenceKey {
  static let defaultValue: CGFloat = 0
  static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
    value = max(value, nextValue())
  }
}

/// Eases its own height to fit whatever content it holds, so swapping content
/// resizes the surrounding card smoothly instead of snapping. The content itself
/// is laid out at its natural height and revealed or trimmed by the moving edge.
struct AnimatedHeight<Content: View>: View {
  let animation: Animation?
  let content: Content

  @State private var height: CGFloat?

  init(animation: Animation?, @ViewBuilder content: () -> Content) {
    self.animation = animation
    self.content = content()
  }

  var body: some View {
    content
      .fixedSize(horizontal: false, vertical: true)
      .background {
        GeometryReader { proxy in
          Color.clear.preference(key: ContentHeightKey.self, value: proxy.size.height)
        }
      }
      .onPreferenceChange(ContentHeightKey.self) { measured in
        guard measured > 0, measured != height else { return }
        if height == nil || animation == nil {
          height = measured
        } else {
          withAnimation(animation) { height = measured }
        }
      }
      .frame(height: height, alignment: .top)
      .clipped()
  }
}

// MARK: - Section

struct SectionCard<Content: View>: View {
  let title: String
  let meta: String?
  let accessory: AnyView?
  let order: Int?
  let content: Content

  init(
    _ title: String,
    meta: String? = nil,
    accessory: AnyView? = nil,
    order: Int? = nil,
    @ViewBuilder content: () -> Content
  ) {
    self.title = title
    self.meta = meta
    self.accessory = accessory
    self.order = order
    self.content = content()
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 8) {
        Text(title).font(TextStyle.strong).lineLimit(1)
        if let accessory { accessory }
        Spacer(minLength: 8)
        if let meta {
          Text(meta)
            .font(TextStyle.small)
            .foregroundStyle(.tertiary)
            .monospacedDigit()
            .lineLimit(1)
        }
      }
      content
    }
    .card()
    .enter(order)
  }
}

struct Subheading: View {
  let text: String
  init(_ text: String) { self.text = text }

  var body: some View {
    Text(text)
      .font(TextStyle.smallStrong)
      .foregroundStyle(.tertiary)
      .padding(.top, 4)
  }
}

// MARK: - Bars and rows

/// Thin rounded meter; `marker` draws a tick at a second position (e.g. a fan target).
struct MeterBar: View {
  let ratio: Double
  let color: Color
  var marker: Double? = nil
  /// How the fill and marker move to a new value (off under Reduce Motion).
  var motion: Animation? = Timing.reading

  init(
    ratio: Double, color: Color, marker: Double? = nil,
    motion: Animation? = Timing.reading
  ) {
    self.ratio = ratio
    self.color = color
    self.marker = marker
    self.motion = motion
  }

  var body: some View {
    let fill = ratio.isFinite ? clamp(ratio, 0, 1) : 0
    GeometryReader { geometry in
      let width = geometry.size.width
      ZStack(alignment: .leading) {
        Capsule().fill(Palette.track)
        // The fill is masked rather than resized so its rounded ends never squash.
        Capsule()
          .fill(color)
          .mask(alignment: .leading) {
            Rectangle().frame(width: width * fill)
          }
        if let marker {
          RoundedRectangle(cornerRadius: 1)
            .fill(Palette.fg60)
            .frame(width: 2, height: 14)
            .offset(x: width * clamp(marker, 0, 1) - 1)
        }
      }
    }
    .frame(height: 6)
    .motion(motion, value: fill)
    .motion(motion, value: marker)
  }
}

struct MetricRow: View {
  let label: String
  let value: String
  var ratio: Double? = nil
  var color: Color = Palette.blue
  var marker: Double? = nil
  var valueColor: Color? = nil
  var compact = false

  var body: some View {
    if let ratio {
      HStack(spacing: 12) {
        Text(label)
          .foregroundStyle(.secondary)
          .lineLimit(1)
          .frame(width: compact ? 60 : 104, alignment: .leading)
        MeterBar(ratio: ratio, color: color, marker: marker)
        Text(value)
          .foregroundStyle(valueColor ?? .primary)
          .monospacedDigit()
          .lineLimit(1)
          .frame(minWidth: compact ? 40 : 76, alignment: .trailing)
      }
      .font(TextStyle.body)
    } else {
      HStack(alignment: .firstTextBaseline, spacing: 12) {
        Text(label).foregroundStyle(.secondary).lineLimit(1)
        Spacer(minLength: 8)
        Text(value)
          .foregroundStyle(valueColor ?? .primary)
          .monospacedDigit()
          .lineLimit(1)
      }
      .font(TextStyle.body)
    }
  }
}

// MARK: - Sparkline

struct Sparkline: View {
  let values: [Double?]
  let color: Color
  var height: CGFloat = 36
  /// Pin the bottom of the scale (e.g. 0 for load) instead of fitting to the data.
  var floor: Double? = nil

  private var points: [(index: Int, value: Double)] {
    values.enumerated().compactMap { entry in
      guard let value = entry.element, value.isFinite else { return nil }
      return (entry.offset, value)
    }
  }

  var body: some View {
    let points = self.points
    if points.count < 2 {
      RoundedRectangle(cornerRadius: 6, style: .continuous)
        .fill(Palette.wellInset)
        .frame(height: height)
    } else {
      GeometryReader { geometry in
        let paths = Self.paths(points: points, count: values.count, floor: floor, size: geometry.size)
        ZStack {
          paths.area.fill(
            LinearGradient(
              colors: [color.opacity(0.22), color.opacity(0)],
              startPoint: .top, endPoint: .bottom))
          paths.line.stroke(
            color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
      }
      .frame(height: height)
      .transition(.opacity)
    }
  }

  private static func paths(
    points: [(index: Int, value: Double)], count: Int, floor: Double?, size: CGSize
  ) -> (line: Path, area: Path) {
    let numbers = points.map(\.value)
    var low = floor ?? (numbers.min() ?? 0)
    var high = numbers.max() ?? 1
    if high - low < 1e-6 { high = low + 1 }
    let padding = (high - low) * 0.12
    high += padding
    if floor == nil { low -= padding }

    let lastIndex = Double(max(1, count - 1))
    func x(_ index: Int) -> CGFloat { CGFloat(Double(index) / lastIndex) * size.width }
    func y(_ value: Double) -> CGFloat {
      size.height - 2 - CGFloat((value - low) / (high - low)) * (size.height - 4)
    }

    var line = Path()
    for (order, point) in points.enumerated() {
      let location = CGPoint(x: x(point.index), y: y(point.value))
      if order == 0 { line.move(to: location) } else { line.addLine(to: location) }
    }

    var area = line
    if let first = points.first, let last = points.last {
      area.addLine(to: CGPoint(x: x(last.index), y: size.height))
      area.addLine(to: CGPoint(x: x(first.index), y: size.height))
      area.closeSubpath()
    }
    return (line, area)
  }
}

// MARK: - Badges and status

struct Badge: View {
  let text: String
  let tone: BadgeTone

  init(_ text: String, tone: BadgeTone) {
    self.text = text
    self.tone = tone
  }

  var body: some View {
    Text(text)
      .font(.system(size: 11, weight: .medium))
      .foregroundStyle(tone.foreground)
      .padding(.horizontal, 7)
      .padding(.vertical, 2)
      .background(Capsule().fill(tone.background))
      .contentTransition(.opacity)
      .motion(.easeOut(duration: 0.2), value: text)
  }
}

enum StatusKind {
  case success, loading, error, neutral

  var dot: Color {
    switch self {
    case .success: return Palette.green
    case .loading: return Color.secondary
    case .error: return Palette.red
    case .neutral: return Color.secondary
    }
  }
}

/// A dot plus a short label, e.g. "● Live".
struct StatusPill: View {
  let text: String
  let kind: StatusKind
  var framed = true

  init(_ text: String, kind: StatusKind, framed: Bool = true) {
    self.text = text
    self.kind = kind
    self.framed = framed
  }

  var body: some View {
    HStack(spacing: 6) {
      Circle().fill(kind.dot).frame(width: 7, height: 7)
      Text(text).font(TextStyle.body).contentTransition(.opacity)
    }
    .padding(.horizontal, framed ? 10 : 0)
    .padding(.vertical, framed ? 4 : 0)
    .background {
      if framed { Capsule().fill(Color.primary.opacity(0.05)) }
    }
    .motion(.easeOut(duration: 0.2), value: text)
  }
}

// MARK: - Spinning fan

/// Fan glyph whose rotation follows the fan: faster as it approaches max rpm,
/// easing to a stop when it switches off.
struct SpinningFan: View {
  let ratio: Double
  var size: CGFloat = 14

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var spin = SpinState()
  /// True while the glyph coasts to a stop after the fan switched off.
  @State private var coasting = false

  init(ratio: Double, size: CGFloat = 14) {
    self.ratio = ratio
    self.size = size
  }

  private var targetSpeed: Double {
    // Revolutions per second, deliberately far below the real fan so it never strobes.
    ratio <= 0 ? 0 : 0.35 + 1.4 * min(1, ratio)
  }

  var body: some View {
    let target = reduceMotion ? 0 : targetSpeed
    // 30 fps is plenty for a small glyph and halves the redraws while the fans run.
    TimelineView(.animation(minimumInterval: 1.0 / 30, paused: target == 0 && !coasting)) {
      context in
      Image(systemName: "fan")
        .font(.system(size: size))
        .rotationEffect(.degrees(spin.advance(to: context.date, target: target)))
    }
    .frame(width: size + 2, height: size + 2)
    .accessibilityHidden(true)  // decorative; the rpm beside it is the reading
    .task(id: target == 0) {
      guard target == 0, spin.speed > 0 else {
        coasting = false
        return
      }
      coasting = true
      // About six time constants of the 0.7 s spin-down.
      try? await Task.sleep(nanoseconds: 4_000_000_000)
      coasting = false
    }
  }
}

/// Mutable spin integrator kept across timeline frames.
final class SpinState {
  var angle: Double = 0
  var speed: Double = 0
  private var last: Date?

  func advance(to date: Date, target: Double) -> Double {
    let dt = min(0.1, max(0, date.timeIntervalSince(last ?? date)))
    last = date
    // Spin-up/down inertia with a ~0.7 s time constant.
    speed += (target - speed) * (1 - exp(-dt / 0.7))
    if target == 0, speed < 0.02 { speed = 0 }
    angle = (angle + speed * 360 * dt).truncatingRemainder(dividingBy: 360)
    return angle
  }
}
