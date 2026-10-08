import SwiftUI

/// Editable fan curve: five draggable points mapping temperature to a share of
/// each fan's speed range, with a live marker at the temperature being followed.
/// Points are also keyboard adjustable once clicked (↑↓ speed, ←→ temperature,
/// hold Shift for fine steps).
struct FanCurveEditor: View {
  let curve: [FanCurvePoint]
  /// Temperature being followed, in °C.
  let liveTemp: Double?
  let unit: TemperatureUnit
  let commit: ([FanCurvePoint]) -> Void

  @State private var draft: [FanCurvePoint]?
  @State private var dragging: Int?
  @State private var dragOrigin: FanCurvePoint?
  @State private var hovered: Int?
  @FocusState private var focused: Int?
  @Environment(\.self) private var environment
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private static let height: CGFloat = 172
  private static let coordinateSpace = "fan-curve"

  init(
    curve: [FanCurvePoint], liveTemp: Double?, unit: TemperatureUnit,
    commit: @escaping ([FanCurvePoint]) -> Void
  ) {
    self.curve = curve
    self.liveTemp = liveTemp
    self.unit = unit
    self.commit = commit
  }

  var body: some View {
    let points = draft ?? curve

    GeometryReader { geometry in
      let layout = CurveLayout(size: geometry.size)

      ZStack(alignment: .topLeading) {
        Canvas { context, size in
          drawGrid(in: &context, layout: CurveLayout(size: size))
        }

        // The curve is a Shape so it morphs between curves (presets, arrow-key
        // nudges) in step with the handles, instead of jumping.
        CurveShape(points: points, closed: true)
          .fill(
            LinearGradient(
              colors: [Palette.dialMid.opacity(0.2), Palette.dialCool.opacity(0.02)],
              startPoint: layout.unitPoint(x: 0, y: CurveLayout.padTop),
              endPoint: layout.unitPoint(x: 0, y: layout.y(0))))
          .allowsHitTesting(false)
        CurveShape(points: points)
          .stroke(
            LinearGradient(
              colors: [Palette.dialCool, Palette.dialMid, Palette.dialHot],
              startPoint: layout.unitPoint(x: CurveLayout.padLeft, y: 0),
              endPoint: layout.unitPoint(x: layout.size.width - CurveLayout.padRight, y: 0)),
            style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
          .allowsHitTesting(false)

        if let temp = liveTemp.map({ clamp($0, FanCurve.minTemp, FanCurve.maxTemp) }) {
          liveMarker(temp: temp, points: points, layout: layout)
        }

        ForEach(points.indices, id: \.self) { index in
          handle(index: index, point: points[index], layout: layout)
        }
      }
      .coordinateSpace(name: Self.coordinateSpace)
    }
    .frame(height: Self.height)
    // Drop the draft once the saved curve catches up (or changes elsewhere).
    .onChange(of: curve) { _, _ in
      if dragging == nil { draft = nil }
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Fan curve")
  }

  // MARK: Live marker

  @ViewBuilder
  private func liveMarker(temp: Double, points: [FanCurvePoint], layout: CurveLayout) -> some View {
    let x = layout.x(temp)
    let y = layout.y(FanCurve.percent(points, at: temp))
    let fraction = (temp - FanCurve.minTemp) / (FanCurve.maxTemp - FanCurve.minTemp)
    // Same curve as the fan readings below, since it follows the same sample.
    let animation: Animation? = reduceMotion ? nil : Timing.reading

    VerticalLine()
      .stroke(Palette.fg40, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
      .frame(width: 1, height: layout.plotHeight)
      .position(x: x, y: CurveLayout.padTop + layout.plotHeight / 2)
      .animation(animation, value: temp)
      .allowsHitTesting(false)

    Circle()
      .fill(dialColor(fraction, in: environment))
      .overlay(Circle().stroke(Palette.dialKnob, lineWidth: 1.5))
      .frame(width: 8, height: 8)
      .position(x: x, y: y)
      .animation(animation, value: temp)
      .allowsHitTesting(false)
  }

  // MARK: Handles

  private func handle(index: Int, point: FanCurvePoint, layout: CurveLayout) -> some View {
    let active = dragging == index || focused == index
    // Points grow under the pointer so it's clear they can be grabbed.
    let raised = active || hovered == index

    return ZStack {
      Circle()
        .fill(Palette.dialKnob)
        .shadow(color: .black.opacity(0.3), radius: 1.5, x: 0, y: 1)
        .overlay(Circle().stroke(Color.accentColor, lineWidth: active ? 2 : 0))
        .frame(width: raised ? 15 : 13, height: raised ? 15 : 13)
        .motion(.snappy(duration: 0.16), value: raised)
        .motion(.snappy(duration: 0.16), value: active)
    }
    .frame(width: 28, height: 28)
    .contentShape(Rectangle())
    .onHover { inside in
      if inside {
        hovered = index
      } else if hovered == index {
        hovered = nil
      }
    }
    .gesture(
      DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.coordinateSpace))
        .onChanged { value in
          // Move relative to where the point started, so a plain click (to focus it
          // for the arrow keys) never makes it jump to the pointer.
          let base = draft ?? curve
          guard base.indices.contains(index) else { return }
          let origin = dragOrigin ?? base[index]
          if dragOrigin == nil {
            dragOrigin = origin
            dragging = index
            focused = index
          }
          draft = FanCurve.move(
            base,
            index: index,
            temp: layout.temp(layout.x(origin.temp) + value.translation.width),
            percent: layout.percent(layout.y(origin.percent) + value.translation.height))
        }
        .onEnded { _ in
          dragging = nil
          dragOrigin = nil
          if let moved = draft, moved != curve {
            commit(moved)
          } else {
            draft = nil
          }
        }
    )
    .focusable()
    .focusEffectDisabled()
    .focused($focused, equals: index)
    .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow]) { press in
      nudge(index: index, key: press.key, fine: press.modifiers.contains(.shift))
      return .handled
    }
    .help("\(Format.percent(point.percent))% at \(Format.temperature(point.temp, unit))")
    .accessibilityLabel(
      "Point \(index + 1): \(Format.percent(point.percent))% at \(Format.temperature(point.temp, unit))")
    .position(x: layout.x(point.temp), y: layout.y(point.percent))
  }

  private func nudge(index: Int, key: KeyEquivalent, fine: Bool) {
    let base = curve
    guard base.indices.contains(index) else { return }
    let point = base[index]
    let speedStep: Double = fine ? 1 : 5
    let tempStep: Double = fine ? 1 : 5

    var temp = point.temp
    var percent = point.percent
    if key == .upArrow { percent += speedStep }
    if key == .downArrow { percent -= speedStep }
    if key == .rightArrow { temp += tempStep }
    if key == .leftArrow { temp -= tempStep }

    let next = FanCurve.move(base, index: index, temp: temp, percent: percent)
    guard next != curve else { return }
    // No animation for key presses: the point should land the instant the key goes
    // down, and held keys repeat faster than any glide could finish.
    commit(next)
  }

  // MARK: Chart

  private func drawGrid(in context: inout GraphicsContext, layout: CurveLayout) {
    let left = CurveLayout.padLeft
    let right = layout.size.width - CurveLayout.padRight

    // Grid and axis labels.
    for percent in [0.0, 25, 50, 75, 100] {
      let y = layout.y(percent)
      var line = Path()
      line.move(to: CGPoint(x: left, y: y))
      line.addLine(to: CGPoint(x: right, y: y))
      context.stroke(line, with: .color(percent == 0 ? Palette.fg20 : Palette.fg10), lineWidth: 1)

      if percent.truncatingRemainder(dividingBy: 50) == 0 {
        context.draw(
          Text("\(Int(percent))%").font(.system(size: 10)).foregroundColor(.secondary),
          at: CGPoint(x: left - 6, y: y),
          anchor: .trailing)
      }
    }
    for temp in [40.0, 60, 80, 100] {
      context.draw(
        Text(Format.temperature(temp, unit)).font(.system(size: 10)).foregroundColor(.secondary),
        at: CGPoint(x: layout.x(temp), y: layout.size.height - 9),
        anchor: temp == FanCurve.maxTemp ? .trailing : .center)
    }
  }
}

