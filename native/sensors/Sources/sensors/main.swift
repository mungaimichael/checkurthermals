import Foundation

setvbuf(stdout, nil, _IOLBF, 0)

let arguments = CommandLine.arguments

func argumentValue(_ flag: String) -> String? {
  guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
  return arguments[index + 1]
}

// Root fan-control service installed as a LaunchDaemon; never returns.
if arguments.contains("--fan-daemon") {
  runFanDaemon(allowedUid: argumentValue("--allowed-uid").flatMap { uid_t($0) } ?? 0)
}

let monitor = Monitor()

if arguments.contains("--info") {
  emit(
    StaticInfo(
      modelIdentifier: sysctlString("hw.model") ?? "Mac",
      chip: sysctlString("machdep.cpu.brand_string") ?? "Apple Silicon",
      cpuCores: sysctlInt("hw.ncpu") ?? 0,
      performanceCores: sysctlInt("hw.perflevel0.logicalcpu") ?? 0,
      efficiencyCores: sysctlInt("hw.perflevel1.logicalcpu") ?? 0,
      gpuCores: readGpuCoreCount(),
      memoryBytes: Double(sysctlInt("hw.memsize") ?? 0),
      osVersion: ProcessInfo.processInfo.operatingSystemVersionString,
      hostName: ProcessInfo.processInfo.hostName,
      hasFans: monitor.hasFans,
      sensorCount: monitor.sensorCount,
      capabilities: monitor.capabilities
    )
  )
  exit(0)
}

let intervalMilliseconds = max(250, min(10_000, Int(argumentValue("--interval") ?? "") ?? 1000))
let interval = Double(intervalMilliseconds) / 1000

// Counters need a short warm-up before the first delta is meaningful.
Thread.sleep(forTimeInterval: min(interval, 0.35))

while true {
  emit(monitor.sample())
  Thread.sleep(forTimeInterval: interval)
}
