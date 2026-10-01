import Darwin
import Foundation
import IOKit
import notify

func sysctlString(_ name: String) -> String? {
  var size = 0
  guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
  var buffer = [CChar](repeating: 0, count: size)
  guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
  return String(cString: buffer)
}

func sysctlInt(_ name: String) -> Int? {
  var value: Int64 = 0
  var size = MemoryLayout<Int64>.size
  guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
  return Int(value)
}

/// Per-core CPU ticks, differenced between samples.
struct CpuTicks {
  var perCore: [[UInt32]] = []

  static func read() -> CpuTicks {
    var ticks = CpuTicks()
    var cpuCount: natural_t = 0
    var info: processor_info_array_t?
    var infoCount: mach_msg_type_number_t = 0

    guard
      host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount)
        == KERN_SUCCESS,
      let info
    else { return ticks }

    let states = Int(CPU_STATE_MAX)
    for core in 0..<Int(cpuCount) {
      var values: [UInt32] = []
      for state in 0..<states {
        values.append(UInt32(bitPattern: info[core * states + state]))
      }
      ticks.perCore.append(values)
    }

    vm_deallocate(
      mach_task_self_,
      vm_address_t(UInt(bitPattern: info)),
      vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride)
    )
    return ticks
  }
}

func cpuUsage(previous: CpuTicks, current: CpuTicks) -> (
  total: Double, user: Double, sys: Double, idle: Double, cores: [Double]
) {
  guard !current.perCore.isEmpty, previous.perCore.count == current.perCore.count else {
    return (0, 0, 0, 100, [])
  }

  var cores: [Double] = []
  var totalUser = 0.0
  var totalSystem = 0.0
  var totalIdle = 0.0
  var totalAll = 0.0

  for index in 0..<current.perCore.count {
    let now = current.perCore[index]
    let before = previous.perCore[index]
    guard now.count >= 4, before.count >= 4 else { continue }

    let user = Double(now[Int(CPU_STATE_USER)] &- before[Int(CPU_STATE_USER)])
    let system = Double(now[Int(CPU_STATE_SYSTEM)] &- before[Int(CPU_STATE_SYSTEM)])
    let idle = Double(now[Int(CPU_STATE_IDLE)] &- before[Int(CPU_STATE_IDLE)])
    let nice = Double(now[Int(CPU_STATE_NICE)] &- before[Int(CPU_STATE_NICE)])
    let total = user + system + idle + nice

    cores.append(total > 0 ? ((total - idle) / total * 1000).rounded() / 10 : 0)
    totalUser += user + nice
    totalSystem += system
    totalIdle += idle
    totalAll += total
  }

  guard totalAll > 0 else { return (0, 0, 0, 100, cores) }
  return (
    total: ((totalAll - totalIdle) / totalAll * 1000).rounded() / 10,
    user: (totalUser / totalAll * 1000).rounded() / 10,
    sys: (totalSystem / totalAll * 1000).rounded() / 10,
    idle: (totalIdle / totalAll * 1000).rounded() / 10,
    cores: cores
  )
}

func readMemory() -> MemoryReading {
  let total = Double(sysctlInt("hw.memsize") ?? 0)
  var stats = vm_statistics64()
  var count = mach_msg_type_number_t(
    MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride
  )

  let result = withUnsafeMutablePointer(to: &stats) { pointer in
    pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
      host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
    }
  }

  var pageSize: vm_size_t = 0
  host_page_size(mach_host_self(), &pageSize)
  let page = Double(pageSize == 0 ? 16384 : pageSize)

  var swapUsed = 0.0
  var swapTotal = 0.0
  var usage = xsw_usage()
  var usageSize = MemoryLayout<xsw_usage>.size
  if sysctlbyname("vm.swapusage", &usage, &usageSize, nil, 0) == 0 {
    swapUsed = Double(usage.xsu_used)
    swapTotal = Double(usage.xsu_total)
  }

  guard result == KERN_SUCCESS else {
    return MemoryReading(
      total: total, used: 0, appMemory: 0, wired: 0, compressed: 0, cached: 0,
      swapUsed: swapUsed, swapTotal: swapTotal, pressure: 0
    )
  }

  let wired = Double(stats.wire_count) * page
  let compressed = Double(stats.compressor_page_count) * page
  let purgeable = Double(stats.purgeable_count) * page
  let external = Double(stats.external_page_count) * page
  let internalPages = Double(stats.internal_page_count) * page
  let appMemory = max(0, internalPages - purgeable)

  return MemoryReading(
    total: total,
    used: appMemory + wired + compressed,
    appMemory: appMemory,
    wired: wired,
    compressed: compressed,
    cached: external + purgeable,
    swapUsed: swapUsed,
    swapTotal: swapTotal,
    pressure: total > 0 ? ((wired + compressed) / total * 1000).rounded() / 10 : 0
  )
}

