import ConnectionStore
import Foundation
import GlanceCore
import GlanceWidgetsUI
import Observation
import PulseKit
import PulseMock
import PulseTestSupport
import Synchronization
import Testing
@testable import Glance
@testable import Monitoring

/// A reader that answers `overview()` from a script; every other read fails the test.
final class OverviewReader: MonitoringReader {
  nonisolated let baseURL: URL
  private let script = Mutex<[Result<OverviewSnapshotV2, PulseError>]>([])
  private let calls = Mutex(0)

  init(baseURL: URL) { self.baseURL = baseURL }

  func enqueue(_ result: Result<OverviewSnapshotV2, PulseError>) { script.withLock { $0.append(result) } }
  var overviewCalls: Int { calls.withLock { $0 } }

  func overview() async throws(PulseError) -> OverviewSnapshotV2 {
    calls.withLock { $0 += 1 }
    let next = script.withLock { $0.isEmpty ? nil : $0.removeFirst() }
    guard let next else { throw .timeout }
    return try next.get()
  }
  func alerts() async throws(PulseError) -> AlertsPayload { throw .timeout }
  func estate() async throws(PulseError) -> EstatePayload { throw .timeout }
  func timeline() async throws(PulseError) -> TimelinePayload { throw .timeout }
  func targetHistory(drilldownID: String, query: OpenEnum<TargetQueryID>, range: RangeID?)
    async throws(PulseError) -> HistoryPayload { throw .timeout }
  func alertHistory(range: RangeID?) async throws(PulseError) -> IntervalHistoryPayload { throw .timeout }
  func checkHistory(endpoint: String, range: RangeID?) async throws(PulseError) -> EndpointHistoryPayload {
    throw .timeout
  }
  func estateHistory(_ query: OpenEnum<EstateQueryID>, range: RangeID?) async throws(PulseError) -> HistoryPayload {
    throw .timeout
  }
}

/// A removal participant that holds the removal open until released.
final class HoldingParticipant: ServerRemovalParticipant {
  private let gate = Mutex<CheckedContinuation<Void, Never>?>(nil)
  private let entered = Mutex(false)

  var isHolding: Bool { entered.withLock { $0 } }

  func prepareForRemoval(of server: ServerID) async {
    await withCheckedContinuation { continuation in
      gate.withLock { $0 = continuation }
      entered.withLock { $0 = true }
    }
  }

  func release() { gate.withLock { $0?.resume(); $0 = nil } }
}

/// A settable wall clock.
final class WallClock: Sendable {
  private let value: Mutex<Date>
  init(_ date: Date) { value = Mutex(date) }
  var now: Date { value.withLock { $0 } }
  func set(_ date: Date) { value.withLock { $0 = date } }
}

/// An observable stand-in for a session's overview (for the source seam).
@MainActor @Observable
final class SampleBox {
  var sample: SnapshotPublisher.Sample?
}

@MainActor
final class SnapshotHarness {
  nonisolated static let t1 = Date(timeIntervalSince1970: 1_767_225_600)
  nonisolated static let t2 = Date(timeIntervalSince1970: 1_767_225_660)

  let store: ConnectionStore
  let directory: URL
  let groupStore: GroupStore
  let reloader = RecordingReloader()
  let coalescer: WidgetReloadCoalescer
  let homeServer: SavedServer
  let lab: SavedServer
  let readers: [ServerID: OverviewReader]
  let wall = WallClock(SnapshotHarness.t1)
  let coordinator: MonitoringCoordinator
  let overview: OverviewSnapshotV2