/// The fan curve as an animatable shape, flat beyond its first and last points.
/// `closed` also closes it along the 0 % line to fill the area underneath.
private struct CurveShape: Shape {
  var values: AnimatableVector
  var closed: Bool

  init(points: [FanCurvePoint], closed: Bool = false) {
    values = AnimatableVector(values: points.flatMap { [$0.temp, $0.percent] })
    self.closed = closed
  }

  var animatableData: AnimatableVector {
    get { values }
    set { values = newValue }
  }

  func path(in rect: CGRect) -> Path {
    let layout = CurveLayout(size: rect.size)
    let numbers = values.values
    let count = numbers.count / 2
    guard count > 0 else { return Path() }

    var path = Path()
    path.move(to: CGPoint(x: layout.x(FanCurve.minTemp), y: layout.y(numbers[1])))
    for index in 0..<count {
      path.addLine(
        to: CGPoint(x: layout.x(numbers[index * 2]), y: layout.y(numbers[index * 2 + 1])))
    }
    path.addLine(to: CGPoint(x: layout.x(FanCurve.maxTemp), y: layout.y(numbers[count * 2 - 1])))

    if closed {
      path.addLine(to: CGPoint(x: layout.x(FanCurve.maxTemp), y: layout.y(0)))
      path.addLine(to: CGPoint(x: layout.x(FanCurve.minTemp), y: layout.y(0)))
      path.closeSubpath()
    }
    return path
  }
}

/// Maps curve values to points in the editor's frame.
private struct CurveLayout {
  static let padLeft: CGFloat = 34
  static let padRight: CGFloat = 10
  static let padTop: CGFloat = 10
  static let padBottom: CGFloat = 22

  let size: CGSize

  var plotWidth: CGFloat { max(1, size.width - Self.padLeft - Self.padRight) }
  var plotHeight: CGFloat { max(1, size.height - Self.padTop - Self.padBottom) }

  private var tempSpan: Double { FanCurve.maxTemp - FanCurve.minTemp }

  func x(_ temp: Double) -> CGFloat {
    Self.padLeft + CGFloat((temp - FanCurve.minTemp) / tempSpan) * plotWidth
  }

  func y(_ percent: Double) -> CGFloat {
    Self.padTop + CGFloat(1 - percent / 100) * plotHeight
  }

  func temp(_ x: CGFloat) -> Double {
    FanCurve.minTemp + Double((x - Self.padLeft) / plotWidth) * tempSpan
  }

  func percent(_ y: CGFloat) -> Double {
    (1 - Double((y - Self.padTop) / plotHeight)) * 100
  }

  /// A point in this frame as a unit point, for gradients laid over the whole frame.
  func unitPoint(x: CGFloat, y: CGFloat) -> UnitPoint {
    UnitPoint(x: x / max(1, size.width), y: y / max(1, size.height))
  }
}

private struct VerticalLine: Shape {
  func path(in rect: CGRect) -> Path {
    var path = Path()
    path.move(to: CGPoint(x: rect.midX, y: rect.minY))
    path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
    return path
  }
}
