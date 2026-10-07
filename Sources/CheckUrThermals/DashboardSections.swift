import SwiftUI
import ThermalSensors

private let cpuColor = Palette.blue
private let gpuColor = Palette.purple
private let aneColor = Palette.magenta
private let dramColor = Palette.green
private let packageColor = Palette.orange

// MARK: - Throttling

struct ThrottlingSection: View {
  let sample: Sample?
  let history: [HistoryPoint]
  let order: Int

  private var clocks: [ClockHeadroom] {
    guard let sample else { return [] }
    var result = sample.cpu.clusters.map { cluster in
      ClockHeadroom(
        label: clusterLabel(cluster),
        freqMHz: cluster.freqMHz,
        maxFreqMHz: cluster.maxFreqMHz,
        activeRatio: cluster.activeRatio,
        canBeLimited: cluster.name != "ecpu")
    }
    result.append(
      ClockHeadroom(
        label: "GPU",
        freqMHz: sample.gpu.freqMHz,
        maxFreqMHz: sample.gpu.maxFreqMHz,
        activeRatio: (sample.gpu.usage ?? 0) / 100,
        canBeLimited: true))
    return result
  }

  private var summary: String {
    guard let sample else { return "Reading thermal state…" }
    var text = pressureInfo(sample.throttle.pressureLevel).summary
    if sample.throttle.lowPowerMode { text += " Low Power Mode is on, which caps clock speeds." }
    return text
  }

  var body: some View {
    let throttle = sample?.throttle
    let pressure = pressureInfo(throttle?.pressureLevel)
    let throttledShare =
      history.isEmpty
      ? 0 : Double(history.filter(\.throttled).count) / Double(history.count)
    let minutes = historyMinutes(history)
    let clocks = self.clocks
    let limited = clocks.filter(\.limited)

    SectionCard(
      "Throttling",
      meta: minutes > 0 ? "Last \(minutes) min" : nil,
      accessory: sample == nil ? nil : AnyView(Badge(pressure.label, tone: pressure.tone)),
      order: order
    ) {
      Text(summary)
        .font(TextStyle.body)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)

      VStack(spacing: 8) {
        MetricRow(label: "Pressure level", value: sample == nil ? "--" : pressure.label)
        MetricRow(label: "Thermal state", value: thermalStateLabel(throttle?.thermalState))
        MetricRow(
          label: "Low Power Mode",
          value: throttle.map { $0.lowPowerMode ? "On" : "Off" } ?? "--",
          valueColor: throttle?.lowPowerMode == true ? Palette.orange : nil)
        MetricRow(
          label: "Time throttled",
          value: "\(Format.percent(throttledShare * 100))%",
          ratio: throttledShare,
          color: throttledShare > 0 ? Palette.orange : Palette.green)
      }

      Subheading("Clock headroom")
      VStack(spacing: 8) {
        ForEach(clocks) { clock in
          MetricRow(
            label: clock.label,
            value: clock.freqMHz == nil
              ? "Idle"
              : "\(Format.frequency(clock.freqMHz)) of \(Format.frequency(clock.maxFreqMHz))",
            ratio: clock.ratio ?? 0,
            color: clock.limited ? Palette.orange : Palette.blue,
            valueColor: clock.limited ? Palette.orange : nil)
        }
      }

      Text(
        limited.isEmpty
          ? "Clocks below peak at light load are normal power saving. Throttling shows up as low clocks while the chip is busy."
          : "\(limited.map(\.label).joined(separator: " and ")) \(limited.count == 1 ? "is" : "are") busy but running well below peak clocks, a sign of thermal or power limiting."
      )
      .font(TextStyle.small)
      .foregroundStyle(.tertiary)
      .fixedSize(horizontal: false, vertical: true)
    }
  }
}

// MARK: - Fans

struct FanRow: View {
  let fan: FanReading
  /// Seconds between samples; the bar glides across each one.
  let interval: Double

  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  init(fan: FanReading, interval: Double) {
    self.fan = fan
    self.interval = interval
  }