  init() async throws {
    store = ConnectionStore.inMemory(servers: [
      (baseURL: URL(string: "https://127.0.0.1:9")!, nickname: "Home"),
      (baseURL: URL(string: "https://127.0.0.1:19")!, nickname: "Lab"),
    ], clock: TestClock())
    await store.start()
    homeServer = try #require(store.servers.first { $0.nickname == "Home" })
    lab = try #require(store.servers.first { $0.nickname == "Lab" })
    directory = FileManager.default.temporaryDirectory.appending(path: "snapshot-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    groupStore = GroupStore(resolution: .entitlement(directory))
    coalescer = WidgetReloadCoalescer(reloader: reloader, clock: TestClock())
    let readers = [homeServer.id: OverviewReader(baseURL: homeServer.baseURL), lab.id: OverviewReader(baseURL: lab.baseURL)]
    self.readers = readers
    let store = self.store
    let wall = self.wall
    coordinator = MonitoringCoordinator(context: store, readerResolver: { store.active.flatMap { readers[$0.id] } },
                                        wallClock: { wall.now })
    let catalog = try FixtureCatalog.locate()
    let entry = try catalog.entry(operation: ContractOperation.overview.rawValue, kind: .response, scenario: "typical")
    overview = try JSONDecoder().decode(OverviewSnapshotV2.self, from: catalog.data(for: entry))
  }

  deinit { try? FileManager.default.removeItem(at: directory) }

  func publisher(groupStore: GroupStore? = nil) -> SnapshotPublisher {
    SnapshotPublisher(monitoring: coordinator, store: store, groupStore: groupStore ?? self.groupStore,
                      reloader: coalescer)
  }

  func setWall(_ date: Date) { wall.set(date) }

  func settle(_ publisher: SnapshotPublisher) async {
    for _ in 0..<200 { await Task.yield() }
    await publisher.settled()
    for _ in 0..<50 { await Task.yield() }
  }

  func appSnapshot(_ server: SavedServer) async -> GlanceSnapshot? {
    await groupStore.readSnapshots(for: GlanceServerKey(server.id)).app
  }
}

@MainActor
@Suite("SnapshotPublisher", .timeLimit(.minutes(1)))
struct SnapshotPublisherTests {
  @Test("Every successful fetch writes, including identical values; writer is .app; a reload is requested")
  func writePerSuccess() async throws {
    let h = try await SnapshotHarness()
    let reader = try #require(h.readers[h.homeServer.id])
    reader.enqueue(.success(h.overview))
    reader.enqueue(.success(h.overview))
    let publisher = h.publisher()
    publisher.start()
    publisher.start()  // idempotent
    await h.coordinator.activeServerChanged()
    await h.settle(publisher)

    #expect(publisher.writeCount == 1)
    let first = try #require(await h.appSnapshot(h.homeServer))
    #expect(first.writer == .app)
    #expect(first.fetchedAt == SnapshotHarness.t1)
    #expect(first.lastAttemptAt == SnapshotHarness.t1)
    #expect(first.overview == h.overview)
    #expect(first.lastError == nil)
    #expect(h.reloader.calls == [.timelines(GlanceWidgetKind.home.rawValue),
                                 .timelines(GlanceWidgetKind.lock.rawValue),
                                 .controls(GlanceWidgetKind.firingControl.rawValue)])

