import PulseKit

/// One line typed at the interactive `pulse-mock` prompt.
public enum MockCLICommand: Sendable, Equatable {
  /// A condition name: switch to it.
  case condition(MockCondition)
  /// `tick` (`nil`: change every identity) or `tick overview,alerts` (only those views).
  case tick(Set<ViewKind>?)
  /// `status`.
  case status
  /// `requests`.
  case requests
  /// `push on` / `push off`: the push capability switch.
  case push(Bool)
  /// `revoke on` / `revoke off`: the device revoke switch.
  case revoke(Bool)
  /// `writes MODE`: the write path (`MockWriteMode.init(argument:)`).
  case writes(MockWriteMode)
  /// `latency MS`: the write latency in milliseconds, 0…60000.
  case latency(Int)
  /// `follows`: list the followed fingerprints.
  case follows
  /// `help`.
  case help
  /// `quit`.
  case quit
  /// A blank line; does nothing.
  case empty
  /// Anything else, trimmed.
  case unknown(String)

  /// Parses one input line. Leading and trailing whitespace is ignored; names are case-sensitive.
  public init(line: String) {
    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
    let words = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
    switch words.first {
    case nil:
      self = .empty
    case "tick" where words.count == 1:
      self = .tick(nil)
    case "tick" where words.count == 2:
      let names = words[1].split(separator: ",", omittingEmptySubsequences: false).map(String.init)
      let views = names.compactMap(ViewKind.init(rawValue:))
      self = views.count == names.count ? .tick(Set(views)) : .unknown(trimmed)
    case "status" where words.count == 1: self = .status
    case "requests" where words.count == 1: self = .requests
    case "push" where words.count == 2:
      self = Self.onOff(words[1]).map(Self.push) ?? .unknown(trimmed)
    case "revoke" where words.count == 2:
      self = Self.onOff(words[1]).map(Self.revoke) ?? .unknown(trimmed)
    case "writes" where words.count == 2:
      self = MockWriteMode(argument: words[1]).map(Self.writes) ?? .unknown(trimmed)
    case "latency" where words.count == 2:
      self = MockCLIOptions.writeLatencyMilliseconds(words[1]).map(Self.latency) ?? .unknown(trimmed)
    case "follows" where words.count == 1: self = .follows
    case "help" where words.count == 1: self = .help
    case "quit" where words.count == 1: self = .quit
    case let name? where words.count == 1:
      self = MockCondition(name: name).map(Self.condition) ?? .unknown(trimmed)
    default:
      self = .unknown(trimmed)
    }
  }

  /// `on` → `true`, `off` → `false`, anything else `nil`.
  private static func onOff(_ word: String) -> Bool? {
    switch word {
    case "on": true
    case "off": false
    default: nil
    }
  }

  /// `duration` in whole milliseconds, for `status`.
  private static func milliseconds(_ duration: Duration) -> Int64 {
    let (seconds, attoseconds) = duration.components
    return seconds * 1_000 + attoseconds / 1_000_000_000_000_000
  }

  /// Runs the command against `mock` and returns the text to print (no trailing newline; empty prints nothing).
  /// `.quit` only returns its text; the caller stops the server and exits.
  public func run(on mock: MockServer) async -> String {
    switch self {
    case .condition(let condition):
      do throws(MockServerError) {
        try await mock.apply(condition)
        return "condition \(condition.name)"
      } catch {
        return error.description
      }
    case .tick(let views):
      return "tick \(mock.emitTick(changing: views).id)"
    case .status:
      return """
        condition \(mock.condition.name)
        open streams \(mock.openStreamCount)
        current tick \(mock.currentTick.id)
        requests \(mock.requests.count)
        push capability \(mock.pushCapability ? "on" : "off")
        revoked \(mock.deviceRevoked ? "on" : "off")
        writes \(mock.writeMode)
        write latency \(Self.milliseconds(mock.writeLatency))
        """
    case .requests:
      // Never the body: the authorization summary carries no secret.
      return mock.requests.map { "\($0.status) \($0.method) \($0.target) \($0.authorization)" }
        .joined(separator: "\n")
    case .push(let enabled):
      do throws(MockServerError) {
        try await mock.setPushCapability(enabled)
        return "push capability \(enabled ? "on" : "off")"
      } catch {
        return error.description
      }
    case .revoke(let revoked):
      do throws(MockServerError) {
        try await mock.setDeviceRevoked(revoked)
        return "revoke \(revoked ? "on" : "off")"
      } catch {
        return error.description
      }
    case .writes(let mode):
      do throws(MockServerError) {
        try await mock.setWrites(mode)
        return "writes \(mode)"
      } catch {
        return error.description
      }
    case .latency(let milliseconds):
      do throws(MockServerError) {
        try await mock.setWriteLatency(.milliseconds(milliseconds))
        return "write latency \(milliseconds)"
      } catch {
        return error.description
      }
    case .follows:
      do throws(MockServerError) {
        return try await mock.followedFingerprints().joined(separator: "\n")
      } catch {
        return error.description
      }
    case .help:
      return MockCLIOptions.interactiveHelp
    case .quit:
      return "stopping"
    case .empty:
      return ""
    case .unknown(let text):
      return "unknown command '\(text)'; type help"
    }
  }
}
