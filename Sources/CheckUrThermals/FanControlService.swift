import Combine
import Darwin
import Foundation
import ThermalSensors

/// Fan control through the privileged helper.
///
/// Writing fan speeds needs root, so the bundled `CheckUrThermalsFanHelper` is
/// installed once (behind the standard administrator prompt) as a LaunchDaemon
/// running `--fan-daemon`. This service talks to it over a Unix socket: on every
/// sensor sample it computes a target for each fan from the Manual percentage or
/// the temperature curve and sends it. The helper hands the fans back to macOS
/// whenever this connection closes or goes quiet, so quitting or crashing never
/// leaves the fans pinned.

enum FanHelperStatus: String {
  case unsupported, notInstalled, installing, starting, ready, outdated, error

  var settingsLabel: String {
    switch self {
    case .unsupported: return "Not needed"
    case .notInstalled: return "Not installed"
    case .installing: return "Installing…"
    case .starting: return "Starting…"
    case .ready: return "Installed"
    case .outdated: return "Needs update"
    case .error: return "Not responding"
    }
  }

  var isBusy: Bool { self == .installing || self == .starting }

  var installButtonTitle: String {
    switch self {
    case .outdated: return "Update Helper…"
    case .error: return "Reinstall Helper…"
    default: return "Install Helper…"
    }
  }
}

struct FanControlState: Equatable {
  var helper: FanHelperStatus = .notInstalled
  var error: String?
  /// Smoothed temperature the curve follows, in °C.
  var controlTemp: Double?
  /// Percent of each fan's range being requested; nil while macOS is in control.
  var percent: Double?
  /// Requested rpm per fan, in sample order.
  var targets: [Double] = []
}

private struct HelperReply: Decodable {
  let ok: Bool
  let version: Int?
  let fans: Int?
  let applied: [Double]?
  let error: String?
}

private enum FanHelperError: LocalizedError {
  case cancelled
  case message(String)

  var errorDescription: String? {
    switch self {
    case .cancelled: return "Cancelled"
    case .message(let text): return text
    }
  }
}

// MARK: - Socket client

/// Blocking, line-oriented client for the helper's Unix socket.
/// Only ever used from `FanControlService`'s serial queue.
private final class HelperConnection {
  private let descriptor: Int32
  private var pending = Data()

