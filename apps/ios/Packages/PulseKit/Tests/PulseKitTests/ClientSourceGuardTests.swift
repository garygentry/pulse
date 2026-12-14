import Foundation
import Testing
import PulseTestSupport

/// The client trusts only the system, refuses plain HTTP outside debug builds, and never logs error internals.
///
/// Protection set (code, comments excluded):
/// - no authentication-challenge handling (`didReceive challenge`, `URLAuthenticationChallenge`,
///   `URLCredential(trust:`, `SecTrust`) anywhere in `Sources/PulseKit`;
/// - no `import Security` in `Sources/PulseKit/Client/`;
/// - no `"http"` literal outside `#if DEBUG` blocks in `Client/Transport.swift`;
/// - no `.debugDescription` or `underlyingError` in `Client/Classifier.swift`;
/// - `method: .post|.put|.delete` only in the write factories of `Client/Endpoint.swift` (push, mutation, follow),
///   each with its contract method;
/// - `revealForAuthorization(` called only in `Client/Endpoint.swift` (declared in `Push/DeviceCredential.swift`);
/// - the `"X-Pulse-Device"` literal only inside `DeviceHeaderAuthorization` (so the credential header is never built
///   from `headers:`);
/// - the `"Authorization"` literal only in `Client/Endpoint.swift`, set with `forHTTPHeaderField`, never passed in
///   `headers:`.
/// Non-goals: behaviour (the stub tests cover it) and other modules.
@Suite("Client source guard", .tags(.sourceScan))
struct ClientSourceGuardTests {
  static let root = "Packages/PulseKit/Sources/PulseKit"

