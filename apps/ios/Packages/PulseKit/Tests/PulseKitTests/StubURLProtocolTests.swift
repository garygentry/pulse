import Foundation
import Testing
import PulseTestSupport

@Suite(.timeLimit(.minutes(1))) struct StubURLProtocolTests {
  /// Polls `condition` for a bounded wall time; URLSession calls the protocol on its own threads.
  private func eventually(within seconds: Double = 5, _ condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
      if condition() { return true }
      try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
  }

  private func urlErrorCode(_ body: () async throws -> Void) async -> URLError.Code? {
    do { try await body(); return nil } catch let error as URLError { return error.code } catch { return nil }
  }

  @Test("A scripted response is returned and the request recorded")
  func scriptedResponseAndRecording() async throws {
    let host = StubURLProtocol.register([.json(200, Data(#"{"ok":true}"#.utf8), headers: ["ETag": "\"v1\""])])
    defer { StubURLProtocol.unregister(host) }
    let session = StubURLProtocol.makeSession()
    var request = URLRequest(url: host.baseURL.appending(path: "api/session"), timeoutInterval: 8)
    request.setValue("ios", forHTTPHeaderField: "x-pulse-client")
    let (data, response) = try await session.data(for: request)
    let http = try #require(response as? HTTPURLResponse)
    #expect(http.statusCode == 200)
    #expect(http.value(forHTTPHeaderField: "Content-Type") == "application/json")
    #expect(http.value(forHTTPHeaderField: "ETag") == "\"v1\"")
    #expect(String(decoding: data, as: UTF8.self) == #"{"ok":true}"#)

    #expect(host.requests.count == 1)
    let recorded = try #require(host.requests.first)
    #expect(recorded.url == host.baseURL.appending(path: "api/session"))
    #expect(recorded.method == "GET")
    #expect(recorded.headers["x-pulse-client"] == "ios")
    #expect(recorded.timeoutInterval == 8)
    #expect(host.unscriptedRequestCount == 0)
  }

  @Test("A POST body is recorded byte-exact")
  func postBodyRecorded() async throws {
    let host = StubURLProtocol.register([.respond(status: 201)])
    defer { StubURLProtocol.unregister(host) }
    let session = StubURLProtocol.makeSession()
    let body = Data((0..<300).map { UInt8($0 % 251) })
    var request = URLRequest(url: host.baseURL.appending(path: "api/push/pairings/redeem"))
    request.httpMethod = "POST"
    request.httpBody = body
    _ = try await session.data(for: request)
    let recorded = try #require(host.requests.first)
    #expect(recorded.method == "POST")
    #expect(recorded.body == body)
    #expect(recorded.body?.count == 300)
  }

  @Test("A GET carries no recorded body")
  func getHasNoBody() async throws {
    let host = StubURLProtocol.register([.respond(status: 200)])
    defer { StubURLProtocol.unregister(host) }
    _ = try await StubURLProtocol.makeSession().data(from: host.baseURL)
    #expect(host.requests.first?.body == nil)
  }

  @Test("Steps are consumed in order and enqueue appends to the script")
  func stepsConsumedInOrder() async throws {
    let host = StubURLProtocol.register([.respond(status: 200, body: Data("one".utf8))])
    defer { StubURLProtocol.unregister(host) }
    host.enqueue(.respond(status: 304))
    let session = StubURLProtocol.makeSession()
    let (first, r1) = try await session.data(from: host.baseURL)
    let (_, r2) = try await session.data(from: host.baseURL)
    #expect(String(decoding: first, as: UTF8.self) == "one")
    #expect((r1 as? HTTPURLResponse)?.statusCode == 200)
    #expect((r2 as? HTTPURLResponse)?.statusCode == 304)
    #expect(host.requests.count == 2)
  }

  @Test("A chunked body arrives complete and in order")
  func chunkedBody() async throws {
    let chunks = ["data: a\n\n", "data: b\n", "\n", ": keep-alive\n\n"].map { Data($0.utf8) }
    let host = StubURLProtocol.register([
      .respondChunked(status: 200, headers: ["Content-Type": "text/event-stream"], chunks: chunks),
    ])
    defer { StubURLProtocol.unregister(host) }
    let session = StubURLProtocol.makeSession()
    let (bytes, response) = try await session.bytes(from: host.baseURL.appending(path: "api/events"))
    #expect((response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type") == "text/event-stream")
    var received = Data()
    for try await byte in bytes { received.append(byte) }
    #expect(received == chunks.reduce(Data(), +))
  }

  @Test("An injected URLError fails the request with that code")
  func injectedFailure() async {
    let host = StubURLProtocol.register([.fail(.serverCertificateUntrusted)])
    defer { StubURLProtocol.unregister(host) }
    let session = StubURLProtocol.makeSession()
    let code = await urlErrorCode { _ = try await session.data(from: host.baseURL) }
    #expect(code == .serverCertificateUntrusted)
    #expect(host.requests.count == 1)
  }

  @Test("An unscripted request fails with resourceUnavailable and is counted")
  func unscriptedRequest() async {
    let host = StubURLProtocol.register([])
    defer { StubURLProtocol.unregister(host) }
    let session = StubURLProtocol.makeSession()
    let code = await urlErrorCode { _ = try await session.data(from: host.baseURL) }
    #expect(code == .resourceUnavailable)
    #expect(host.unscriptedRequestCount == 1)
  }

  @Test("A hanging request ends on cancellation and stopLoading is counted")
  func hangThenCancel() async {
    let host = StubURLProtocol.register([.hang])
    defer { StubURLProtocol.unregister(host) }
    let session = StubURLProtocol.makeSession()
    let task = Task { _ = try await session.data(from: host.baseURL) }
    #expect(await eventually { host.requests.count == 1 })
    #expect(host.stopLoadingCount == 0)
    task.cancel()
    _ = await task.result
    #expect(await eventually { host.stopLoadingCount == 1 })
  }

  @Test("A controlled channel delivers events buffered before the request, in order")
  func controlledChannelBuffered() async throws {
    let channel = StubChannel()
    channel.sendHeaders(status: 200, headers: ["Content-Type": "text/plain"])
    channel.send("first,")
    channel.send(Data("second,".utf8))
    channel.send("third")
    channel.finish()
    let host = StubURLProtocol.register([.controlled(channel)])
    defer { StubURLProtocol.unregister(host) }
    let session = StubURLProtocol.makeSession()
    let (data, response) = try await session.data(from: host.baseURL)
    #expect((response as? HTTPURLResponse)?.statusCode == 200)
    #expect(String(decoding: data, as: UTF8.self) == "first,second,third")
  }

  @Test("A controlled channel delivers chunks on demand after the request arrives")
  func controlledChannelLive() async throws {
    let channel = StubChannel()
    let host = StubURLProtocol.register([.controlled(channel)])
    defer { StubURLProtocol.unregister(host) }
    let session = StubURLProtocol.makeSession()
    let reader = Task { () -> [String] in
      let (bytes, _) = try await session.bytes(from: host.baseURL)
      var iterator = bytes.makeAsyncIterator()
      var lines: [String] = []
      var current = Data()
      while let byte = try await iterator.next() {
        guard byte == UInt8(ascii: "\n") else { current.append(byte); continue }
        lines.append(String(decoding: current, as: UTF8.self))
        current = Data()
        if lines.count == 2 { break }
      }
      return lines
    }
    #expect(await eventually { channel.isAttached })
    // Without a Content-Type, URLSession withholds the response to sniff the MIME type.
    channel.sendHeaders(status: 200, headers: ["Content-Type": "text/event-stream"])
    channel.send("alpha\n")
    channel.send("beta\n")
    #expect(try await reader.value == ["alpha", "beta"])
    channel.finish()
  }

  @Test("A controlled channel can fail the request")
  func controlledChannelFails() async {
    let channel = StubChannel()
    channel.fail(.timedOut)
    let host = StubURLProtocol.register([.controlled(channel)])
    defer { StubURLProtocol.unregister(host) }
    let session = StubURLProtocol.makeSession()
    let code = await urlErrorCode { _ = try await session.data(from: host.baseURL) }
    #expect(code == .timedOut)
  }

  @Test("Parallel requests on different hosts never see each other's steps")
  func hostsAreIsolated() async throws {
    let session = StubURLProtocol.makeSession()
    let hosts = (0..<8).map { n in
      StubURLProtocol.register([.respond(status: 200, body: Data("host-\(n)".utf8))])
    }
    defer { hosts.forEach(StubURLProtocol.unregister) }
    let bodies = try await withThrowingTaskGroup(of: (Int, String).self) { group in
      for (n, host) in hosts.enumerated() {
        group.addTask {
          let (data, _) = try await session.data(from: host.baseURL)
          return (n, String(decoding: data, as: UTF8.self))
        }
      }
      var result: [Int: String] = [:]
      for try await (n, body) in group { result[n] = body }
      return result
    }
    for (n, host) in hosts.enumerated() {
      #expect(bodies[n] == "host-\(n)")
      #expect(host.requests.count == 1)
      #expect(host.unscriptedRequestCount == 0)
    }
  }

  @Test("Unregistered hosts are not intercepted")
  func unregisteredHostNotIntercepted() {
    let host = StubURLProtocol.register([])
    let request = URLRequest(url: host.baseURL)
    #expect(StubURLProtocol.canInit(with: request))
    StubURLProtocol.unregister(host)
    #expect(StubURLProtocol.canInit(with: request) == false)
  }
}
