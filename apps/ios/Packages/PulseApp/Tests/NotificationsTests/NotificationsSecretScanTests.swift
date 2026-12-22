import Foundation
import PulseTestSupport
import Testing

/// Secrets stay confined in the Notifications sources, the Glance sources (`Glance`, `GlanceWidgetsUI`, `GlanceCore` and
/// both app extensions) and the app's two Debug bridges.
///
/// Protection set (comments excluded; string-literal contents are lexed separately, so an interpolation inside a
/// `"…"` or `"""…"""` literal is still seen):
/// - R-1: no logging statement in any scanned file interpolates a credential, pairing token, APNs token, activity
///   token, idempotency or retry key, note, rationale, `userText`, secret, raw value or display name (`tokenSuffix` is
///   allowed). A plain `key` counts as an idempotency key in a file that uses `IdempotencyKey`.
/// - R-2: `revealForAuthorization(` is called only in `Persistence/PairingStore.swift`, so never from a Glance file.
/// - R-3: `revealForRedemption(` is called only in `Pairing/PairingFlow.swift`, so never from a Glance file.
/// - R-4: `Views/` never touches a credential or an APNs token, and renders a payload title or body only through
///   `Text(verbatim:)`.
/// - R-5: a host or base URL is interpolated on a logging statement only with `privacy: .private`.
/// - R-6: every scanner reports a seeded violation and passes a clean sample.
/// - R-7: `PulseWidgets/`, `PulseNotificationService/`, `GlanceWidgetsUI/` and `GlanceCore/` never mention the device
///   credential, its provider, its header or the Keychain, in code or in a literal: extensions never hold a secret.
/// - R-8: no `Text(` or `LocalizedStringResource(` in a Glance file takes an idempotency key, activity token or
///   credential, interpolated or passed directly.
///
/// Non-goals: a secret laundered through a renamed local or a helper, values built by string concatenation, runtime
/// `OSLog` privacy behaviour, the app-group file contents and the field names of `GroupMirror` and `GlanceSnapshot`
/// (GlanceSecretScanTests), PulseKit sources (ClientSourceGuardTests), PulseMock and test sources.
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
  /// Code that runs in an extension, which never holds a secret (R-7).
  static let secretFreeDirectories = [
    "Packages/PulseApp/Sources/GlanceWidgetsUI", "Packages/PulseKit/Sources/GlanceCore", "PulseWidgets",
    "PulseNotificationService",
  ]
  static let glanceDirectories = ["Packages/PulseApp/Sources/Glance"] + secretFreeDirectories
  static let glanceBridge = "Pulse/DebugGlance.swift"
  static let pairingStore = "Packages/PulseApp/Sources/Notifications/Persistence/PairingStore.swift"
  static let pairingFlow = "Packages/PulseApp/Sources/Notifications/Pairing/PairingFlow.swift"

  /// Read and lexed once for the whole suite.
  static let scanned = Result { try readFiles() }

  static func scannedFiles() throws -> [SourceFile] { try scanned.get() }

  static func readFiles() throws -> [SourceFile] {
    var files = try ([directory] + glanceDirectories).flatMap { try SourceTree.swiftFiles(under: $0) }
      .map { SourceFile(path: $0.path, text: $0.text) }
    for bridge in [bridge, glanceBridge] {
      files.append(SourceFile(path: bridge, text: try SourceTree.read(bridge)))
    }
    return files
  }

  static func isUnder(_ directories: [String], _ path: String) -> Bool {
    directories.contains { path.hasPrefix($0 + "/") }
  }

  static func isGlance(_ path: String) -> Bool { path == glanceBridge || isUnder(glanceDirectories, path) }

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

  /// R-1's names. The contained names match any identifier containing them (case-insensitive), except `tokenSuffix`;
  /// the others match exactly.
  static let containedSecretNames = [
    "token", "secret", "credential", "idempotencykey", "retrykey", "rationale", "usertext",
  ]
  static let exactSecretNames: Set<String> = [
    "revealForAuthorization", "revealForRedemption", "apnsToken", "confirmedApnsTokenHex", "raw", "PairingTokenBox",
    "displayName", "note", "notes",
  ]
  /// R-8's names, matched like `containedSecretNames`. Notes and rationales may be shown to the person who wrote them.
  static let unrenderableNames = ["token", "secret", "credential", "idempotencykey", "retrykey"]

  static func isSecretName(_ identifier: String) -> Bool {
    if identifier == "tokenSuffix" { return false }
    if exactSecretNames.contains(identifier) { return true }
    let lower = identifier.lowercased()
    return containedSecretNames.contains { lower.contains($0) }
  }

  static func isUnrenderableName(_ identifier: String) -> Bool {
    let lower = identifier.lowercased()
    return identifier != "tokenSuffix" && unrenderableNames.contains { lower.contains($0) }
  }

  /// Whether a plain `key` in `file` may be an idempotency key. Elsewhere it names a server or a capability.
  static func usesIdempotencyKeys(_ file: SourceFile) -> Bool {
    file.lines.contains { $0.code.contains("IdempotencyKey") }
  }

  static func isHostName(_ identifier: String) -> Bool {
    let lower = identifier.lowercased()
    return ["hostname", "address", "endpoint", "absolutestring"].contains(lower)
      || ["host", "hosts", "url", "urls"].contains { lower.hasSuffix($0) }
  }

  // MARK: - Rules

  /// R-1 violations, as "path:line: identifier".
  static func secretInterpolations(_ files: [SourceFile]) -> [String] {
    files.flatMap { file in
      let keyIsSecret = usesIdempotencyKeys(file)
      return loggingStatements(file.lines).flatMap { statement in
        statement.interpolations.flatMap(identifiers(in:)).filter { isSecretName($0) || (keyIsSecret && $0 == "key") }
          .map { "\(file.path):\(statement.line): \($0)" }
      }
    }
  }

  /// R-5 violations: a host or URL interpolated on a logging statement without `privacy: .private`.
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

  static let extensionForbidden = [
    "DeviceCredential", "DeviceIdentityProvider", "SecItem", "kSecClass", "revealFor", "X-Pulse-Device",
  ]

  /// R-7 violations in the secret-free directories, as "path:line: name". Header names are case-insensitive, so every
  /// name is matched that way.
  static func extensionViolations(_ files: [SourceFile]) -> [String] {
    files.filter { isUnder(secretFreeDirectories, $0.path) }.flatMap { file in
      file.lines.enumerated().flatMap { index, line in
        let text = ([line.code] + line.literals).joined(separator: "\n").lowercased()
        return extensionForbidden.filter { text.contains($0.lowercased()) }.map { "\(file.path):\(index + 1): \($0)" }
      }
    }
  }

  static var renderingCall: Regex<Substring> { /\b(?:Text|LocalizedStringResource)\(/ }

  /// R-8 violations in the Glance files, as "path:line: identifier". Reads every identifier between the call's
  /// parentheses, over as many lines as it spans; the lexed code already excludes literal text.
  static func renderedSecrets(_ files: [SourceFile]) -> [String] {
    files.filter { isGlance($0.path) }.flatMap { file in
      file.lines.indices.flatMap { index in
        file.lines[index].code.matches(of: renderingCall.wordBoundaryKind(.simple)).flatMap { match in
          arguments(from: match.range.upperBound, line: index, in: file.lines)
            .matches(of: /[A-Za-z_][A-Za-z0-9_]*/).map { String($0.output) }.filter(isUnrenderableName)
            .map { "\(file.path):\(index + 1): \($0)" }
        }
      }
    }
  }

  /// The code from `start` (just inside an opening parenthesis) to its closing parenthesis.
  static func arguments(from start: String.Index, line: Int, in lines: [Line]) -> String {
    var depth = 1
    var result = ""
    var tail = lines[line].code[start...]
    for next in (line + 1)...lines.count {
      for ch in tail {
        if ch == "(" { depth += 1 }
        if ch == ")" { depth -= 1 }
        if depth == 0 { return result }
        result.append(ch)
      }
      result.append("\n")
      if next < lines.count { tail = lines[next].code[...] }
    }
    return result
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
    #expect(paths.contains(Self.glanceBridge))
    for directory in Self.glanceDirectories {
      #expect(paths.contains { Self.isUnder([directory], $0) }, "no file scanned under \(directory)")
    }
    // The real sources do have logging statements, so R-1 and R-5 scan something.
    let statements = try Self.scannedFiles().map { Self.loggingStatements($0.lines).count }.reduce(0, +)
    #expect(statements > 20, "\(statements) logging statements")
    let glance = try Self.scannedFiles().filter { Self.isGlance($0.path) }
    let glanceStatements = glance.map { Self.loggingStatements($0.lines).count }.reduce(0, +)
    #expect(glanceStatements > 20, "\(glanceStatements) Glance logging statements")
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

  @Test("R-5: a host or base URL is logged only with privacy: .private")
  func hostsArePrivate() throws {
    let violations = Self.publicHosts(try Self.scannedFiles())
    #expect(violations.isEmpty, "\(violations)")
  }

  @Test("R-7: extension code never mentions the credential or the Keychain")
  func extensionsHoldNoSecret() throws {
    let violations = Self.extensionViolations(try Self.scannedFiles())
    #expect(violations.isEmpty, "\(violations)")
  }

  @Test("R-8: no Glance text takes a key, token or credential")
  func noSecretInText() throws {
    let violations = Self.renderedSecrets(try Self.scannedFiles())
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

    // The Glance extensions of R-1, R-2, R-3 and R-5.
    let glance = "Packages/PulseApp/Sources/Glance/X.swift"
    for name in ["activityToken", "idempotencyKey", "info.retryKey", "IdempotencyKey.make()", "note", "alert.ack.notes",
                 "rationale", "response.userText"] {
      let sample = file(#"Self.log.info("glance.x value=\(\#(name), privacy: .private)")"#, path: glance)
      #expect(Self.secretInterpolations(sample).count == 1, "\(name)")
    }
    let keyLog = #"Self.log.info("glance.x server=\(key.description, privacy: .public)")"#
    #expect(Self.secretInterpolations(file("let key: IdempotencyKey\n" + keyLog, path: glance)).count == 1)
    #expect(Self.secretInterpolations(file("let key: GlanceServerKey\n" + keyLog, path: glance)).isEmpty)
    #expect(Self.secretInterpolations(file(
      #"Self.log.info("glance.x note rationale kind=\(write.kind.rawValue, privacy: .public)")"#, path: glance)).isEmpty)
    for path in Self.glanceDirectories.map({ $0 + "/X.swift" }) + [Self.glanceBridge] {
      for name in ["revealForAuthorization", "revealForRedemption"] {
        #expect(Self.callSites(of: name, in: file("let v = credential.\(name)()", path: path)) == [path])
        #expect(Self.callSites(of: name, in: file("let v = identity.credential(for: server)", path: path)).isEmpty)
      }
    }
    for name in ["mock.absoluteString", "server.baseURL", "mirror.debugTransport.mockBaseURLs"] {
      #expect(Self.publicHosts(file(#"log.info("x \(\#(name), privacy: .public)")"#, path: glance)).count == 1, "\(name)")
      #expect(Self.publicHosts(file(#"log.info("x \(\#(name), privacy: .private)")"#, path: glance)).isEmpty, "\(name)")
    }

    // R-7, every name in every secret-free directory; in a literal too, but not in a comment or the app's own code.
    for directory in Self.secretFreeDirectories {
      let path = directory + "/X.swift"
      for name in Self.extensionForbidden {
        #expect(Self.extensionViolations(file(#"let x = "\#(name)""#, path: path)).count == 1, "\(name)")
        #expect(Self.extensionViolations(file("// \(name)\nlet x = 1", path: path)).isEmpty, "\(name)")
      }
      #expect(Self.extensionViolations(file("var c: DeviceCredential?", path: path)).count == 1)
      #expect(Self.extensionViolations(file(#"request["x-pulse-device"] = value"#, path: path)).count == 1)
      #expect(Self.extensionViolations(file("let key: GlanceServerKey", path: path)).isEmpty)
    }
    #expect(Self.extensionViolations(file("var c: DeviceCredential?", path: glance)).isEmpty)

    // R-8.
    for snippet in [#"Text("Retry \(info.retryKey)")"#, #"Text(verbatim: "\(activityToken)")"#, "Text(credential)",
                    #"LocalizedStringResource("notice.x \(idempotencyKey.description)", bundle: b)"#,
                    #"HStack { Text("a"); Text("b \(f(credential))") }"#,
                    "LocalizedStringResource(\n  \"notice.x\",\n  defaultValue: \"x \\(retryKey)\")"] {
      #expect(Self.renderedSecrets(file(snippet, path: glance)).count == 1, "\(snippet)")
    }
    for snippet in [#"Text("Retry \(alertName)")"#, #"Text("credential")"#, #"// Text("\(credential)")"#,
                    #"LocalizedStringResource("detail.denial.credentialNotReceived", defaultValue: "x \(server)")"#,
                    #"Text("a").id(retryKey)"#] {
      #expect(Self.renderedSecrets(file(snippet, path: glance)).isEmpty, "\(snippet)")
    }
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
