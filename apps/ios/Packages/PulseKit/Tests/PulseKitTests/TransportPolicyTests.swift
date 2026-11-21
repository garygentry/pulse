import Foundation
import Testing
@testable import PulseKit

@Suite("Transport policy and session configuration")
struct TransportPolicyTests {
  static func url(_ s: String) -> URL { URL(string: s)! }

  @Test("HTTPS-only admits https with a host and nothing else")
  func httpsOnly() {
    let p = TransportPolicy.httpsOnly
    #expect(p.admits(Self.url("https://pulse.example.com")))
    #expect(p.admits(Self.url("HTTPS://pulse.example.com/pulse")))
    #expect(!p.admits(Self.url("http://pulse.example.com")))
    #expect(!p.admits(Self.url("https://user@pulse.example.com")))
    #expect(!p.admits(Self.url("https://user:pw@pulse.example.com")))
    #expect(!p.admits(Self.url("http://127.0.0.1:8787")))
    #expect(!p.admits(Self.url("file:///tmp/x")))
    #expect(!p.admits(Self.url("https:///nohost")))
  }

  #if DEBUG
  static let allowance = DebugTransportAllowance(loopbackEndpoints: [.init(host: "127.0.0.1", port: 8787)])

  @Test("The debug allowance admits exactly its loopback endpoints over http")
  func debugAllowance() {
    let p = TransportPolicy.debug(Self.allowance)
    #expect(p.admits(Self.url("http://127.0.0.1:8787")))
    #expect(p.admits(Self.url("http://127.0.0.1:8787/api/session")))
    #expect(p.admits(Self.url("https://pulse.example.com")))
    #expect(!p.admits(Self.url("http://127.0.0.1:8788")))
    #expect(!p.admits(Self.url("http://127.0.0.1")))
    #expect(!p.admits(Self.url("http://user@127.0.0.1:8787")))
    #expect(!p.admits(Self.url("http://localhost:8787")))
  }

  @Test("A listed non-loopback host is never admitted over http")
  func nonLoopbackNeverAdmitted() {
    let a = DebugTransportAllowance(loopbackEndpoints: [.init(host: "pulse.example.com", port: 8787)])
    #expect(!a.admits(Self.url("http://pulse.example.com:8787")))
    #expect(!TransportPolicy.debug(a).admits(Self.url("http://pulse.example.com:8787")))
  }

  @Test("Loopback endpoint hosts are lower-cased")
  func endpointLowercased() {
    let a = DebugTransportAllowance(loopbackEndpoints: [.init(host: "LOCALHOST", port: 9000)])
    #expect(a.loopbackEndpoints.first?.host == "localhost")
    #expect(a.admits(Self.url("http://localhost:9000")))
  }
  #endif

  @Test("Client sessions are ephemeral, uncached, cookie- and credential-free, with a bounded timeout")
  func sessionConfiguration() {
    let c = ClientSessionConfiguration.make()
    #expect(c.urlCache == nil)
    #expect(c.requestCachePolicy == .reloadIgnoringLocalCacheData)
    #expect(c.httpShouldSetCookies == false)
    #expect(c.httpCookieAcceptPolicy == .never)
    #expect(c.httpCookieStorage == nil)
    #expect(c.urlCredentialStorage == nil)
    #expect(c.waitsForConnectivity == false)
    #expect(c.timeoutIntervalForRequest == 15)
    #expect(c.httpAdditionalHeaders == nil)
  }

  @Test("The redirect refuser never follows a redirect")
  func redirectRefuser() async throws {
    let session = URLSession(configuration: ClientSessionConfiguration.make())
    defer { session.invalidateAndCancel() }
    let task = session.dataTask(with: Self.url("https://pulse.example.com/api/session"))
    let response = try #require(HTTPURLResponse(url: Self.url("https://pulse.example.com/api/session"),
                                                statusCode: 302, httpVersion: nil,
                                                headerFields: ["Location": "https://login.example.com/"]))
    let next = await RedirectRefuser.shared.urlSession(session, task: task, willPerformHTTPRedirection: response,
                                                       newRequest: URLRequest(url: Self.url("https://login.example.com/")))
    #expect(next == nil)
  }

  @Test("Durations convert to seconds for Foundation")
  func durationSeconds() {
    #expect(Duration.seconds(8).timeInterval == 8)
    #expect(Duration.milliseconds(1500).timeInterval == 1.5)
  }
}
