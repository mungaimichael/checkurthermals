import SwiftUI
import ThermalSensors

/// First-run welcome. Explains what the app reads (nothing needs permission) and
/// offers the one thing that does: the fan-control helper, which macOS installs
/// behind an administrator password prompt.
struct OnboardingView: View {
  @EnvironmentObject private var settingsStore: SettingsStore
  @EnvironmentObject private var sensors: SensorStore
  @EnvironmentObject private var fans: FanControlService

  private enum Step { case welcome, fans }
  @State private var step: Step = .welcome
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let hasFans = sensors.info?.hasFans ?? false

    ScrollView {
      VStack(spacing: 24) {
        Group {
          switch step {
          case .welcome:
            WelcomeStep(hasFans: hasFans) {
              if hasFans {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { step = .fans }
              } else {
                finish()
              }
            }
          case .fans:
            FansStep(finish: finish)
          }
        }
        .transition(.opacity.combined(with: .scale(scale: 0.98)))

        if hasFans {
          StepDots(count: 2, index: step == .welcome ? 0 : 1)
        }
      }
      .frame(maxWidth: 460)
      .padding(.horizontal, 32)
      .padding(.top, 40)
      .padding(.bottom, 32)
      .frame(maxWidth: .infinity)
      .enter(0)
    }
  }

  private func finish() {
    settingsStore.update { $0.onboardingComplete = true }
  }
}

private struct PermissionRow: View {
  let icon: String
  let title: String
  let description: String
  let status: String
  let statusKind: StatusKind

  var body: some View {
    HStack(alignment: .top, spacing: 12) {
      Image(systemName: icon)
        .font(.system(size: 14))
        .foregroundStyle(.secondary)
        .frame(width: 32, height: 32)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.track))
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(TextStyle.strong)
        Text(description)
          .font(TextStyle.small)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 8)
      StatusPill(status, kind: statusKind, framed: false)
        .font(TextStyle.small)
        .padding(.top, 2)
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
  }
}

private struct StepDots: View {
  let count: Int
  let index: Int

  var body: some View {
    HStack(spacing: 6) {
      ForEach(0..<count, id: \.self) { position in
        Capsule()
          .fill(position == index ? Color.accentColor : Palette.track)
          .frame(width: position == index ? 16 : 6, height: 6)
      }
    }
    .motion(.easeOut(duration: 0.2), value: index)
    .accessibilityHidden(true)
  }
}

private struct WelcomeStep: View {
  let hasFans: Bool
  let onContinue: () -> Void

  @EnvironmentObject private var settingsStore: SettingsStore
  @EnvironmentObject private var sensors: SensorStore

  init(hasFans: Bool, onContinue: @escaping () -> Void) {
    self.hasFans = hasFans
    self.onContinue = onContinue
  }

  var body: some View {
    let unit = settingsStore.settings.temperatureUnit

    VStack(spacing: 24) {
      DialView(
        value: sensors.sample?.temps["cpu"].map(unit.convert),
        lower: unit.convert(TemperatureScale.min),
        upper: unit.convert(TemperatureScale.max),
        caption: "CPU")
        .frame(width: 150)

      VStack(spacing: 8) {
        Text("Your Mac's thermals, live")
          .font(.system(size: 22, weight: .bold))
        Text(
          "Temperatures, power, clocks and fans, straight from the same hardware counters powermetrics uses, without asking for a password."
        )
        .font(TextStyle.body)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
      }

      VStack(spacing: 0) {
        PermissionRow(
          icon: "thermometer.medium",
          title: "Sensors and power",
          description: "Die temperatures, CPU/GPU power, clock speeds, memory and battery.",
          status: "No permission needed",
          statusKind: .success)
        Divider().padding(.leading, 60)
        PermissionRow(
          icon: "menubar.rectangle",
          title: "Menu bar readout",
          description: "A live reading beside the clock, with a quick panel.",
          status: "No permission needed",
          statusKind: .success)
        if hasFans {
          Divider().padding(.leading, 60)
          PermissionRow(
            icon: "fan",
            title: "Fan control",
            description: "Set your own fan speeds or a temperature curve.",
            status: "Optional · password once",
            statusKind: .neutral)
        }
      }
      .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.well))

      Button(action: onContinue) {
        Text(hasFans ? "Continue" : "Get Started").frame(minWidth: 140)
      }
      .buttonStyle(.borderedProminent)
      .controlSize(.large)
      .keyboardShortcut(.defaultAction)
    }
  }
}

private struct FansStep: View {
  let finish: () -> Void

  @EnvironmentObject private var sensors: SensorStore
  @EnvironmentObject private var fans: FanControlService

  init(finish: @escaping () -> Void) {
    self.finish = finish
  }

  private let bullets = [
    "macOS asks for your administrator password once to install a small helper.",
    "The helper only accepts fan commands from your account, within each fan's hardware limits.",
    "Fans return to automatic whenever the app quits, and above 95° they always run at full speed.",
    "macOS may show a \"Background Items Added\" notice. You can remove the helper any time in Settings.",
  ]

  var body: some View {
    let control = fans.state
    let installed = control.helper == .ready
    let busy = control.helper.isBusy
    let ratio =
      (sensors.sample?.fans ?? [])
      .map { $0.maxRpm > 0 && $0.rpm >= 1 ? $0.rpm / $0.maxRpm : 0 }
      .max() ?? 0

    VStack(spacing: 24) {
      SpinningFan(ratio: max(ratio, 0.15), size: 40)
        .foregroundStyle(Color.accentColor)
        .frame(width: 80, height: 80)
        .background(Circle().fill(Palette.well))

      VStack(spacing: 8) {
        Text("Fan control").font(.system(size: 22, weight: .bold))
        Text(
          "Optional. Spin the fans up earlier than macOS does to keep the chip cooler and hold off throttling under long loads."
        )
        .font(TextStyle.body)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
      }

      VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 8) {
          Image(systemName: "checkmark.shield").foregroundStyle(.secondary)
          Text("What happens when you install").font(TextStyle.strong)
        }
        ForEach(bullets, id: \.self) { bullet in
          HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("•").foregroundStyle(.secondary)
            Text(bullet)
              .font(TextStyle.small)
              .foregroundStyle(.secondary)
              .fixedSize(horizontal: false, vertical: true)
          }
        }
      }
      .card()

      VStack(spacing: 4) {
        if installed {
          StatusPill("Fan helper installed", kind: .success, framed: false)
        }
        if let error = control.error {
          Text(error)
            .font(TextStyle.small)
            .foregroundStyle(Palette.red)
            .multilineTextAlignment(.center)
        }
      }
      .frame(minHeight: 20)

      if installed {
        Button(action: finish) {
          Text("Get Started").frame(minWidth: 140)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .keyboardShortcut(.defaultAction)
      } else {
        HStack(spacing: 8) {
          Button(action: finish) {
            Text("Not Now").frame(minWidth: 120)
          }
          .buttonStyle(.bordered)
          .controlSize(.large)
          .disabled(busy)

          Button {
            fans.installHelper()
          } label: {
            Text(busy ? "Installing…" : control.helper == .outdated ? "Update Helper…" : "Install Helper…")
              .frame(minWidth: 120)
          }
          .buttonStyle(.borderedProminent)
          .controlSize(.large)
          .disabled(busy)
        }
      }
    }
  }
}