func readNetworkCounters() -> (rx: Double, tx: Double) {
  var addresses: UnsafeMutablePointer<ifaddrs>?
  guard getifaddrs(&addresses) == 0 else { return (0, 0) }
  defer { freeifaddrs(addresses) }

  var rx = 0.0
  var tx = 0.0
  var cursor = addresses
  while let entry = cursor {
    defer { cursor = entry.pointee.ifa_next }
    guard entry.pointee.ifa_addr?.pointee.sa_family == UInt8(AF_LINK) else { continue }
    let name = String(cString: entry.pointee.ifa_name)
    guard !name.hasPrefix("lo") else { continue }
    guard let data = entry.pointee.ifa_data?.assumingMemoryBound(to: if_data.self) else { continue }
    rx += Double(data.pointee.ifi_ibytes)
    tx += Double(data.pointee.ifi_obytes)
  }
  return (rx, tx)
}

func readDiskCounters() -> (read: Double, write: Double) {
  var iterator: io_iterator_t = 0
  guard
    IOServiceGetMatchingServices(
      kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iterator
    ) == kIOReturnSuccess
  else { return (0, 0) }
  defer { IOObjectRelease(iterator) }

  var bytesRead = 0.0
  var bytesWritten = 0.0
  while case let entry = IOIteratorNext(iterator), entry != 0 {
    defer { IOObjectRelease(entry) }
    guard
      let statistics = IORegistryEntryCreateCFProperty(
        entry, "Statistics" as CFString, kCFAllocatorDefault, 0
      )?.takeRetainedValue() as? [String: Any]
    else { continue }
    bytesRead += (statistics["Bytes (Read)"] as? NSNumber)?.doubleValue ?? 0
    bytesWritten += (statistics["Bytes (Write)"] as? NSNumber)?.doubleValue ?? 0
  }
  return (bytesRead, bytesWritten)
}

func readGpuUtilization() -> Double? {
  var iterator: io_iterator_t = 0
  guard
    IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator)
      == kIOReturnSuccess
  else { return nil }
  defer { IOObjectRelease(iterator) }

  while case let entry = IOIteratorNext(iterator), entry != 0 {
    defer { IOObjectRelease(entry) }
    guard
      let statistics = IORegistryEntryCreateCFProperty(
        entry, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0
      )?.takeRetainedValue() as? [String: Any],
      let utilization = statistics["Device Utilization %"] as? NSNumber
    else { continue }
    return utilization.doubleValue
  }
  return nil
}

func readBattery() -> BatteryReading? {
  let service = IOServiceGetMatchingService(
    kIOMainPortDefault, IOServiceMatching("AppleSmartBattery")
  )
  guard service != 0 else { return nil }
  defer { IOObjectRelease(service) }

  var unmanaged: Unmanaged<CFMutableDictionary>?
  guard
    IORegistryEntryCreateCFProperties(service, &unmanaged, kCFAllocatorDefault, 0)
      == kIOReturnSuccess,
    let properties = unmanaged?.takeRetainedValue() as? [String: Any]
  else { return nil }

  func number(_ key: String) -> Double? { (properties[key] as? NSNumber)?.doubleValue }
  let batteryData = properties["BatteryData"] as? [String: Any]
  func nested(_ key: String) -> Double? { (batteryData?[key] as? NSNumber)?.doubleValue }

  let voltage = number("Voltage") ?? 0
  let amperage = number("Amperage") ?? 0
  let designCapacity = number("DesignCapacity") ?? nested("DesignCapacity")
  let rawMaxCapacity = number("AppleRawMaxCapacity") ?? nested("FccComp1")

  var health: Double?
  if let designCapacity, designCapacity > 0, let rawMaxCapacity {
    health = (rawMaxCapacity / designCapacity * 1000).rounded() / 10
  }

  var temperature: Double?
  if let raw = number("Temperature"), raw > 0 {
    temperature = (raw / 10).rounded() / 10
  }

  var watts: Double?
  if let value = finite(abs(voltage * amperage) / 1_000_000) {
    watts = (value * 100).rounded() / 100
  }

  return BatteryReading(
    percent: number("CurrentCapacity"),
    charging: (properties["IsCharging"] as? Bool) ?? false,
    externalPower: (properties["ExternalConnected"] as? Bool) ?? false,
    temperature: temperature,
    cycleCount: (number("CycleCount") ?? nested("CycleCount")).map { Int($0) },
    healthPercent: health,
    watts: watts,
    designCapacity: designCapacity.map { Int($0) },
    maxCapacity: rawMaxCapacity.map { Int($0) }
  )
}

