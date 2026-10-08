import SwiftUI
import ThermalSensors

/// Fan mode picker for the dashboard's Fans section: Automatic (macOS), Manual
/// (fixed share of each fan's range), or Curve (follows temperature).
struct FanControlsView: View {
  let sample: Sample

  @EnvironmentObject private var settingsStore: SettingsStore
  @EnvironmentObject private var fans: FanControlService
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  /// The mode whose controls are on screen. It trails the setting so the old
  /// controls can fade out before the new ones ease in.
  @State private var shownMode: FanMode?
  @State private var controlsVisible = true

  // Out fast, then resize and ease the new controls in together: about a third of
  // a second end to end. Exits use ease-out too, so they respond immediately.
  private static let fadeOut = Animation.easeOut(duration: 0.1)
  private static let resize = Animation.smooth(duration: 0.26)
  private static let fadeIn = Animation.easeOut(duration: 0.2).delay(0.04)

  init(sample: Sample) {
    self.sample = sample
  }

  var body: some View {
    let settings = settingsStore.settings
    let control = fans.state
    let mode = shownMode ?? settings.fanMode
    let needsHelper = mode != .auto && control.helper != .ready

    VStack(alignment: .leading, spacing: 12) {
      Picker("Fan control", selection: settingsStore.binding(\.fanMode)) {
        ForEach(FanMode.allCases, id: \.self) { mode in
          Text(mode.label).tag(mode)
        }
      }
      .pickerStyle(.segmented)
      .labelsHidden()
      .fixedSize()

      AnimatedHeight(animation: reduceMotion ? nil : Self.resize) {
        VStack(alignment: .leading, spacing: 12) {
          if needsHelper {
            HelperPrompt(control: control) { fans.installHelper() }
          }
          switch mode {
          case .auto:
            Text(
              "macOS decides fan speed. Choose Manual or Curve to spin the fans up earlier and hold off thermal throttling under long loads."
            )
            .font(TextStyle.small)
            .foregroundStyle(.tertiary)
            .fixedSize(horizontal: false, vertical: true)
          case .manual:
            ManualFanControl(sample: sample, percent: settings.fanManualPercent) { value in
              settingsStore.update { $0.fanManualPercent = value }
            }
          case .curve:
            CurveFanControl(sample: sample, settings: settings, control: control) { curve in
              settingsStore.update { $0.fanCurve = curve }
            }
          }
          if !needsHelper, mode != .auto, let error = control.error {
            Text(error).font(TextStyle.small).foregroundStyle(Palette.red)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .opacity(controlsVisible ? 1 : 0)
        .offset(y: controlsVisible ? 0 : 6)
      }
    }
    .onChange(of: settings.fanMode) { _, newMode in
      show(newMode)
    }
  }

  /// Fades the current controls out, swaps them while the card eases to its new
  /// height, then eases the new controls in. Rapid switching just lands on the
  /// latest mode.
  private func show(_ newMode: FanMode) {
    guard !reduceMotion else {
      shownMode = newMode
      controlsVisible = true
      return
    }

    withAnimation(Self.fadeOut) {
      controlsVisible = false
    } completion: {
      // Swap without transitions: old and new controls never share the layout.
      var swap = Transaction()
      swap.disablesAnimations = true
      withTransaction(swap) {
        shownMode = settingsStore.settings.fanMode
      }
      withAnimation(Self.fadeIn) {
        controlsVisible = true
      }
    }
  }
}

private struct HelperPrompt: View {
  let control: FanControlState
  let install: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        Image(systemName: "checkmark.shield").foregroundStyle(.secondary)
        Text("One-time setup").font(TextStyle.strong)
      }
      Text(
        "Changing fan speeds needs a small helper with administrator rights, so macOS will ask for your password once. The fans return to automatic whenever the app quits."
      )
      .font(TextStyle.small)
      .foregroundStyle(.secondary)
      .fixedSize(horizontal: false, vertical: true)
      if let error = control.error {
        Text(error).font(TextStyle.small).foregroundStyle(Palette.red)
      }
      Button(control.helper.isBusy ? "Installing…" : control.helper.installButtonTitle, action: install)
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
        .disabled(control.helper.isBusy)
    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.wellInset))
  }
}

