import Foundation
import PulseTestSupport
import Testing

/// Secrets stay confined in the Notifications sources and the app's Debug notifications bridge.
///
/// Protection set (comments excluded; string-literal contents are lexed separately, so an interpolation inside a
/// `"…"` or `"""…"""` literal is still seen):
/// - R-1: no logging statement interpolates a credential, pairing token, APNs token, secret, raw value or display
///   name (`tokenSuffix` is allowed).
/// - R-2: `revealForAuthorization(` is called only in `Persistence/PairingStore.swift`.
/// - R-3: `revealForRedemption(` is called only in `Pairing/PairingFlow.swift`.
/// - R-4: `Views/` never touches a credential or an APNs token, and renders a payload title or body only through
///   `Text(verbatim:)`.
/// - R-5: a host is interpolated on a logging statement only with `privacy: .private`.
///
/// Non-goals: a secret laundered through a renamed local or a helper, values built by string concatenation, runtime
/// `OSLog` privacy behaviour, PulseKit sources (ClientSourceGuardTests) and test sources.
@Suite("Notifications secret scan", .tags(.sourceScan))
struct NotificationsSecretScanTests {
  struct SourceFile: Sendable {
    let path: String
    /// The file lexed once.
    let lines: [Line]

    init(path: String, text: String) {
      self.path = path
      self.lines = NotificationsSecretScanTests.lex(text)
    }
  }

  static let directory = "Packages/PulseApp/Sources/Notifications"
  static let bridge = "Pulse/DebugNotifications.swift"
  static let pairingStore = "Packages/PulseApp/Sources/Notifications/Persistence/PairingStore.swift"
  static let pairingFlow = "Packages/PulseApp/Sources/Notifications/Pairing/PairingFlow.swift"

  /// Read and lexed once for the whole suite.
  static let scanned = Result { try readFiles() }

  static func scannedFiles() throws -> [SourceFile] { try scanned.get() }

  static func readFiles() throws -> [SourceFile] {
    var files = try SourceTree.swiftFiles(under: directory).map { SourceFile(path: $0.path, text: $0.text) }
    files.append(SourceFile(path: bridge, text: try SourceTree.read(bridge)))
    return files
  }

  // MARK: - Lexer

  /// One source line: code with comments and literal contents removed (interpolated code is kept as code), the
  /// literal text found on the line, and the code of every interpolation that starts on it.
  struct Line: Sendable {
    var code = ""
    var literals: [String] = []
    var interpolations: [String] = []
  }

  private enum Frame {
    /// Code. `interpolation` holds the start offset and line of an interpolation's code; nil for the file's code.
    case code(depth: Int, interpolation: (start: Int, line: Int)?)
    case string(triple: Bool, hashes: Int)
  }

  /// Lexes `text` into lines. Handles `//` and nested `/* */` comments, `"…"`, `"""…"""` and raw (`#"…"#`)
  /// literals, and `\(…)` interpolations (with nested literals) inside them.
  static func lex(_ text: String) -> [Line] {
    let chars = Array(text)
    var lines = [Line()]
    var stack: [Frame] = [.code(depth: 0, interpolation: nil)]
    var blockDepth = 0
    var literal = ""
    var i = 0

    func at(_ offset: Int) -> Character? { offset < chars.count ? chars[offset] : nil }
    func hashes(from offset: Int) -> Int {
      var n = 0
      while at(offset + n) == "#" { n += 1 }
      return n
    }
    func flushLiteral() {
      lines[lines.count - 1].literals.append(literal)
      literal = ""
    }

    while i < chars.count {
      let c = chars[i]
      switch stack[stack.count - 1] {
      case .code(let depth, let interpolation):
        if c == "\n" {
          lines.append(Line()); i += 1; continue
        }
        if blockDepth > 0 {
          if c == "*", at(i + 1) == "/" { blockDepth -= 1; i += 2 }
          else if c == "/", at(i + 1) == "*" { blockDepth += 1; i += 2 }
          else { i += 1 }
          continue
        }
        if c == "/", at(i + 1) == "/" {
          while i < chars.count, chars[i] != "\n" { i += 1 }
          continue
        }
        if c == "/", at(i + 1) == "*" { blockDepth = 1; i += 2; continue }
        let n = hashes(from: i)
        if at(i + n) == "\"" {
          let triple = at(i + n + 1) == "\"" && at(i + n + 2) == "\""
          stack.append(.string(triple: triple, hashes: n))
          lines[lines.count - 1].code.append("\"")
          i += n + (triple ? 3 : 1)
          continue
        }
        if c == "(" {
          stack[stack.count - 1] = .code(depth: depth + 1, interpolation: interpolation)
        } else if c == ")" {
          if let interpolation, depth == 0 {
            lines[interpolation.line].interpolations.append(String(chars[interpolation.start..<i]))
            stack.removeLast()
            i += 1
            continue
          }
          stack[stack.count - 1] = .code(depth: max(0, depth - 1), interpolation: interpolation)
        }
        lines[lines.count - 1].code.append(c)
        i += 1

      case .string(let triple, let n):
        if c == "\n" {
          flushLiteral()
          if !triple { stack.removeLast() }  // unterminated: recover at the line end
          lines.append(Line()); i += 1; continue
        }
        if c == "\\", hashes(from: i + 1) == n {
          if at(i + 1 + n) == "(" {
            let start = i + 2 + n
            stack.append(.code(depth: 0, interpolation: (start: start, line: lines.count - 1)))
            i = start
            continue
          }
          guard let next = at(i + 1 + n), next != "\n" else { i += 1 + n; continue }  // line continuation
          literal.append(next)
          i += 2 + n
          continue
        }
        let closes = triple ? (c == "\"" && at(i + 1) == "\"" && at(i + 2) == "\"") : c == "\""
        let quoteLength = triple ? 3 : 1
        if closes, hashes(from: i + quoteLength) == n {
          flushLiteral()
          lines[lines.count - 1].code.append("\"")
          stack.removeLast()
          i += quoteLength + n
          continue
        }
        literal.append(c)
        i += 1
      }
    }
    if !literal.isEmpty { flushLiteral() }
    return lines
  }

