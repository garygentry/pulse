import Foundation
import PulseKit
import PulseTestSupport
import Testing
@testable import ConnectionStore

@MainActor
@Suite("ConnectionStore behaviour", .timeLimit(.minutes(1)))
struct ConnectionStoreBehaviourTests {
  private let url1 = RegistryFixtures.url(1)
  private let url2 = RegistryFixtures.url(2)

  // MARK: Cold launch

  @Test("start() loads the list, sets isLoaded, and the first connection call is the handshake")
  func coldLaunchOrdering() async throws {
    let h = StoreHarness(servers: [1])
    #expect(!h.store.isLoaded)
    #expect(h.store.servers.isEmpty)
    await h.launch()
    #expect(h.store.isLoaded)
    #expect(h.store.servers.map(\.baseURL) == [url1])
    #expect(h.store.active?.baseURL == url1)
    #expect(await h.waitLive(1))
    let calls = h.ledger.calls.values
    #expect(calls.first == .handshake(url1))
    let handshake = try #require(h.index(of: .handshake(url1)))
    let read = try #require(h.index(of: .read(url1, .overview)))
    let open = try #require(h.index(of: .openStream(url1, lastEventID: nil)))
    #expect(handshake < read && handshake < open)
  }

  @Test("start() with no saved servers is loaded with no state and makes no connection")
  func coldLaunchEmpty() async {
    let h = StoreHarness(servers: [])
    await h.launch()
    #expect(h.store.isLoaded)
    #expect(h.store.active == nil)
    #expect(h.store.state == nil)
    #expect(h.store.client == nil)
    #expect(h.ledger.calls.values.isEmpty)
  }

  @Test("A second start() returns at once")
  func startIsIdempotent() async {
    let h = StoreHarness(servers: [1])
    await h.launch()
    #expect(await h.waitLive(1))
    await h.store.start()
    #expect(h.ledger.count { $0 == .handshake(url1) } == 1)
  }

  // MARK: Single stream and switching

  @Test("Switching closes the old stream before the new server's handshake and keeps at most one stream open")
  func switchClosesBeforeHandshake() async throws {
    let h = StoreHarness(servers: [1, 2])
    await h.launch()
    #expect(await h.waitLive(1))
    let b = try #require(h.id(2))
    await h.store.switchTo(b)
    #expect(h.store.active?.id == b)
    #expect(await h.waitLive(2))
    let closed = try #require(h.index(of: .closeStreamReturned(url1)))
    let handshakeB = try #require(h.index(of: .handshake(url2)))
    #expect(closed < handshakeB)
    #expect(h.ledger.maxOpenStreams == 1)
    #expect(h.ledger.maxOutstandingOpens == 1)
    #expect(h.ledger.openStreams == 1)
    #expect(h.store.client?.baseURL == url2)
  }

