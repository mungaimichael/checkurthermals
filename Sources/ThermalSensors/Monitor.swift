import Foundation

/// How much a sample reads. `.light` is for when no window shows the readings (only
/// the menu bar readout, widget and fan control use them): it skips the network and
/// disk counters, which only the dashboard shows, and refreshes the battery rarely.
public enum SampleDetail {
  case full
  case light
}

/// Collects one coherent snapshot per interval by differencing hardware counters.
public final class Monitor {
  private let hid = HIDThermalSensors()
  private let smc = SMCReader()
  private let ioReport = IOReportReader()

  private var ioReportReady = false
  private var previousTicks = CpuTicks.read()
  private var previousNetwork = readNetworkCounters()
  private var previousDisk = readDiskCounters()
  private var previousTime = Date().timeIntervalSince1970
  // Throughput is differenced only on full samples, so it keeps its own clock.
  private var previousCountersTime = Date().timeIntervalSince1970
  private var lastNetworkRate = ThroughputReading(readBytes: 0, writeBytes: 0)
  private var lastDiskRate = ThroughputReading(readBytes: 0, writeBytes: 0)

  // Copying the battery's registry entry is one of the costlier reads and it changes
  // slowly, so it's cached.
  private var cachedBattery: BatteryReading?
  private var batteryReadTime = -Double.infinity

  private lazy var eCoreFrequencies = readVoltageStates("voltage-states1-sram")
  private lazy var pCoreFrequencies = readVoltageStates("voltage-states5-sram")
  private lazy var gpuFrequencies = readVoltageStates("voltage-states9")

  public init() {
    ioReportReady =
      ioReport?.subscribe(to: [
        ("Energy Model", nil),
        ("CPU Stats", "CPU Complex Performance States"),
        ("GPU Stats", "GPU Performance States"),
      ]) ?? false
  }

  public var capabilities: [String] {
    var list: [String] = ["cpu", "memory", "network", "disk"]
    if hid != nil { list.append("temperature") }
    if smc != nil { list.append("smc") }
    if ioReportReady { list.append("power") }
    if readBattery() != nil { list.append("battery") }
    return list
  }

  public var sensorCount: Int { hid?.count ?? 0 }
  public var hasFans: Bool { !(smc?.fans().isEmpty ?? true) }