  var body: some View {
    let off = fan.rpm < 1
    let ratio = off || fan.maxRpm <= 0 ? 0 : fan.rpm / fan.maxRpm
    let marker: Double? =
      (fan.targetRpm ?? 0) > 0 && fan.maxRpm > 0 ? (fan.targetRpm ?? 0) / fan.maxRpm : nil
    // Ease to each reading over part of the interval, then rest. (A linear glide across
    // the whole interval kept the window animating, and redrawing, nonstop.)
    let glide = Animation.smooth(duration: clamp(interval * 0.6, 0.3, 0.8))
    let numbers: Animation? = reduceMotion ? nil : .smooth(duration: 0.5)

    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .firstTextBaseline, spacing: 12) {
        Text(off ? fan.name : "\(fan.name) · \(Format.percent(ratio * 100))% of max")
          .font(TextStyle.body)
          .foregroundStyle(.secondary)
          .lineLimit(1)
          .contentTransition(.numericText(value: ratio))
          .animation(numbers, value: Int((ratio * 100).rounded()))
        Spacer(minLength: 8)
        HStack(spacing: 6) {
          SpinningFan(ratio: off ? 0 : ratio)
            .foregroundStyle(.tertiary)
          Text(off ? "Off" : Format.rpm(fan.rpm))
            .font(TextStyle.large)
            .monospacedDigit()
            .contentTransition(.numericText(value: fan.rpm))
            .animation(numbers, value: fan.rpm)
        }
      }
      MeterBar(
        ratio: ratio,
        color: ratio >= 0.8 ? Palette.orange : Palette.blue,
        marker: marker,
        motion: glide)
      HStack {
        Text("Min \(Format.rpm(fan.minRpm))")
        Spacer()
        if let target = fan.targetRpm {
          Text("Target \(target < 1 ? "off" : Format.rpm(target))")
            .contentTransition(.numericText(value: target))
            .animation(numbers, value: target)
          Spacer()
        }
        Text("Max \(Format.rpm(fan.maxRpm))")
      }
      .font(TextStyle.small)
      .foregroundStyle(.tertiary)
      .monospacedDigit()
    }
  }
}

struct FansSection: View {
  let sample: Sample?
  let history: [HistoryPoint]
  let order: Int

  var body: some View {
    if let sample {
      if sample.fans.isEmpty {
        SectionCard("Fans", meta: "None reported", order: order) {
          Text(
            "No fans reported. This Mac either cools passively or its fan controller isn't readable."
          )
          .font(TextStyle.body)
          .foregroundStyle(.secondary)
        }
      } else {
        let fans = sample.fans
        let manual = fans.contains { $0.mode == "manual" }
        SectionCard(
          "Fans",
          meta: "\(fans.count) fan\(fans.count == 1 ? "" : "s")",
          accessory: AnyView(Badge(manual ? "Manual" : "Automatic", tone: manual ? .orange : .secondary)),
          order: order
        ) {
          FanControlsView(sample: sample)
          ForEach(fans, id: \.name) { fan in
            FanRow(fan: fan, interval: sample.intervalSeconds)
          }
          Sparkline(values: history.map(\.fanRpm), color: cpuColor, floor: 0)
          if fans.allSatisfy({ $0.rpm < 1 }) {
            Text(
              "The fans are stopped. Apple silicon keeps them off until the chip actually needs cooling."
            )
            .font(TextStyle.small)
            .foregroundStyle(.tertiary)
          }
        }
      }
    } else {
      SectionCard("Fans", order: order) {
        Text("Reading fans…").font(TextStyle.body).foregroundStyle(.tertiary)
      }
    }
  }
}

// MARK: - Processor

private struct CoreMeter: View {
  let level: Double
  let color: Color

  var body: some View {
    GeometryReader { geometry in
      ZStack(alignment: .bottom) {
        Rectangle().fill(Palette.track)
        Rectangle()
          .fill(color)
          .frame(height: geometry.size.height * clamp(level, 0, 100) / 100)
      }
      .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
    .frame(height: 48)
    .animation(.smooth(duration: 0.45), value: level)
  }
}

private struct CoreGrid: View {
  let cores: [Double]
  let efficiencyCores: Int

  var body: some View {
    let columns = Array(
      repeating: GridItem(.flexible(), spacing: 6), count: max(1, min(cores.count, 12)))
    LazyVGrid(columns: columns, spacing: 8) {
      ForEach(Array(cores.enumerated()), id: \.offset) { entry in
        let index = entry.offset
        let usage = entry.element
        let isEfficiency = index < efficiencyCores
        let name =
          efficiencyCores == 0
          ? "\(index + 1)" : isEfficiency ? "E\(index + 1)" : "P\(index - efficiencyCores + 1)"
        VStack(spacing: 4) {
          CoreMeter(level: usage, color: Tone.load(usage).color)
          Text(name).font(TextStyle.small).foregroundStyle(.tertiary)
        }
        .help("\(isEfficiency ? "Efficiency" : "Performance") core · \(Format.percent(usage))%")
      }
    }
  }
}

struct ProcessorSection: View {
  let sample: Sample?
  let info: StaticInfo?
  let history: [HistoryPoint]
  let order: Int

