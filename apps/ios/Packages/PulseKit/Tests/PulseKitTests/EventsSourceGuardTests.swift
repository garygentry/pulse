import Foundation
import Testing
import PulseTestSupport

/// The live stream reads raw bytes, trusts only the system and never streams in the background.
///
/// Protection set (code, comments excluded):
/// - no `.lines` in `Events/` (SSE dispatches on empty lines, which line APIs drop);
/// - `Events/` imports only Foundation and OSLog;
/// - no `URLSessionDelegate` and no `didReceive challenge` method in `Events/`;
/// - no `URLSessionConfiguration.background` anywhere in PulseKit.
/// Non-goals: runtime stream behaviour (EventStreamStubTests covers it).
@Suite("Events source guard", .tags(.sourceScan))
struct EventsSourceGuardTests {
  static let root = "Packages/PulseKit/Sources/PulseKit"
  static let events = "\(root)/Events"

  static func violations(in text: String, rules: [(name: String, pattern: Regex<Substring>)]) -> [String] {
    ClientSourceGuardTests.violations(in: text, rules: rules)
  }

  static var eventsRules: [(name: String, pattern: Regex<Substring>)] { [
    (".lines", /\.lines\b/),
    ("URLSessionDelegate", /\bURLSessionDelegate\b/),
    ("didReceive challenge", /didReceive\s+challenge\b/),
  ] }

  static var backgroundRules: [(name: String, pattern: Regex<Substring>)] { [
    ("URLSessionConfiguration.background", /\bbackground\s*\(\s*withIdentifier/),
    ("URLSessionConfiguration.background", /URLSessionConfiguration\s*\.\s*background/),
  ] }

  @Test("Events/ has the three stream files")
  func filesExist() throws {
    let names = try SourceTree.swiftFiles(under: Self.events).map { ($0.path as NSString).lastPathComponent }
    #expect(Set(names).isSuperset(of: ["SSEParser.swift", "ReconnectPolicy.swift", "EventStream.swift"]))
  }

  @Test("Events/ has no .lines, no session delegate and no challenge handling")
  func noLinesOrDelegate() throws {
    for file in try SourceTree.swiftFiles(under: Self.events) {
      for v in Self.violations(in: file.text, rules: Self.eventsRules) { Issue.record("\(file.path):\(v)") }
    }
  }

  @Test("Events/ imports only Foundation and OSLog")
  func imports() throws {
    for file in try SourceTree.swiftFiles(under: Self.events) {
      for found in SourceTree.imports(in: file.text) where !["Foundation", "OSLog"].contains(found.module) {
        Issue.record("\(file.path):\(found.line): import \(found.module)")
      }
    }
  }

  @Test("No background URLSession configuration anywhere in PulseKit")
  func noBackgroundSession() throws {
    let files = try SourceTree.swiftFiles(under: Self.root)
    #expect(!files.isEmpty)
    for file in files {
      for v in Self.violations(in: file.text, rules: Self.backgroundRules) { Issue.record("\(file.path):\(v)") }
    }
  }

  @Test("The scanner catches each forbidden form (self-test)")
  func scannerSelfTest() {
    #expect(!Self.violations(in: "for try await line in bytes.lines {}", rules: Self.eventsRules).isEmpty)
    #expect(!Self.violations(in: "final class D: NSObject, URLSessionDelegate {}", rules: Self.eventsRules).isEmpty)
    #expect(!Self.violations(in: "func urlSession(_ s: URLSession, didReceive challenge: X) {}",
                             rules: Self.eventsRules).isEmpty)
    #expect(!Self.violations(in: "let c = URLSessionConfiguration.background(withIdentifier: id)",
                             rules: Self.backgroundRules).isEmpty)
    #expect(!Self.violations(in: "let c: URLSessionConfiguration = .background(withIdentifier: id)",
                             rules: Self.backgroundRules).isEmpty)
    // Comments and string literals are not code.
    #expect(Self.violations(in: "// never use .lines here", rules: Self.eventsRules).isEmpty)
    #expect(Self.violations(in: #"let s = ".lines""#, rules: Self.eventsRules).isEmpty)
  }
}
