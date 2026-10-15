import Foundation
import IOKit

typealias SMCBytes = (
  UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
  UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
  UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
  UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8
)

private let emptyBytes: SMCBytes = (
  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
)

private struct SMCVersion {
  var major: UInt8 = 0
  var minor: UInt8 = 0
  var build: UInt8 = 0
  var reserved: UInt8 = 0
  var release: UInt16 = 0
}

private struct SMCPLimitData {
  var version: UInt16 = 0
  var length: UInt16 = 0
  var cpuPLimit: UInt32 = 0
  var gpuPLimit: UInt32 = 0
  var memPLimit: UInt32 = 0
}

private struct SMCKeyInfo {
  var dataSize: UInt32 = 0
  var dataType: UInt32 = 0
  var dataAttributes: UInt8 = 0
}

private struct SMCKeyData {
  var key: UInt32 = 0
  var vers = SMCVersion()
  var pLimitData = SMCPLimitData()
  var keyInfo = SMCKeyInfo()
  // Swift packs the next field into SMCKeyInfo's tail padding (its size is 9, stride 12);
  // C does not. Without this, `result`/`data8` land 3 bytes early and every call fails.
  var padding: UInt16 = 0
  var result: UInt8 = 0
  var status: UInt8 = 0
  var data8: UInt8 = 0
  var data32: UInt32 = 0
  var bytes: SMCBytes = emptyBytes
}

/// Fan telemetry still lives in the SMC on every Mac that has fans.
/// Reading keys needs no elevated privileges; only writing does (see FanDaemon.swift).
public final class SMCReader {
  private static let readKeySelector: UInt8 = 5
  private static let writeKeySelector: UInt8 = 6
  private static let getKeyInfoSelector: UInt8 = 9
  private static let structMethod: UInt32 = 2

  private var connection: io_connect_t = 0
  /// A key's size and type never change, so each is looked up once. Every SMC read
  /// otherwise costs two kernel calls instead of one.
  private var keyInfoCache: [UInt32: SMCKeyInfo] = [:]
  /// Fan count and each fan's min/max speed are fixed; read them once.
  private var fanCount: Int?
  private var fanLimits: [Int: (min: Double, max: Double)] = [:]

  public init?() {
    let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
    guard service != 0 else { return nil }
    defer { IOObjectRelease(service) }

    guard IOServiceOpen(service, mach_task_self_, 0, &connection) == kIOReturnSuccess else {
      return nil
    }
  }

  deinit {
    if connection != 0 { IOServiceClose(connection) }
  }

  public func fans() -> [FanReading] {
    // Only a successful read is remembered, so a failed one is retried next time.
    if fanCount == nil, let value = readDouble("FNum") {
      fanCount = value > 0 && value < 10 ? Int(value) : 0
    }
    guard let count = fanCount, count > 0 else { return [] }

    var readings: [FanReading] = []
    for index in 0..<count {
      guard let rpm = readDouble("F\(index)Ac") else { continue }
      let limits: (min: Double, max: Double)
      if let cached = fanLimits[index] {
        limits = cached
      } else if let low = readDouble("F\(index)Mn"), let high = readDouble("F\(index)Mx") {
        limits = (min: low.rounded(), max: high.rounded())
        fanLimits[index] = limits
      } else {
        limits = (min: 0, max: 0)
      }
      let mode: String
      switch readDouble("F\(index)Md") {
      case .none: mode = "auto"
      case .some(let value): mode = value == 1 ? "manual" : "auto"
      }
      readings.append(
        FanReading(
          name: count == 1 ? "Fan" : (index == 0 ? "Left fan" : index == 1 ? "Right fan" : "Fan \(index + 1)"),
          rpm: max(0, rpm).rounded(),
          minRpm: limits.min,
          maxRpm: limits.max,
          targetRpm: readDouble("F\(index)Tg").map { max(0, $0).rounded() },
          mode: mode
        )
      )
    }
    return readings
  }

  public func hasKey(_ key: String) -> Bool {
    read(key: key) != nil
  }