  // MARK: - Logging statements

  static var loggingMarker: Regex<Substring> {
    /\bLogger\b|\.debug\(|\.info\(|\.notice\(|\.error\(|\.fault\(|\.log\(|\bprint\(|\bdump\(|\bos_log\(|signposter/
  }

  /// A logging statement: its first line (1-based) and the interpolations it contains.
  struct Statement {
    let line: Int
    let interpolations: [String]
  }

  /// Every logging statement in `lines`. A statement starts at a line whose code holds a logging marker and runs
  /// until the parentheses opened after the marker close again.
  static func loggingStatements(_ lines: [Line]) -> [Statement] {
    var result: [Statement] = []
    var index = 0
    while index < lines.count {
      guard let match = lines[index].code.matches(of: loggingMarker.wordBoundaryKind(.simple)).last else {
        index += 1; continue
      }
      var depth = 0
      var opened = false
      var end = index
      var tail = lines[index].code[match.range.lowerBound...]
      scanning: while true {
        for ch in tail {
          if ch == "(" { depth += 1; opened = true }
          if ch == ")" { depth -= 1 }
          if opened, depth <= 0 { break scanning }
        }
        if !opened || end + 1 >= lines.count { break }
        end += 1
        tail = lines[end].code[...]
      }
      result.append(Statement(line: index + 1, interpolations: lines[index...end].flatMap(\.interpolations)))
      index = end + 1
    }
    return result
  }

  /// Identifiers in an interpolation's code, ignoring the text of literals nested inside it.
  static func identifiers(in interpolation: String) -> [String] {
    interpolation.replacing(/"[^"]*"/, with: "\"\"")
      .matches(of: /[A-Za-z_][A-Za-z0-9_]*/).map { String($0.output) }
  }

  /// R-1's names. `token`, `secret` and `credential` match any identifier containing them (case-insensitive), except
  /// `tokenSuffix`; the others match exactly.
  static let containedSecretNames = ["token", "secret", "credential"]
  static let exactSecretNames: Set<String> = [
    "revealForAuthorization", "revealForRedemption", "apnsToken", "confirmedApnsTokenHex", "raw", "PairingTokenBox",
    "displayName",
  ]

  static func isSecretName(_ identifier: String) -> Bool {
    if identifier == "tokenSuffix" { return false }
    if exactSecretNames.contains(identifier) { return true }
    let lower = identifier.lowercased()
    return containedSecretNames.contains { lower.contains($0) }
  }

  static func isHostName(_ identifier: String) -> Bool {
    let lower = identifier.lowercased()
    return ["host", "hostname", "baseurl", "url", "address", "endpoint"].contains(lower)
      || lower.hasSuffix("host") || lower.hasSuffix("url")
  }

  // MARK: - Rules

  /// R-1 violations, as "path:line: identifier".
  static func secretInterpolations(_ files: [SourceFile]) -> [String] {
    files.flatMap { file in
      loggingStatements(file.lines).flatMap { statement in
        statement.interpolations.flatMap(identifiers(in:)).filter(isSecretName)
          .map { "\(file.path):\(statement.line): \($0)" }
      }
    }
  }

  /// R-5 violations: a host interpolated on a logging statement without `privacy: .private`.
  static func publicHosts(_ files: [SourceFile]) -> [String] {
    files.flatMap { file in
      loggingStatements(file.lines).flatMap { statement in
        statement.interpolations
          .filter { identifiers(in: $0).contains(where: isHostName) && !$0.contains("privacy: .private") }
          .map { "\(file.path):\(statement.line): \($0)" }
      }
    }
  }

  /// Paths of the files that call `name(` in code (comments and literal contents excluded; declarations ignored).
  static func callSites(of name: String, in files: [SourceFile]) -> Set<String> {
    let call = try! Regex("\\b\(name)\\(").wordBoundaryKind(.simple)
    let declaration = try! Regex("\\bfunc\\s+\(name)\\(").wordBoundaryKind(.simple)
    return Set(files.filter { file in
      file.lines.contains { $0.code.contains(call) && !$0.code.contains(declaration) }
    }.map(\.path))
  }

  static let viewForbidden = [
    "credential(for:", "revealForAuthorization", "revealForRedemption", "confirmedApnsTokenHex", "apnsToken",
  ]

  /// A `Text(` that renders a payload's title or body without `verbatim:`.
  static var payloadTextWithoutVerbatim: Regex<Substring> {
    /\bText\((?!\s*verbatim:)[^)]*\b(?:snapshot|payload)\b[^)]*\b(?:title|body)\b/
  }

  /// R-4 violations in files under `Views/`, as "path:line: rule".
  static func viewViolations(_ files: [SourceFile]) -> [String] {
    files.filter { $0.path.contains("/Views/") }.flatMap { file in
      file.lines.enumerated().flatMap { index, line -> [String] in
        var found = viewForbidden.filter { line.code.contains($0) }.map { "\(file.path):\(index + 1): \($0)" }
        if line.code.contains(payloadTextWithoutVerbatim.wordBoundaryKind(.simple)) {
          found.append("\(file.path):\(index + 1): payload text without verbatim")
        }
        return found
      }
    }
  }

  // MARK: - Tests

  @Test("The scanned file set is non-empty and holds the reveal call sites")
  func scannedFilesArePresent() throws {
    let paths = Set(try Self.scannedFiles().map(\.path))
    #expect(paths.count > 10, "\(paths.count) files")
    #expect(paths.contains(Self.pairingStore))
    #expect(paths.contains(Self.pairingFlow))
    #expect(paths.contains(Self.bridge))
    #expect(paths.contains { $0.contains("/Views/") })
    // The real sources do have logging statements, so R-1 and R-5 scan something.
    let statements = try Self.scannedFiles().map { Self.loggingStatements($0.lines).count }.reduce(0, +)
    #expect(statements > 20, "\(statements) logging statements")
  }

  @Test("R-1: no logging statement interpolates a secret")
  func noSecretInLogs() throws {
    let violations = Self.secretInterpolations(try Self.scannedFiles())
    #expect(violations.isEmpty, "\(violations)")
  }

  @Test("R-2: revealForAuthorization( is called only in PairingStore.swift")
  func authorizationRevealConfined() throws {
    #expect(Self.callSites(of: "revealForAuthorization", in: try Self.scannedFiles()) == [Self.pairingStore])
  }

  @Test("R-3: revealForRedemption( is called only in PairingFlow.swift")
  func redemptionRevealConfined() throws {
    #expect(Self.callSites(of: "revealForRedemption", in: try Self.scannedFiles()) == [Self.pairingFlow])
  }

  @Test("R-4: Views touch no secret and render payload text verbatim")
  func viewsAreClean() throws {
    let violations = Self.viewViolations(try Self.scannedFiles())
    #expect(violations.isEmpty, "\(violations)")
  }

  @Test("R-5: a host is logged only with privacy: .private")
  func hostsArePrivate() throws {
    let violations = Self.publicHosts(try Self.scannedFiles())
    #expect(violations.isEmpty, "\(violations)")
  }

  @Test("R-6: each scanner reports a seeded violation and ignores a commented-out one")
  func scannersCanFail() {
    func file(_ text: String, path: String = "Packages/PulseApp/Sources/Notifications/X.swift") -> [SourceFile] {
      [SourceFile(path: path, text: text)]
    }
    let view = "Packages/PulseApp/Sources/Notifications/Views/V.swift"

    // R-1, every name, on single-line and triple-quoted literals.
    for name in ["revealForAuthorization()", "revealForRedemption()", "credential", "apnsToken",
                 "confirmedApnsTokenHex", "secret", "id.raw", "PairingTokenBox()", "token", "displayName",
                 "pairToken"] {
      #expect(Self.secretInterpolations(file(#"logger.info("x \(\#(name))")"#)).count == 1, "\(name)")
    }
    let triple = #"""
      PushLog.logger.error("""
        push.x server=\(id, privacy: .public) \
        value=\(record.credential, privacy: .private)
        """)
      """#
    #expect(Self.secretInterpolations(file(triple)).count == 1)
    let multiLine = #"""
      PushLog.logger.info(
        "push.x hasPush=\(hasPush, privacy: .public) name=\(displayName, privacy: .public)")
      """#
    #expect(Self.secretInterpolations(file(multiLine)).count == 1)
    #expect(Self.secretInterpolations(file(#"print("\(apnsToken)")"#)).count == 1)
    #expect(Self.secretInterpolations(file(#"dump("\(secret)")"#)).count == 1)
    #expect(Self.secretInterpolations(file(#"os_log("%@", "\(token)")"#)).count == 1)
    // Allowed: tokenSuffix, a literal word (not interpolated), and non-logging code.
    #expect(Self.secretInterpolations(file(#"logger.info("push.apns.token tokenSuffix=\(tokenSuffix, privacy: .public)")"#)).isEmpty)
    #expect(Self.secretInterpolations(file(#"let s = "credential \(credential)""#)).isEmpty)
    #expect(Self.secretInterpolations(file(#"""
      // logger.info("x \(credential)")
      /* logger.error("""
         \(token)
         """) */
      """#)).isEmpty)

    // R-2 and R-3.
    #expect(Self.callSites(of: "revealForAuthorization", in: file("let v = c.revealForAuthorization()")).count == 1)
    #expect(Self.callSites(of: "revealForRedemption", in: file("let v = s.revealForRedemption()")).count == 1)
    #expect(Self.callSites(of: "revealForRedemption", in: file(#"let v = "\(s.revealForRedemption())""#)).count == 1)
    #expect(Self.callSites(of: "revealForAuthorization", in: file("// c.revealForAuthorization()")).isEmpty)
    #expect(Self.callSites(of: "revealForRedemption", in: file(#"let doc = "revealForRedemption()""#)).isEmpty)

    // R-4.
    for snippet in ["let c = provider.credential(for: id)", "let t = record.confirmedApnsTokenHex",
                    "let a = apnsToken", "let v = c.revealForAuthorization()", "let v = s.revealForRedemption()",
                    "Text(snapshot.title)", "Text(content.snapshot.body).font(.body)"] {
      #expect(Self.viewViolations(file(snippet, path: view)).count == 1, "\(snippet)")
    }
    #expect(Self.viewViolations(file("Text(verbatim: snapshot.title)", path: view)).isEmpty)
    #expect(Self.viewViolations(file("// let a = apnsToken; Text(snapshot.title)", path: view)).isEmpty)
    #expect(Self.viewViolations(file("let a = apnsToken")).isEmpty, "only Views/ is checked")

    // R-5.
    #expect(Self.publicHosts(file(#"logger.info("x host=\(url.host, privacy: .public)")"#)).count == 1)
    #expect(Self.publicHosts(file(#"""
      log.error("""
        x base=\(server.baseURL)
        """)
      """#)).count == 1)
    #expect(Self.publicHosts(file(#"logger.info("x host=\(url.host, privacy: .private)")"#)).isEmpty)
    #expect(Self.publicHosts(file(#"// logger.info("x host=\(host, privacy: .public)")"#)).isEmpty)
  }

  @Test("The lexer keeps literals and interpolations apart from code across lines")
  func lexerShapes() {
    let lines = Self.lex(#"""
      let a = "x \(f("y)")) z" // c
      let b = #"q \(raw) "# + """
        m \(n)
        """
      """#)
    #expect(lines[0].code == #"let a = "f("")" "#)
    #expect(lines[0].interpolations == [#"f("y)")"#])
    #expect(lines[1].interpolations.isEmpty, "a raw literal's \\( is text")
    #expect(lines[1].literals.first == #"q \(raw) "#)
    #expect(lines[2].interpolations == ["n"])
  }
}