  @Test("Rapid switches never have more than one EventStream open")
  func rapidSwitchesKeepOneStream() async throws {
    let h = StoreHarness(servers: [1, 2, 3])
    await h.launch()
    #expect(await h.waitLive(1))
    let ids = try [2, 3, 1, 2, 3].map { try #require(h.id($0)) }
    var tasks: [Task<Void, Never>] = []
    for id in ids {
      tasks.append(Task { @MainActor in await h.store.switchTo(id) })
      await Task.yield()
    }
    for task in tasks { await task.value }
    #expect(await h.settle { h.store.active?.baseURL == RegistryFixtures.url(3) && h.fake(3)?.hasStream == true })
    #expect(await h.settle { h.ledger.openStreams == 1 })
    #expect(h.ledger.maxOpenStreams <= 1)
    #expect(h.ledger.maxOutstandingOpens <= 1)
  }

  @Test("Switching cancels the previous server's in-flight work and drops its late results")
  func switchCancelsInFlightWork() async throws {
    let gate = Gate()
    let h = StoreHarness(servers: [1, 2], scripts: [1: .init(read: .failed(.notReady), readGate: gate)])
    await h.launch()
    #expect(await h.settle { h.ledger.count { $0 == .read(url1, .overview) } == 1 })
    let a = try #require(h.fake(1))
    #expect(h.store.state == .loading(serverStarting: false))

    let b = try #require(h.id(2))
    await h.store.switchTo(b)
    #expect(await h.waitLive(2))
    // A's held read now completes: it saw its cancellation, and its result changes nothing for B.
    gate.open()
    #expect(await h.settle { a.cancelledReads == 1 })
    for _ in 0..<200 { await Task.yield() }
    guard case .live = h.store.state else {
      Issue.record("state changed after a stale result: \(String(describing: h.store.state))")
      return
    }
    #expect(h.store.lastError == nil)
    #expect(h.store.machine?.capabilities != nil)
    // A's stream is gone; signals for it cannot reach the store.
    #expect(!a.send(.heartbeat))
  }

  @Test("A held stream is never replaced; retry and path changes bring its reconnect forward")
  func heldStreamIsNotReplaced() async throws {
    let h = StoreHarness(servers: [1])
    await h.launch()
    #expect(await h.waitLive(1))
    let a = try #require(h.fake(1))
    a.send(.closed(.serverClosed))
    #expect(await h.settle { h.store.machine?.stream == .reconnecting })
    h.store.retry()
    #expect(await h.settle { h.ledger.count { $0 == .bringForward(url1) } >= 1 })
    #expect(await h.settle { h.ledger.count { $0 == .handshake(url1) } == 2 })
    let forwardsAfterRetry = h.ledger.count { $0 == .bringForward(url1) }

    h.store.pathChanged(NetworkPathSnapshot(isSatisfied: true, isExpensive: false, interfaces: ["en0"]))
    h.store.pathChanged(NetworkPathSnapshot(isSatisfied: true, isExpensive: false, interfaces: ["pdp_ip0"]))
    #expect(await h.settle { h.ledger.count { $0 == .bringForward(url1) } > forwardsAfterRetry })
    #expect(h.ledger.count { if case .openStream = $0 { true } else { false } } == 1)
  }

  @Test("A refused close keeps the held stream; retry, path changes and a compatible handshake bring it forward")
  func refusedCloseKeepsHeldStream() async throws {
    let h = StoreHarness(servers: [1])
    await h.launch()
    #expect(await h.waitLive(1))
    let a = try #require(h.fake(1))
    let closes = h.ledger.count { $0 == .closeStreamReturned(url1) }
    a.send(.closed(.failed(.unreachable(.refused))))
    #expect(await h.settle { h.store.machine?.stream == .reconnecting })
    #expect(h.store.streamHeld)
    #expect(a.hasStream)
    #expect(h.ledger.count { $0 == .closeStreamReturned(url1) } == closes)

    h.store.retry()
    #expect(await h.settle { h.ledger.count { $0 == .handshake(url1) } == 2 })
    // One from the operator retry, one from the compatible handshake that follows it.
    #expect(await h.settle { h.ledger.count { $0 == .bringForward(url1) } >= 2 })
    let forwards = h.ledger.count { $0 == .bringForward(url1) }
    h.store.pathChanged(NetworkPathSnapshot(isSatisfied: true, isExpensive: false, interfaces: ["en0"]))
    h.store.pathChanged(NetworkPathSnapshot(isSatisfied: true, isExpensive: false, interfaces: ["pdp_ip0"]))
    #expect(await h.settle { h.ledger.count { $0 == .bringForward(url1) } > forwards })

    // Time passing (any retry timer) never replaces the held stream either.
    await h.clock.advance(by: .seconds(60))
    for _ in 0..<500 { await Task.yield() }
    #expect(h.ledger.count { Self.isOpen($0, url1) } == 1)
    #expect(h.ledger.count { $0 == .closeStreamReturned(url1) } == closes)
    #expect(h.store.streamHeld)
  }

  @Test("After a refused close, openStream is called again only after incompatible → compatible")
  func reopenOnlyAfterIncompatibleToCompatible() async throws {
    let h = StoreHarness(servers: [1])
    await h.launch()
    #expect(await h.waitLive(1))
    let a = try #require(h.fake(1))
    a.send(.closed(.failed(.unreachable(.refused))))
    #expect(await h.settle { h.store.machine?.stream == .reconnecting })

    let closes = h.ledger.count { $0 == .closeStreamReturned(url1) }
    a.update { $0.handshake = .incompatible(.updateApp) }
    h.store.retry()
    #expect(await h.settle { if case .incompatible = h.store.state { true } else { false } })
    #expect(await h.settle { h.ledger.count { $0 == .closeStreamReturned(url1) } == closes + 1 })
    #expect(h.ledger.count { Self.isOpen($0, url1) } == 1)   // incompatible closes, never reopens

    a.update { $0.handshake = .compatible(capabilities: []) }
    h.store.retry()
    #expect(await h.settle { h.store.machine?.stream != .closed })
    if h.store.machine?.stream == .pendingOpen {
      #expect(h.ledger.count { Self.isOpen($0, url1) } == 1)  // deferred until the floor has passed
    }
    // Step time forward (the deferred-open timer may register after any single advance) until the reopen.
    for _ in 0..<30 where h.ledger.count({ Self.isOpen($0, url1) }) < 2 {
      await h.clock.advance(by: .seconds(1))
      _ = await h.settle { h.ledger.count { Self.isOpen($0, url1) } == 2 }
    }
    #expect(h.ledger.count { Self.isOpen($0, url1) } == 2)
    #expect(h.ledger.maxOpenStreams == 1)
  }

  @Test("After a refused close, a switch away and back, or background → foreground, opens a new stream")
  func reopenAfterSwitchAndForeground() async throws {
    let h = StoreHarness(servers: [1, 2])
    await h.launch()
    #expect(await h.waitLive(1))
    let a = try #require(h.fake(1))
    a.send(.closed(.failed(.unreachable(.refused))))
    #expect(await h.settle { h.store.machine?.stream == .reconnecting })
    let closes = h.ledger.count { $0 == .closeStreamReturned(url1) }

    await h.store.switchTo(try #require(h.id(2)))
    #expect(await h.settle { h.ledger.count { Self.isOpen($0, url2) } == 1 })
    #expect(h.ledger.count { $0 == .closeStreamReturned(url1) } == closes + 1)
    await h.store.switchTo(try #require(h.id(1)))
    #expect(await h.settle { h.ledger.count { Self.isOpen($0, url1) } == 2 })

    let b = try #require(h.fake(1))
    #expect(await h.settle { b.hasStream })
    b.send(.closed(.failed(.unreachable(.refused))))
    #expect(await h.settle { h.store.machine?.stream == .reconnecting })
    h.store.sceneDidEnterBackground()
    #expect(await h.settle { !h.store.streamHeld })
    #expect(h.ledger.count { Self.isOpen($0, url1) } == 2)
    h.store.sceneDidBecomeActive()
    #expect(await h.settle { h.ledger.count { Self.isOpen($0, url1) } == 3 })
    #expect(h.ledger.maxOpenStreams == 1)
  }

  static func isOpen(_ call: ConnectionCall, _ url: URL) -> Bool {
    if case .openStream(let u, _) = call { u == url } else { false }
  }

  // MARK: Scene lifecycle

  @Test("Background closes the stream and leaves no timer or in-flight task; foreground reopens without a floor wait")
  func backgroundForeground() async throws {
    let h = StoreHarness(servers: [1])
    await h.launch()
    #expect(await h.waitLive(1))
    let generation = h.store.generation

    h.store.sceneDidEnterBackground()
    #expect(await h.settle { h.ledger.count { $0 == .closeStreamReturned(url1) } == 1 })
    #expect(await h.settle { !h.store.streamHeld })
    #expect(h.ledger.openStreams == 0)
    #expect(h.store.timers.isEmpty)
    #expect(h.store.inFlight.isEmpty)
    #expect(h.store.handshakeTask == nil)
    #expect(await h.settle { h.clock.sleeperCount == 0 })
    h.store.retry()  // a no-op in the background
    #expect(h.ledger.count { $0 == .handshake(url1) } == 1)

    h.store.sceneDidBecomeActive()
    #expect(h.store.generation > generation)
    #expect(await h.settle { h.ledger.count { $0 == .handshake(url1) } == 2 })
    // The fresh stream opens with no clock advance (no floor delay), resuming from the last tick id.
    #expect(await h.settle { h.ledger.count { $0 == .openStream(url1, lastEventID: "1") } == 1 })
    #expect(h.ledger.maxOpenStreams == 1)
  }

  /// A notification or link tapped outside the app can switch server just as the app comes to the front. The old
  /// server then started a handshake while it was being taken down, and the new one stayed on "Connecting".
  @Test("Coming to the foreground while a switch takes the old server down starts nothing for it; the new server connects")
  func foregroundDuringSwitch() async throws {
    let h = StoreHarness(servers: [1, 2])
    await h.launch()
    #expect(await h.waitLive(1))
    h.store.sceneDidEnterBackground()
    #expect(await h.settle { h.ledger.count { $0 == .closeStreamReturned(url1) } == 1 })
    #expect(await h.settle { !h.store.streamHeld })
    let handshakes = h.ledger.count { $0 == .handshake(url1) }
    let closes = h.ledger.closeStreamEntered.values.count

    let gate = Gate()
    try #require(h.fake(1)).update { $0.closeGate = gate }
    let id2 = try #require(h.id(2))
    let switching = Task { await h.store.switchTo(id2) }
    #expect(await h.settle { h.ledger.closeStreamEntered.values.count == closes + 1 })  // the take-down is waiting
    h.store.sceneDidBecomeActive()
    for _ in 0..<50 { await Task.yield() }
    gate.open()
    await switching.value

    #expect(await h.waitLive(2))
    #expect(h.ledger.count { $0 == .handshake(url1) } == handshakes)
    #expect(h.ledger.count { $0 == .handshake(url2) } == 1)
  }

  @Test("The first sceneDidBecomeActive after launch is a no-op")
  func firstActiveIsNoop() async {
    let h = StoreHarness(servers: [1])
    await h.store.start()
    let generation = h.store.generation
    h.store.sceneDidBecomeActive()
    h.store.sceneDidBecomeActive()
    #expect(h.store.generation == generation)
    #expect(await h.waitLive(1))
    #expect(h.ledger.count { $0 == .handshake(url1) } == 1)
  }

  // MARK: Handshakes and capabilities

  @Test("A handshake updates the list and capabilities at once, persists them, and survives switching away")
  func capabilitiesPerServer() async throws {
    let h = StoreHarness(servers: [1, 2], scripts: [
      1: .init(handshake: .compatible(capabilities: ["push", "future-thing"])),
      2: .init(handshake: .compatible(capabilities: ["glance"])),
    ])
    await h.launch()
    #expect(await h.waitLive(1))
    let a = try #require(h.id(1))
    let b = try #require(h.id(2))
    #expect(h.store.capabilities(of: a) == ["push", "future-thing"])
    #expect(h.store.server(a)?.lastHandshake?.outcome == .known(.compatible))
    #expect(h.store.server(a)?.lastHandshake?.contract == ContractVersion(major: 1, minor: 0))
    #expect(h.store.capabilities(of: b) == [])
    #expect(await h.settle {
      (try? RegistryFixtures.persisted(h.secure))?.servers.first { $0.id == a }?.lastHandshake?.capabilities
        == ["push", "future-thing"]
    })

    await h.store.switchTo(b)
    #expect(await h.waitLive(2))
    #expect(h.store.capabilities(of: b) == ["glance"])
    // The non-active server keeps its last handshake.
    #expect(h.store.capabilities(of: a) == ["push", "future-thing"])
    #expect(h.store.server(a)?.lastHandshake?.outcome == .known(.compatible))
    #expect(h.store.capabilities(of: ServerID.make()) == [])
  }

  @Test("A failed handshake sets lastError and the state, and is recorded for the server")
  func failedHandshake() async throws {
    let h = StoreHarness(servers: [1], scripts: [1: .init(handshake: .failed(.unreachable(.refused)))])
    await h.launch()
    #expect(await h.settle { h.store.state == .unreachable })
    #expect(h.store.lastError == .unreachable(.refused))
    let a = try #require(h.id(1))
    #expect(h.store.server(a)?.lastHandshake?.outcome == .known(.unreachable))
    #expect(h.ledger.count { if case .openStream = $0 { true } else { false } } == 0)
  }

  @Test("An incompatible server records the outcome, opens no stream and reads nothing")
  func incompatibleServer() async throws {
    let h = StoreHarness(servers: [1], scripts: [1: .init(handshake: .incompatible(.updateApp))])
    await h.launch()
    #expect(await h.settle { h.store.state == .incompatible(.updateApp) })
    #expect(h.store.lastError == .incompatible(.clientTooOld))
    let a = try #require(h.id(1))
    #expect(h.store.server(a)?.lastHandshake?.outcome == .known(.clientTooOld))
    #expect(h.ledger.count { if case .openStream = $0 { true } else { false } } == 0)
    #expect(h.ledger.count { if case .read = $0 { true } else { false } } == 0)
  }

  // MARK: Observable details

  @Test("lastEventAt is set by a tick, not a heartbeat, and is nil after a switch")
  func lastEventAt() async throws {
    let h = StoreHarness(servers: [1, 2])
    await h.store.start()
    #expect(await h.settle { h.fake(1)?.hasStream == true })
    let a = try #require(h.fake(1))
    a.send(.heartbeat)
    for _ in 0..<100 { await Task.yield() }
    #expect(h.store.lastEventAt == nil)
    await h.clock.advance(by: .seconds(3))
    a.send(.tick(id: "1", LiveTick(identities: [:])))
    #expect(await h.settle { h.store.lastEventAt != nil })
    #expect(h.store.lastEventAt == Date(timeIntervalSince1970: 1_795_132_803))
    await h.store.switchTo(try #require(h.id(2)))
    #expect(h.store.lastEventAt == nil)
  }

  @Test("stateSince changes only when the state kind changes")
  func stateSince() async throws {
    let h = StoreHarness(servers: [1])
    await h.launch()
    #expect(await h.waitLive(1))
    let since = try #require(h.store.stateSince)
    await h.clock.advance(by: .seconds(2))
    h.fake(1)?.send(.heartbeat)
    for _ in 0..<200 { await Task.yield() }
    #expect(h.store.stateSince == since)
    await h.clock.advance(by: .seconds(15))
    #expect(await h.settle { if case .stale = h.store.state { true } else { false } })
    #expect(try #require(h.store.stateSince) > since)
  }

  @Test("identityChanged yields for changed identities only, never for a server switched away from")
  func identityChanged() async throws {
    let h = StoreHarness(servers: [1, 2])
    await h.launch()
    let yields = Recorder<Int>()
    let consumer = Task { @MainActor in
      var n = 0
      for await _ in h.store.identityChanged(.overview) { n += 1; yields.append(n) }
    }
    #expect(await h.waitLive(1))  // first identity "o1"
    #expect(await h.settle { yields.values.count == 1 })
    let a = try #require(h.fake(1))
    a.send(.tick(id: "2", LiveTick(identities: ["overview": "o1"])))  // unchanged
    a.send(.tick(id: "3", LiveTick(identities: ["overview": "o2"])))
    #expect(await h.settle { yields.values.count == 2 })
    for _ in 0..<200 { await Task.yield() }
    #expect(yields.values.count == 2)

    await h.store.switchTo(try #require(h.id(2)))
    a.send(.tick(id: "4", LiveTick(identities: ["overview": "o3"])))  // A is gone
    for _ in 0..<200 { await Task.yield() }
    #expect(yields.values.count == 2)

    consumer.cancel()
    await consumer.value
    #expect(await h.settle { h.store.subscriberCount(.overview) == 0 })
  }

  @Test("reportReadFailure is ignored for a non-active server and for cancellation")
  func reportReadFailure() async throws {
    let h = StoreHarness(servers: [1, 2])
    await h.launch()
    #expect(await h.waitLive(1))
    let a = try #require(h.id(1))
    let b = try #require(h.id(2))
    h.store.reportReadFailure(.notReady, view: .overview, server: b)
    h.store.reportReadFailure(.cancelled, view: .overview, server: a)
    guard case .live = h.store.state else { Issue.record("state changed"); return }
    #expect(h.store.lastError == nil)
    h.store.reportReadFailure(.decoding(DecodingDiagnostics(operation: .overview, codingPath: "x", kind: "y")),
                              view: .overview, server: a)
    #expect(h.store.state == .serverUnhealthy(reason: .decoding))
    #expect(h.store.lastError != nil)
  }

  // MARK: Mutations

  @Test("add makes the first server active and reports a duplicate without activating")
  func addAndDuplicate() async throws {
    let h = StoreHarness(servers: [])
    await h.launch()
    let outcome = try await h.store.add(baseURL: url1, handshake: nil)
    guard case .saved(let id) = outcome else { Issue.record("not saved"); return }
    #expect(h.store.active?.id == id)
    #expect(h.store.active?.nickname == "pulse1.example.com")
    #expect(await h.settle { h.ledger.count { $0 == .handshake(url1) } == 1 })
    #expect(try await h.store.add(baseURL: url1, handshake: nil) == .alreadySaved(id))
    #expect(h.store.servers.count == 1)
  }

  @Test("Removing the active server activates the most recent remaining one; removing the last empties the store")
  func removal() async throws {
    let h = StoreHarness(servers: [1, 2])
    await h.launch()
    #expect(await h.waitLive(1))
    let a = try #require(h.id(1))
    let b = try #require(h.id(2))
    await h.store.remove(a)
    #expect(h.store.pendingRemovals.isEmpty)
    #expect(h.store.active?.id == b)
    #expect(h.ledger.count { $0 == .closeStreamReturned(url1) } >= 1)
    #expect(await h.waitLive(2))
    await h.store.remove(b)
    #expect(h.store.servers.isEmpty)
    #expect(h.store.active == nil)
    #expect(h.store.state == nil)
    #expect(h.store.client == nil)
    #expect(h.ledger.openStreams == 0)
  }

  // MARK: Read failure log

  private func failure(_ view: ViewKind = .overview, _ error: PulseError = .timeout) -> ReadFailureLog.Entry {
    .init(source: .view(view), screen: view.rawValue, error: error, at: Date(timeIntervalSince1970: 1_795_132_800))
  }

  @Test("Switching servers clears the read-failure log; late failures for the old server are ignored")
  func switchClearsReadFailures() async throws {
    let h = StoreHarness(servers: [1, 2])
    await h.launch()
    #expect(await h.waitLive(1))
    let a = try #require(h.id(1))
    let b = try #require(h.id(2))
    h.store.readFailures.record(failure(), server: a)
    #expect(h.store.readFailures.latest.count == 1)
    await h.store.switchTo(b)
    #expect(h.store.readFailures.latest.isEmpty)
    h.store.readFailures.record(failure(.alerts), server: a)
    #expect(h.store.readFailures.latest.isEmpty)
    h.store.readFailures.record(failure(.estate), server: b)
    #expect(h.store.readFailures.latest.keys.map(\.key) == ["view.estate"])
  }

  @Test("Removing the active server clears the read-failure log")
  func removingActiveClears() async throws {
    let h = StoreHarness(servers: [1, 2])
    await h.launch()
    #expect(await h.waitLive(1))
    let a = try #require(h.id(1))
    h.store.readFailures.record(failure(), server: a)
    #expect(h.store.readFailures.latest.count == 1)
    await h.store.remove(a)
    #expect(h.store.readFailures.latest.isEmpty)
  }

  @Test("reportReadFailure does not record into the read-failure log")
  func reportReadFailureDoesNotRecord() async throws {
    let h = StoreHarness(servers: [1])
    await h.launch()
    #expect(await h.waitLive(1))
    let a = try #require(h.id(1))
    h.store.reportReadFailure(.timeout, view: .overview, server: a)
    #expect(h.store.readFailures.latest.isEmpty)
  }

  @Test("A snapshot that keeps the active server (a rename) keeps the read-failure log")
  func logSurvivesSameActiveSnapshot() async throws {
    let h = StoreHarness(servers: [1, 2])
    await h.launch()
    #expect(await h.waitLive(1))
    let a = try #require(h.id(1))
    h.store.readFailures.record(failure(), server: a)
    await h.store.rename(a, to: "Alpha")
    #expect(h.store.active?.nickname == "Alpha")
    #expect(h.store.lastStoreError == nil)
    #expect(h.store.readFailures.latest.count == 1)
  }

  @Test("Unknown ids set lastStoreError")
  func unknownServer() async {
    let h = StoreHarness(servers: [1])
    await h.launch()
    let ghost = ServerID.make()
    await h.store.rename(ghost, to: "x")
    #expect(h.store.lastStoreError == .unknownServer(ghost))
    await h.store.switchTo(ghost)
    #expect(h.store.lastStoreError == .unknownServer(ghost))
  }

  @Test("makeClient uses the store's transport; debugResetAll before start loads an empty list")
  func makeClientAndReset() async throws {
    let h = StoreHarness(servers: [1])
    let client = h.store.makeClient(for: url2)
    #expect(client.baseURL == url2)
    #expect(client.transport == h.store.transport)
    try h.secure.write(Data("x".utf8), account: "attachments/\(ServerID.make())/push/device")
    try await h.store.debugResetAll()
    await h.launch()
    #expect(h.store.servers.isEmpty)
    #expect(h.store.active == nil)
    #expect(h.secure.snapshot().isEmpty)
  }

  @Test("The debug state override replaces state only while a server is active")
  func debugOverride() async {
    let h = StoreHarness(servers: [1])
    await h.launch()
    #expect(await h.waitLive(1))
    h.store.setDebugStateOverride(.certificateNotTrusted)
    #expect(h.store.state == .certificateNotTrusted)
    h.store.setDebugStateOverride(nil)
    guard case .live = h.store.state else { Issue.record("override not cleared"); return }
  }
}
