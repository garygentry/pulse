import ConnectionStore
import Foundation
import Testing
@testable import AppShell

@Suite("Route parser")
struct RouteParserTests {
  static let aID = ServerID("11111111-2222-3333-4444-555555555555")!

  struct Row: Sendable, CustomTestStringConvertible {
    let link: String
    let expected: Result<ParsedRoute, RouteError>
    var testDescription: String { link }
  }

  static func app(_ path: String, _ selector: ServerSelector = .active,
                  _ params: [String: String] = [:]) -> Result<ParsedRoute, RouteError> {
    .success(.open(ParsedAppRoute(path: path, selector: selector, params: params)))
  }

  /// The grammar's example table plus the edge cases: case, slashes, `+`, first-wins, bad names, selection.
  static let rows: [Row] = [
    Row(link: "pulse://open/home", expected: app("home")),
    Row(link: "pulse://OPEN/Alert/?id=a1&server=11111111-2222-3333-4444-555555555555",
        expected: app("alert", .id(aID), ["id": "a1"])),
    Row(link: "pulse://open/alert?id=a1&url=https%3A%2F%2Fpulse.example.com%2F&utm=x",
        expected: app("alert", .address("https://pulse.example.com/"), ["id": "a1", "utm": "x"])),
    Row(link: "pulse://open/alert?server=nope&url=https%3A%2F%2Fpulse.example.com", expected: .failure(.unknownServer)),
    Row(link: "pulse://connect?v=1&url=https%3A%2F%2Fpulse.example.com",
        expected: .success(.connect("pulse://connect?v=1&url=https%3A%2F%2Fpulse.example.com"))),
    Row(link: "PULSE://Connect?v=1", expected: .success(.connect("PULSE://Connect?v=1"))),
    // Case-insensitive scheme and host; leading, trailing and repeated outer slashes.
    Row(link: "PuLsE://Open//Alert//?id=a1", expected: app("alert", .active, ["id": "a1"])),
    Row(link: "pulse://open/alert/detail/more/deep", expected: app("alert/detail/more/deep")),
    // `+` is a space; percent-decoding; first occurrence wins; values keep their case.
    Row(link: "pulse://open/alert?id=a+b%21&id=second&note=MiXed",
        expected: app("alert", .active, ["id": "a b!", "note": "MiXed"])),
    // Invalid names dropped (upper case, leading digit, too long, bad decoding); bare names have empty values.
    Row(link: "pulse://open/alert?ID=x&1a=y&\(String(repeating: "n", count: 33))=z&bad%ZZ=w&flag",
        expected: app("alert", .active, ["flag": ""])),
    // `server` beats `url`, with no fallback; an empty server is unknown; upper-case UUID accepted.
    Row(link: "pulse://open/alert?url=https%3A%2F%2Fpulse.example.com&server=11111111-2222-3333-4444-555555555555",
        expected: app("alert", .id(aID))),
    Row(link: "pulse://open/alert?server=", expected: .failure(.unknownServer)),
    Row(link: "pulse://open/alert?server=66666666-7777-8888-9999-aaaaaaaaaaaa",
        expected: app("alert", .id(ServerID("66666666-7777-8888-9999-AAAAAAAAAAAA")!))),
    // The fragment is ignored.
    Row(link: "pulse://open/home#section-2", expected: app("home")),
    Row(link: "pulse://open/home?x=1#frag?y=2", expected: app("home", .active, ["x": "1"])),
    // Malformed and unrecognised input.
    Row(link: "pulse://open/", expected: .failure(.malformed)),
    Row(link: "pulse://open", expected: .failure(.malformed)),
    Row(link: "pulse://open/a..b", expected: .failure(.malformed)),
    Row(link: "pulse://open/a//b", expected: .failure(.malformed)),
    Row(link: "pulse://open/1abc", expected: .failure(.malformed)),
    Row(link: "pulse://open/a/b/c/d/e", expected: .failure(.malformed)),
    Row(link: "pulse://open/\(String(repeating: "a", count: 33))", expected: .failure(.malformed)),
    Row(link: "pulse://open/al%C3%A9rt", expected: .failure(.malformed)),
    Row(link: "pulse://open/al%2Fert%ZZ", expected: .failure(.malformed)),
    Row(link: "pulse://elsewhere/x", expected: .failure(.malformed)),
    Row(link: "https://pulse.example.com/x", expected: .failure(.malformed)),
    Row(link: "pulse:open/home", expected: .failure(.malformed)),
    Row(link: "pulse:///home", expected: .failure(.malformed)),
    Row(link: "mailto:someone@example.com", expected: .failure(.malformed)),
    // Port or credentials.
    Row(link: "pulse://open:8443/home", expected: .failure(.malformed)),
    Row(link: "pulse://user@open/home", expected: .failure(.malformed)),
    Row(link: "pulse://user:secret@open/home", expected: .failure(.malformed)),
  ]