  init(path: String, timeoutSeconds: Int) throws {
    let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
    guard descriptor >= 0 else { throw FanHelperError.message("Could not open a socket") }

    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let pathBytes = Array(path.utf8)
    withUnsafeMutableBytes(of: &address.sun_path) { buffer in
      for (index, byte) in pathBytes.prefix(buffer.count - 1).enumerated() { buffer[index] = byte }
    }
    let connected = withUnsafePointer(to: &address) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
    guard connected == 0 else {
      Darwin.close(descriptor)
      throw FanHelperError.message("The fan helper isn't running")
    }

    var timeout = timeval(tv_sec: timeoutSeconds, tv_usec: 0)
    setsockopt(
      descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    setsockopt(
      descriptor, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    var noSigPipe: Int32 = 1
    setsockopt(
      descriptor, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

    self.descriptor = descriptor
  }

  deinit {
    // Closing the connection is itself the signal for the helper to restore automatic control.
    Darwin.close(descriptor)
  }

  func send(_ command: [String: Any]) throws -> HelperReply {
    var data = try JSONSerialization.data(withJSONObject: command)
    data.append(0x0a)

    try data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
      guard let base = buffer.baseAddress else { return }
      var offset = 0
      while offset < buffer.count {
        let written = Darwin.write(descriptor, base + offset, buffer.count - offset)
        if written <= 0 { throw FanHelperError.message("The fan helper disconnected") }
        offset += written
      }
    }

    var chunk = [UInt8](repeating: 0, count: 4096)
    while true {
      if let newline = pending.firstIndex(of: 0x0a) {
        let line = Data(pending[pending.startIndex..<newline])
        pending = Data(pending[pending.index(after: newline)...])
        guard let reply = try? JSONDecoder().decode(HelperReply.self, from: line) else {
          throw FanHelperError.message("The fan helper sent an unreadable reply")
        }
        return reply
      }

      let count = Darwin.read(descriptor, &chunk, chunk.count)
      if count == 0 { throw FanHelperError.message("The fan helper disconnected") }
      if count < 0 { throw FanHelperError.message("The fan helper did not respond") }
      pending.append(contentsOf: chunk[0..<count])
    }
  }
}

// MARK: - Service

final class FanControlService: ObservableObject {
  // Must match FanDaemon.swift. The label and protocol are shared with the earlier
  // Glaze build of the app, so a helper installed by either keeps working.
  static let helperLabel = "app.checkurthermals.fanhelper"
  static let helperVersion = 1
  static let helperBinary = "/Library/PrivilegedHelperTools/\(helperLabel)"
  static let helperPlist = "/Library/LaunchDaemons/\(helperLabel).plist"
  static let helperSocket = "/var/run/\(helperLabel).sock"
  static let bundledHelperName = "CheckUrThermalsFanHelper"

  /// The helper can take a few seconds per fan while macOS hands the fans over.
  private static let requestTimeoutSeconds = 12
  private static let retryInterval: TimeInterval = 10
  /// Exponential smoothing so the fans don't chase every one-second spike.
  private static let smoothing = 0.35

  @Published private(set) var state = FanControlState()

  /// Called on the main thread when fan control has to fall back to Automatic
  /// (for example after the helper is removed).
  var onRequireAutomatic: (() -> Void)?

  private let queue = DispatchQueue(label: "app.checkurthermals.fans", qos: .userInitiated)

  // Owned by `queue`.
  private var working = FanControlState()
  private var connection: HelperConnection?
  private var controlling = false
  private var smoothedTemp: Double?
  private var lastRetry = Date.distantPast
  private var enabled = false
  private var settings = AppSettings()
  private var lastSample: Sample?

  // Samples arrive every interval; while a request is in flight only the newest is kept.
  private let inbox = NSLock()
  private var queuedSample: Sample?
  private var queuedSettings: AppSettings?
  private var drainScheduled = false

  // MARK: Public API (main thread)

  func start(hasFans: Bool, settings: AppSettings) {
    queue.async {
      self.settings = settings
      guard hasFans else {
        self.mutate { $0.helper = .unsupported }
        return
      }
      self.enabled = true
      self.refreshHelperStatus()
    }
  }

  /// Feeds a new sample (and the current settings) into the control loop.
  func handle(sample: Sample?, settings: AppSettings) {
    inbox.lock()
    queuedSample = sample ?? queuedSample
    queuedSettings = settings
    let schedule = !drainScheduled
    drainScheduled = true
    inbox.unlock()

    if schedule { queue.async { self.drain() } }
  }

  func installHelper() {
    queue.async { self.performInstall() }
  }

  func uninstallHelper() {
    queue.async { self.performUninstall() }
  }

  /// On quit: ask for automatic control, then close the connection (which triggers it regardless).
  func shutdown() {
    let done = DispatchSemaphore(value: 0)
    queue.async {
      if self.controlling { _ = try? self.request(["cmd": "auto"]) }
      self.disconnect()
      done.signal()
    }
    _ = done.wait(timeout: .now() + 1.5)
  }

  // MARK: State

  private func mutate(_ change: (inout FanControlState) -> Void) {
    change(&working)
    let snapshot = working
    DispatchQueue.main.async {
      if self.state != snapshot { self.state = snapshot }
    }
  }

  // MARK: Connection

  private func request(_ command: [String: Any]) throws -> HelperReply {
    let reused = connection != nil
    if connection == nil {
      connection = try HelperConnection(
        path: Self.helperSocket, timeoutSeconds: Self.requestTimeoutSeconds)
    }
    do {
      return try connection!.send(command)
    } catch {
      connection = nil
      controlling = false
      // A reused connection may have gone stale (sleep/wake, helper restart): retry once.
      guard reused else { throw error }
      connection = try HelperConnection(
        path: Self.helperSocket, timeoutSeconds: Self.requestTimeoutSeconds)
      do {
        return try connection!.send(command)
      } catch {
        connection = nil
        throw error
      }
    }
  }

  private func disconnect() {
    connection = nil
    controlling = false
  }

  private func pingHelper() throws -> HelperReply {
    let reply = try request(["cmd": "ping"])
    guard reply.ok else {
      throw FanHelperError.message(reply.error ?? "The fan helper refused the connection")
    }
    return reply
  }

  // MARK: Helper status, install, removal

  private func refreshHelperStatus() {
    defer { if settings.fanMode == .auto { disconnect() } }

    guard FileManager.default.fileExists(atPath: Self.helperPlist) else {
      disconnect()
      mutate {
        $0.helper = .notInstalled
        $0.error = nil
      }
      return
    }

    do {
      let reply = try pingHelper()
      if reply.version == Self.helperVersion {
        mutate {
          $0.helper = .ready
          $0.error = nil
        }
      } else {
        mutate {
          $0.helper = .outdated
          $0.error = "The fan helper is from an older version of the app. Update it to continue."
        }
      }
    } catch {
      mutate {
        $0.helper = .error
        $0.error = "The fan helper is installed but not responding. Reinstall it from Settings."
      }
    }
  }

  private func waitForHelper() throws {
    for _ in 0..<20 {
      if let reply = try? pingHelper(), reply.version == Self.helperVersion { return }
      disconnect()
      Thread.sleep(forTimeInterval: 0.5)  // launchd is still starting it
    }
    throw FanHelperError.message("The fan helper was installed but did not start")
  }

  private func performInstall() {
    guard working.helper != .installing else { return }
    let previous = working.helper
    mutate {
      $0.helper = .installing
      $0.error = nil
    }
    defer { if settings.fanMode == .auto { disconnect() } }

    do {
      disconnect()
      try stageAndInstall()
      mutate { $0.helper = .starting }
      try waitForHelper()
      mutate {
        $0.helper = .ready
        $0.error = nil
      }
      tick(lastSample)
    } catch FanHelperError.cancelled {
      mutate {
        $0.helper = previous
        $0.error = nil
      }
    } catch {
      mutate {
        $0.helper = .error
        $0.error = "Couldn't install the fan helper: \(error.localizedDescription)"
      }
    }
  }

  private func performUninstall() {
    do {
      disconnect()
      try runAsAdministrator(
        script: Self.uninstallScript(),
        prompt:
          "CheckUrThermals wants to remove its fan control helper. Your fans will return to automatic control."
      )
      settings.fanMode = .auto
      DispatchQueue.main.async { self.onRequireAutomatic?() }
      mutate {
        $0.helper = .notInstalled
        $0.error = nil
        $0.percent = nil
        $0.targets = []
      }
    } catch FanHelperError.cancelled {
      refreshHelperStatus()
    } catch {
      mutate { $0.error = "Couldn't remove the fan helper: \(error.localizedDescription)" }
      refreshHelperStatus()
    }
  }

  private func stageAndInstall() throws {
    guard let helper = Self.bundledHelperPath() else {
      throw FanHelperError.message("The helper is missing from the app bundle. Rebuild the app.")
    }

    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("fan-helper-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    let plist = directory.appendingPathComponent("\(Self.helperLabel).plist")
    try Self.launchdPlist(uid: getuid()).write(to: plist, atomically: true, encoding: .utf8)

    try runAsAdministrator(
      script: Self.installScript(helperSource: helper, plistSource: plist.path),
      prompt:
        "CheckUrThermals wants to install a helper that lets it control your Mac's fans. You only need to do this once."
    )
  }

  /// Runs a root shell script behind the standard macOS administrator prompt.
  private func runAsAdministrator(script: String, prompt: String) throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("fan-helper-script-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    let scriptURL = directory.appendingPathComponent("run.sh")
    try script.write(to: scriptURL, atomically: true, encoding: .utf8)
    _ = chmod(scriptURL.path, 0o700)

    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    process.arguments = [
      "-e", "on run argv",
      "-e",
      "do shell script \"/bin/sh \" & quoted form of (item 1 of argv) with prompt (item 2 of argv) with administrator privileges",
      "-e", "end run",
      scriptURL.path,
      prompt,
    ]
    let errors = Pipe()
    process.standardError = errors
    process.standardOutput = FileHandle.nullDevice

    try process.run()
    process.waitUntilExit()

    let output = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)
      ?? ""
    guard process.terminationStatus == 0 else {
      if output.contains("-128") { throw FanHelperError.cancelled }
      let message = output.trimmingCharacters(in: .whitespacesAndNewlines)
      throw FanHelperError.message(
        message.isEmpty ? "osascript exited with status \(process.terminationStatus)" : message)
    }
  }

  // MARK: Control loop

  private func drain() {
    inbox.lock()
    let sample = queuedSample
    let latestSettings = queuedSettings
    queuedSample = nil
    drainScheduled = false
    inbox.unlock()

    if let latestSettings { settings = latestSettings }
    if let sample { lastSample = sample }
    tick(sample ?? lastSample)
  }

  private func tick(_ sample: Sample?) {
    guard enabled, let sample, !sample.fans.isEmpty else { return }

    if let raw = Self.controlTemperature(sample) {
      if let previous = smoothedTemp, raw < FanCurve.safetyTemp {
        smoothedTemp = previous + Self.smoothing * (raw - previous)
      } else {
        smoothedTemp = raw
      }
    } else {
      smoothedTemp = nil
    }
    // Only the Curve controls show the followed temperature. Publishing it in other
    // modes would redraw every view watching fan control on every reading.
    let shownTemp = settings.fanMode == .curve ? smoothedTemp.map { ($0 * 10).rounded() / 10 } : nil
    if working.controlTemp != shownTemp {
      mutate { $0.controlTemp = shownTemp }
    }

    if settings.fanMode == .auto {
      if controlling || connection != nil { releaseToMacOS() }
      return
    }

    guard working.helper == .ready else {
      let retryable = working.helper == .error || working.helper == .starting
      if retryable, Date().timeIntervalSince(lastRetry) > Self.retryInterval {
        lastRetry = Date()
        refreshHelperStatus()
      }
      return
    }

    guard let percent = Self.requestedPercent(settings, temp: smoothedTemp) else {
      // No temperature to follow: safer to let macOS decide.
      releaseToMacOS()
      return
    }

    let targets = sample.fans.map { fan in
      (fan.minRpm + (fan.maxRpm - fan.minRpm) * percent / 100).rounded()
    }
    let command: [String: Any] = [
      "cmd": "set",
      "fans": targets.enumerated().map { entry -> [String: Any] in
        ["index": entry.offset, "rpm": entry.element]
      },
    ]

    do {
      let reply = try request(command)
      guard reply.ok else {
        throw FanHelperError.message(reply.error ?? "The fan helper refused the change")
      }
      controlling = true
      let applied = reply.applied ?? targets
      mutate {
        $0.error = nil
        $0.percent = percent
        $0.targets = applied
      }
    } catch {
      disconnect()
      let message = error.localizedDescription
      mutate {
        $0.error = message
        $0.percent = nil
        $0.targets = []
      }
      if !FileManager.default.fileExists(atPath: Self.helperPlist) {
        mutate { $0.helper = .notInstalled }
      }
    }
  }

  private func releaseToMacOS() {
    if controlling { _ = try? request(["cmd": "auto"]) }
    disconnect()
    if working.percent != nil || !working.targets.isEmpty {
      mutate {
        $0.percent = nil
        $0.targets = []
      }
    }
  }

  // MARK: Helpers

  /// The curve follows whichever of the CPU and GPU is hotter.
  static func controlTemperature(_ sample: Sample) -> Double? {
    [sample.temps["cpuMax"], sample.temps["cpu"], sample.temps["gpu"]]
      .compactMap { $0 }
      .filter { $0.isFinite }
      .max()
  }

  static func requestedPercent(_ settings: AppSettings, temp: Double?) -> Double? {
    if let temp, temp >= FanCurve.safetyTemp { return 100 }
    switch settings.fanMode {
    case .manual: return settings.fanManualPercent
    case .curve: return temp.map { FanCurve.percent(settings.fanCurve, at: $0) }
    case .auto: return nil
    }
  }

  static func bundledHelperPath() -> String? {
    let fileManager = FileManager.default
    if let url = Bundle.main.url(forAuxiliaryExecutable: bundledHelperName),
      fileManager.isExecutableFile(atPath: url.path)
    {
      return url.path
    }
    // `swift run` places both products side by side in .build/<config>/.
    if let executable = Bundle.main.executableURL {
      let sibling = executable.deletingLastPathComponent().appendingPathComponent(bundledHelperName)
      if fileManager.isExecutableFile(atPath: sibling.path) { return sibling.path }
    }
    return nil
  }

  private static func shellQuote(_ value: String) -> String {
    "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
  }

  private static func xmlEscape(_ value: String) -> String {
    value
      .replacingOccurrences(of: "&", with: "&amp;")
      .replacingOccurrences(of: "<", with: "&lt;")
      .replacingOccurrences(of: ">", with: "&gt;")
  }

  private static func launchdPlist(uid: uid_t) -> String {
    """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0">
    <dict>
      <key>Label</key>
      <string>\(helperLabel)</string>
      <key>ProgramArguments</key>
      <array>
        <string>\(xmlEscape(helperBinary))</string>
        <string>--fan-daemon</string>
        <string>--allowed-uid</string>
        <string>\(uid)</string>
      </array>
      <key>RunAtLoad</key>
      <true/>
      <key>KeepAlive</key>
      <true/>
      <key>StandardErrorPath</key>
      <string>/Library/Logs/\(helperLabel).log</string>
    </dict>
    </plist>

    """
  }

  private static func installScript(helperSource: String, plistSource: String) -> String {
    let staged = "\(helperBinary).new"
    return [
      "set -e",
      "launchctl bootout system/\(helperLabel) 2>/dev/null && sleep 1 || true",
      "mkdir -p /Library/PrivilegedHelperTools",
      "cp \(shellQuote(helperSource)) \(shellQuote(staged))",
      "chown root:wheel \(shellQuote(staged))",
      "chmod 755 \(shellQuote(staged))",
      "xattr -c \(shellQuote(staged)) 2>/dev/null || true",
      "mv -f \(shellQuote(staged)) \(shellQuote(helperBinary))",
      "cp \(shellQuote(plistSource)) \(shellQuote(helperPlist))",
      "chown root:wheel \(shellQuote(helperPlist))",
      "chmod 644 \(shellQuote(helperPlist))",
      "launchctl bootstrap system \(shellQuote(helperPlist)) || { sleep 1; launchctl bootstrap system \(shellQuote(helperPlist)); }",
      "",
    ].joined(separator: "\n")
  }

  private static func uninstallScript() -> String {
    [
      "launchctl bootout system/\(helperLabel) 2>/dev/null || true",
      "rm -f \(shellQuote(helperPlist)) \(shellQuote(helperBinary)) \(shellQuote(helperSocket))",
      "",
    ].joined(separator: "\n")
  }
}