  static var challengeRules: [(name: String, pattern: Regex<Substring>)] { [
    ("didReceive challenge", /didReceive\s+challenge\b/),
    ("URLAuthenticationChallenge", /\bURLAuthenticationChallenge\b/),
    ("URLCredential(trust:", /\bURLCredential\s*\(\s*trust\s*:/),
    ("SecTrust", /\bSecTrust/),
  ] }

  static var classifierRules: [(name: String, pattern: Regex<Substring>)] { [
    (".debugDescription", /\.debugDescription\b/),
    ("underlyingError", /\bunderlyingError/),
  ] }

  static func violations(in text: String, rules: [(name: String, pattern: Regex<Substring>)]) -> [String] {
    LinkSourceGuardTests.scan(text).enumerated().flatMap { index, line in
      rules.filter { line.code.contains($0.pattern.wordBoundaryKind(.simple)) }.map { "\(index + 1): \($0.name)" }
    }
  }

  /// Lines with an `"http"` literal that are not inside an `#if DEBUG` block (an `#else` branch counts as outside).
  static func httpOutsideDebug(in text: String) -> [String] {
    var stack: [Bool] = []   // per open `#if`: is the current branch DEBUG-only?
    var found: [String] = []
    for (index, line) in LinkSourceGuardTests.scan(text).enumerated() {
      let code = line.code.trimmingCharacters(in: .whitespaces)
      if code.hasPrefix("#if") {
        stack.append(code.wholeMatch(of: /#if\s+DEBUG/) != nil)
        continue
      }
      if code.hasPrefix("#elseif") || code.hasPrefix("#else") {
        if !stack.isEmpty { stack[stack.count - 1] = false }
        continue
      }
      if code.hasPrefix("#endif") {
        _ = stack.popLast()
        continue
      }
      let inDebug = stack.contains(true)
      if !inDebug, line.literals.contains(where: { $0.lowercased() == "http" }) {
        found.append("\(index + 1): \"http\" outside #if DEBUG")
      }
    }
    return found
  }

  @Test("No authentication-challenge handling anywhere in PulseKit")
  func noChallengeHandling() throws {
    let files = try SourceTree.swiftFiles(under: Self.root)
    #expect(!files.isEmpty)
    for file in files {
      for v in Self.violations(in: file.text, rules: Self.challengeRules) { Issue.record("\(file.path):\(v)") }
    }
  }

  @Test("Client/ does not import Security")
  func noSecurityImport() throws {
    let files = try SourceTree.swiftFiles(under: "\(Self.root)/Client")
    #expect(files.contains { $0.path.hasSuffix("PulseClient.swift") })
    for file in files {
      for found in SourceTree.imports(in: file.text) where found.module == "Security" {
        Issue.record("\(file.path):\(found.line): import Security")
      }
    }
  }

  @Test("Transport.swift compares against http only inside #if DEBUG")
  func httpOnlyInDebug() throws {
    let text = try SourceTree.read("\(Self.root)/Client/Transport.swift")
    for v in Self.httpOutsideDebug(in: text) { Issue.record("Transport.swift:\(v)") }
  }

  @Test("Classifier.swift reads no debugDescription or underlyingError")
  func classifierReadsNoInternals() throws {
    let text = try SourceTree.read("\(Self.root)/Client/Classifier.swift")
    for v in Self.violations(in: text, rules: Self.classifierRules) { Issue.record("Classifier.swift:\(v)") }
  }

  struct WriteSite: Hashable, CustomStringConvertible {
    let factory: String
    let method: String
    var description: String { "\(factory): \(method)" }
  }

  /// For each code (non-comment) line matching `method: .(post|put|delete)`, the name of the nearest preceding
  /// `static func <name>` line. Lines come from `LinkSourceGuardTests.scan`, so comments and string literals are
  /// excluded.
  static func writeMethodSites(in text: String) -> Set<WriteSite> {
    var sites: Set<WriteSite> = []
    var factory = ""
    for line in LinkSourceGuardTests.scan(text) {
      if let m = line.code.firstMatch(of: /static\s+func\s+(\w+)/) { factory = String(m.1) }
      for m in line.code.matches(of: /\bmethod\s*:\s*\.(post|put|delete)\b/) {
        sites.insert(WriteSite(factory: factory, method: String(m.1)))
      }
    }
    return sites
  }

  /// Code lines (comments and literals excluded) calling `revealForAuthorization(`, as "path:line", skipping its
  /// declaration (`func revealForAuthorization(`).
  static func revealSites(in files: [(path: String, text: String)]) -> [String] {
    files.flatMap { file in
      LinkSourceGuardTests.scan(file.text).enumerated().compactMap { index, line -> String? in
        guard line.code.contains("revealForAuthorization("),
              line.code.firstMatch(of: /\bfunc\s+revealForAuthorization\s*\(/) == nil else { return nil }
        return "\(file.path):\(index + 1)"
      }
    }
  }

  /// Code lines holding an `"Authorization"` literal, as (path, code).
  static func authorizationSites(in files: [(path: String, text: String)]) -> [(path: String, code: String)] {
    files.flatMap { file in
      LinkSourceGuardTests.scan(file.text).compactMap { line -> (path: String, code: String)? in
        line.literals.contains("Authorization") ? (file.path, line.code) : nil
      }
    }
  }

  /// Code lines holding a literal containing `X-Pulse-Device`, as (path, enclosing top-level declaration name).
  /// The enclosing name is that of the nearest preceding unindented `struct|enum|class|actor|extension` line.
  static func deviceHeaderSites(in files: [(path: String, text: String)]) -> [(path: String, enclosing: String)] {
    files.flatMap { file in
      var enclosing = ""
      return LinkSourceGuardTests.scan(file.text).compactMap { line -> (path: String, enclosing: String)? in
        if let m = line.code.firstMatch(of: /^(?:public\s+|internal\s+|private\s+|fileprivate\s+)?(?:struct|enum|class|actor|extension)\s+(\w+)/) {
          enclosing = String(m.1)
        }
        return line.literals.contains { $0.contains("X-Pulse-Device") } ? (file.path, enclosing) : nil
      }
    }
  }

  static func sources() throws -> [(path: String, text: String)] {
    try SourceTree.swiftFiles(under: root).map { ($0.path, $0.text) }
  }

  /// Write methods appear only in the write factories, each with its contract method.
  @Test("POST, PUT and DELETE are confined to the write factories")
  func writeMethodsAreConfined() throws {
    let text = try SourceTree.read("\(Self.root)/Client/Endpoint.swift")
    #expect(Self.writeMethodSites(in: text) == [
      .init(factory: "pairingRedeem", method: "post"),
      .init(factory: "deviceRegister", method: "put"),
      .init(factory: "deviceRemove", method: "delete"),
      .init(factory: "mutation", method: "post"),
      .init(factory: "follow", method: "put"),
      .init(factory: "unfollow", method: "delete"),
    ])
    for file in try Self.sources() where !file.path.hasSuffix("Client/Endpoint.swift") {
      for site in Self.writeMethodSites(in: file.text) { Issue.record("\(file.path): \(site)") }
    }
  }

  /// `revealForAuthorization()` is called only in Client/Endpoint.swift within PulseKit (its declaration is in
  /// Push/DeviceCredential.swift).
  @Test("The credential is revealed only to build the Authorization and X-Pulse-Device headers")
  func credentialRevealIsConfined() throws {
    let files = try Self.sources()
    #expect(files.contains { $0.path.hasSuffix("Push/DeviceCredential.swift") })
    let sites = Self.revealSites(in: files)
    #expect(sites.count == 2, "\(sites)")   // BearerAuthorization.init and DeviceHeaderAuthorization.init
    #expect(sites.allSatisfy { $0.contains("Client/Endpoint.swift:") }, "\(sites)")
  }

  /// The `"Authorization"` literal appears in PulseKit code only in Client/Endpoint.swift, and no factory passes it
  /// in `headers:`.
  @Test("Authorization is set only from BearerAuthorization")
  func authorizationHeaderIsConfined() throws {
    let sites = Self.authorizationSites(in: try Self.sources())
    #expect(sites.count == 1, "\(sites.map(\.path))")
    for site in sites {
      #expect(site.path.hasSuffix("Client/Endpoint.swift"), "\(site.path)")
      #expect(site.code.contains("authorization.headerValue"), "\(site.path)")
      #expect(site.code.contains("forHTTPHeaderField"), "\(site.path)")
      #expect(!site.code.contains("headers"), "\(site.path)")
    }
  }

  /// The `"X-Pulse-Device"` literal appears in PulseKit code only inside `DeviceHeaderAuthorization`.
  @Test("X-Pulse-Device is named only in DeviceHeaderAuthorization")
  func deviceHeaderIsConfined() throws {
    let sites = Self.deviceHeaderSites(in: try Self.sources())
    #expect(!sites.isEmpty)
    for site in sites {
      #expect(site.path.hasSuffix("Client/Endpoint.swift"), "\(site.path)")
      #expect(site.enclosing == "DeviceHeaderAuthorization", "\(site.path): \(site.enclosing)")
    }
  }

  @Test("The scanners flag each rule and ignore comments")
  func scannersCanFail() {
    let bad = """
    func urlSession(_ s: URLSession, didReceive challenge: URLAuthenticationChallenge) {}
    let c = URLCredential(trust: t)
    let t: SecTrust
    """
    #expect(Self.violations(in: bad, rules: Self.challengeRules).count == 4)   // line 1 trips two rules
    #expect(Self.violations(in: "let d = e.debugDescription\nlet u = e.userInfo[NSUnderlyingErrorKey] ?? e.underlyingErrors",
                            rules: Self.classifierRules).count == 2)
    #expect(Self.violations(in: "// SecTrust and URLAuthenticationChallenge in a comment", rules: Self.challengeRules).isEmpty)

    let transport = """
    let a = scheme == "https"
    #if DEBUG
    let b = scheme == "http"
    #else
    let c = scheme == "http"
    #endif
    let d = scheme == "http" // outside
    // "http" in a comment
    """
    #expect(Self.httpOutsideDebug(in: transport) == ["5: \"http\" outside #if DEBUG", "7: \"http\" outside #if DEBUG"])

    let endpoints = """
    static func view(_ view: ViewKind) -> Endpoint {
      Endpoint(operation: .overview, method: .post, path: [])
    }
    static func deviceRemove(credential: DeviceCredential) -> Endpoint {
      // method: .put in a comment
      Endpoint(operation: .deviceRemove, method: .delete, path: [])
    }
    """
    #expect(Self.writeMethodSites(in: endpoints) == [.init(factory: "view", method: "post"),
                                                     .init(factory: "deviceRemove", method: "delete")])

    let reveals: [(path: String, text: String)] = [
      ("Push/DeviceCredential.swift", "public func revealForAuthorization() -> String { raw }"),
      ("Client/Endpoint.swift", "init(_ c: DeviceCredential) { credential = c.revealForAuthorization() }"),
      ("Client/PulseClient.swift", "let leaked = credential.revealForAuthorization()\n// revealForAuthorization() in a comment"),
    ]
    #expect(Self.revealSites(in: reveals) == ["Client/Endpoint.swift:1", "Client/PulseClient.swift:1"])

    let auth: [(path: String, text: String)] = [
      ("Client/Endpoint.swift", "Endpoint(operation: .session, headers: [\"Authorization\": token])"),
      ("Client/PulseClient.swift", "r.setValue(v, forHTTPHeaderField: \"Authorization\")\n// \"Authorization\" in a comment"),
    ]
    let found = Self.authorizationSites(in: auth)
    #expect(found.map(\.path) == ["Client/Endpoint.swift", "Client/PulseClient.swift"])
    #expect(found.first?.code.contains("headers") == true)

    let device: [(path: String, text: String)] = [
      ("Client/Endpoint.swift", """
      struct DeviceHeaderAuthorization {
        static let headerName = "X-Pulse-Device"
      }
      extension Endpoint {
        // "X-Pulse-Device" in a comment
        static let leak = ["X-Pulse-Device": "v"]
      }
      """),
    ]
    #expect(Self.deviceHeaderSites(in: device).map(\.enclosing) == ["DeviceHeaderAuthorization", "Endpoint"])
  }
}
