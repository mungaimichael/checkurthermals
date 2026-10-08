import SwiftUI
import ThermalSensors

/// Root of the main window: the first-run welcome until it's dismissed, then the dashboard.
struct DashboardWindow: View {
  @EnvironmentObject private var settingsStore: SettingsStore
  @EnvironmentObject private var sensors: SensorStore
  @Environment(\.openSettings) private var openSettings

  var body: some View {
    Group {
      if settingsStore.settings.onboardingComplete {
        DashboardView()
          .navigationTitle(sensors.info?.chip ?? "This Mac")
          .navigationSubtitle(hardwareLine(sensors.info))
          .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
              StatusPill(
                sensors.isLive ? "Live" : "Starting",
                kind: sensors.isLive ? .success : .loading)
              Button {
                openSettings()
              } label: {
                Image(systemName: "slider.horizontal.3")
              }
              .help("Settings")
              .accessibilityLabel("Settings")
            }
          }
      } else {
        OnboardingView()
          .navigationTitle("")
      }
    }
    .frame(minWidth: 680, minHeight: 520)
    .background(Palette.windowBackground)
    .toolbarBackground(Palette.windowBackground, for: .windowToolbar)
    .toolbarBackground(.visible, for: .windowToolbar)
  }
}

struct DashboardView: View {
  @EnvironmentObject private var settingsStore: SettingsStore
  @EnvironmentObject private var sensors: SensorStore

  /// Below this width the two section columns stack into one.
  private static let twoColumnWidth: CGFloat = 1000

  var body: some View {
    let settings = settingsStore.settings
    let sample = sensors.sample
    let history = sensors.history
    let info = sensors.info
    let unit = settings.temperatureUnit

    GeometryReader { geometry in
      ScrollView {
        VStack(spacing: 16) {
          HStack(alignment: .top, spacing: 16) {
            TemperatureDialCard(
              title: "CPU",
              celsius: sample?.temps["cpu"],
              series: history.map(\.cpuTemp),
              unit: unit,
              detail: "Hottest core \(Format.temperature(sample?.temps["cpuMax"], unit))",
              order: 0)
            TemperatureDialCard(
              title: "GPU",
              celsius: sample?.temps["gpu"],
              series: history.map(\.gpuTemp),
              unit: unit,
              detail:
                "SoC \(Format.temperature(sample?.temps["soc"], unit)) · Hottest \(Format.temperature(sample?.temps["max"], unit))",
              order: 1)
            PowerDialCard(sample: sample, history: history, order: 2)
          }

          if geometry.size.width >= Self.twoColumnWidth {
            HStack(alignment: .top, spacing: 16) {
              VStack(spacing: 16) {
                ThrottlingSection(sample: sample, history: history, order: 3)
                ProcessorSection(sample: sample, info: info, history: history, order: 4)
                PowerSection(sample: sample, history: history, order: 5)
              }
              VStack(spacing: 16) {
                FansSection(sample: sample, history: history, order: 3)
                GraphicsSection(sample: sample, info: info, history: history, unit: unit, order: 4)
                MemorySection(sample: sample, order: 5)
                if let battery = sample?.battery {
                  BatterySection(battery: battery, unit: unit, order: 6)
                }
                ActivitySection(sample: sample, order: 7)
              }
            }
          } else {
            VStack(spacing: 16) {
              ThrottlingSection(sample: sample, history: history, order: 3)
              ProcessorSection(sample: sample, info: info, history: history, order: 4)
              PowerSection(sample: sample, history: history, order: 5)
              FansSection(sample: sample, history: history, order: 6)
              GraphicsSection(sample: sample, info: info, history: history, unit: unit, order: 7)
              MemorySection(sample: sample, order: 8)
              if let battery = sample?.battery {
                BatterySection(battery: battery, unit: unit, order: 9)
              }
              ActivitySection(sample: sample, order: 10)
            }
          }

          SensorsSection(sample: sample, unit: unit, order: 8)
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 24)
      }
    }
  }
}

// MARK: - Hero dials

private struct DialCard<Dial: View, Footer: View>: View {
  let title: String
  let order: Int
  let dial: Dial
  let footer: Footer

  init(
    title: String, order: Int, @ViewBuilder dial: () -> Dial, @ViewBuilder footer: () -> Footer
  ) {
    self.title = title
    self.order = order
    self.dial = dial()
    self.footer = footer()
  }

  var body: some View {
    VStack(spacing: 4) {
      Text(title)
        .font(TextStyle.strong)
        .frame(maxWidth: .infinity, alignment: .leading)
      dial
        .frame(maxWidth: 210)
        .padding(.vertical, 4)
      VStack(spacing: 2) { footer }
        .multilineTextAlignment(.center)
    }
    .padding(.horizontal, 16)
    .padding(.top, 16)
    .padding(.bottom, 20)
    .frame(maxWidth: .infinity)
    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.well))
    .enter(order)
  }
}

private struct RangeCaption: View {
  let text: String?

  var body: some View {
    Text(text ?? "Collecting range…")
      .font(TextStyle.small)
      .foregroundStyle(.tertiary)
      .monospacedDigit()
      .contentTransition(.opacity)
      .motion(.easeOut(duration: 0.2), value: text == nil)
  }
}

struct TemperatureDialCard: View {
  let title: String
  let celsius: Double?
  let series: [Double?]
  let unit: TemperatureUnit
  let detail: String
  let order: Int

  var body: some View {
    let range = valueRange(series)
    DialCard(title: title, order: order) {
      DialView(
        value: celsius.map(unit.convert),
        lower: unit.convert(TemperatureScale.min),
        upper: unit.convert(TemperatureScale.max),
        rangeLow: range.map { unit.convert($0.low) },
        rangeHigh: range.map { unit.convert($0.high) },
        format: Format.wholeNumber,
        unit: "°",
        caption: unit == .fahrenheit ? "FAHRENHEIT" : "CELSIUS")
    } footer: {
      Text(detail)
        .font(TextStyle.small)
        .foregroundStyle(.secondary)
        .monospacedDigit()
      RangeCaption(
        text: range.map {
          "Range \(Format.temperature($0.low, unit)) – \(Format.temperature($0.high, unit))"
        })
    }
  }
}

struct PowerDialCard: View {
  let sample: Sample?
  let history: [HistoryPoint]
  let order: Int

  var body: some View {
    let range = valueRange(history.map(\.packagePower))
    let scaleMax = niceCeiling(max(10, (range?.high ?? 0) * 1.25))

    DialCard(title: "Package power", order: order) {
      DialView(
        value: sample?.power.package,
        lower: 0,
        upper: scaleMax,
        rangeLow: range?.low,
        rangeHigh: range?.high,
        format: Format.powerNumeral,
        unit: "W",
        caption: "OF \(Int(scaleMax)) W")
    } footer: {
      Text(
        sample.map {
          "CPU \(Format.watts($0.power.cpu, digits: 1)) W · GPU \(Format.watts($0.power.gpu, digits: 1)) W"
        } ?? "Reading power…"
      )
      .font(TextStyle.small)
      .foregroundStyle(.secondary)
      .monospacedDigit()
      RangeCaption(
        text: range.map {
          "Range \(Format.watts($0.low, digits: 1)) – \(Format.watts($0.high, digits: 1)) W"
        })
    }
  }
}
