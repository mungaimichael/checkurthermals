import Foundation

/// One channel of an IOReport delta sample.
struct IOReportItem {
  let group: String
  let subgroup: String
  let channel: String
  let unit: String
  let value: Int64
  let states: [(name: String, residency: Int64)]
}

/// Thin runtime binding over libIOReport, the same counter source `powermetrics`
/// reads. Bound with dlopen/dlsym so no private framework is linked at build time.
final class IOReportReader {
  private typealias CopyChannelsInGroupFn = @convention(c) (
    CFString?, CFString?, UInt64, UInt64, UInt64
  ) -> Unmanaged<CFMutableDictionary>?
  private typealias MergeChannelsFn = @convention(c) (
    CFMutableDictionary, CFMutableDictionary, UnsafeRawPointer?
  ) -> Void
  private typealias CreateSubscriptionFn = @convention(c) (
    UnsafeRawPointer?, CFMutableDictionary, UnsafeMutablePointer<Unmanaged<CFMutableDictionary>?>,
    UInt64, CFTypeRef?
  ) -> Unmanaged<AnyObject>?
  private typealias CreateSamplesFn = @convention(c) (
    AnyObject, CFMutableDictionary, CFTypeRef?
  ) -> Unmanaged<CFDictionary>?
  private typealias CreateSamplesDeltaFn = @convention(c) (
    CFDictionary, CFDictionary, CFTypeRef?
  ) -> Unmanaged<CFDictionary>?
  private typealias ChannelStringFn = @convention(c) (CFDictionary) -> Unmanaged<CFString>?
  private typealias StateCountFn = @convention(c) (CFDictionary) -> Int32
  private typealias StateNameFn = @convention(c) (CFDictionary, Int32) -> Unmanaged<CFString>?
  private typealias StateResidencyFn = @convention(c) (CFDictionary, Int32) -> Int64
  private typealias SimpleIntegerFn = @convention(c) (CFDictionary, Int32) -> Int64

  private let copyChannelsInGroup: CopyChannelsInGroupFn
  private let mergeChannels: MergeChannelsFn
  private let createSubscription: CreateSubscriptionFn
  private let createSamples: CreateSamplesFn
  private let createSamplesDelta: CreateSamplesDeltaFn
  private let channelGetGroup: ChannelStringFn
  private let channelGetSubGroup: ChannelStringFn
  private let channelGetName: ChannelStringFn
  private let channelGetUnitLabel: ChannelStringFn
  private let stateGetCount: StateCountFn
  private let stateGetName: StateNameFn
  private let stateGetResidency: StateResidencyFn
  private let simpleGetInteger: SimpleIntegerFn

  private var subscription: AnyObject?
  private var subscribedChannels: CFMutableDictionary?
  private var previousSample: CFDictionary?

  init?() {
    guard let handle = dlopen("/usr/lib/libIOReport.dylib", RTLD_LAZY) else { return nil }

    func bind<T>(_ name: String, as type: T.Type) -> T? {
      guard let pointer = dlsym(handle, name) else { return nil }
      return unsafeBitCast(pointer, to: type)
    }

    guard
      let copyChannels = bind("IOReportCopyChannelsInGroup", as: CopyChannelsInGroupFn.self),
      let merge = bind("IOReportMergeChannels", as: MergeChannelsFn.self),
      let subscribe = bind("IOReportCreateSubscription", as: CreateSubscriptionFn.self),
      let samples = bind("IOReportCreateSamples", as: CreateSamplesFn.self),
      let delta = bind("IOReportCreateSamplesDelta", as: CreateSamplesDeltaFn.self),
      let group = bind("IOReportChannelGetGroup", as: ChannelStringFn.self),
      let subgroup = bind("IOReportChannelGetSubGroup", as: ChannelStringFn.self),
      let name = bind("IOReportChannelGetChannelName", as: ChannelStringFn.self),
      let unit = bind("IOReportChannelGetUnitLabel", as: ChannelStringFn.self),
      let count = bind("IOReportStateGetCount", as: StateCountFn.self),
      let stateName = bind("IOReportStateGetNameForIndex", as: StateNameFn.self),
      let residency = bind("IOReportStateGetResidency", as: StateResidencyFn.self),
      let simple = bind("IOReportSimpleGetIntegerValue", as: SimpleIntegerFn.self)
    else { return nil }

    copyChannelsInGroup = copyChannels
    mergeChannels = merge
    createSubscription = subscribe
    createSamples = samples
    createSamplesDelta = delta
    channelGetGroup = group
    channelGetSubGroup = subgroup
    channelGetName = name
    channelGetUnitLabel = unit
    stateGetCount = count
    stateGetName = stateName
    stateGetResidency = residency
    simpleGetInteger = simple
  }

