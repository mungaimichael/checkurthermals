import SwiftUI
import ThermalSensors

/// Fan mode picker for the dashboard's Fans section: Automatic (macOS), Manual
/// (fixed share of each fan's range), or Curve (follows temperature).
struct FanControlsView: View {
  let sample: Sample

  @EnvironmentObject private var settingsStore: SettingsStore
  @EnvironmentObject private var fans: FanControlService

  init(sample: Sample) {
    self.sample = sample
  }

  var body: some View {
    let settings = settingsStore.settings
    let control = fans.state
    let mode = settings.fanMode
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

      Group {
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
      .transition(.opacity)
      .animation(.easeOut(duration: 0.2), value: mode)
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
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 10) {
        Slider(
          value: Binding(get: { draft ?? percent }, set: { draft = $0 }),
          in: 0...100,
          step: 1,
          onEditingChanged: { editing in
            if !editing, let draft {
              commit(draft)
            }
          })
        Text("\(Format.percent(value))%")
          .font(TextStyle.body)
          .monospacedDigit()
          .frame(width: 44, alignment: .trailing)
      }
      Text(
        sample.fans.map { fan in
          "\(fan.name) \(Format.rpm(fan.minRpm + (fan.maxRpm - fan.minRpm) * value / 100))"
        }
        .joined(separator: " · ")
      )
      .font(TextStyle.small)
      .foregroundStyle(.tertiary)
      .monospacedDigit()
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
        Spacer(minLength: 8)
        HStack(spacing: 4) {
          ForEach(FanCurve.presets) { preset in
            let active = preset.curve == settings.fanCurve
            Button(preset.name) { commit(preset.curve) }
              .buttonStyle(.bordered)
              .controlSize(.small)
              .tint(active ? .accentColor : nil)
              .fontWeight(active ? .semibold : .regular)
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