  public func sample(detail: SampleDetail = .full) -> Sample {
    let now = Date().timeIntervalSince1970
    let elapsed = max(0.05, now - previousTime)
    previousTime = now

    // ── CPU load ───────────────────────────────────────────────────────
    let ticks = CpuTicks.read()
    let usage = cpuUsage(previous: previousTicks, current: ticks)
    previousTicks = ticks

    // ── IOReport: energy counters and DVFS residencies ─────────────────
    let items = ioReportReady ? (ioReport?.delta(keeping: Self.isUsedChannel) ?? []) : []
    var cpuJoules = 0.0
    var gpuJoules = 0.0
    var gpuFallbackJoules = 0.0
    var aneJoules = 0.0
    var dramJoules = 0.0
    var sawEnergy = false
    var sawGpuEnergy = false

    var eResidency: [(String, Int64)] = []
    var pResidency: [(String, Int64)] = []
    var gpuResidency: [(String, Int64)] = []

    for item in items {
      if item.group == "Energy Model" {
        guard let joules = energyToJoules(item.value, unit: item.unit) else { continue }
        // Energy Model publishes per-core, per-complex and rolled-up channels; only the
        // rolled-up ones are summed so nothing is counted twice.
        switch item.channel {
        case "CPU Energy":
          cpuJoules += joules
          sawEnergy = true
        case "GPU Energy":
          gpuJoules += joules
          sawGpuEnergy = true
          sawEnergy = true
        case "GPU0", "GPU SRAM0":
          gpuFallbackJoules += joules
        default:
          if item.channel.hasPrefix("ANE") {
            aneJoules += joules
            sawEnergy = true
          } else if item.channel.hasPrefix("DRAM") {
            dramJoules += joules
            sawEnergy = true
          }
        }
        continue
      }

      guard !item.states.isEmpty else { continue }
      if item.subgroup == "GPU Performance States", item.channel == "GPUPH" {
        gpuResidency = merge(gpuResidency, item.states)
      } else if item.subgroup == "CPU Complex Performance States" {
        // ECPU / PCPU / PCPU1 are the complexes; ECPM / PCPM mirror them.
        guard Self.complexChannel.firstMatch(
          in: item.channel,
          range: NSRange(item.channel.startIndex..., in: item.channel)
        ) != nil else { continue }

        if item.channel.hasPrefix("E") {
          eResidency = merge(eResidency, item.states)
        } else {
          pResidency = merge(pResidency, item.states)
        }
      }
    }

    if !sawGpuEnergy, gpuFallbackJoules > 0 {
      gpuJoules = gpuFallbackJoules
      sawEnergy = true
    }

    var clusters: [ClusterReading] = []
    if let cluster = cluster(
      name: "ecpu", label: "E-CORES", states: eResidency, frequencies: eCoreFrequencies
    ) {
      clusters.append(cluster)
    }
    if let cluster = cluster(
      name: "pcpu", label: "P-CORES", states: pResidency, frequencies: pCoreFrequencies
    ) {
      clusters.append(cluster)
    }

    let gpuCluster = cluster(
      name: "gpu", label: "GPU", states: gpuResidency, frequencies: gpuFrequencies
    )

    // ── Power ──────────────────────────────────────────────────────────
    let batteryMaxAge: Double = detail == .full ? 5 : 60
    if now - batteryReadTime >= batteryMaxAge {
      cachedBattery = readBattery()
      batteryReadTime = now
    }
    let battery = cachedBattery
    let power = PowerReading(
      cpu: sawEnergy ? round2(cpuJoules / elapsed) : nil,
      gpu: sawEnergy ? round2(gpuJoules / elapsed) : nil,
      ane: sawEnergy ? round2(aneJoules / elapsed) : nil,
      dram: sawEnergy ? round2(dramJoules / elapsed) : nil,
      package: sawEnergy
        ? round2((cpuJoules + gpuJoules + aneJoules + dramJoules) / elapsed) : nil,
      system: battery?.watts
    )

    // ── Temperatures ───────────────────────────────────────────────────
    var sensors = hid?.read() ?? []
    if let batteryTemperature = battery?.temperature,
      sensors.allSatisfy({ $0.group != "battery" })
    {
      sensors.append(SensorReading(name: "Battery", value: batteryTemperature, group: "battery"))
    }

    // ── Throughput (dashboard only) ────────────────────────────────────
    if detail == .full {
      let network = readNetworkCounters()
      let disk = readDiskCounters()
      let span = max(0.05, now - previousCountersTime)
      lastNetworkRate = ThroughputReading(
        readBytes: max(0, network.rx - previousNetwork.rx) / span,
        writeBytes: max(0, network.tx - previousNetwork.tx) / span
      )
      lastDiskRate = ThroughputReading(
        readBytes: max(0, disk.read - previousDisk.read) / span,
        writeBytes: max(0, disk.write - previousDisk.write) / span
      )
      previousNetwork = network
      previousDisk = disk
      previousCountersTime = now
    }
    let networkRate = lastNetworkRate
    let diskRate = lastDiskRate

    var gpuUsage = gpuCluster.map { $0.activeRatio * 100 }
    if gpuUsage == nil { gpuUsage = readGpuUtilization() }

    return Sample(
      timestamp: now * 1000,
      intervalSeconds: (elapsed * 1000).rounded() / 1000,
      sensors: sensors,
      temps: aggregate(sensors),
      fans: smc?.fans() ?? [],
      power: power,
      cpu: CpuReading(
        usage: usage.total,
        user: usage.user,
        sys: usage.sys,
        idle: usage.idle,
        cores: usage.cores,
        clusters: clusters
      ),
      gpu: GpuReading(
        usage: round2(gpuUsage),
        freqMHz: gpuCluster?.freqMHz,
        maxFreqMHz: gpuCluster?.maxFreqMHz ?? gpuFrequencies.last
      ),
      memory: readMemory(),
      battery: battery,
      network: networkRate,
      disk: diskRate,
      throttle: ThrottleReading(
        pressureLevel: thermalPressureLevel(),
        thermalState: thermalPressureLabel(),
        lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled
      ),
      uptimeSeconds: systemUptimeSeconds().rounded(),
      loadAverage: loadAverages()
    )
  }

  // MARK: - Helpers

  private static let complexChannel = try! NSRegularExpression(pattern: "^[EP]CPU[0-9]*$")

  /// The IOReport channels `sample()` actually uses; everything else is skipped
  /// before it's decoded.
  private static func isUsedChannel(group: String, channel: String) -> Bool {
    switch group {
    case "Energy Model":
      return channel == "CPU Energy" || channel == "GPU Energy" || channel == "GPU0"
        || channel == "GPU SRAM0" || channel.hasPrefix("ANE") || channel.hasPrefix("DRAM")
    case "GPU Stats":
      return channel == "GPUPH"
    case "CPU Stats":
      return complexChannel.firstMatch(
        in: channel, range: NSRange(channel.startIndex..., in: channel)) != nil
    default:
      return false
    }
  }

