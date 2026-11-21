import Testing
@testable import Diagnostics

@Suite("Server address redaction")
struct RedactorTests {
  static let token = "‹address›"

  private func redact(_ text: String, hosts: [String] = ["pulse.example.com"]) -> String {
    ServerAddressRedactor.redact(text, knownHosts: hosts, token: Self.token)
  }

  @Test("The documented example redacts the URL, the saved host and the IPv4 address")
  func documentedExample() {
    let text = "SOURCE_UNAVAILABLE: upstream https://web-01.example.com:9093/api failed, pulse.example.com and 192.0.2.10"
    #expect(redact(text) == "SOURCE_UNAVAILABLE: upstream ‹address› failed, ‹address› and ‹address›")
  }

  static let addresses: [String] = [
    "https://pulse.example.com:8443/sub",
    "http://127.0.0.1:8787",
    "pulse.example.com",
    "PULSE.Example.COM",
    "pulse.example.com:8443",
    "[2001:db8::10]:443",
    "[::1]",
    "2001:db8::10",
    "::1",
    "2001:0db8:0000:0000:0000:0000:0000:0010",
    "::ffff:192.0.2.1",
    "127.0.0.1",
    "192.0.2.10:9093",
  ]

  @Test("An address never appears unredacted", arguments: addresses)
  func addressIsRedacted(_ address: String) {
    let text = "failed at \(address), retrying"
    let output = redact(text)
    #expect(output == "failed at \(Self.token), retrying")
    #expect(!output.contains(address))
  }

  @Test("Every saved host is redacted, longest first, case-insensitive")
  func savedHosts() {
    let hosts = ["lab.example.com", "a.lab.example.com", "203.0.113.7"]
    let output = redact("a.lab.example.com, lab.example.com, LAB.EXAMPLE.COM.", hosts: hosts)
    #expect(output == "‹address›, ‹address›, ‹address›.")
    for host in hosts { #expect(!output.lowercased().contains(host)) }
  }

  @Test("A saved host inside a longer name is not a whole token and stays")
  func partialHostStays() {
    #expect(redact("mypulse.example.community") == "mypulse.example.community")
  }

  static let untouched: [String] = [
    "version 1.2.3",
    "GET /api/overview: typeMismatch(Int) at hosts[3].status",
    "500 SOURCE_UNAVAILABLE: upstream failed",
    "at 10:30:05 the stream closed",
    "redirect 302",
    "notJSON text/html",
  ]

  @Test("Text without addresses is unchanged", arguments: untouched)
  func untouchedText(_ text: String) {
    #expect(redact(text) == text)
  }

  @Test("Redaction is idempotent")
  func idempotent() {
    let text = "https://pulse.example.com/x and [2001:db8::10]:443 and 127.0.0.1 and pulse.example.com"
    let once = redact(text)
    #expect(redact(once) == once)
    #expect(once == "‹address› and ‹address› and ‹address› and ‹address›")
  }

  @Test("The localised token is the default redaction token")
  func localisedToken() {
    #expect(String(localized: DiagnosticsStrings.redacted) == Self.token)
  }
}
