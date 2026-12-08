import Foundation
import Testing
@testable import PulseMock

@Suite("HTTP request parser")
struct HTTPParserTests {
  static let sample =
    "GET /api/history/checks/a%2Fb?range=24h HTTP/1.1\r\nHost: 127.0.0.1:8787\r\n"
    + "If-None-Match: \"abc\"\r\nX-Pulse-Client: ios\r\nAccept: */*\r\n\r\n"

  func parse(_ text: String, max: Int = 16_384) throws(HTTPParseError) -> HTTPRequest? {
    var parser = HTTPParser(maxHeaderBytes: max)
    parser.append(Data(text.utf8))
    return try parser.next()
  }

  @Test("Parses the request line and headers")
  func requestLineAndHeaders() throws {
    let request = try #require(try parse(Self.sample))
    #expect(request.method == "GET")
    #expect(request.target == "/api/history/checks/a%2Fb?range=24h")
    #expect(request.rawPath == "/api/history/checks/a%2Fb")
    #expect(request.rawQuery == "range=24h")
    #expect(request.version == .http11)
    #expect(request.headers["host"] == "127.0.0.1:8787")
    #expect(request.headers["if-none-match"] == "\"abc\"")
    #expect(request.headers.fields.map(\.name) == ["Host", "If-None-Match", "X-Pulse-Client", "Accept"])
  }

  @Test("A target without a query has no rawQuery")
  func noQuery() throws {
    let request = try #require(try parse("GET /api/session HTTP/1.1\r\n\r\n"))
    #expect(request.rawPath == "/api/session")
    #expect(request.rawQuery == nil)
  }

  @Test("Header lookup is case-insensitive and keeps the first of repeated values")
  func caseInsensitiveLookup() throws {
    let request = try #require(try parse("GET / HTTP/1.1\r\nX-Thing:  one \r\nx-thing: two\r\n\r\n"))
    #expect(request.headers["X-THING"] == "one")
    #expect(request.headers["x-thing"] == "one")
    #expect(request.headers.values("X-Thing") == ["one", "two"])
    #expect(request.headers.lowercasedFirstValues == ["x-thing": "one"])
    #expect(request.headers["absent"] == nil)
  }

  @Test("A head ended by LF-only line breaks parses")
  func lfOnlyHead() throws {
    let request = try #require(try parse("GET /api/overview HTTP/1.1\nHost: 127.0.0.1\n\n"))
    #expect(request.target == "/api/overview")
    #expect(request.headers["host"] == "127.0.0.1")
  }

