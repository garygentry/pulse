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
    case "help" where words.count == 1: self = .help
    case "quit" where words.count == 1: self = .quit
    case let name? where words.count == 1:
      self = MockCondition(name: name).map(Self.condition) ?? .unknown(trimmed)
    default:
      self = .unknown(trimmed)
    }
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
        """
    case .requests:
      return mock.requests.map { "\($0.status) \($0.method) \($0.target)" }.joined(separator: "\n")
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