  var body: some View {
    let cores = sample?.cpu.cores ?? []
    SectionCard(
      "Processor",
      meta: sample.map { "Load " + $0.loadAverage.map { Format.fixed($0, 2) }.joined(separator: " · ") },
      order: order
    ) {
      VStack(spacing: 8) {
        MetricRow(
          label: "Total",
          value: "\(Format.percent(sample?.cpu.usage))%",
          ratio: (sample?.cpu.usage ?? 0) / 100,
          color: Tone.load(sample?.cpu.usage).color)
        MetricRow(
          label: "User · System",
          value: sample.map {
            "\(Format.percent($0.cpu.user))% · \(Format.percent($0.cpu.sys))%"
          } ?? "--")
        ForEach(sample?.cpu.clusters ?? [], id: \.name) { cluster in
          MetricRow(
            label: clusterLabel(cluster),
            value:
              "\(Format.percent(cluster.activeRatio * 100))% · \(Format.frequency(cluster.freqMHz))",
            ratio: cluster.activeRatio,
            color: cpuColor)
        }
      }
      Sparkline(values: history.map { $0.cpuUsage }, color: cpuColor, floor: 0)
      if !cores.isEmpty {
        Subheading("Per core")
        CoreGrid(cores: cores, efficiencyCores: info?.efficiencyCores ?? 0)
      }
    }
  }
}

// MARK: - Graphics

struct GraphicsSection: View {
  let sample: Sample?
  let info: StaticInfo?
  let history: [HistoryPoint]
  let unit: TemperatureUnit
  let order: Int

  var body: some View {
    SectionCard("Graphics", meta: info?.gpuCores.map { "\($0) cores" }, order: order) {
      VStack(spacing: 8) {
        MetricRow(
          label: "Utilisation",
          value: "\(Format.percent(sample?.gpu.usage))%",
          ratio: (sample?.gpu.usage ?? 0) / 100,
          color: gpuColor)
        MetricRow(
          label: "Frequency",
          value:
            "\(Format.frequency(sample?.gpu.freqMHz)) of \(Format.frequency(sample?.gpu.maxFreqMHz))"
        )
        MetricRow(
          label: "Temperature", value: Format.temperature(sample?.temps["gpu"], unit, digits: 1))
        MetricRow(label: "Power", value: "\(Format.watts(sample?.power.gpu)) W")
      }
      Sparkline(values: history.map(\.gpuUsage), color: gpuColor, floor: 0)
    }
  }
}

// MARK: - Power

struct PowerSection: View {
  let sample: Sample?
  let history: [HistoryPoint]
  let order: Int

  var body: some View {
    if let sample, sample.power.package == nil {
      SectionCard("Power", meta: "Unavailable", order: order) {
        Text("The energy counters could not be read on this Mac.")
          .font(TextStyle.body)
          .foregroundStyle(.secondary)
      }
    } else {
      let power = sample?.power
      let packageWatts = power?.package ?? 0
      let share = { (watts: Double?) -> Double in
        guard packageWatts > 0, let watts else { return 0 }
        return watts / packageWatts
      }

      SectionCard("Power", meta: "\(Format.watts(power?.package)) W package", order: order) {
        VStack(spacing: 8) {
          MetricRow(
            label: "CPU", value: "\(Format.watts(power?.cpu)) W", ratio: share(power?.cpu),
            color: cpuColor)
          MetricRow(
            label: "GPU", value: "\(Format.watts(power?.gpu)) W", ratio: share(power?.gpu),
            color: gpuColor)
          MetricRow(
            label: "Neural Engine", value: "\(Format.watts(power?.ane)) W",
            ratio: share(power?.ane), color: aneColor)
          MetricRow(
            label: "Memory", value: "\(Format.watts(power?.dram)) W", ratio: share(power?.dram),
            color: dramColor)
          if let system = power?.system {
            MetricRow(label: "Whole system", value: "\(Format.watts(system)) W")
          }
        }
        Sparkline(values: history.map(\.packagePower), color: packageColor, floor: 0)
      }
    }
  }
}

// MARK: - Memory

struct MemorySection: View {
  let sample: Sample?
  let order: Int

