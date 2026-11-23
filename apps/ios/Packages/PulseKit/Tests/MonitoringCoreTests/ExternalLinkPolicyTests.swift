import Foundation
import Testing
@testable import MonitoringCore

@Suite("ExternalLinkPolicy")
struct ExternalLinkPolicyTests {
  @Test("An https Grafana URL is accepted unchanged")
  func acceptsGrafana() throws {
    let raw = "https://grafana.example.com/d/abc"
    let url = try #require(ExternalLinkPolicy.openable(raw))
    #expect(url.absoluteString == raw)
  }

  @Test("http and an upper-case scheme are accepted without rewriting",
        arguments: ["http://example.com", "HTTPS://EXAMPLE.COM/x"])
  func acceptsHTTP(_ raw: String) throws {
    let url = try #require(ExternalLinkPolicy.openable(raw))
    #expect(url.absoluteString == raw)
  }

  @Test("Other schemes, credentials, relative and empty values are rejected",
        arguments: ["javascript:alert(1)", "ftp://example.com", "file:", "mailto:", "https://user:pw@example.com",
                    "https://user@example.com/", "//example.com", "/relative", "https://", "data:text/html,x", ""])
  func rejects(_ raw: String) {
    #expect(ExternalLinkPolicy.openable(raw) == nil, "\(raw)")
  }

  @Test("Leading whitespace is not trimmed into acceptance")
  func noTrimming() {
    #expect(ExternalLinkPolicy.openable(" https://example.com") == nil)
  }
}
