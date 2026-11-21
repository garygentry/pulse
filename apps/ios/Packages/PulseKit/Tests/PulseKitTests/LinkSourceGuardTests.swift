import Foundation
import Testing
import PulseTestSupport

/// Link parsing is pure, untrusted-input code that behaves the same in every build and never reaches the network.
///
/// Protection set, in `Sources/PulseKit/Link/` code (comments excluded): no `#if` of any kind, `URLSession`,
/// `import Network`, `CFHost`, `getaddrinfo`, `Logger`, `ProcessInfo`, `UserDefaults`, `async` or `URLComponents`;
/// no string literal containing `://` other than `"https://"` (no compiled-in server address).
/// Non-goals: comments, test sources, other modules, and runtime behaviour (the parity tests cover that).
@Suite("Link source guard", .tags(.sourceScan))
struct LinkSourceGuardTests {
  static let directory = "Packages/PulseKit/Sources/PulseKit/Link"
  static let expectedFiles: Set<String> = [
    "AddressNormaliser.swift", "ConnectLink.swift", "HostCanonicaliser.swift", "LinkRejection.swift",
  ]

  /// Forbidden tokens, matched against code with comments and string literals removed. Matching uses simple word
  /// boundaries: the default Unicode boundaries treat `URLSession.shared` as one word, so `\bURLSession\b` would miss it.
  static var forbidden: [(name: String, pattern: Regex<Substring>)] { [
    ("#if", /#if\b/),
    ("URLSession", /\bURLSession\b/),
    ("import Network", /\bimport\s+Network\b/),
    ("CFHost", /\bCFHost/),
    ("getaddrinfo", /\bgetaddrinfo\b/),
    ("Logger", /\bLogger\b/),
    ("ProcessInfo", /\bProcessInfo\b/),
    ("UserDefaults", /\bUserDefaults\b/),
    ("async", /\basync\b/),
    ("URLComponents", /\bURLComponents\b/),
  ] }

  /// One source line split into code (comments and literal contents removed) and its string literals.
  struct ScannedLine {
    var code = ""
    var literals: [String] = []
  }

  /// A small lexer: removes `//` and `/* */` comments, and lifts the contents of `"…"` literals (escapes kept
  /// verbatim) out of the code. Block comments may span lines; string literals in these sources do not.
  static func scan(_ text: String) -> [ScannedLine] {
    var lines: [ScannedLine] = []
    var inBlockComment = false
    for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
      var line = ScannedLine()
      let chars = Array(raw)
      var i = 0
      while i < chars.count {
        let c = chars[i]
        let next: Character? = i + 1 < chars.count ? chars[i + 1] : nil
        if inBlockComment {
          if c == "*", next == "/" { inBlockComment = false; i += 2 } else { i += 1 }
          continue
        }
        if c == "/", next == "/" { break }
        if c == "/", next == "*" { inBlockComment = true; i += 2; continue }
        if c == "\"" {
          var literal = ""
          i += 1
          while i < chars.count, chars[i] != "\"" {
            if chars[i] == "\\", i + 1 < chars.count { literal.append(chars[i]); i += 1 }
            literal.append(chars[i]); i += 1
          }
          i += 1
          line.literals.append(literal)
          line.code += "\"\""
          continue
        }
        line.code.append(c)
        i += 1
      }
      lines.append(line)
    }
    return lines
  }

  /// Every violation in `text`, as "line: rule".
  static func violations(in text: String) -> [String] {
    var found: [String] = []
    for (index, line) in scan(text).enumerated() {
      for rule in forbidden where line.code.contains(rule.pattern.wordBoundaryKind(.simple)) {
        found.append("\(index + 1): forbidden \(rule.name)")
      }
      for literal in line.literals where literal.contains("://") && literal != "https://" {
        found.append("\(index + 1): URL-shaped literal \"\(literal)\"")
      }
    }
    return found
  }

  @Test("Link/ sources are build-invariant, offline and carry no server address")
  func linkSourcesAreClean() throws {
    let files = try SourceTree.swiftFiles(under: Self.directory)
    #expect(Set(files.map { URL(fileURLWithPath: $0.path).lastPathComponent }) == Self.expectedFiles)
    for file in files {
      for violation in Self.violations(in: file.text) {
        Issue.record("\(file.path):\(violation)")
      }
    }
  }

  @Test("The scanner flags each rule and ignores comments")
  func scannerCanFail() {
    let bad = """
    #if DEBUG
    let session = URLSession.shared
    import Network
    let h = CFHostCreateWithName
    getaddrinfo(nil, nil, nil, nil)
    let log = Logger()
    let env = ProcessInfo.processInfo
    let d = UserDefaults.standard
    func f() async {}
    let c = URLComponents()
    let mock = "http://127.0.0.1:8080"
    """
    #expect(Self.violations(in: bad).count == 11, "\(Self.violations(in: bad))")
    let clean = """
    // #if DEBUG, URLSession, Logger, async and "http://localhost" are fine in a comment.
    /* URLComponents
       ProcessInfo */
    let prefix = "https://" // the one allowed scheme literal
    let escaped = "a\\"b" + "#/:<>?@[\\\\]^|"
    """
    #expect(Self.violations(in: clean).isEmpty)
  }
}
