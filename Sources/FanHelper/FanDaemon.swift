import Darwin
import Foundation
import ThermalSensors

/// Root-only fan control. The app installs this binary as a LaunchDaemon run with
/// `--fan-daemon`; it listens on a Unix socket, accepts only the installing user,
/// and understands exactly three commands: `ping`, `set` (per-fan rpm targets,
/// clamped to each fan's hardware range) and `auto`.
///
/// Safety: the fans go back to macOS control whenever the app disconnects, goes
/// quiet for `idleTimeoutSeconds`, or the daemon is stopped.

let fanHelperVersion = 1
let fanHelperSocketPath = "/var/run/app.checkurthermals.fanhelper.sock"
private let idleTimeoutSeconds = 15
private let maxLineBytes = 16 * 1024

private struct FanCommand: Decodable {
  let cmd: String
  let fans: [FanTarget]?
}

private struct FanTarget: Decodable {
  let index: Int
  let rpm: Double
}

private struct FanReply: Encodable {
  let ok: Bool
  var version: Int? = nil
  var fans: Int? = nil
  var applied: [Double]? = nil
  var error: String? = nil
}

private enum FanControlError: Error {
  case message(String)
}

final class SMCFanController {
  private let smc: SMCReader
  private let lock = NSLock()
  private var lastTarget: [Int: Double] = [:]

  init?() {
    guard let smc = SMCReader() else { return nil }
    self.smc = smc
  }

  var fanCount: Int {
    lock.lock()
    defer { lock.unlock() }
    return currentFanCount()
  }

  private func currentFanCount() -> Int {
    guard let count = smc.readDouble("FNum"), count > 0, count < 10 else { return 0 }
    return Int(count)
  }

  fileprivate func apply(_ targets: [FanTarget]) throws -> [Double] {
    lock.lock()
    defer { lock.unlock() }

    let count = currentFanCount()
    guard count > 0 else { throw FanControlError.message("This Mac reports no fans") }

    // Apple silicon: `Ftst` asks thermalmonitord to hand the fans over.
    if smc.hasKey("Ftst"), smc.readDouble("Ftst") != 1 {
      smc.writeDouble("Ftst", 1)
    }

    var applied: [Double] = []
    for target in targets {
      let index = target.index
      guard index >= 0, index < count, target.rpm.isFinite else {
        throw FanControlError.message("Unknown fan \(index)")
      }
      let minRpm = smc.readDouble("F\(index)Mn") ?? 0
      let maxRpm = smc.readDouble("F\(index)Mx") ?? 0
      guard maxRpm > 0 else { continue }
      let rpm = min(maxRpm, max(minRpm, target.rpm)).rounded()

      if smc.readDouble("F\(index)Md") != 1 {
        // thermalmonitord can take a moment to release the fan after the unlock.
        var switched = false
        for _ in 0..<30 {
          if smc.writeDouble("F\(index)Md", 1) {
            switched = true
            break
          }
          usleep(100_000)
        }
        guard switched else {
          throw FanControlError.message("macOS did not release fan \(index + 1) for manual control")
        }
        lastTarget[index] = nil
      }

      if lastTarget[index] != rpm {
        guard smc.writeDouble("F\(index)Tg", rpm) else {
          throw FanControlError.message("Could not set the speed of fan \(index + 1)")
        }
        lastTarget[index] = rpm
      }
      applied.append(rpm)
    }
    return applied
  }

  /// Hands every fan back to macOS. Safe to call repeatedly.
  func restoreAutomatic() {
    lock.lock()
    defer { lock.unlock() }

    for index in 0..<currentFanCount() {
      smc.writeDouble("F\(index)Md", 0)
    }
    if smc.hasKey("Ftst") {
      smc.writeDouble("Ftst", 0)
    }
    lastTarget.removeAll()
  }
}

private let replyEncoder = JSONEncoder()
/// Retained for the life of the process so SIGTERM/SIGINT keep restoring the fans.
private var stopSources: [DispatchSourceSignal] = []
private let commandDecoder = JSONDecoder()

