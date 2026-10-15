import SwiftUI
import ThermalSensors

struct SettingsView: View {
  @EnvironmentObject private var settingsStore: SettingsStore
  @EnvironmentObject private var fans: FanControlService
  /// The hardware description is all this window needs from the sensors. Observing
  /// the whole SensorStore would redraw Settings on every reading (and the Settings
  /// window can stay in memory after it's closed), so only `info` is followed.
  @State private var info: StaticInfo?

  private static func intervalLabel(_ milliseconds: Int) -> String {
    switch milliseconds {
    case 500: return "0.5 seconds"
    case 1000: return "1 second"
    default: return "\(milliseconds / 1000) seconds"
    }
  }

  var body: some View {
    let settings = settingsStore.settings
    let control = fans.state

    Form {
      Section {
        Picker("Appearance", selection: settingsStore.binding(\.appearance)) {
          ForEach(Appearance.allCases, id: \.self) { appearance in
            Text(appearance.label).tag(appearance)
          }
        }
        .pickerStyle(.segmented)

        Picker("Temperature unit", selection: settingsStore.binding(\.temperatureUnit)) {
          ForEach(TemperatureUnit.allCases, id: \.self) { unit in
            Text(unit.label).tag(unit)
          }
        }
        .pickerStyle(.segmented)
      } header: {
        Text("Appearance")
      } footer: {
        Text("How the dashboard and menu bar panel look.")
      }

      Section {
        Picker("Refresh interval", selection: settingsStore.binding(\.intervalMs)) {
          ForEach(AppSettings.allowedIntervals, id: \.self) { milliseconds in
            Text(Self.intervalLabel(milliseconds)).tag(milliseconds)
          }
        }
      } header: {
        Text("Sampling")
      } footer: {
        Text(
          "How often the sensors are read while the dashboard, Settings or the menu bar panel is open. The rest of the time the app reads every \(SensorStore.backgroundIntervalMs / 1000) seconds to save energy, which is enough for the menu bar readout, the widget and fan control."
        )
      }

      Section {
        Toggle("Show in menu bar", isOn: settingsStore.binding(\.showMenuBarIcon))
        Picker("Readout", selection: settingsStore.binding(\.menuBarMetric)) {
          ForEach(MenuBarMetric.allCases, id: \.self) { metric in
            Text(metric.label).tag(metric)
          }
        }
        .disabled(!settings.showMenuBarIcon)
      } header: {
        Text("Menu bar")
      } footer: {
        Text("The readout beside the clock.")
      }

      if info?.hasFans == true {
        Section {
          LabeledContent {
            if control.helper == .ready {
              Button("Remove Helper…") { fans.uninstallHelper() }
            } else {
              Button(control.helper.isBusy ? "Installing…" : control.helper.installButtonTitle) {
                fans.installHelper()
              }
              .disabled(control.helper.isBusy)
            }
          } label: {
            Text("Helper")
            Text(control.helper.settingsLabel)
          }

          if let error = control.error {
            Text(error).font(TextStyle.small).foregroundStyle(Palette.red)
          }
        } header: {
          Text("Fan control")
        } footer: {
          Text(
            "Manual and Curve fan modes use a small helper with administrator rights. Fans return to automatic whenever the app quits."
          )
        }
      }

      if let info {
        Section {
          Text(
            "\(info.chip) · \(info.osVersion) · \(info.sensorCount) thermal sensors. Readings come straight from the hardware counters powermetrics uses, with no administrator password."
          )
          .font(TextStyle.small)
          .foregroundStyle(.secondary)
        }
      }
    }
    .formStyle(.grouped)
    .frame(width: 520)
    .frame(minHeight: 480)
    .onReceive(AppController.shared.sensors.$info) { info = $0 }
  }
}