/// DVFS frequency tables published by the power manager registry node.
func readVoltageStates(_ key: String) -> [Double] {
  var iterator: io_iterator_t = 0
  guard
    IOServiceGetMatchingServices(
      kIOMainPortDefault, IOServiceMatching("AppleARMIODevice"), &iterator
    ) == kIOReturnSuccess
  else { return [] }
  defer { IOObjectRelease(iterator) }

  while case let entry = IOIteratorNext(iterator), entry != 0 {
    defer { IOObjectRelease(entry) }

    var nameBuffer = [CChar](repeating: 0, count: 128)
    guard IORegistryEntryGetName(entry, &nameBuffer) == kIOReturnSuccess,
      String(cString: nameBuffer) == "pmgr"
    else { continue }

    guard
      let data = IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?
        .takeRetainedValue() as? Data
    else { continue }

    var frequencies: [Double] = []
    data.withUnsafeBytes { raw in
      let pairs = raw.bindMemory(to: UInt32.self)
      var index = 0
      while index + 1 < pairs.count {
        let hertz = Double(pairs[index])
        if hertz > 0 { frequencies.append((hertz / 1_000_000).rounded()) }
        index += 2
      }
    }
    if !frequencies.isEmpty { return frequencies }
  }
  return []
}

func readGpuCoreCount() -> Int? {
  var iterator: io_iterator_t = 0
  guard
    IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AGXAccelerator"), &iterator)
      == kIOReturnSuccess
  else { return nil }
  defer { IOObjectRelease(iterator) }

  while case let entry = IOIteratorNext(iterator), entry != 0 {
    defer { IOObjectRelease(entry) }
    if let value = IORegistryEntryCreateCFProperty(
      entry, "gpu-core-count" as CFString, kCFAllocatorDefault, 0
    )?.takeRetainedValue() as? NSNumber {
      return value.intValue
    }
  }
  return nil
}

func systemUptimeSeconds() -> Double {
  var boot = timeval()
  var size = MemoryLayout<timeval>.size
  guard sysctlbyname("kern.boottime", &boot, &size, nil, 0) == 0 else { return 0 }
  return max(0, Date().timeIntervalSince1970 - Double(boot.tv_sec))
}

func loadAverages() -> [Double] {
  var values = [Double](repeating: 0, count: 3)
  guard getloadavg(&values, 3) == 3 else { return [0, 0, 0] }
  return values.map { ($0 * 100).rounded() / 100 }
}

/// Token for the same notify(3) key powermetrics reads for "Current pressure level".
private let thermalPressureToken: Int32? = {
  var token: Int32 = 0
  let status = notify_register_check("com.apple.system.thermalpressurelevel", &token)
  return status == 0 ? token : nil
}()

func thermalPressureLevel() -> String {
  guard let token = thermalPressureToken else { return "unknown" }
  var state: UInt64 = 0
  guard notify_get_state(token, &state) == 0 else { return "unknown" }

  switch state {
  case 0: return "nominal"
  case 1: return "moderate"
  case 2: return "heavy"
  case 3: return "trapping"
  case 4: return "sleeping"
  default: return "unknown"
  }
}

func thermalPressureLabel() -> String {
  switch ProcessInfo.processInfo.thermalState {
  case .nominal: return "nominal"
  case .fair: return "fair"
  case .serious: return "serious"
  case .critical: return "critical"
  @unknown default: return "unknown"
  }
}
