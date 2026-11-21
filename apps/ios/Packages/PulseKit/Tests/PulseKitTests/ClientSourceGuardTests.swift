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
/// - no `.debugDescription` or `underlyingError` in `Client/Classifier.swift`.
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
  }
}
