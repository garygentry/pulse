import Foundation
import PulseTestSupport
import Testing

/// Monitoring logs only fixed-vocabulary values: every interpolation is `privacy: .public`, none names alert or target
/// content, and the only events are the three monitoring events.
@Suite("Monitoring log lines carry no user data")
struct MonitoringLogScanTests {
  static let sources = "Packages/PulseApp/Sources/Monitoring"
  static let events: Set<String> = ["monitoring.read.failed", "monitoring.history.failed", "monitoring.route.rejected"]
  /// Identifiers that carry alert or target content and must never be logged.
  static let banned = ["labels", "annotations", "name", "drilldownId", "fingerprint"]
  /// Interpolations allowed despite a banned identifier: the route rejection names the failing parameter, a constant.
  static let allowedExpressions: Set<String> = ["error.name"]

  /// One logger call: its full text from the method name to the closing parenthesis.
  struct Call { let file: String; let line: Int; let text: String }

  /// The text from `start` (just after an opening parenthesis) to its matching closing parenthesis.
  static func balanced(_ text: Substring, from start: String.Index) -> Substring {
    var depth = 1
    var index = start
    while index < text.endIndex {
      switch text[index] {
      case "(": depth += 1
      case ")":
        depth -= 1
        if depth == 0 { return text[start..<index] }
      default: break
      }
      index = text.index(after: index)
    }
    return text[start...]
  }

  /// Every logger call in `text`.
  static func calls(in text: String, file: String) throws -> [Call] {
    let pattern = try Regex(#"(?:\blogger|Logger\.pulse\(\.\w+\))\.(?:debug|info|notice|error|fault|warning|trace|critical|log)\("#)
    return text.matches(of: pattern).map { match in
      let line = text[..<match.range.lowerBound].reduce(1) { $1 == "\n" ? $0 + 1 : $0 }
      return Call(file: file, line: line, text: String(balanced(text[...], from: match.range.upperBound)))
    }
  }

  /// The expressions interpolated into `call` (the text inside each `\(…)`).
  static func interpolations(in call: String) -> [String] {
    var result: [String] = []
    var search = call.startIndex
    while let range = call.range(of: "\\(", range: search..<call.endIndex) {
      let inner = balanced(call[...], from: range.upperBound)
      result.append(String(inner))
      search = inner.endIndex
    }
    return result
  }

  /// The event name: the first word of the message literal.
  static func eventName(in call: String) -> String? {
    guard let quote = call.firstIndex(of: "\"") else { return nil }
    let rest = call[quote...].drop { $0 == "\"" || $0.isWhitespace }
    let name = rest.prefix { !$0.isWhitespace && $0 != "\"" }
    return name.isEmpty ? nil : String(name)
  }

  /// The rules `interpolation` breaks.
  static func problems(_ interpolation: String) -> [String] {
    var found: [String] = []
    if !interpolation.contains("privacy: .public") { found.append("not privacy: .public") }
    let expression = interpolation.split(separator: ",", maxSplits: 1).first.map {
      $0.trimmingCharacters(in: .whitespaces)
    } ?? ""
    if !allowedExpressions.contains(expression) {
      let words = Set(expression.split { !($0.isLetter || $0.isNumber || $0 == "_") }.map(String.init))
      for name in banned where words.contains(name) { found.append("names \(name)") }
    }
    if interpolation.contains("privacy:") && !interpolation.contains("privacy: .public") {
      found.append("privacy other than .public")
    }
    return found
  }

  @Test func logLinesAreFixedVocabulary() throws {
    var scannedFiles = 0
    var calls: [Call] = []
    for file in try SourceTree.swiftFiles(under: Self.sources) {
      scannedFiles += 1
      calls += try Self.calls(in: file.text, file: file.path)
    }
    #expect(scannedFiles > 0, "no Monitoring sources scanned: the path moved")
    #expect(!calls.isEmpty, "no logger calls found: is the scan pattern stale?")
    var found: [String] = []
    var names = Set<String>()
    for call in calls {
      let where_ = "\(call.file):\(call.line)"
      guard let name = Self.eventName(in: call.text) else { found.append("\(where_): no event name"); continue }
      names.insert(name)
      if !Self.events.contains(name) { found.append("\(where_): unknown event \(name)") }
      for interpolation in Self.interpolations(in: call.text) {
        for problem in Self.problems(interpolation) { found.append("\(where_): \\(\(interpolation)) \(problem)") }
      }
    }
    #expect(found.isEmpty, "log rule violations:\n\(found.joined(separator: "\n"))")
    #expect(names == Self.events, "events logged: \(names.sorted())")
  }

  /// The `key=` fields each event carries, in order; nothing else may be logged with it.
  static let eventFields: [String: [String]] = [
    "monitoring.read.failed": ["view", "screen", "error"],
    "monitoring.history.failed": ["source", "screen", "error", "code"],
    "monitoring.route.rejected": ["path", "param"],
  ]

  /// The `key` of every `key=\(…)` field in `call`, in order.
  static func fieldKeys(in call: String) throws -> [String] {
    let pattern = try Regex(#"(\w+)=\\\("#)
    return call.matches(of: pattern).compactMap { $0.output[1].substring.map(String.init) }
  }

  @Test func eventsCarryOnlyTheirFields() throws {
    var found: [String: [String]] = [:]
    for file in try SourceTree.swiftFiles(under: Self.sources) {
      for call in try Self.calls(in: file.text, file: file.path) {
        guard let name = Self.eventName(in: call.text) else { continue }
        let keys = try Self.fieldKeys(in: call.text)
        #expect(Self.interpolations(in: call.text).count == keys.count, "\(call.file):\(call.line) unkeyed value")
        found[name] = keys
      }
    }
    #expect(found == Self.eventFields)
    #expect(try Self.fieldKeys(in: #"x.notice("monitoring.route.rejected path=\(p) param=\(e) url=\(u)")"#)
      == ["path", "param", "url"])
  }

  @Test func plantedViolationsAreFlagged() throws {
    let planted = #"logger.notice("monitoring.read.failed alert=\(alert.labels)")"#
    let calls = try Self.calls(in: planted, file: "planted")
    #expect(calls.count == 1)
    let interpolations = calls.flatMap { Self.interpolations(in: $0.text) }
    #expect(interpolations == ["alert.labels"])
    let problems = interpolations.flatMap(Self.problems)
    #expect(problems.contains("not privacy: .public"))
    #expect(problems.contains("names labels"))
    #expect(Self.problems("fingerprint, privacy: .public") == ["names fingerprint"])
    #expect(Self.problems("x, privacy: .private").contains("privacy other than .public"))
    let unknown = try Self.calls(in: #"Logger.pulse(.monitoring).notice("monitoring.other x=1")"#, file: "planted")
    #expect(unknown.compactMap { Self.eventName(in: $0.text) } == ["monitoring.other"])
  }

  @Test func allowedLinesPass() throws {
    #expect(Self.problems("view.rawValue, privacy: .public").isEmpty)
    #expect(Self.problems("error.name, privacy: .public").isEmpty)
    let multiline = "logger.notice(\"\"\"\n  monitoring.read.failed view=\\(v, privacy: .public)\n  \"\"\")"
    let calls = try Self.calls(in: multiline, file: "sample")
    #expect(calls.compactMap { Self.eventName(in: $0.text) } == ["monitoring.read.failed"])
  }
}
