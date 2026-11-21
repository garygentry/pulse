import Foundation
import Testing
@testable import PulseKit
import PulseMock

/// Parity with the TypeScript reference (`packages/web-data/src/contract/connect-link.ts` and its test table
/// `packages/web-data/tests/contract/connect-link.test.ts`). Hosts the reference writes with other placeholders are
/// written here in their public-safe form; the expected behaviour is the same.
@Suite("Address normaliser and connect-link parity")
struct AddressNormaliserParityTests {
  // MARK: Row types

  enum BaseExpectation: Sendable, Equatable {
    case ok(String)
    case refused(BaseRefusal)
  }

  struct BaseRow: Sendable, CustomTestStringConvertible {
    let input: String
    let expected: BaseExpectation
    init(_ input: String, _ expected: BaseExpectation) { self.input = input; self.expected = expected }
    var testDescription: String { "\(input.debugDescription.prefix(80)) → \(expected)" }
  }

  enum LinkExpectation: Sendable, Equatable {
    case ok(base: String, extras: [String: String])
    case rejected(LinkRejection)
  }

  struct LinkRow: Sendable, CustomTestStringConvertible {
    let link: String
    let expected: LinkExpectation
    init(_ link: String, _ expected: LinkExpectation) { self.link = link; self.expected = expected }
    var testDescription: String { "\(link.debugDescription.prefix(80)) → \(expected)" }
  }

  enum ManualExpectation: Sendable, Equatable {
    case base(String)
    case link(base: String)
    case refused(BaseRefusal)
    case rejected(LinkRejection)
  }

  struct ManualRow: Sendable, CustomTestStringConvertible {
    let input: String
    let expected: ManualExpectation
    init(_ input: String, _ expected: ManualExpectation) { self.input = input; self.expected = expected }
    var testDescription: String { "\(input.debugDescription.prefix(80)) → \(expected)" }
  }

  // MARK: Helpers

  static func check(_ row: BaseRow, sourceLocation: SourceLocation = #_sourceLocation) {
    let result = AddressNormaliser.normaliseBase(row.input)
    switch (row.expected, result) {
    case (.ok(let expected), .success(let url)):
      #expect(url.absoluteString == expected, sourceLocation: sourceLocation)
      // Idempotence: normalising the result again gives the same URL.
      #expect(AddressNormaliser.normaliseBase(url.absoluteString) == .success(url), sourceLocation: sourceLocation)
    case (.refused(let expected), .failure(let refusal)):
      #expect(refusal == expected, sourceLocation: sourceLocation)
      #expect(refusal.contractName == expected.contractName, sourceLocation: sourceLocation)
    default:
      Issue.record("normaliseBase(\(row.input.debugDescription)): expected \(row.expected), got \(result)",
                   sourceLocation: sourceLocation)
    }
  }

  static func check(_ row: LinkRow, sourceLocation: SourceLocation = #_sourceLocation) {
    let result = ConnectLink.parse(row.link)
    switch (row.expected, result) {
    case (.ok(let base, let extras), .success(let link)):
      #expect(link.baseURL.absoluteString == base, sourceLocation: sourceLocation)
      #expect(link.extras == extras, sourceLocation: sourceLocation)
      #expect(AddressNormaliser.normaliseBase(base) == .success(link.baseURL), sourceLocation: sourceLocation)
    case (.rejected(let expected), .failure(let rejection)):
      #expect(rejection == expected, sourceLocation: sourceLocation)
    default:
      Issue.record("parse(\(row.link.debugDescription)): expected \(row.expected), got \(result)",
                   sourceLocation: sourceLocation)
    }
  }

