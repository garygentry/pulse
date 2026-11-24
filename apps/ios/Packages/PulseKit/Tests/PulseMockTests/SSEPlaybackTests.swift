import Foundation
import PulseKit
import Testing
@testable import PulseMock

@Suite("SSE playback", .tags(.fixtures), .timeLimit(.minutes(1)))
struct SSEPlaybackTests {
  typealias S = MockTestSupport

  static func text(_ chunks: [Data]) -> String { String(decoding: chunks.reduce(Data(), +), as: UTF8.self) }

  @Test("The transcript parses into a retry block, the remaining blocks and the last tick")
  func parsesTranscript() throws {
    let playback = try S.playback()
    #expect(String(decoding: playback.retryBlock, as: UTF8.self) == "retry: 10000\n\n")
    let blocks = playback.blocks.map { String(decoding: $0, as: UTF8.self) }
    #expect(blocks.count == 4)
    #expect(blocks[0].hasPrefix("id: 00000000-0000-4000-8000-000000000001:1\nevent: tick\ndata: {"))
    #expect(blocks[1] == ": heartbeat\n\n")
    #expect(blocks[2].hasPrefix("id: 00000000-0000-4000-8000-000000000001:2\n"))
    #expect(blocks[3] == ": heartbeat\n\n")
    #expect(blocks.allSatisfy { $0.hasSuffix("\n\n") })
    #expect(playback.initialTick.id == "00000000-0000-4000-8000-000000000001:2")
    #expect(playback.initialTick.seq == 2)
    #expect(Set(playback.initialTick.identities.keys).isSuperset(of: ViewKind.allCases.map(\.rawValue)))
  }

  @Test("CRLF and CR line endings parse the same as LF")
  func lineEndings() throws {
    let transcript = try S.fixtures().transcript
    let lf = try SSEPlayback(transcript: transcript, retryOverride: nil)
    let text = String(decoding: transcript, as: UTF8.self)
    for ending in ["\r\n", "\r"] {
      let other = try SSEPlayback(
        transcript: Data(text.replacingOccurrences(of: "\n", with: ending).utf8), retryOverride: nil)
      #expect(other.blocks == lf.blocks)
      #expect(other.initialTick == lf.initialTick)
    }
  }

