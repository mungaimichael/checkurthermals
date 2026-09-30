import Foundation

/// JSON rejects NaN / infinity, so every derived number passes through here.
func finite(_ value: Double?) -> Double? {
  guard let value, value.isFinite else { return nil }
  return value
}

struct SensorReading: Codable {
  let name: String
  let value: Double
  let group: String
}

struct FanReading: Codable {
  let name: String
  let rpm: Double
  let minRpm: Double
  let maxRpm: Double
  let targetRpm: Double?
  let mode: String
}

/// What `powermetrics --samplers thermal` reports, plus the reasons clocks may be held back.
struct ThrottleReading: Codable {
  /// OSThermalPressureLevel: nominal, moderate, heavy, trapping, sleeping.
  let pressureLevel: String
  /// ProcessInfo.thermalState: nominal, fair, serious, critical.
  let thermalState: String
  let lowPowerMode: Bool
}

struct PowerReading: Codable {
  let cpu: Double?
  let gpu: Double?
  let ane: Double?
  let dram: Double?
  let package: Double?
  let system: Double?
}

struct ClusterReading: Codable {
  let name: String
  let label: String
  let activeRatio: Double
  let freqMHz: Double?
  let maxFreqMHz: Double?
}

struct CpuReading: Codable {
  let usage: Double
  let user: Double
  let sys: Double
  let idle: Double
  let cores: [Double]
  let clusters: [ClusterReading]
}

struct GpuReading: Codable {
  let usage: Double?
  let freqMHz: Double?
  let maxFreqMHz: Double?
}

struct MemoryReading: Codable {
  let total: Double
  let used: Double
  let appMemory: Double
  let wired: Double
  let compressed: Double
  let cached: Double
  let swapUsed: Double
  let swapTotal: Double
  let pressure: Double
}

struct BatteryReading: Codable {
  let percent: Double?
  let charging: Bool
  let externalPower: Bool
  let temperature: Double?
  let cycleCount: Int?
  let healthPercent: Double?
  let watts: Double?
  let designCapacity: Int?
  let maxCapacity: Int?
}

struct ThroughputReading: Codable {
  let readBytes: Double
  let writeBytes: Double
}

struct Sample: Codable {
  let timestamp: Double
  let intervalSeconds: Double
  let sensors: [SensorReading]
  let temps: [String: Double]
  let fans: [FanReading]
  let power: PowerReading
  let cpu: CpuReading
  let gpu: GpuReading
  let memory: MemoryReading
  let battery: BatteryReading?
  let network: ThroughputReading
  let disk: ThroughputReading
  let throttle: ThrottleReading
  let uptimeSeconds: Double
  let loadAverage: [Double]
}

struct StaticInfo: Codable {
  let modelIdentifier: String
  let chip: String
  let cpuCores: Int
  let performanceCores: Int
  let efficiencyCores: Int
  let gpuCores: Int?
  let memoryBytes: Double
  let osVersion: String
  let hostName: String
  let hasFans: Bool
  let sensorCount: Int
  let capabilities: [String]
}

let jsonEncoder = JSONEncoder()

func emit<T: Encodable>(_ value: T) {
  guard let data = try? jsonEncoder.encode(value) else { return }
  print(String(decoding: data, as: UTF8.self))
}
