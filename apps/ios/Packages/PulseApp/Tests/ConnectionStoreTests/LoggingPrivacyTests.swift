import Foundation
import PulseTestSupport
import Testing

/// Source scan over `Sources/ConnectionStore`: every interpolation inside a `Logger` call carries an explicit
/// `privacy:` argument, and every interpolation of an address (`baseURL`, a host, a URL) is `.private`.
/// Protection set: `Logger` calls in this module. Non-goal: strings built outside a logger interpolation, which the
/// module never logs.
@Suite("Logging privacy", .tags(.sourceScan))
struct LoggingPrivacyTests {
  static let module = "Packages/PulseApp/Sources/ConnectionStore"

  /// A logger call: `<name ending in log/Log/logger>.<level>(` or a signposter interval end.
  static var callStart: Regex<Substring> { /\b\w*(?:log|Log|logger|Logger|signposter)\.(?:debug|info|notice|error|fault|warning|trace|critical|log|endInterval|emitEvent)\(/ }

  /// The argument text of every logger call in `text`.
  static func loggerCalls(in text: String) -> [String] {
    var calls: [String] = []
    for match in text.matches(of: callStart.wordBoundaryKind(.simple)) {
      var depth = 1
      var index = match.range.upperBound
      while index < text.endIndex, depth > 0 {
        switch text[index] {
        case "(": depth += 1
        case ")": depth -= 1
        default: break
        }
        index = text.index(after: index)
      }
      calls.append(String(text[match.range.upperBound..<index]))
    }
    return calls
  }

  /// The body of every `\( … )` interpolation in `call`.
  static func interpolations(in call: String) -> [String] {
    var result: [String] = []
    var search = call.startIndex
    while let start = call.range(of: "\\(", range: search..<call.endIndex) {
      var depth = 1
      var index = start.upperBound
      while index < call.endIndex, depth > 0 {
        switch call[index] {
        case "(": depth += 1
        case ")": depth -= 1
        default: break
        }
        index = call.index(after: index)
      }
      result.append(String(call[start.upperBound..<call.index(before: index)]))
      search = index
    }
    return result
  }

  static var addressLike: Regex<Substring> { /(?i)baseURL|\bhost\b|host\(|\burl\b|absoluteString/ }

  /// Violations in one file's text.
  static func violations(in text: String, file: String) -> [String] {
    var found: [String] = []
    for call in loggerCalls(in: text) {
      for interpolation in interpolations(in: call) {
        if call.hasPrefix("\"coldLaunch\"") {
          // Signpost metadata: integers only, never an address.
          if interpolation.contains(addressLike) { found.append("\(file): signpost interpolates \(interpolation)") }
          continue
        }
        if !interpolation.contains("privacy:") {
          found.append("\(file): no privacy argument in \\(\(interpolation))")
        }
        if interpolation.contains(addressLike), !interpolation.contains("privacy: .private") {
          found.append("\(file): address not private in \\(\(interpolation))")
        }
      }
    }
    return found
  }

  @Test("Every logger interpolation in ConnectionStore has explicit privacy and addresses are private")
  func everyInterpolationHasPrivacy() throws {
    let files = try SourceTree.swiftFiles(under: Self.module)
    #expect(files.count >= 10)
    var calls = 0
    var problems: [String] = []
    for file in files {
      calls += Self.loggerCalls(in: file.text).count
      problems += Self.violations(in: file.text, file: file.path)
    }
    #expect(calls >= 10, "the scan found too few logger calls (\(calls)); the pattern is broken")
    #expect(problems.isEmpty, "\(problems.joined(separator: "\n"))")
  }

  @Test("The store writes no output outside os.Logger")
  func noPrintOrNSLog() throws {
    for file in try SourceTree.swiftFiles(under: Self.module) {
      #expect(!file.text.contains("print("), "\(file.path) prints")
      #expect(!file.text.contains("NSLog("), "\(file.path) uses NSLog")
    }
  }

  @Test("The scanner flags a missing privacy argument and a public address")
  func scannerSelfTest() {
    let bad = #"""
      logger.info("a=\(value) b=\(server.baseURL, privacy: .public) c=\(host, privacy: .private)")
      connectionLog.notice("""
        x=\(id, privacy: .public) y=\(url.absoluteString)
        """)
      """#
    let problems = Self.violations(in: bad, file: "Sample.swift")
    #expect(problems.count == 4, "\(problems)")
    let good = #"logger.info("a=\(value, privacy: .public) b=\(server.baseURL, privacy: .private)")"#
    #expect(Self.violations(in: good, file: "Good.swift").isEmpty)
    #expect(Self.loggerCalls(in: good).count == 1)
  }
}