  @Test("A transcript without a retry block or without a tick is refused")
  func malformedTranscripts() {
    #expect(throws: FixtureCatalogError.self) {
      try SSEPlayback(transcript: Data(": heartbeat\n\n".utf8), retryOverride: nil)
    }
    #expect(throws: FixtureCatalogError.self) {
      try SSEPlayback(transcript: Data("retry: 10000\n\n: heartbeat\n\n".utf8), retryOverride: nil)
    }
  }

  @Test("retryMillisecondsOverride: 200 rewrites the retry line")
  func retryOverride() throws {
    let playback = try S.playback(retryOverride: 200)
    #expect(String(decoding: playback.retryBlock, as: UTF8.self) == "retry: 200\n\n")
  }

  @Test("Prelude rules: first connect, resume match, stale id, after an emit, notReady, silent")
  func preludeRules() throws {
    let playback = try S.playback()
    let ticks = try S.initialTicks()
    let retry = "retry: 10000\n\n"
    let heartbeat = ": heartbeat\n\n"
    let current = String(decoding: SSEPlayback.block(for: ticks.current), as: UTF8.self)

    #expect(Self.text(playback.prelude(lastEventID: nil, ticks: ticks, condition: .normal))
      == retry + Self.text(playback.blocks))
    #expect(Self.text(playback.prelude(lastEventID: ticks.current.id, ticks: ticks, condition: .normal))
      == retry + heartbeat)
    for stale in ["00000000-0000-4000-8000-000000000001:1", "other-generation:2", "garbage", ""] {
      #expect(Self.text(playback.prelude(lastEventID: stale, ticks: ticks, condition: .normal))
        == retry + current + heartbeat, "Last-Event-ID \(stale)")
    }
    var emitted = ticks
    emitted.current = SSEPlayback.next(after: ticks.current, template: ticks.template, changing: nil)
    emitted.emitted = 1
    #expect(Self.text(playback.prelude(lastEventID: nil, ticks: emitted, condition: .normal))
      == retry + String(decoding: SSEPlayback.block(for: emitted.current), as: UTF8.self) + heartbeat)
    #expect(Self.text(playback.prelude(lastEventID: nil, ticks: ticks, condition: .notReady)) == retry + heartbeat)
    #expect(playback.prelude(lastEventID: nil, ticks: ticks, condition: .silent).isEmpty)
    #expect(Self.text(playback.prelude(lastEventID: ticks.current.id, ticks: ticks, condition: .displaceStream))
      == retry + heartbeat)
  }

  @Test("Each write is one HTTP chunk; the terminator is 0 CRLF CRLF")
  func framing() {
    #expect(String(decoding: SSEPlayback.chunk(SSEPlayback.heartbeat), as: UTF8.self) == "d\r\n: heartbeat\n\n\r\n")
    #expect(String(decoding: SSEPlayback.terminator, as: UTF8.self) == "0\r\n\r\n")
    let head = String(decoding: SSEPlayback.responseHead, as: UTF8.self)
    #expect(head == "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-cache\r\n"
      + "Transfer-Encoding: chunked\r\nConnection: close\r\n\r\n")
  }

  @Test("emitTick produces seq+1, fresh 64-hex sha256 identities and single-line data that decodes as LiveTick")
  func nextTick() throws {
    let ticks = try S.initialTicks()
    let next = SSEPlayback.next(after: ticks.current, template: ticks.template, changing: nil)
    #expect(next.seq == ticks.current.seq + 1)
    #expect(next.id == "00000000-0000-4000-8000-000000000001:3")
    #expect(Set(next.identities.keys) == Set(ticks.current.identities.keys))
    for (key, value) in next.identities {
      #expect(value != ticks.current.identities[key], "\(key)")
      #expect(value.hasPrefix("sha256:"))
      let hex = value.dropFirst("sha256:".count)
      #expect(hex.count == 64)
      #expect(hex.allSatisfy { "0123456789abcdef".contains($0) })
    }
    #expect(!next.data.contains(UInt8(ascii: "\n")))
    let decoded = try JSONDecoder().decode(LiveTick.self, from: next.data)
    #expect(decoded.identities == next.identities)
    let object = try #require(try JSONSerialization.jsonObject(with: next.data) as? [String: Any])
    #expect((object["observation"] as? [String: Any])?["seq"] as? Int == 3)

    // Deterministic, and only the named views change.
    #expect(SSEPlayback.next(after: ticks.current, template: ticks.template, changing: nil) == next)
    let overviewOnly = SSEPlayback.next(after: ticks.current, template: ticks.template, changing: [.overview])
    #expect(overviewOnly.identities["overview"] == next.identities["overview"])
    for key in ticks.current.identities.keys where key != "overview" {
      #expect(overviewOnly.identities[key] == ticks.current.identities[key], "\(key)")
    }
  }

  @Test("First connect without Last-Event-ID gets retry: 10000 and the transcript blocks in order", .tags(.loopback))
  func firstConnectOverTheWire() async throws {
    let server = try await MockServer.start(configuration: S.quiet)
    let playback = try S.playback()
    let expected = Self.text([playback.retryBlock] + playback.blocks)
    let stream = try await S.openStream(server)
    let head = try await stream.readHead().0
    #expect(head.status == 200)
    #expect(head.names == ["Content-Type", "Cache-Control", "Transfer-Encoding", "Connection"])
    #expect(head.header("Content-Type") == "text/event-stream")
    #expect(await stream.waitForStream { payload, _ in payload == expected })
    #expect(stream.chunkPayloads() == ([playback.retryBlock] + playback.blocks).map {
      String(decoding: $0, as: UTF8.self)
    })
    stream.cancel()
    await server.stop()
  }

  @Test("Heartbeats arrive every heartbeatInterval (100 ms)", .tags(.loopback, .realTime))
  func heartbeats() async throws {
    let server = try await MockServer.start(configuration: S.fast)
    // Taken before connecting: a slow connect under load must not hide heartbeats already sent.
    let start = ContinuousClock.now
    let stream = try await S.openStream(server, headers: ["Last-Event-ID: \(server.currentTick.id)"])
    #expect(await stream.waitForStream(timeout: .seconds(3)) { payload, _ in
      payload.components(separatedBy: ": heartbeat\n\n").count - 1 >= 6
    })
    // One heartbeat ends the prelude; five timed ones at 100 ms take at least 0.4 s.
    #expect(ContinuousClock.now - start >= .milliseconds(400))
    stream.cancel()
    await server.stop()
  }

  @Test("emitTick writes the tick to an open stream; a reconnect with its id gets no tick", .tags(.loopback))
  func emitTickOverTheWire() async throws {
    let server = try await MockServer.start(configuration: S.quiet)
    let stream = try await S.openStream(server, headers: ["Last-Event-ID: \(server.currentTick.id)"])
    #expect(await stream.waitForStream { payload, _ in payload == "retry: 10000\n\n: heartbeat\n\n" })
    let tick = server.emitTick(changing: [.overview])
    #expect(server.currentTick == tick)
    let block = String(decoding: SSEPlayback.block(for: tick), as: UTF8.self)
    #expect(await stream.waitForStream { payload, _ in payload.hasSuffix(block) })
    stream.cancel()

    let resumed = try await S.openStream(server, headers: ["Last-Event-ID: \(tick.id)"])
    #expect(await resumed.waitForStream { payload, _ in payload == "retry: 10000\n\n: heartbeat\n\n" })
    resumed.cancel()
    let stale = try await S.openStream(server, headers: ["Last-Event-ID: 00000000-0000-4000-8000-000000000001:1"])
    #expect(await stale.waitForStream { payload, _ in payload == "retry: 10000\n\n" + block + ": heartbeat\n\n" })
    stale.cancel()
    await server.stop()
  }

  @Test("The server honours retryMillisecondsOverride on the wire", .tags(.loopback))
  func retryOverrideOverTheWire() async throws {
    let server = try await MockServer.start(configuration: .init(
      heartbeatInterval: .seconds(3600), retryMillisecondsOverride: 200))
    let stream = try await S.openStream(server)
    #expect(await stream.waitForStream { payload, _ in payload.hasPrefix("retry: 200\n\n") })
    stream.cancel()
    await server.stop()
  }
}