  /// Writes a numeric value using the key's own SMC type. Requires root.
  @discardableResult
  public func writeDouble(_ key: String, _ value: Double) -> Bool {
    guard value.isFinite else { return false }

    var input = SMCKeyData()
    var output = SMCKeyData()
    input.key = fourCharCode(key)
    input.data8 = Self.getKeyInfoSelector
    guard call(&input, &output) else { return false }
    let info = output.keyInfo
    guard info.dataSize > 0, info.dataSize <= 32 else { return false }

    var raw = [UInt8](repeating: 0, count: 32)
    switch fourCharString(info.dataType) {
    case "flt ":
      let bits = Float(value).bitPattern
      raw[0] = UInt8(bits & 0xff)
      raw[1] = UInt8((bits >> 8) & 0xff)
      raw[2] = UInt8((bits >> 16) & 0xff)
      raw[3] = UInt8((bits >> 24) & 0xff)
    case "fpe2":
      let fixed = UInt16(clamping: Int(max(0, value))) << 2
      raw[0] = UInt8(fixed >> 8)
      raw[1] = UInt8(fixed & 0xff)
    case "ui8 ", "ui8":
      raw[0] = UInt8(clamping: Int(value))
    case "ui16":
      let number = UInt16(clamping: Int(value))
      raw[0] = UInt8(number >> 8)
      raw[1] = UInt8(number & 0xff)
    case "ui32":
      let number = UInt32(clamping: Int(value))
      raw[0] = UInt8(number >> 24)
      raw[1] = UInt8((number >> 16) & 0xff)
      raw[2] = UInt8((number >> 8) & 0xff)
      raw[3] = UInt8(number & 0xff)
    default:
      return false
    }

    input = SMCKeyData()
    output = SMCKeyData()
    input.key = fourCharCode(key)
    input.keyInfo = info
    input.data8 = Self.writeKeySelector
    withUnsafeMutableBytes(of: &input.bytes) { buffer in
      for index in 0..<buffer.count { buffer[index] = raw[index] }
    }
    return call(&input, &output)
  }

  public func readDouble(_ key: String) -> Double? {
    guard let (info, bytes) = read(key: key) else { return nil }
    let raw = withUnsafeBytes(of: bytes) { Array($0) }
    let size = Int(info.dataSize)
    guard size > 0, size <= raw.count else { return nil }

    switch fourCharString(info.dataType) {
    case "flt ":
      guard size >= 4 else { return nil }
      let bits = UInt32(raw[0]) | UInt32(raw[1]) << 8 | UInt32(raw[2]) << 16 | UInt32(raw[3]) << 24
      let value = Double(Float(bitPattern: bits))
      return value.isFinite ? value : nil
    case "fpe2":
      guard size >= 2 else { return nil }
      return Double((UInt16(raw[0]) << 8 | UInt16(raw[1])) >> 2)
    case "sp78":
      guard size >= 2 else { return nil }
      return Double(Int8(bitPattern: raw[0])) + Double(raw[1]) / 256
    case "ui8 ", "ui8":
      return Double(raw[0])
    case "ui16":
      guard size >= 2 else { return nil }
      return Double(UInt16(raw[0]) << 8 | UInt16(raw[1]))
    case "ui32":
      guard size >= 4 else { return nil }
      return Double(
        UInt32(raw[0]) << 24 | UInt32(raw[1]) << 16 | UInt32(raw[2]) << 8 | UInt32(raw[3])
      )
    default:
      return nil
    }
  }

  private func read(key: String) -> (SMCKeyInfo, SMCBytes)? {
    let code = fourCharCode(key)
    var input = SMCKeyData()
    var output = SMCKeyData()

    let info: SMCKeyInfo
    if let cached = keyInfoCache[code] {
      info = cached
    } else {
      input.key = code
      input.data8 = Self.getKeyInfoSelector
      guard call(&input, &output) else { return nil }
      info = output.keyInfo
      guard info.dataSize > 0 else { return nil }
      keyInfoCache[code] = info
    }

    input = SMCKeyData()
    output = SMCKeyData()
    input.key = fourCharCode(key)
    input.keyInfo = info
    input.data8 = Self.readKeySelector

    guard call(&input, &output) else { return nil }
    return (info, output.bytes)
  }

  private func call(_ input: inout SMCKeyData, _ output: inout SMCKeyData) -> Bool {
    var outputSize = MemoryLayout<SMCKeyData>.stride
    let result = IOConnectCallStructMethod(
      connection,
      Self.structMethod,
      &input,
      MemoryLayout<SMCKeyData>.stride,
      &output,
      &outputSize
    )
    return result == kIOReturnSuccess && output.result == 0
  }

  private func fourCharCode(_ key: String) -> UInt32 {
    let scalars = Array(key.utf8)
    guard scalars.count == 4 else { return 0 }
    return UInt32(scalars[0]) << 24 | UInt32(scalars[1]) << 16 | UInt32(scalars[2]) << 8
      | UInt32(scalars[3])
  }

  private func fourCharString(_ code: UInt32) -> String {
    let bytes: [UInt8] = [
      UInt8((code >> 24) & 0xff),
      UInt8((code >> 16) & 0xff),
      UInt8((code >> 8) & 0xff),
      UInt8(code & 0xff),
    ]
    return String(decoding: bytes, as: UTF8.self)
  }
}