  static func check(_ row: ManualRow, sourceLocation: SourceLocation = #_sourceLocation) {
    let result = AddressNormaliser.normaliseManualEntry(row.input)
    let actual: ManualExpectation = switch result {
    case .base(let url): .base(url.absoluteString)
    case .link(let link): .link(base: link.baseURL.absoluteString)
    case .refused(let refusal): .refused(refusal)
    case .rejected(let rejection): .rejected(rejection)
    }
    #expect(actual == row.expected, "normaliseManualEntry(\(row.input.debugDescription))",
            sourceLocation: sourceLocation)
  }

  static let base = "https://pulse.example.com"
  /// The reference's `ENCODED_BASE`.
  static let encodedBase = "https%3A%2F%2Fpulse.example.com"
  /// The reference's `LINK`.
  static let link = "pulse://connect?v=1&url=\(encodedBase)"

  // MARK: Tech-spec extra parity cases

  static let extraBaseRows: [BaseRow] = [
    BaseRow("http://user@pulse.example.com", .refused(.credentials)),
    BaseRow("https://0.1.2.3", .refused(.loopback)),
    BaseRow("https://127.1", .refused(.loopback)),
    BaseRow("https://pulse.example.com//a/%2f/", .ok("https://pulse.example.com/a/%2F")),
    BaseRow("https://0x7f.0.0.1", .refused(.loopback)),
    BaseRow("https://2130706433", .refused(.loopback)),
    BaseRow("https://0177.0.0.1", .refused(.loopback)),
  ]

  @Test("Tech-spec extra cases: normaliseBase", arguments: extraBaseRows)
  func extraBase(_ row: BaseRow) { Self.check(row) }

  static let extraLinkRows: [LinkRow] = [
    LinkRow("pulse://connect?v=1&url=http%3A%2F%2Fuser%40pulse.example.com", .rejected(.malformedURL)),
    LinkRow("pulse://connect?v=1&url=pulse.example.com", .rejected(.malformedURL)),
  ]

  @Test("Tech-spec extra cases: ConnectLink.parse", arguments: extraLinkRows)
  func extraLink(_ row: LinkRow) { Self.check(row) }

  static let extraManualRows: [ManualRow] = [
    ManualRow("pulse.example.com:8443", .base("https://pulse.example.com:8443")),
    ManualRow("localhost:8080", .refused(.loopback)),
    ManualRow("http://pulse.example.com", .refused(.notHTTPS)),
  ]

  @Test("Tech-spec extra cases: normaliseManualEntry", arguments: extraManualRows)
  func extraManual(_ row: ManualRow) { Self.check(row) }

  struct LinkFixture: Decodable { let baseUrl: String?; let link: String }

  @Test("Every accepted connect-link fixture baseUrl normalises to itself", .tags(.fixtures))
  func acceptedFixtureBasesAreFixedPoints() throws {
    let accepted = try ContractFixtures.entries().filter { $0.kind == .known(.connectLink) && $0.expect == .accept }
    #expect(!accepted.isEmpty)
    for entry in accepted {
      let fixture = try ContractFixtures.decode(LinkFixture.self, entry.path)
      let baseUrl = try #require(fixture.baseUrl, "\(entry): accepted fixture without baseUrl")
      let normalised = AddressNormaliser.normaliseBase(baseUrl)
      #expect(normalised.map(\.absoluteString) == .success(baseUrl), "\(entry)")
    }
  }

  // MARK: Reference normaliseBaseUrl rows (OK_ROWS / REFUSED_ROWS)

  static let referenceBaseRows: [BaseRow] = [
    BaseRow("https://pulse.example.com", .ok("https://pulse.example.com")),
    BaseRow("https://pulse.example.com/", .ok("https://pulse.example.com")),
    BaseRow("HTTPS://Pulse.Example.COM:443/", .ok("https://pulse.example.com")),
    BaseRow("https://pulse.example.com:0443", .ok("https://pulse.example.com")),
    BaseRow("https://pulse.example.com:8443/", .ok("https://pulse.example.com:8443")),
    BaseRow("https://pulse.example.com//pulse///ui/", .ok("https://pulse.example.com/pulse/ui")),
    BaseRow("https://pulse.example.com/pulse/?tab=1#top", .ok("https://pulse.example.com/pulse")),
    BaseRow("https://pulse.example.com/a/./b/../c", .ok("https://pulse.example.com/a/c")),
    BaseRow("https://pulse.example.com/my%2fdir/%7euser", .ok("https://pulse.example.com/my%2Fdir/%7Euser")),
    BaseRow("https://pulse.example.com/a b/ü", .ok("https://pulse.example.com/a%20b/%C3%BC")),
    BaseRow("https://bücher.example.com/", .ok("https://xn--bcher-kva.example.com")),
    BaseRow("https://[2001:DB8:0:0:0:0:0:1]:443/", .ok("https://[2001:db8::1]")),
    BaseRow("https://198.51.100.7/pulse", .ok("https://198.51.100.7/pulse")),
    BaseRow("https://192.0.2.010/", .ok("https://192.0.2.8")),
    BaseRow("https://0xC0.0.2.1", .ok("https://192.0.2.1")),
    BaseRow("  https://pulse.example.com\n", .ok("https://pulse.example.com")),
    BaseRow("https:pulse.example.com", .ok("https://pulse.example.com")),
    BaseRow("https:\\\\pulse.example.com\\ui", .ok("https://pulse.example.com/ui")),
    BaseRow("https://@pulse.example.com", .ok("https://pulse.example.com")),
    BaseRow("https://pulse.example.com./", .ok("https://pulse.example.com.")),
    BaseRow("https://192.0.2.1", .ok("https://192.0.2.1")),
    BaseRow("https://203.0.113.9:8443", .ok("https://203.0.113.9:8443")),
    BaseRow("https://[::127.0.0.1]", .ok("https://[::7f00:1]")),
    BaseRow("https://pulse.example.com/" + String(repeating: "a", count: 5000),
            .ok("https://pulse.example.com/" + String(repeating: "a", count: 5000))),
    BaseRow("https://pulse.example.com/a%2f%2fb/", .ok("https://pulse.example.com/a%2F%2Fb")),
    BaseRow("https://user:secret@pulse.example.com", .refused(.credentials)),
    BaseRow("https://user@pulse.example.com", .refused(.credentials)),
    BaseRow("http://user:secret@pulse.example.com", .refused(.credentials)),
    BaseRow("http://pulse.example.com", .refused(.notHTTPS)),
    BaseRow("ftp://pulse.example.com", .refused(.notHTTPS)),
    BaseRow("pulse.example.com:8443", .refused(.notHTTPS)),
    BaseRow("http://localhost:8080", .refused(.notHTTPS)),
    BaseRow("pulse.example.com", .refused(.unparseable)),
    BaseRow("", .refused(.unparseable)),
    BaseRow("https://", .refused(.unparseable)),
    BaseRow("https://pulse.example.com:99999", .refused(.unparseable)),
    BaseRow("https://bad host.example.com/", .refused(.unparseable)),
    BaseRow("https://localhost:8443", .refused(.loopback)),
    BaseRow("https://app.localhost", .refused(.loopback)),
    BaseRow("https://localhost./", .refused(.loopback)),
    BaseRow("https://127.0.0.1", .refused(.loopback)),
    BaseRow("https://127.1", .refused(.loopback)),
    BaseRow("https://[::1]", .refused(.loopback)),
    BaseRow("https://[::]", .refused(.loopback)),
    BaseRow("https://0.0.0.0", .refused(.loopback)),
    BaseRow("https://[::ffff:127.0.0.1]", .refused(.loopback)),
  ]

  @Test("Reference normaliseBaseUrl rows (and idempotence of every success)", arguments: referenceBaseRows)
  func referenceBase(_ row: BaseRow) { Self.check(row) }

  // MARK: Reference isLoopbackHost rows

  static let loopbackHosts = [
    "localhost", "LOCALHOST.", "a.localhost", "127.255.0.1", "[::1]", "::", "0.0.0.0", "0.1.2.3", "::ffff:7f00:1",
    "::ffff:0.0.0.0", "[::ffff:7f00:1]", "::127.0.0.1",
  ]

  @Test("isLoopback(host:) is true for loopback and unspecified hosts", arguments: loopbackHosts)
  func loopbackHost(_ host: String) { #expect(HostCanonicaliser.isLoopback(host: host)) }

  static let nonLoopbackHosts = [
    "192.0.2.1", "2001:db8::1", "localhost.example", "pulse.example.com", "", "::7f00:1", "[::7f00:1]",
    "64:ff9b::7f00:1",
  ]

  @Test("isLoopback(host:) is false for other hosts", arguments: nonLoopbackHosts)
  func nonLoopbackHost(_ host: String) { #expect(!HostCanonicaliser.isLoopback(host: host)) }

  static let junkHosts = [
    "[", "]", "[]", ".", "..", "%", "[::1", "999.999.999.999", "\u{0}", String(repeating: "x", count: 10_000),
  ]

  @Test("isLoopback(host:) never traps on junk", arguments: junkHosts)
  func junkHost(_ host: String) {
    _ = HostCanonicaliser.isLoopback(host: host)
    _ = AddressNormaliser.normaliseBase("https://" + host)
  }

  // MARK: Reference parseConnectLink rows

  static let referenceLinkRows: [LinkRow] = {
    let l = link, e = encodedBase, b = base
    var rows: [LinkRow] = [
      LinkRow(l, .ok(base: b, extras: [:])),
      LinkRow("\(l)&future-thing=x", .ok(base: b, extras: ["future-thing": "x"])),
      LinkRow("\(l)&Odd_Name=a+b%2B", .ok(base: b, extras: ["Odd_Name": "a b+"])),
      LinkRow("\(l)&a=1&a=2", .ok(base: b, extras: ["a": "1"])),
      LinkRow("PULSE://Connect/?url=https%3A%2F%2FPulse.Example.com%3A443%2F&v=1", .ok(base: b, extras: [:])),
      LinkRow("\(l)#frag", .ok(base: b, extras: [:])),
      LinkRow("\(l)&pad=" + String(repeating: "a", count: 400),
              .ok(base: b, extras: ["pad": String(repeating: "a", count: 400)])),
      LinkRow("\(l)&__proto__=polluted&constructor=c",
              .ok(base: b, extras: ["__proto__": "polluted", "constructor": "c"])),
      // Additional WHATWG behaviours: empty userinfo, empty port, a dot segment, newline removal.
      LinkRow("pulse://@connect?v=1&url=\(e)", .ok(base: b, extras: [:])),
      LinkRow("pulse://connect:?v=1&url=\(e)", .ok(base: b, extras: [:])),
      LinkRow("pulse://connect/.?v=1&url=\(e)", .ok(base: b, extras: [:])),
      LinkRow("pulse://con\nnect?v=1&url=\(e)", .ok(base: b, extras: [:])),
    ]
    let wrongScheme = [
      "https://pulse.example.com/connect?v=1", "not a url", "", "pulse://other?v=1&url=\(e)",
      "pulse://connect:80?v=1&url=\(e)", "pulse://user@connect?v=1&url=\(e)", "pulse://user:pw@connect?v=1&url=\(e)",
      "pulse://connect/x?v=1&url=\(e)", "pulse:connect?v=1&url=\(e)", "pulses://connect?v=1&url=\(e)",
      // Order: a wrong host beats every later failure.
      "pulse://other?v=2", "https://pulse.example.com/?v=2&url=http%3A%2F%2Flocalhost",
    ]
    let unsupportedVersion = [
      "pulse://connect?url=\(e)", "pulse://connect?v=2&url=\(e)", "pulse://connect?v=1&v=1&url=\(e)",
      "pulse://connect?v=&url=\(e)", "pulse://connect?v=01&url=\(e)", "pulse://connect?v=1.0&url=\(e)",
      "pulse://connect?v=%2B1&url=\(e)", "pulse://connect?v=+1&url=\(e)", "pulse://connect?V=1&url=\(e)",
      // Order: version beats url problems.
      "pulse://connect?v=2", "pulse://connect", "pulse://connect?v=2&url=a&url=b",
      "pulse://connect?v=2&url=http%3A%2F%2Fpulse.example.com",
    ]
    let missingURL = [
      "pulse://connect?v=1", "pulse://connect?v=1&url=", "pulse://connect?v=1&URL=x",
      // Order: an empty first url is missing even when a second follows.
      "pulse://connect?v=1&url=&url=\(e)",
    ]
    let malformedURL = [
      "pulse://connect?v=1&url=a&url=b", "pulse://connect?v=1&url=\(e)&url=\(e)",
      "pulse://connect?v=1&url=not%20a%20url", "pulse://connect?v=1&url=https%3A%2F%2Flocalhost",
      "pulse://connect?v=1&url=https%3A%2F%2F127.0.0.1",
      "pulse://connect?v=1&url=https%3A%2F%2Fuser%3Asecret%40pulse.example.com",
      // Order: a duplicate url is malformed even when the first is http.
      "pulse://connect?v=1&url=http%3A%2F%2Fpulse.example.com&url=x",
      // Order: credentials precede the scheme check.
      "pulse://connect?v=1&url=http%3A%2F%2Fuser%3Asecret%40pulse.example.com",
    ]
    let notHTTPS = [
      "pulse://connect?v=1&url=http%3A%2F%2Fpulse.example.com", "pulse://connect?v=1&url=ftp%3A%2F%2Fpulse.example.com",
      // Order: the scheme check precedes loopback.
      "pulse://connect?v=1&url=http%3A%2F%2Flocalhost", "pulse://connect?v=1&url=http%3A%2F%2F127.0.0.1%3A8080",
    ]
    rows += wrongScheme.map { LinkRow($0, .rejected(.wrongScheme)) }
    rows += unsupportedVersion.map { LinkRow($0, .rejected(.unsupportedVersion)) }
    rows += missingURL.map { LinkRow($0, .rejected(.missingURL)) }
    rows += malformedURL.map { LinkRow($0, .rejected(.malformedURL)) }
    rows += notHTTPS.map { LinkRow($0, .rejected(.notHTTPS)) }
    return rows
  }()

  @Test("Reference parseConnectLink rows", arguments: referenceLinkRows)
  func referenceLink(_ row: LinkRow) { Self.check(row) }

  static let junkLinks = [
    "pulse://", "pulse://connect?%", "pulse://connect?v=1&url=%E0%A4%A", "\u{0}", "pulse://[",
    String(repeating: "x", count: 100_000),
  ]

  @Test("ConnectLink.parse fails on junk without trapping", arguments: junkLinks)
  func junkLink(_ junk: String) {
    guard case .failure = ConnectLink.parse(junk) else {
      Issue.record("expected a failure for \(junk.debugDescription.prefix(40))")
      return
    }
  }

  // MARK: Manual entry

  static let manualRows: [ManualRow] = [
    ManualRow("pulse.example.com:8443", .base("https://pulse.example.com:8443")),
    ManualRow("localhost:8080", .refused(.loopback)),
    ManualRow("http://pulse.example.com", .refused(.notHTTPS)),
    ManualRow("http://127.0.0.1", .refused(.notHTTPS)),
    ManualRow("https://localhost", .refused(.loopback)),
    ManualRow("  pulse.example.com/pulse/?tab=1#top ", .base("https://pulse.example.com/pulse")),
    ManualRow("Pulse.Example.com", .base("https://pulse.example.com")),
    ManualRow("user:pw@pulse.example.com", .refused(.credentials)),
    ManualRow("http://user@pulse.example.com", .refused(.credentials)),
    ManualRow("192.0.2.1", .base("https://192.0.2.1")),
    ManualRow("127.1", .refused(.loopback)),
    ManualRow("[::1]:8443", .refused(.loopback)),
    ManualRow("", .refused(.unparseable)),
    ManualRow("pulse.example.com:99999", .refused(.unparseable)),
    ManualRow("ftp://pulse.example.com", .refused(.notHTTPS)),
    ManualRow("https:pulse.example.com", .refused(.unparseable)),
    ManualRow("pulse://connect?v=1&url=https%3A%2F%2Fpulse.example.com", .link(base: "https://pulse.example.com")),
    ManualRow("PULSE://connect?v=2&url=x", .rejected(.unsupportedVersion)),
    ManualRow("pulse:connect?v=1", .rejected(.wrongScheme)),
  ]

  @Test("normaliseManualEntry: link or bare base address", arguments: manualRows)
  func manualEntry(_ row: ManualRow) { Self.check(row) }

  // MARK: Host canonicalisation

  struct HostRow: Sendable, CustomTestStringConvertible {
    let input: String
    let serialised: String
    let loopback: Bool
    init(_ input: String, _ serialised: String, _ loopback: Bool) {
      self.input = input; self.serialised = serialised; self.loopback = loopback
    }
    var testDescription: String { "\(input) → \(serialised)" }
  }

  static let hostRows: [HostRow] = [
    HostRow("127.1", "127.0.0.1", true),
    HostRow("0x7f.0.0.1", "127.0.0.1", true),
    HostRow("0177.0.0.1", "127.0.0.1", true),
    HostRow("2130706433", "127.0.0.1", true),
    HostRow("0x", "0.0.0.0", true),
    HostRow("0.1.2.3", "0.1.2.3", true),
    HostRow("192.0.2.010", "192.0.2.8", false),
    HostRow("0xC0.0.2.1", "192.0.2.1", false),
    HostRow("127.0.0.1.", "127.0.0.1", true),
    HostRow("[::1]", "[::1]", true),
    HostRow("[::]", "[::]", true),
    HostRow("[0:0:0:0:0:0:0:1]", "[::1]", true),
    HostRow("[::ffff:127.0.0.1]", "[::ffff:7f00:1]", true),
    HostRow("[::ffff:0.0.0.0]", "[::ffff:0:0]", true),
    HostRow("[::127.0.0.1]", "[::7f00:1]", false),
    HostRow("[2001:DB8:0:0:0:0:0:1]", "[2001:db8::1]", false),
    HostRow("Pulse.Example.COM", "pulse.example.com", false),
    HostRow("bücher.example.com", "xn--bcher-kva.example.com", false),
    HostRow("ｌｏｃａｌｈｏｓｔ", "localhost", true),
    HostRow("pulse%2Eexample.com", "pulse.example.com", false),
    HostRow("app.localhost", "app.localhost", true),
    HostRow("pulse.example.com.", "pulse.example.com.", false),
  ]

  @Test("Special-host canonical form, loopback decision and string-form agreement", arguments: hostRows)
  func canonicalHost(_ row: HostRow) throws {
    let host = try #require(HostCanonicaliser.parseSpecialHost(ArraySlice(row.input.unicodeScalars)))
    #expect(host.serialised == row.serialised)
    #expect(host.isLoopback == row.loopback)
    #expect(host.isLoopback == HostCanonicaliser.isLoopback(host: host.serialised))
  }

  static let badHosts = ["pulse.example.123", "[::1", "[1::2::3]", "[::1%25en0]", "bad host.example.com", ""]

  @Test("Host parse failures", arguments: badHosts)
  func badHost(_ input: String) {
    #expect(HostCanonicaliser.parseSpecialHost(ArraySlice(input.unicodeScalars)) == nil)
    #expect(AddressNormaliser.normaliseBase("https://\(input)") == .failure(.unparseable))
  }

  @Test("Every host parsed from a success row agrees with the string-form loopback port")
  func loopbackEquivalenceOverRows() {
    let inputs = Self.referenceBaseRows.map(\.input) + Self.extraBaseRows.map(\.input)
    var checked = 0
    for input in inputs {
      guard let parsed = BaseURLParser.parse(input), let host = parsed.host else { continue }
      #expect(host.isLoopback == HostCanonicaliser.isLoopback(host: host.serialised), "\(input)")
      checked += 1
    }
    #expect(checked > 30)
  }

  // MARK: Path

  @Test("Path normalisation examples")
  func pathSegments() {
    func segments(_ s: String) -> [String] { PathNormaliser.segments(ArraySlice(s.unicodeScalars), special: true) }
    #expect(segments("/a/./b/../c") == ["a", "c"])
    #expect(segments("//pulse///ui/") == ["", "pulse", "", "", "ui", ""])
    #expect(segments("") == [""])
    #expect(segments("/a b/ü") == ["a%20b", "%C3%BC"])
  }

  // MARK: Rejection names

  @Test("LinkRejection.fixtureName matches the contract's rejection strings")
  func fixtureNames() throws {
    #expect(LinkRejection.allCases.map(\.fixtureName)
            == ["wrong-scheme", "unsupported-version", "missing-url", "malformed-url", "not-https"])
    #expect([BaseRefusal.unparseable, .credentials, .notHTTPS, .loopback].map(\.contractName)
            == ["unparseable", "credentials", "not-https", "loopback"])
  }

  @Test("Connect-link index rejections are exactly the fixture names", .tags(.fixtures))
  func indexRejectionsAreKnown() throws {
    struct Index: Decodable {
      struct Entry: Decodable { let kind: String; let rejection: String? }
      let fixtures: [Entry]
    }
    let index = try JSONDecoder().decode(Index.self, from: ContractFixtures.data("index.json"))
    let used = Set(index.fixtures.filter { $0.kind == "connect-link" }.compactMap(\.rejection))
    #expect(used == Set(LinkRejection.allCases.map(\.fixtureName)))
  }

  // MARK: Robustness

  @Test("A 1 MB string of %, [, . and : returns without trapping")
  func megabyteJunk() {
    let unit = "%[.:"
    let junk = String(repeating: unit, count: 1_048_576 / unit.count)
    _ = AddressNormaliser.normaliseBase(junk)
    _ = AddressNormaliser.normaliseBase("https://" + junk)
    _ = AddressNormaliser.normaliseManualEntry(junk)
    _ = ConnectLink.parse("pulse://connect?v=1&url=" + junk)
    _ = HostCanonicaliser.isLoopback(host: junk)
  }

  @Test("Debug and Release refuse the same loopback and plain-HTTP manual entries")
  func buildInvariantRefusals() {
    #expect(AddressNormaliser.normaliseManualEntry("http://127.0.0.1") == .refused(.notHTTPS))
    #expect(AddressNormaliser.normaliseManualEntry("https://localhost") == .refused(.loopback))
    #expect(AddressNormaliser.normaliseManualEntry("http://pulse.example.com") == .refused(.notHTTPS))
  }
}
