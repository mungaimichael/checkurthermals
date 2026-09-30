import Foundation
import IOKit

/// Apple Silicon exposes die temperatures through IOHIDEventSystem rather than the SMC.
/// These entry points ship inside IOKit but are absent from the module map, so they are
/// resolved at runtime.
final class HIDThermalSensors {
  private typealias ClientCreateFn = @convention(c) (CFAllocator?) -> Unmanaged<AnyObject>?
  private typealias SetMatchingFn = @convention(c) (AnyObject, CFDictionary) -> Void
  private typealias CopyServicesFn = @convention(c) (AnyObject) -> Unmanaged<CFArray>?
  private typealias CopyPropertyFn = @convention(c) (AnyObject, CFString) -> Unmanaged<AnyObject>?
  private typealias CopyEventFn = @convention(c) (
    AnyObject, Int64, Int32, Int64
  ) -> Unmanaged<AnyObject>?
  private typealias EventFloatFn = @convention(c) (AnyObject, Int32) -> Double

  private static let temperatureEventType: Int64 = 15
  private static let temperatureField: Int32 = 15 << 16
  private static let appleVendorUsagePage = 0xff00
  private static let temperatureSensorUsage = 5

  private let copyEvent: CopyEventFn
  private let eventFloatValue: EventFloatFn

  /// The service clients are owned by this event-system client; releasing it while
  /// they are still in use corrupts IOKit's internal locks.
  private var eventSystemClient: AnyObject?
  private var services: [(name: String, group: String, client: AnyObject)] = []

  init?() {
    guard let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY) else {
      return nil
    }

    func bind<T>(_ name: String, as type: T.Type) -> T? {
      guard let pointer = dlsym(handle, name) else { return nil }
      return unsafeBitCast(pointer, to: type)
    }

    guard
      let create = bind("IOHIDEventSystemClientCreate", as: ClientCreateFn.self),
      let setMatching = bind("IOHIDEventSystemClientSetMatching", as: SetMatchingFn.self),
      let copyServices = bind("IOHIDEventSystemClientCopyServices", as: CopyServicesFn.self),
      let copyProperty = bind("IOHIDServiceClientCopyProperty", as: CopyPropertyFn.self),
      let event = bind("IOHIDServiceClientCopyEvent", as: CopyEventFn.self),
      let float = bind("IOHIDEventGetFloatValue", as: EventFloatFn.self)
    else { return nil }

    copyEvent = event
    eventFloatValue = float

    guard let client = create(kCFAllocatorDefault)?.takeRetainedValue() else { return nil }
    eventSystemClient = client

    let matching: [String: Any] = [
      "PrimaryUsagePage": Self.appleVendorUsagePage,
      "PrimaryUsage": Self.temperatureSensorUsage,
    ]
    setMatching(client, matching as CFDictionary)

    guard let list = copyServices(client)?.takeRetainedValue() as? [AnyObject] else { return nil }

    for service in list {
      guard
        let name = copyProperty(service, "Product" as CFString)?.takeRetainedValue() as? String,
        !name.isEmpty
      else { continue }
      services.append((name: name, group: Self.classify(name), client: service))
    }

    if services.isEmpty { return nil }
  }

  var count: Int { services.count }

  func read() -> [SensorReading] {
    var readings: [SensorReading] = []
    readings.reserveCapacity(services.count)

    for service in services {
      guard
        let event = copyEvent(service.client, Self.temperatureEventType, 0, 0)?.takeRetainedValue()
      else { continue }
      let value = eventFloatValue(event, Self.temperatureField)
      guard value.isFinite, value > 0, value < 150 else { continue }
      readings.append(
        SensorReading(
          name: service.name,
          value: (value * 10).rounded() / 10,
          group: service.group
        )
      )
    }

    return readings.sorted { $0.name < $1.name }
  }

  private static func classify(_ name: String) -> String {
    let lowered = name.lowercased()

    // Base M-series chips name their sensors explicitly.
    if lowered.contains("pacc") || lowered.contains("pcpu") { return "pcpu" }
    if lowered.contains("eacc") || lowered.contains("ecpu") { return "ecpu" }
    if lowered.contains("gpu") { return "gpu" }
    if lowered.contains("ane") { return "ane" }
    if lowered.contains("nand") || lowered.contains("ssd") { return "ssd" }
    if lowered.contains("battery") || lowered.contains("gas gauge") { return "battery" }
    if lowered.contains("airport") || lowered.contains("wifi") { return "wifi" }
    if lowered.contains("display") || lowered.contains("lcd") { return "display" }

    // Pro / Max / Ultra parts publish PMU-prefixed die sensors instead:
    // tdie* track the CPU die, TP*g the graphics zones, TP*s / tdev* the SoC,
    // and tcal is a calibration reference rather than a real reading.
    if lowered.hasPrefix("pmu tcal") { return "cal" }
    if lowered.hasPrefix("pmu tdie") { return "cpuDie" }
    if lowered.hasPrefix("pmu tp") { return lowered.hasSuffix("g") ? "gpu" : "soc" }
    if lowered.hasPrefix("pmu tdev") { return "soc" }

    if lowered.contains("soc") { return "soc" }
    if lowered.contains("pmu") { return "pmu" }
    return "other"
  }
}