  /// Subscribe to the given group / subgroup pairs. Returns false when none resolved.
  func subscribe(to groups: [(String, String?)]) -> Bool {
    var merged: CFMutableDictionary?

    for (group, subgroup) in groups {
      let channels = copyChannelsInGroup(
        group as CFString, subgroup as CFString?, 0, 0, 0
      )?.takeRetainedValue()
      guard let channels else { continue }

      if let existing = merged {
        mergeChannels(existing, channels, nil)
      } else {
        merged = channels
      }
    }

    guard let desired = merged else { return false }

    var subscribed: Unmanaged<CFMutableDictionary>?
    guard
      let handle = createSubscription(nil, desired, &subscribed, 0, nil)?.takeRetainedValue(),
      let channels = subscribed?.takeRetainedValue()
    else { return false }

    subscription = handle
    subscribedChannels = channels
    previousSample = snapshot()
    return previousSample != nil
  }

  private func snapshot() -> CFDictionary? {
    guard let subscription, let subscribedChannels else { return nil }
    return createSamples(subscription, subscribedChannels, nil)?.takeRetainedValue()
  }

  /// Difference between now and the previous call, then roll the baseline forward.
  /// `keeping` picks the channels worth decoding (by group and channel name); the
  /// Energy Model alone publishes well over a hundred, and decoding every one each
  /// second was a large share of the app's own CPU time.
  func delta(keeping include: (_ group: String, _ channel: String) -> Bool) -> [IOReportItem] {
    guard let current = snapshot() else { return [] }
    defer { previousSample = current }
    guard let previous = previousSample,
      let difference = createSamplesDelta(previous, current, nil)?.takeRetainedValue()
    else { return [] }
    return parse(difference, keeping: include)
  }

  private func parse(
    _ sample: CFDictionary, keeping include: (_ group: String, _ channel: String) -> Bool
  ) -> [IOReportItem] {
    guard let dictionary = sample as? [String: AnyObject],
      let rawChannels = dictionary["IOReportChannels"] as? [NSDictionary]
    else { return [] }

    return rawChannels.compactMap { raw in
      let channel = raw as CFDictionary
      let group = channelGetGroup(channel)?.takeUnretainedValue() as String? ?? ""
      let name = channelGetName(channel)?.takeUnretainedValue() as String? ?? ""
      guard include(group, name) else { return nil }

      var states: [(name: String, residency: Int64)] = []
      let stateCount = stateGetCount(channel)
      if stateCount > 0 {
        states.reserveCapacity(Int(stateCount))
        for index in 0..<stateCount {
          let name = stateGetName(channel, index)?.takeUnretainedValue() as String? ?? ""
          states.append((name: name, residency: stateGetResidency(channel, index)))
        }
      }

      return IOReportItem(
        group: group,
        subgroup: channelGetSubGroup(channel)?.takeUnretainedValue() as String? ?? "",
        channel: name,
        unit: (channelGetUnitLabel(channel)?.takeUnretainedValue() as String? ?? "")
          .trimmingCharacters(in: .whitespaces),
        value: stateCount > 0 ? 0 : simpleGetInteger(channel, 0),
        states: states
      )
    }
  }
}

/// Converts an energy counter to joules based on the channel's unit label.
func energyToJoules(_ value: Int64, unit: String) -> Double? {
  switch unit.lowercased() {
  case "nj": return Double(value) / 1_000_000_000
  case "uj", "\u{00B5}j": return Double(value) / 1_000_000
  case "mj": return Double(value) / 1_000
  case "j": return Double(value)
  default: return nil
  }
}
