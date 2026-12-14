import Foundation

/// Parsed `pulse-mock` command line.
///
/// Parsing lives here, not in the executable, so `PulseMockTests` can cover it. `main.swift` is a thin shell.
public struct MockCLIOptions: Sendable, Equatable {
  /// `--port N`, 0…65535. Default 8787 (the scheme's disabled example argument). 0 lets the OS choose.
  public var port: UInt16 = 8787
  /// `--condition NAME` (`MockCondition.init(name:)`). Default `.normal`.
  public var condition: MockCondition = .normal
  /// `--contract-dir PATH`. Default `nil` (`FixtureCatalog.locate()`).
  public var contractDirectory: URL?
  /// `--heartbeat SECONDS` (1…60). Default 5.
  public var heartbeat: Duration = .seconds(5)
  /// `--no-interactive` turns off the stdin prompt.
  public var interactive: Bool = true
  /// `--control` enables the contingency `/__mock/*` control routes.
  public var control: Bool = false
  /// `--scenario <operation>=<scenario>`, repeatable; a later flag for the same operation wins. Default empty.
  public var scenarios: [MockOperation: String] = [:]
  /// `--push-capability` serves the push capability from the start.
  public var pushCapability: Bool = false
  /// `--revoked` starts with the device revoke switch on.
  public var deviceRevoked: Bool = false
  /// `--writes MODE` (`MockWriteMode.init(argument:)`). Default `.unsupported`.
  public var writes: MockWriteMode = .unsupported
  /// `--write-latency MS` (0…60000 milliseconds), added before each mutation response. Default zero.
  public var writeLatency: Duration = .zero

  /// The defaults listed on each property.
  public init() {}

  /// The heartbeat bounds, in seconds.
  static let heartbeatRange: ClosedRange<Double> = 1...60

  /// The write latency bounds, in milliseconds (`--write-latency` and the interactive `latency` command).
  static let writeLatencyRange: ClosedRange<Int> = 0...60_000

  /// `raw` as whole milliseconds in `writeLatencyRange`, else `nil`.
  static func writeLatencyMilliseconds(_ raw: String) -> Int? {
    guard let milliseconds = Int(raw), writeLatencyRange.contains(milliseconds) else { return nil }
    return milliseconds
  }

  /// Parses arguments without the executable name.
  ///
  /// Every value flag takes the next argument as its value (`--port 8799`); a missing value, or a value that is
  /// itself a `--` flag, is `missingValue`. `--help` / `-h` anywhere wins over other errors after it.
  /// - Throws: `MockCLIError`.
  public static func parse(_ arguments: [String]) throws(MockCLIError) -> MockCLIOptions {
    if arguments.contains(where: { $0 == "--help" || $0 == "-h" }) { throw .helpRequested }
    var options = MockCLIOptions()
    var index = arguments.startIndex

    func value(for flag: String) throws(MockCLIError) -> String {
      let next = arguments.index(after: index)
      guard next < arguments.endIndex, !arguments[next].hasPrefix("--") else { throw .missingValue(flag: flag) }
      index = next
      return arguments[next]
    }

    while index < arguments.endIndex {
      let flag = arguments[index]
      switch flag {
      case "--port":
        let raw = try value(for: flag)
        guard let port = UInt16(raw) else { throw .invalidPort(raw) }
        options.port = port
      case "--condition":
        let raw = try value(for: flag)
        guard let condition = MockCondition(name: raw) else { throw .unknownCondition(raw) }
        options.condition = condition
      case "--contract-dir":
        let raw = try value(for: flag)
        options.contractDirectory = URL(fileURLWithPath: raw, isDirectory: true)
      case "--heartbeat":
        let raw = try value(for: flag)
        guard let seconds = Double(raw), seconds.isFinite, heartbeatRange.contains(seconds) else {
          throw .invalidHeartbeat(raw)
        }
        options.heartbeat = .milliseconds(Int64((seconds * 1_000).rounded()))
      case "--no-interactive":
        options.interactive = false
      case "--control":
        options.control = true
      case "--push-capability":
        options.pushCapability = true
      case "--revoked":
        options.deviceRevoked = true
      case "--writes":
        let raw = try value(for: flag)
        guard let mode = MockWriteMode(argument: raw) else { throw .invalidWrites(raw) }
        options.writes = mode
      case "--write-latency":
        let raw = try value(for: flag)
        guard let milliseconds = writeLatencyMilliseconds(raw) else { throw .invalidLatency(raw) }
        options.writeLatency = .milliseconds(milliseconds)
      case "--scenario":
        let raw = try value(for: flag)
        guard let equals = raw.firstIndex(of: "=") else { throw .invalidScenario(raw) }
        let name = String(raw[..<equals])
        let scenario = String(raw[raw.index(after: equals)...])
        guard !name.isEmpty, !scenario.isEmpty else { throw .invalidScenario(raw) }
        guard let operation = MockOperation(argument: name) else { throw .unknownOperation(name) }
        options.scenarios[operation] = scenario
      default:
        throw .unknownFlag(flag)
      }
      index = arguments.index(after: index)
    }
    return options
  }

  /// The `MockServer.Configuration` these options describe.
  public var configuration: MockServer.Configuration {
    MockServer.Configuration(
      heartbeatInterval: heartbeat, controlRoutes: control, scenarios: scenarios, pushCapability: pushCapability,
      deviceRevoked: deviceRevoked, writes: writes, writeLatency: writeLatency)
  }

