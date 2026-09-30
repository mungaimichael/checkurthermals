import Foundation

// Installed by the app as a LaunchDaemon:
//   CheckUrThermalsFanHelper --fan-daemon --allowed-uid <uid>

let arguments = CommandLine.arguments

func argumentValue(_ flag: String) -> String? {
  guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
  return arguments[index + 1]
}

if arguments.contains("--fan-daemon") {
  runFanDaemon(allowedUid: argumentValue("--allowed-uid").flatMap { uid_t($0) } ?? 0)
}

fputs("usage: CheckUrThermalsFanHelper --fan-daemon --allowed-uid <uid>\n", stderr)
exit(64)
