import Foundation

/// JSON rejects NaN / infinity, so every derived number passes through here.
func finite(_ value: Double?) -> Double? {
  guard let value, value.isFinite else { return nil }
  return value
}

public struct SensorReading: Codable {
  public let name: String
  public let value: Double
  public let group: String
}

public struct FanReading: Codable {
  public let name: String
  public let rpm: Double
  public let minRpm: Double
  public let maxRpm: Double
  public let targetRpm: Double?
  public let mode: String
}

/// What `powermetrics --samplers thermal` reports, plus the reasons clocks may be held back.
public struct ThrottleReading: Codable {
  /// OSThermalPressureLevel: nominal, moderate, heavy, trapping, sleeping.
  public let pressureLevel: String
  /// ProcessInfo.thermalState: nominal, fair, serious, critical.
  public let thermalState: String
  public let lowPowerMode: Bool
}

public struct PowerReading: Codable {
  public let cpu: Double?
  public let gpu: Double?
  public let ane: Double?
  public let dram: Double?
  public let package: Double?
  public let system: Double?
}

public struct ClusterReading: Codable {
  public let name: String
  public let label: String
  public let activeRatio: Double
  public let freqMHz: Double?
  public let maxFreqMHz: Double?
}

public struct CpuReading: Codable {
  public let usage: Double
  public let user: Double
  public let sys: Double
  public let idle: Double
  public let cores: [Double]
  public let clusters: [ClusterReading]
}

public struct GpuReading: Codable {
  public let usage: Double?
  public let freqMHz: Double?
  public let maxFreqMHz: Double?
}

public struct MemoryReading: Codable {
  public let total: Double
  public let used: Double
  public let appMemory: Double
  public let wired: Double
  public let compressed: Double
  public let cached: Double
  public let swapUsed: Double
  public let swapTotal: Double
  public let pressure: Double
}

public struct BatteryReading: Codable {
  public let percent: Double?
  public let charging: Bool
  public let externalPower: Bool
  public let temperature: Double?
  public let cycleCount: Int?
  public let healthPercent: Double?
  public let watts: Double?
  public let designCapacity: Int?
  public let maxCapacity: Int?
}

public struct ThroughputReading: Codable {
  public let readBytes: Double
  public let writeBytes: Double
}

public struct Sample: Codable {
  public let timestamp: Double
  public let intervalSeconds: Double
  public let sensors: [SensorReading]
  public let temps: [String: Double]
  public let fans: [FanReading]
  public let power: PowerReading
  public let cpu: CpuReading
  public let gpu: GpuReading
  public let memory: MemoryReading
  public let battery: BatteryReading?
  public let network: ThroughputReading
  public let disk: ThroughputReading
  public let throttle: ThrottleReading
  public let uptimeSeconds: Double
  public let loadAverage: [Double]
}

public struct StaticInfo: Codable {
  public let modelIdentifier: String
  public let chip: String
  public let cpuCores: Int
  public let performanceCores: Int
  public let efficiencyCores: Int
  public let gpuCores: Int?
  public let memoryBytes: Double
  public let osVersion: String
  public let hostName: String
  public let hasFans: Bool
  public let sensorCount: Int
  public let capabilities: [String]
}