private func send(_ reply: FanReply, to client: Int32) {
  guard var data = try? replyEncoder.encode(reply) else { return }
  data.append(0x0a)
  data.withUnsafeBytes { buffer in
    guard let base = buffer.baseAddress else { return }
    var offset = 0
    while offset < buffer.count {
      let written = write(client, base + offset, buffer.count - offset)
      if written <= 0 { return }
      offset += written
    }
  }
}

private func handle(_ line: Data, controller: SMCFanController) -> FanReply {
  guard let command = try? commandDecoder.decode(FanCommand.self, from: line) else {
    return FanReply(ok: false, error: "Malformed command")
  }

  switch command.cmd {
  case "ping":
    return FanReply(ok: true, version: fanHelperVersion, fans: controller.fanCount)
  case "auto":
    controller.restoreAutomatic()
    return FanReply(ok: true)
  case "set":
    do {
      return FanReply(ok: true, applied: try controller.apply(command.fans ?? []))
    } catch FanControlError.message(let message) {
      return FanReply(ok: false, error: message)
    } catch {
      return FanReply(ok: false, error: String(describing: error))
    }
  default:
    return FanReply(ok: false, error: "Unknown command")
  }
}

/// Serves one client until it disconnects, misbehaves, or goes quiet.
private func serve(_ client: Int32, controller: SMCFanController) {
  var pending = Data()
  var chunk = [UInt8](repeating: 0, count: 4096)

  while true {
    let count = read(client, &chunk, chunk.count)
    if count <= 0 { return }  // EOF, error, or SO_RCVTIMEO idle timeout
    pending.append(contentsOf: chunk[0..<count])
    if pending.count > maxLineBytes { return }

    while let newline = pending.firstIndex(of: 0x0a) {
      let line = pending[pending.startIndex..<newline]
      pending = Data(pending[pending.index(after: newline)...])
      if line.isEmpty { continue }
      send(handle(Data(line), controller: controller), to: client)
    }
  }
}

func runFanDaemon(allowedUid: uid_t) -> Never {
  guard let controller = SMCFanController() else {
    fputs("fan-daemon: could not open the SMC\n", stderr)
    exit(1)
  }
  controller.restoreAutomatic()

  signal(SIGPIPE, SIG_IGN)
  signal(SIGTERM, SIG_IGN)
  signal(SIGINT, SIG_IGN)
  stopSources = [SIGTERM, SIGINT].map { number -> DispatchSourceSignal in
    let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
    source.setEventHandler {
      controller.restoreAutomatic()
      unlink(fanHelperSocketPath)
      exit(0)
    }
    source.resume()
    return source
  }

  unlink(fanHelperSocketPath)
  let server = socket(AF_UNIX, SOCK_STREAM, 0)
  guard server >= 0 else {
    fputs("fan-daemon: socket() failed: \(errno)\n", stderr)
    exit(1)
  }

  var address = sockaddr_un()
  address.sun_family = sa_family_t(AF_UNIX)
  let pathBytes = Array(fanHelperSocketPath.utf8)
  withUnsafeMutableBytes(of: &address.sun_path) { buffer in
    for (index, byte) in pathBytes.prefix(buffer.count - 1).enumerated() { buffer[index] = byte }
  }
  let bound = withUnsafePointer(to: &address) {
    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
      bind(server, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
    }
  }
  guard bound == 0, listen(server, 4) == 0 else {
    fputs("fan-daemon: could not listen on \(fanHelperSocketPath): \(errno)\n", stderr)
    exit(1)
  }
  // Anyone may connect; getpeereid below admits only the installing user.
  chmod(fanHelperSocketPath, 0o666)

  while true {
    let client = accept(server, nil, nil)
    if client < 0 { continue }

    var uid: uid_t = 0
    var gid: gid_t = 0
    guard getpeereid(client, &uid, &gid) == 0, uid == allowedUid || uid == 0 else {
      close(client)
      continue
    }

    var timeout = timeval(tv_sec: idleTimeoutSeconds, tv_usec: 0)
    setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

    serve(client, controller: controller)
    controller.restoreAutomatic()
    close(client)
  }
}