  @Test("Bytes split at every offset parse to the same request")
  func splitAtEveryOffset() throws {
    let bytes = Array(Self.sample.utf8)
    let whole = try #require(try parse(Self.sample))
    for offset in 0...bytes.count {
      var parser = HTTPParser(maxHeaderBytes: 16_384)
      parser.append(Data(bytes[..<offset]))
      let early = try parser.next()
      if offset < bytes.count { #expect(early == nil, "offset \(offset)") }
      parser.append(Data(bytes[offset...]))
      let request = try early ?? parser.next()
      #expect(request == whole, "offset \(offset)")
    }
  }

  @Test("Two pipelined requests are returned in order")
  func pipelined() throws {
    var parser = HTTPParser(maxHeaderBytes: 16_384)
    parser.append(Data("GET /api/overview HTTP/1.1\r\n\r\nGET /api/alerts HTTP/1.1\r\nHost: x\r\n\r\n".utf8))
    #expect(try parser.next()?.target == "/api/overview")
    #expect(try parser.next()?.target == "/api/alerts")
    #expect(try parser.next() == nil)
  }

  @Test("Keep-alive: HTTP/1.1 unless Connection: close; HTTP/1.0 only with Connection: keep-alive")
  func keepAlive() throws {
    #expect(try parse("GET / HTTP/1.1\r\n\r\n")?.keepAlive == true)
    #expect(try parse("GET / HTTP/1.1\r\nConnection: close\r\n\r\n")?.keepAlive == false)
    #expect(try parse("GET / HTTP/1.1\r\nConnection: Close\r\n\r\n")?.keepAlive == false)
    #expect(try parse("GET / HTTP/1.0\r\n\r\n")?.keepAlive == false)
    #expect(try parse("GET / HTTP/1.0\r\nConnection: keep-alive\r\n\r\n")?.keepAlive == true)
    #expect(try parse("GET / HTTP/1.0\r\n\r\n")?.version == .http10)
  }

  @Test("An oversized head is headerTooLarge, complete or not")
  func headerTooLarge() {
    let filler = "X-Filler: " + String(repeating: "a", count: 2_000) + "\r\n"
    #expect(throws: HTTPParseError.headerTooLarge) { try parse("GET / HTTP/1.1\r\n" + filler, max: 1_024) }
    #expect(throws: HTTPParseError.headerTooLarge) { try parse("GET / HTTP/1.1\r\n" + filler + "\r\n", max: 1_024) }
    #expect(HTTPParseError.headerTooLarge.status == 431)
  }

  @Test("Transfer-Encoding is refused; a Content-Length body is read; an oversize length is bodyTooLarge")
  func bodyNotSupported() throws {
    #expect(throws: HTTPParseError.bodyNotSupported) {
      try parse("GET / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n")
    }
    #expect(HTTPParseError.bodyNotSupported.status == 400)
    #expect(try parse("GET / HTTP/1.1\r\nContent-Length: 0\r\n\r\n")?.body == Data())
    #expect(try parse("GET / HTTP/1.1\r\nContent-Length: 5\r\n\r\nhello")?.body == Data("hello".utf8))
    #expect(try parse("GET / HTTP/1.1\r\nContent-Length: 5\r\n\r\nhel") == nil)
    var parser = HTTPParser(maxHeaderBytes: 16_384, maxBodyBytes: 4)
    parser.append(Data("PUT / HTTP/1.1\r\nContent-Length: 5\r\n\r\n".utf8))
    #expect(throws: HTTPParseError.bodyTooLarge) { try parser.next() }
    #expect(HTTPParseError.bodyTooLarge.status == 413)
    #expect(throws: HTTPParseError.malformedHeader) {
      try parse("PUT / HTTP/1.1\r\nContent-Length: 2\r\nContent-Length: 3\r\n\r\nabc")
    }
    #expect(throws: HTTPParseError.malformedHeader) { try parse("PUT / HTTP/1.1\r\nContent-Length: x\r\n\r\n") }
  }

  @Test("A bad request line or version is refused", arguments: [
    ("GET /\r\n\r\n", HTTPParseError.malformedRequestLine),
    ("GET  / HTTP/1.1\r\n\r\n", .malformedRequestLine),
    ("GET http://x/ HTTP/1.1\r\n\r\n", .malformedRequestLine),
    ("GET / FOO/1.1\r\n\r\n", .malformedRequestLine),
    ("GET / HTTP/2.0\r\n\r\n", .unsupportedVersion),
    ("GET / HTTP/1.2\r\n\r\n", .unsupportedVersion),
    ("GET / HTTP/1.1\r\nHost 127.0.0.1\r\n\r\n", .malformedHeader),
    ("GET / HTTP/1.1\r\nHost : 127.0.0.1\r\n\r\n", .malformedHeader),
    ("GET / HTTP/1.1\r\nContent-Length: x\r\n\r\n", .malformedHeader),
  ])
  func badRequests(_ text: String, _ expected: HTTPParseError) {
    #expect(throws: expected) { try parse(text) }
  }

  @Test("A response serialises with Content-Length and Connection; 304 has no Content-Length")
  func responseSerialisation() {
    let ok = HTTPResponse(status: 200, headers: [("Content-Type", "text/plain")], body: Data("hi".utf8))
    #expect(String(decoding: ok.serialized(keepAlive: true), as: UTF8.self)
      == "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: 2\r\nConnection: keep-alive\r\n\r\nhi")
    let notModified = HTTPResponse(status: 304, headers: [("ETag", "\"x\"")], body: Data())
    #expect(String(decoding: notModified.serialized(keepAlive: false), as: UTF8.self)
      == "HTTP/1.1 304 Not Modified\r\nETag: \"x\"\r\nConnection: close\r\n\r\n")
    #expect(reasonPhrase(431) == "Request Header Fields Too Large")
    #expect(reasonPhrase(405) == "Method Not Allowed")
  }
}
