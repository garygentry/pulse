import Foundation
import PulseTestSupport
import Testing

/// Source scan over `ConnectionStore`, the Glance modules and both extensions: every interpolation inside a `Logger`
/// call carries an explicit `privacy:` argument, and every interpolation of an address (`baseURL`, a host, a URL) is
/// `.private`.
/// Protection set: `Logger` calls in the directories of `modules`, made through a stored logger (`log.info(`) or
/// directly (`Logger.pulse(.glance).info(`), and `print(`/`NSLog(` there. Each directory has a minimum call count, so
/// a broken pattern cannot pass as "no violations".
/// Non-goals: strings built outside a logger interpolation, and GlanceCore, which does not log.
@Suite("Logging privacy", .tags(.sourceScan))
struct LoggingPrivacyTests {
  static let connectionStore = "Packages/PulseApp/Sources/ConnectionStore"

  /// The scanned directories, each with the fewest logger calls the scan must find in it.
  static let modules: [(path: String, minimumCalls: Int)] = [
    (connectionStore, 10),
    ("Packages/PulseApp/Sources/Glance", 10),
    ("Packages/PulseApp/Sources/GlanceWidgetsUI", 1),
    ("PulseWidgets", 0),
    ("PulseNotificationService", 1),
  ]

  /// A logger call: `<name ending in log/Log/logger>.<level>(`, `Logger.pulse(…).<level>(` or a signposter interval end.
  static var callStart: Regex<Substring> { /\b(?:\w*(?:log|Log|logger|Logger|signposter)|Logger\.pulse\([^)]*\))\.(?:debug|info|notice|error|fault|warning|trace|critical|log|endInterval|emitEvent)\(/ }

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

  /// A call to `print` or `NSLog`, but not to a name that merely ends in "print", such as `isFingerprint(`.
  static var printCall: Regex<Substring> { /\b(?:print|NSLog)\(/.wordBoundaryKind(.simple) }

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

  @Test("Every logger interpolation has explicit privacy and addresses are private")
  func everyInterpolationHasPrivacy() throws {
    for module in Self.modules {
      let files = try SourceTree.swiftFiles(under: module.path)
      #expect(!files.isEmpty, "\(module.path): no Swift files scanned")
      if module.path == Self.connectionStore { #expect(files.count >= 10) }
      var calls = 0
      var problems: [String] = []
      for file in files {
        calls += Self.loggerCalls(in: file.text).count
        problems += Self.violations(in: file.text, file: file.path)
      }
      #expect(
        calls >= module.minimumCalls,
        "\(module.path): found \(calls) logger calls, expected at least \(module.minimumCalls); the pattern is broken")
      #expect(problems.isEmpty, "\(module.path):\n\(problems.joined(separator: "\n"))")
    }
  }

  @Test("The scanned modules write no output outside os.Logger")
  func noPrintOrNSLog() throws {
    for module in Self.modules {
      for file in try SourceTree.swiftFiles(under: module.path) {
        #expect(!file.text.contains(Self.printCall), "\(file.path) calls print or NSLog")
      }
    }
  }

  @Test("The print scan matches whole names only")
  func printSelfTest() {
    #expect("    print(value)".contains(Self.printCall))
    #expect("Swift.print(value)".contains(Self.printCall))
    #expect("NSLog(value)".contains(Self.printCall))
    #expect(!"PushLimits.isFingerprint(value)".contains(Self.printCall))
  }

  @Test("The scanner sees calls made directly on Logger.pulse")
  func directLoggerSelfTest() {
    let sample = #"Logger.pulse(.glance).info("a=\(value) b=\(host, privacy: .public)")"#
    #expect(Self.loggerCalls(in: sample).count == 1)
    #expect(Self.violations(in: sample, file: "Sample.swift").count == 2)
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