  /// The `--help` text, listing every flag and every `MockCondition.name`.
  public static let usage: String = """
    Usage: pulse-mock [--port N] [--condition NAME] [--contract-dir PATH] [--heartbeat SECONDS]
                      [--scenario OP=NAME ...] [--push-capability] [--revoked] [--writes MODE]
                      [--write-latency MS] [--no-interactive] [--control] [--help]

    Serves the contract fixtures as a Pulse server on 127.0.0.1 for simulator sessions.

    Options:
      --port N              Port to listen on, 0-65535 (default 8787; 0 lets the OS choose).
      --condition NAME      Initial condition (default normal).
      --contract-dir PATH   The contract/ directory (default: PULSE_CONTRACT_DIR, else found from the source tree).
      --heartbeat SECONDS   Seconds between SSE keep-alive comments, 1-60 (default 5).
      --scenario OP=NAME    Serve fixture NAME for OP (repeatable; OP is overview, alerts, …, history-target[:<queryId>],
                            pairing-redeem, device-register, device-remove, mutation-ack, mutation-ack-remove,
                            mutation-silence, mutation-silence-expire, follow, unfollow).
      --push-capability     Advertise the push capability and serve the push routes (default off: they answer 405).
      --revoked             Start with the device revoke switch on (PUT and DELETE /api/push/device answer 401).
      --writes MODE         Write path: unsupported (default; mutation routes answer 404), available, denied:<reason>,
                            denied:proxy or denied:header-dropped.
      --write-latency MS    Milliseconds added before each mutation response, 0-60000 (default 0).
      --no-interactive      Do not read commands from standard input.
      --control             Enable the /__mock/* remote-control routes.
      --help, -h            Show this help.

    Conditions:
    \(MockCondition.allNamed.map { "  \($0.name)" }.joined(separator: "\n"))

    Interactive commands (one per line on standard input):
    \(interactiveHelp)
    """

  /// The interactive command list, printed by `help` and in `usage`.
  public static let interactiveHelp: String = """
      <condition name>        Switch to that condition (for example notReady).
      tick [view,view,...]    Publish a tick; with views, change only those identities (e.g. tick overview,alerts).
      status                  Show the condition, open streams, current tick id, request count, push switches
                              and write settings.
      requests                List every request received (status method target authorization); never bodies.
      push on|off             Turn the push capability on or off.
      revoke on|off           Turn the device revoke switch on or off.
      writes MODE             Set the write path (unsupported, available, denied:<reason>, denied:proxy,
                              denied:header-dropped).
      latency MS              Set the write latency in milliseconds, 0-60000.
      follows                 List the followed fingerprints, oldest first.
      help                    Show this list.
      quit                    Stop the server and exit.
    """
}

/// `pulse-mock` command-line errors. `description` is printed to standard error before the usage text.
public enum MockCLIError: Error, Sendable, Equatable, CustomStringConvertible {
  /// `--help` or `-h` was given.
  case helpRequested
  /// An argument that is not a known flag.
  case unknownFlag(String)
  /// A value flag was last, or followed by another flag.
  case missingValue(flag: String)
  /// `--port` was not an integer in 0…65535.
  case invalidPort(String)
  /// `--condition` was not a `MockCondition.name`.
  case unknownCondition(String)
  /// `--heartbeat` was not a number of seconds in 1…60.
  case invalidHeartbeat(String)
  /// `--scenario` was not `<operation>=<scenario>` with both sides non-empty.
  case invalidScenario(String)
  /// The operation part of `--scenario` was not a `MockOperation` name.
  case unknownOperation(String)
  /// `--writes` was not a `MockWriteMode` CLI form.
  case invalidWrites(String)
  /// `--write-latency` was not an integer number of milliseconds in 0…60000.
  case invalidLatency(String)

  public var description: String {
    switch self {
    case .helpRequested:
      "help requested"
    case .unknownFlag(let flag):
      "unknown option '\(flag)'"
    case .missingValue(let flag):
      "option '\(flag)' needs a value"
    case .invalidPort(let raw):
      "invalid port '\(raw)': expected an integer from 0 to 65535"
    case .unknownCondition(let raw):
      "unknown condition '\(raw)'; expected one of: \(MockCondition.allNamed.map(\.name).joined(separator: ", "))"
    case .invalidHeartbeat(let raw):
      "invalid heartbeat '\(raw)': expected seconds from 1 to 60"
    case .invalidScenario(let raw):
      "invalid scenario '\(raw)': expected <operation>=<scenario>, e.g. "
        + "history-target:host.cpu.utilization=error-history-overloaded"
    case .unknownOperation(let name):
      "unknown operation '\(name)'; expected one of: overview, alerts, estate, timeline, history-estate[:<queryId>], "
        + "history-target[:<queryId>], history-alerts, history-checks, "
        + "pairing-redeem, device-register, device-remove, mutation-ack, mutation-ack-remove, mutation-silence, "
        + "mutation-silence-expire, follow, unfollow"
    case .invalidWrites(let raw):
      "invalid writes mode '\(raw)'; expected unsupported, available, denied:<reason>, denied:proxy or "
        + "denied:header-dropped"
    case .invalidLatency(let raw):
      "invalid write latency '\(raw)': expected milliseconds from 0 to 60000"
    }
  }
}