    h.setWall(SnapshotHarness.t2)
    await h.coordinator.session?.overview.refresh()
    await h.settle(publisher)
    #expect(publisher.writeCount == 2)
    let second = try #require(await h.appSnapshot(h.homeServer))
    #expect(second.fetchedAt == SnapshotHarness.t2)
    #expect(second.overview == h.overview)
    #expect(publisher.lastError == nil)
  }

  @Test("A failed fetch writes nothing")
  func noWriteOnFailure() async throws {
    let h = try await SnapshotHarness()
    let reader = try #require(h.readers[h.homeServer.id])
    reader.enqueue(.success(h.overview))
    reader.enqueue(.failure(.timeout))
    let publisher = h.publisher()
    publisher.start()
    await h.coordinator.activeServerChanged()
    await h.settle(publisher)
    #expect(publisher.writeCount == 1)

    h.setWall(SnapshotHarness.t2)
    await h.coordinator.session?.overview.refresh()
    await h.settle(publisher)
    #expect(reader.overviewCalls == 2)
    #expect(h.coordinator.session?.overview.lastFailure == .timeout)
    #expect(publisher.writeCount == 1)
    #expect(await h.appSnapshot(h.homeServer)?.fetchedAt == SnapshotHarness.t1)
  }

  @Test("A failure on the first fetch writes nothing at all")
  func noWriteWithoutValue() async throws {
    let h = try await SnapshotHarness()
    try #require(h.readers[h.homeServer.id]).enqueue(.failure(.timeout))
    let publisher = h.publisher()
    publisher.start()
    await h.coordinator.activeServerChanged()
    await h.settle(publisher)
    #expect(publisher.writeCount == 0)
    #expect(await h.appSnapshot(h.homeServer) == nil)
    #expect(h.reloader.calls.isEmpty)
  }

  @Test("A session switch follows the new server")
  func sessionSwitch() async throws {
    let h = try await SnapshotHarness()
    try #require(h.readers[h.homeServer.id]).enqueue(.success(h.overview))
    try #require(h.readers[h.lab.id]).enqueue(.success(h.overview))
    let publisher = h.publisher()
    publisher.start()
    await h.coordinator.activeServerChanged()
    await h.settle(publisher)
    #expect(await h.appSnapshot(h.homeServer) != nil)
    #expect(await h.appSnapshot(h.lab) == nil)

    await h.store.switchTo(h.lab.id)
    #expect(h.store.active?.id == h.lab.id)
    h.setWall(SnapshotHarness.t2)
    await h.coordinator.activeServerChanged()
    await h.settle(publisher)
    #expect(publisher.writeCount == 2)
    #expect(await h.appSnapshot(h.lab)?.fetchedAt == SnapshotHarness.t2)
    #expect(await h.appSnapshot(h.homeServer)?.fetchedAt == SnapshotHarness.t1)
  }

  @Test("A server in pendingRemovals, or no longer saved, is never written")
  func noWriteForRemovedServer() async throws {
    let h = try await SnapshotHarness()
    let box = SampleBox()
    let publisher = SnapshotPublisher(source: { box.sample }, store: h.store, groupStore: h.groupStore,
                                      reloader: h.coalescer)
    publisher.start()

    let participant = HoldingParticipant()
    h.store.register(removalParticipant: participant)
    let removal = Task { await h.store.remove(h.lab.id) }
    for _ in 0..<10_000 where !participant.isHolding { await Task.yield() }
    try #require(participant.isHolding)
    #expect(h.store.pendingRemovals.contains(h.lab.id))

    box.sample = .init(server: h.lab.id, receivedAt: SnapshotHarness.t1, value: h.overview)
    await h.settle(publisher)
    #expect(publisher.writeCount == 0)
    #expect(await h.appSnapshot(h.lab) == nil)

    participant.release()
    await removal.value
    #expect(h.store.server(h.lab.id) == nil)
    box.sample = .init(server: h.lab.id, receivedAt: SnapshotHarness.t2, value: h.overview)
    await h.settle(publisher)
    #expect(publisher.writeCount == 0)
    #expect(await h.appSnapshot(h.lab) == nil)
    #expect(h.reloader.calls.isEmpty)

    // A saved server through the same seam is written, once per receivedAt.
    box.sample = .init(server: h.homeServer.id, receivedAt: SnapshotHarness.t1, value: h.overview)
    await h.settle(publisher)
    box.sample = .init(server: h.homeServer.id, receivedAt: SnapshotHarness.t1, value: h.overview)
    await h.settle(publisher)
    #expect(publisher.writeCount == 1)
  }

  @Test("A write failure sets lastError and requests no reload")
  func writeFailure() async throws {
    let h = try await SnapshotHarness()
    // The "container" is a regular file, so no directory can be created under it.
    let blocked = h.directory.appending(path: "not-a-directory")
    try Data("x".utf8).write(to: blocked)
    try #require(h.readers[h.homeServer.id]).enqueue(.success(h.overview))
    let publisher = h.publisher(groupStore: GroupStore(resolution: .entitlement(blocked)))
    publisher.start()
    await h.coordinator.activeServerChanged()
    await h.settle(publisher)
    #expect(publisher.lastError != nil)
    #expect(publisher.writeCount == 0)
    #expect(h.reloader.calls.isEmpty)
  }
}