  @Test(arguments: rows)
  func parses(_ row: Row) throws {
    let url = try #require(URL(string: row.link))
    #expect(RouteParser.parse(url) == row.expected)
  }

  /// `URL(string:)` re-encodes a stray `%`, so decoding failures are exercised on the query parser directly.
  @Test func undecodablePairsAreDropped() {
    #expect(RouteParser.parseQuery("id=%ZZ&ok=1&bad%E9=x&v=%C3%A9") == ["ok": "1", "v": "é"])
    #expect(RouteParser.parseQuery("") == [:])
    #expect(RouteParser.parseQuery(nil) == [:])
    #expect(RouteParser.parseQuery("&&a=1&&") == ["a": "1"])
    #expect(RouteParser.parseQuery("a==b") == ["a": "=b"])
  }

  @Test func appRouteLengthLimit() throws {
    let base = "pulse://open/home?x="
    let exact = base + String(repeating: "a", count: RouteParser.maxAppRouteLength - base.utf8.count)
    #expect(RouteParser.parse(try #require(URL(string: exact))) == Self.app("home", .active,
                                                                          ["x": String(repeating: "a", count: exact.utf8.count - base.utf8.count)]))
    let over = exact + "a"
    #expect(over.utf8.count == 2049)
    #expect(RouteParser.parse(try #require(URL(string: over))) == .failure(.malformed))
  }

  @Test func connectLinksAreNotLengthBounded() throws {
    let link = "pulse://connect?v=1&url=https%3A%2F%2Fpulse.example.com&pad=" + String(repeating: "p", count: 3000)
    #expect(RouteParser.parse(try #require(URL(string: link))) == .success(.connect(link)))
  }

  @Test func reservedNamesNeverReachParams() throws {
    let url = try #require(URL(string: "pulse://open/alert?url=https%3A%2F%2Fpulse.example.com&id=1"))
    guard case .success(.open(let route)) = RouteParser.parse(url) else { Issue.record("not an app route"); return }
    #expect(route.params == ["id": "1"])
  }

  @Test func garbageNeverTraps() {
    // Seeded junk after the scheme. Reaching the end without a trap is the assertion.
    var generator = LCG(seed: 20_261_121)
    let alphabet = Array("abcXYZ019-_./?#&=%+:@[]!~ é\u{0}")
    for _ in 0..<500 {
      let tail = String((0..<Int.random(in: 0...80, using: &generator)).map { _ in alphabet.randomElement(using: &generator)! })
      guard let url = URL(string: "pulse://" + tail) else { continue }
      _ = RouteParser.parse(url)
    }
  }

  @Test(arguments: [
    ("alert", "alert"), ("/Alert/", "alert"), ("//a/b//", "a/b"), ("a-1/b2", "a-1/b2"),
  ])
  func normalisesPaths(_ raw: String, _ expected: String) {
    #expect(RouteParser.normalisePath(raw) == expected)
  }

  @Test(arguments: ["", "/", "a b", "a_b", "-a", "a/b/c/d/e", "ä", "a//b"])
  func refusesBadPaths(_ raw: String) {
    #expect(RouteParser.normalisePath(raw) == nil)
  }

  @Test func nameRule() {
    #expect(RouteParser.isValidName("a"))
    #expect(RouteParser.isValidName("a-1"))
    #expect(RouteParser.isValidName("a" + String(repeating: "b", count: 31)))
    #expect(!RouteParser.isValidName("a" + String(repeating: "b", count: 32)))
    #expect(!RouteParser.isValidName(""))
    #expect(!RouteParser.isValidName("A"))
    #expect(!RouteParser.isValidName("1a"))
    #expect(!RouteParser.isValidName("a.b"))
  }

  /// A tiny deterministic generator for the junk test.
  struct LCG: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
      state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
      return state
    }
  }
}
