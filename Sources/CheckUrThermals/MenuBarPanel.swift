import AppKit
import SwiftUI
import ThermalSensors

/// The text beside the clock. It's kept apart from the sensor store and only
/// announces a change when the text itself changes, so the menu bar is redrawn when
/// the number moves, not on every reading.
final class MenuBarReadout: ObservableObject {
  @Published private(set) var text = ""

  func update(_ text: String) {
    if text != self.text { self.text = text }
  }
}

/// The live readout beside the clock.
struct MenuBarLabel: View {
  @EnvironmentObject private var readout: MenuBarReadout

  var body: some View {
    let readout = self.readout.text
    // Status items render a single Text most reliably, so the icon is interpolated into it.
    if readout.isEmpty {
      Image(systemName: "thermometer.medium")
    } else {
      Text("\(Image(systemName: "thermometer.medium")) \(readout)").monospacedDigit()
    }
  }
}

/// Menu bar dropdown: the same live stream as the dashboard, condensed to a
/// 320 pt column with quick actions.
struct MenuBarPanel: View {
  @EnvironmentObject private var settingsStore: SettingsStore
  @EnvironmentObject private var sensors: SensorStore
  @Environment(\.openWindow) private var openWindow
  @Environment(\.openSettings) private var openSettings

  var body: some View {
    let settings = settingsStore.settings
    let sample = sensors.sample
    let history = sensors.history
    let unit = settings.temperatureUnit
    let pressure = pressureInfo(sample?.throttle.pressureLevel)
    let memoryRatio = sample.map { $0.memory.total > 0 ? $0.memory.used / $0.memory.total : 0 } ?? 0
    let fans = sample?.fans ?? []
    let fanRpm = fans.map(\.rpm).max()
    let fanModeSuffix = settings.fanMode == .auto ? "" : " · \(settings.fanMode.label)"

    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .center) {
        VStack(alignment: .leading, spacing: 1) {
          Text(sensors.info?.chip ?? "This Mac").font(TextStyle.strong)
          Text(sample?.throttle.lowPowerMode == true ? "Low Power Mode on" : "Live readings")
            .font(TextStyle.small)
            .foregroundStyle(.secondary)
        }
        Spacer()
        if sample != nil {
          Badge(pressure.label, tone: pressure.tone)
        }
      }

      HStack(spacing: 12) {
        MiniDial(title: "CPU", celsius: sample?.temps["cpu"], series: history.map(\.cpuTemp), unit: unit)
        MiniDial(title: "GPU", celsius: sample?.temps["gpu"], series: history.map(\.gpuTemp), unit: unit)
      }

      VStack(spacing: 8) {
        MetricRow(
          label: "CPU",
          value: "\(Format.percent(sample?.cpu.usage))%",
          ratio: (sample?.cpu.usage ?? 0) / 100,
          color: Tone.load(sample?.cpu.usage).color,
          compact: true)
        MetricRow(
          label: "GPU",
          value: "\(Format.percent(sample?.gpu.usage))%",
          ratio: (sample?.gpu.usage ?? 0) / 100,
          color: Palette.purple,
          compact: true)
        MetricRow(
          label: "Memory",
          value: "\(Format.percent(memoryRatio * 100))%",
          ratio: memoryRatio,
          color: Tone.load(memoryRatio * 100).color,
          compact: true)
      }
      .card(padding: 12)

      VStack(spacing: 6) {
        MetricRow(label: "Package power", value: "\(Format.watts(sample?.power.package)) W")
        MetricRow(
          label: "\(fans.count > 1 ? "Fans" : "Fan")\(fanModeSuffix)",
          value: fanRpm.map { $0 < 1 ? "Off" : Format.rpm($0) } ?? "None")
        MetricRow(label: "Thermal pressure", value: sample == nil ? "--" : pressure.label)
      }
      .card(padding: 12)

      VStack(spacing: 8) {
        Button {
          NSApp.activate()
          openWindow(id: WindowID.dashboard)
        } label: {
          Text("Open Dashboard").frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)

        HStack(spacing: 8) {
          Button {
            NSApp.activate()
            openSettings()
          } label: {
            Text("Settings…").frame(maxWidth: .infinity)
          }
          Button {
            NSApp.terminate(nil)
          } label: {
            Text("Quit").frame(maxWidth: .infinity)
          }
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
      }
    }
    .padding(14)
    .frame(width: 320)
  }
}

private struct MiniDial: View {
  let title: String
  let celsius: Double?
  let series: [Double?]
  let unit: TemperatureUnit

  var body: some View {
    let range = valueRange(series)
    VStack(spacing: 4) {
      DialView(
        value: celsius.map(unit.convert),
        lower: unit.convert(TemperatureScale.min),
        upper: unit.convert(TemperatureScale.max),
        rangeLow: range.map { unit.convert($0.low) },
        rangeHigh: range.map { unit.convert($0.high) },
        sweepIn: false,
        pulsesWhenHot: false)
        .frame(maxWidth: 124)
      Text(title).font(TextStyle.smallStrong).foregroundStyle(.secondary)
    }
    .padding(.horizontal, 8)
    .padding(.top, 8)
    .padding(.bottom, 12)
    .frame(maxWidth: .infinity)
    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.well))
  }
}