  var body: some View {
    let memory = sample?.memory
    let usedRatio = memory.map { $0.total > 0 ? $0.used / $0.total : 0 } ?? 0

    SectionCard(
      "Memory",
      meta: memory.map { "\(Format.bytes($0.used)) of \(Format.bytes($0.total))" },
      order: order
    ) {
      VStack(spacing: 8) {
        MetricRow(
          label: "Used",
          value: "\(Format.percent(usedRatio * 100))%",
          ratio: usedRatio,
          color: Tone.load(usedRatio * 100).color)
        MetricRow(
          label: "Pressure",
          value: "\(Format.percent(memory?.pressure))%",
          ratio: (memory?.pressure ?? 0) / 100,
          color: Tone.load(memory?.pressure).color)
        MetricRow(label: "App memory", value: Format.bytes(memory?.appMemory ?? 0))
        MetricRow(label: "Wired", value: Format.bytes(memory?.wired ?? 0))
        MetricRow(label: "Compressed", value: Format.bytes(memory?.compressed ?? 0))
        MetricRow(label: "Cached files", value: Format.bytes(memory?.cached ?? 0))
        MetricRow(
          label: "Swap",
          value: memory.map { "\(Format.bytes($0.swapUsed)) of \(Format.bytes($0.swapTotal))" }
            ?? "--")
      }
    }
  }
}

// MARK: - Battery

struct BatterySection: View {
  let battery: BatteryReading
  let unit: TemperatureUnit
  let order: Int

  var body: some View {
    let state =
      battery.charging ? "Charging" : battery.externalPower ? "On power adapter" : "On battery"

    SectionCard("Battery", meta: state, order: order) {
      VStack(spacing: 8) {
        MetricRow(
          label: "Charge",
          value: "\(Format.percent(battery.percent))%",
          ratio: (battery.percent ?? 0) / 100,
          color: (battery.percent ?? 100) < 20 ? Palette.red : Palette.green)
        MetricRow(label: "Draw", value: "\(Format.watts(battery.watts)) W")
        MetricRow(
          label: "Temperature", value: Format.temperature(battery.temperature, unit, digits: 1))
        MetricRow(label: "Health", value: "\(Format.percent(battery.healthPercent, digits: 1))%")
        MetricRow(label: "Cycle count", value: battery.cycleCount.map { "\($0)" } ?? "--")
      }
    }
  }
}

// MARK: - Activity

struct ActivitySection: View {
  let sample: Sample?
  let order: Int

  var body: some View {
    SectionCard(
      "Activity", meta: sample.map { "Up \(Format.uptime($0.uptimeSeconds))" }, order: order
    ) {
      VStack(spacing: 8) {
        MetricRow(label: "Network in", value: Format.rate(sample?.network.readBytes ?? 0))
        MetricRow(label: "Network out", value: Format.rate(sample?.network.writeBytes ?? 0))
        MetricRow(label: "Disk read", value: Format.rate(sample?.disk.readBytes ?? 0))
        MetricRow(label: "Disk write", value: Format.rate(sample?.disk.writeBytes ?? 0))
      }
    }
  }
}

// MARK: - Thermal sensors

struct SensorsSection: View {
  let sample: Sample?
  let unit: TemperatureUnit
  let order: Int

  var body: some View {
    let rows = aggregateSensors(sample?.sensors ?? [])

    SectionCard(
      "Thermal sensors", meta: sample.map { _ in "\(rows.count) reporting" } ?? "Loading",
      order: order
    ) {
      if rows.isEmpty {
        Text(sample == nil ? "Reading sensors…" : "No thermal sensors are reporting on this Mac.")
          .font(TextStyle.body)
          .foregroundStyle(.secondary)
      } else {
        VStack(spacing: 0) {
          HStack {
            Text("Sensor").frame(maxWidth: .infinity, alignment: .leading)
            Text("Group").frame(width: 120, alignment: .leading)
            Text("Reading").frame(width: 80, alignment: .trailing)
          }
          .font(TextStyle.smallStrong)
          .foregroundStyle(.tertiary)
          .padding(.bottom, 6)

          ForEach(rows) { sensor in
            Divider().opacity(0.6)
            HStack {
              Text(sensor.name)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
              Text(sensorGroupLabel(sensor.group))
                .foregroundStyle(.tertiary)
                .frame(width: 120, alignment: .leading)
              Text(Format.temperature(sensor.value, unit, digits: 1))
                .foregroundStyle(temperatureColor(sensor.value))
                .monospacedDigit()
                .frame(width: 80, alignment: .trailing)
            }
            .font(TextStyle.body)
            .padding(.vertical, 6)
          }
        }
      }
    }
  }
}