  private func round2(_ value: Double?) -> Double? {
    guard let value = finite(value) else { return nil }
    return (value * 100).rounded() / 100
  }

  private func merge(
    _ accumulated: [(String, Int64)], _ states: [(name: String, residency: Int64)]
  ) -> [(String, Int64)] {
    guard !accumulated.isEmpty else { return states.map { ($0.name, $0.residency) } }
    guard accumulated.count == states.count else { return accumulated }
    return accumulated.enumerated().map { index, entry in
      (entry.0, entry.1 + states[index].residency)
    }
  }

  private func isIdleState(_ name: String) -> Bool {
    let upper = name.uppercased()
    return upper.hasPrefix("IDLE") || upper.hasPrefix("DOWN") || upper.hasPrefix("OFF")
  }

  private func cluster(
    name: String, label: String, states: [(String, Int64)], frequencies: [Double]
  ) -> ClusterReading? {
    guard !states.isEmpty else { return nil }

    // The DVFS table sometimes carries one more entry than IOReport reports states for.
    let activeStateCount = states.filter { !isIdleState($0.0) }.count
    let table =
      frequencies.count == activeStateCount + 1 ? Array(frequencies.dropFirst()) : frequencies

    var idleResidency = 0.0
    var activeResidency = 0.0
    var weightedFrequency = 0.0
    var activeIndex = 0

    for state in states {
      let residency = Double(max(0, state.1))
      if isIdleState(state.0) {
        idleResidency += residency
      } else {
        activeResidency += residency
        if !table.isEmpty {
          weightedFrequency += residency * table[min(activeIndex, table.count - 1)]
        }
        activeIndex += 1
      }
    }

    let total = idleResidency + activeResidency
    guard total > 0 else { return nil }

    var averageFrequency: Double?
    if activeResidency > 0, !table.isEmpty {
      averageFrequency = (weightedFrequency / activeResidency).rounded()
    }

    return ClusterReading(
      name: name,
      label: label,
      activeRatio: (activeResidency / total * 10000).rounded() / 10000,
      freqMHz: averageFrequency,
      maxFreqMHz: table.last
    )
  }

  private func aggregate(_ sensors: [SensorReading]) -> [String: Double] {
    var buckets: [String: [Double]] = [:]
    for sensor in sensors {
      buckets[sensor.group, default: []].append(sensor.value)
    }

    func average(_ values: [Double]?) -> Double? {
      guard let values, !values.isEmpty else { return nil }
      return (values.reduce(0, +) / Double(values.count) * 10).rounded() / 10
    }

    var result: [String: Double] = [:]
    for (group, values) in buckets {
      if let value = average(values) { result[group] = value }
    }

    let coreValues =
      (buckets["pcpu"] ?? []) + (buckets["ecpu"] ?? []) + (buckets["cpuDie"] ?? [])
    if let cpu = average(coreValues) {
      result["cpu"] = cpu
      result["cpuMax"] = coreValues.max() ?? cpu
    } else if let soc = result["soc"] {
      result["cpu"] = soc
      result["cpuMax"] = soc
    }

    // The calibration reference is not a real hot spot, so it never wins "max".
    if let peak = sensors.filter({ $0.group != "cal" }).map({ $0.value }).max() {
      result["max"] = peak
    }
    return result
  }
}

extension Monitor {
  /// One-shot hardware description (what the old sidecar printed for `--info`).
  public func staticInfo() -> StaticInfo {
    StaticInfo(
      modelIdentifier: sysctlString("hw.model") ?? "Mac",
      chip: sysctlString("machdep.cpu.brand_string") ?? "Apple Silicon",
      cpuCores: sysctlInt("hw.ncpu") ?? 0,
      performanceCores: sysctlInt("hw.perflevel0.logicalcpu") ?? 0,
      efficiencyCores: sysctlInt("hw.perflevel1.logicalcpu") ?? 0,
      gpuCores: readGpuCoreCount(),
      memoryBytes: Double(sysctlInt("hw.memsize") ?? 0),
      osVersion: ProcessInfo.processInfo.operatingSystemVersionString,
      // ProcessInfo.hostName can stall for seconds on a reverse-DNS lookup, holding
      // back the first reading; the kernel's copy is instant.
      hostName: sysctlString("kern.hostname") ?? "",
      hasFans: hasFans,
      sensorCount: sensorCount,
      capabilities: capabilities
    )
  }
}