private struct ManualFanControl: View {
  let sample: Sample
  let percent: Double
  let commit: (Double) -> Void

  @State private var draft: Double?

  init(sample: Sample, percent: Double, commit: @escaping (Double) -> Void) {
    self.sample = sample
    self.percent = percent
    self.commit = commit
  }

  var body: some View {
    let value = draft ?? percent
    let shown = value.rounded()
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 10) {
        // Continuous while dragging (a stepped slider jumps between detents);
        // the value is rounded to a whole percent when it's committed.
        Slider(
          value: Binding(get: { draft ?? percent }, set: { draft = $0 }),
          in: 0...100,
          onEditingChanged: { editing in
            guard !editing, let current = draft else { return }
            let rounded = current.rounded()
            draft = rounded
            commit(rounded)
          })
        Text("\(Format.percent(shown))%")
          .font(TextStyle.body)
          .monospacedDigit()
          .contentTransition(.numericText(value: shown))
          .frame(width: 44, alignment: .trailing)
      }
      Text(
        sample.fans.map { fan in
          "\(fan.name) \(Format.rpm(fan.minRpm + (fan.maxRpm - fan.minRpm) * shown / 100))"
        }
        .joined(separator: " · ")
      )
      .font(TextStyle.small)
      .foregroundStyle(.tertiary)
      .monospacedDigit()
      .contentTransition(.numericText(value: shown))
    }
    // Drop the draft once the saved value catches up (or changes elsewhere).
    .onChange(of: percent) { _, _ in draft = nil }
  }
}

private struct CurveFanControl: View {
  let sample: Sample
  let settings: AppSettings
  let control: FanControlState
  let commit: ([FanCurvePoint]) -> Void

  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  init(
    sample: Sample, settings: AppSettings, control: FanControlState,
    commit: @escaping ([FanCurvePoint]) -> Void
  ) {
    self.sample = sample
    self.settings = settings
    self.control = control
    self.commit = commit
  }

  var body: some View {
    let unit = settings.temperatureUnit
    // Follow the controller's smoothed temperature once it has one.
    let temp = control.controlTemp ?? FanControlService.controlTemperature(sample)
    let percent =
      control.percent
      ?? temp.map { $0 >= FanCurve.safetyTemp ? 100 : FanCurve.percent(settings.fanCurve, at: $0) }

    VStack(alignment: .leading, spacing: 8) {
      FanCurveEditor(curve: settings.fanCurve, liveTemp: temp, unit: unit, commit: commit)

      HStack(spacing: 8) {
        Text(
          temp.map {
            "Following \(Format.temperature($0, unit)) · fans at \(Format.percent(percent))%"
          } ?? "Waiting for a temperature reading…"
        )
        .font(TextStyle.small)
        .foregroundStyle(.tertiary)
        .monospacedDigit()
        .contentTransition(.numericText())
        .motion(Timing.reading, value: percent.map { Int($0.rounded()) })
        Spacer(minLength: 8)
        HStack(spacing: 4) {
          ForEach(FanCurve.presets) { preset in
            let active = preset.curve == settings.fanCurve
            Button(preset.name) {
              // Morph the curve into the preset rather than jumping to it.
              withAnimation(reduceMotion ? nil : .smooth(duration: 0.35)) {
                commit(preset.curve)
              }
            }
              .buttonStyle(.bordered)
              .controlSize(.small)
              // Tint only: a bolder label would widen the button and nudge its neighbours.
              .tint(active ? .accentColor : nil)
          }
        }
      }

      Text(
        "Drag the points, or click one and use the arrow keys. Follows the hotter of the CPU and GPU; above \(Format.temperature(FanCurve.safetyTemp, unit)) the fans always run at full speed."
      )
      .font(TextStyle.small)
      .foregroundStyle(.tertiary)
      .fixedSize(horizontal: false, vertical: true)
    }
  }
}
