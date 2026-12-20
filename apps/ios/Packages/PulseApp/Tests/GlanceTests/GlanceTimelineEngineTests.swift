import Foundation
import GlanceCore
import PulseKit
import Synchronization
import Testing
import WidgetKit
@testable import GlanceWidgetsUI

/// Fakes and builders shared by the widget engine suites.
enum EngineFixtures {
  static let key = GlanceServerKey(UUID(uuidString: "00000000-0000-4000-8000-000000000001")!)
  static let other = GlanceServerKey(UUID(uuidString: "00000000-0000-4000-8000-000000000002")!)
  static let now = Date(timeIntervalSince1970: 1_767_225_600)

  static func overview(_ version: String = "1.0.0") -> OverviewSnapshotV2 {
    let availability = DataAvailability(lastGoodAt: nil, message: nil, source: .known(.renderedEstate),
                                        state: OpenEnum(rawValue: "current"))
    let source = SourceHealthCompat(error: nil, lastSuccess: "2026-01-01T00:00:00Z", ok: true)
    return OverviewSnapshotV2(
      alertCounts: AlertCounts(firing: 0, inhibited: 0, silenced: 0), alerts: [], appVersion: version,
      coverage: AvailabilitySection(availability: availability, value: nil),
      engine: AvailabilitySection(availability: availability, value: nil),
      estate: OverviewEstate(name: "Example", timezone: "UTC", tzFallback: false),
      generatedAt: "2026-01-01T00:00:00Z", hosts: [], recentChecks: [], signals: [],
      sources: OverviewSources(alerts: source, checks: source, metrics: source))
  }

  static func server(_ id: GlanceServerKey = key, outcome: String = "compatible") -> MirroredServer {
    let handshake = MirroredHandshake(outcome: outcome, contract: ContractVersion(major: 1, minor: 2),
                                      capabilities: ["push"], at: now)
    return MirroredServer(id: id, nickname: "Example \(id.description.suffix(1))",
                          baseURL: URL(string: "https://pulse.example.com/")!, handshake: handshake)
  }

  static func mirror(_ servers: [MirroredServer] = [server()], active: GlanceServerKey? = key) -> GroupMirror {
    GroupMirror(servers: servers, activeID: active, pushServerID: nil, writeHints: [:], publishedAt: now,
                debugTransport: nil)
  }

  static func snap(fetched: TimeInterval?, attempt: TimeInterval, version: String? = "1.0.0",
                   error: GlanceFetchError? = nil, writer: GlanceSnapshot.Writer,
                   server: GlanceServerKey = key) -> GlanceSnapshot {
    GlanceSnapshot(server: server, fetchedAt: fetched.map { now.addingTimeInterval($0) },
                   lastAttemptAt: now.addingTimeInterval(attempt), overview: version.map { overview($0) },
                   lastError: error, writer: writer)
  }

  /// A temporary container. Remove `dir` when done.
  static func container() -> (GlanceGroupFiles, URL) {
    let dir = FileManager.default.temporaryDirectory
      .appending(path: "GlanceTimelineEngineTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    return (GlanceGroupFiles(root: dir), dir)
  }

  static func write(_ mirror: GroupMirror, in dir: URL) throws {
    try GroupFiles.write(GroupFiles.encode(mirror), to: dir.appending(path: GroupPaths.mirror))
  }

  static func write(_ snapshot: GlanceSnapshot, in dir: URL) throws {
    try GroupFiles.write(GroupFiles.encode(snapshot),
                         to: dir.appending(path: GroupPaths.cache(snapshot.writer, server: snapshot.server)))
  }

  static func engine(_ files: GlanceGroupFiles?, fetcher: SpyFetcher, recorder: SpyRecorder = SpyRecorder(),
                     gate: WidgetFetchGate = WidgetFetchGate(), kind: GlanceWidgetKind = .home,
                     timeout: Duration = GlanceTiming.widgetFetchTimeout) -> GlanceTimelineEngine {
    GlanceTimelineEngine(kind: kind, files: files, fetcher: fetcher, gate: gate, recorder: recorder,
                         fetchTimeout: timeout)
  }
}

/// A fetcher that counts calls and answers as scripted.
final class SpyFetcher: WidgetFetching, Sendable {
  enum Behaviour: Sendable {
    case answer(Result<OverviewSnapshotV2, GlanceFetchError>)
    case delayed(Duration, Result<OverviewSnapshotV2, GlanceFetchError>)
    /// Never returns until cancelled.
    case hang
  }

  private let behaviour: Behaviour
  private let count = Mutex(0)

  init(_ behaviour: Behaviour = .answer(.success(EngineFixtures.overview("2.0.0")))) {
    self.behaviour = behaviour
  }

  var calls: Int { count.withLock { $0 } }

  func overview(for server: MirroredServer, mirror: GroupMirror) async -> Result<OverviewSnapshotV2, GlanceFetchError> {
    count.withLock { $0 += 1 }
    switch behaviour {
    case .answer(let result):
      return result
    case .delayed(let delay, let result):
      try? await Task.sleep(for: delay)
      return result
    case .hang:
      while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
      return .failure(.timeout)
    }
  }
}

/// A recorder that keeps every call.
final class SpyRecorder: WidgetRefreshRecording, Sendable {
  private let calls = Mutex<[(GlanceWidgetKind, WidgetRefreshRecord.Entry)]>([])

  var records: [(kind: GlanceWidgetKind, entry: WidgetRefreshRecord.Entry)] {
    calls.withLock { $0.map { (kind: $0.0, entry: $0.1) } }
  }

  func record(kind: GlanceWidgetKind, entry: WidgetRefreshRecord.Entry) async {
    calls.withLock { $0.append((kind, entry)) }
  }
}

@Suite struct GlanceTimelineEngineTests {
  typealias F = EngineFixtures

  // MARK: Terminal states

  @Test func noServersIsNotSetUpWithoutFetch() async throws {
    let (files, dir) = F.container()
    defer { try? FileManager.default.removeItem(at: dir) }
    try F.write(F.mirror([], active: nil), in: dir)
    let fetcher = SpyFetcher()
    let recorder = SpyRecorder()
    let timeline = await F.engine(files, fetcher: fetcher, recorder: recorder).timeline(selection: .active, now: F.now)
    #expect(timeline.entries.map(\.state) == [.notSetUp])
    #expect(timeline.entries.first?.server == nil)
    #expect(fetcher.calls == 0)
    #expect(recorder.records.first?.entry.lastState == .notSetUp)
    #expect(recorder.records.first?.entry.server == nil)
  }

  @Test func missingContainerOrMirrorIsNotSetUp() async {
    let fetcher = SpyFetcher()
    let unavailable = await F.engine(nil, fetcher: fetcher).timeline(selection: .active, now: F.now)
    #expect(unavailable.entries.map(\.state) == [.notSetUp])
    let (files, dir) = F.container()
    defer { try? FileManager.default.removeItem(at: dir) }
    let missing = await F.engine(files, fetcher: fetcher).timeline(selection: .active, now: F.now)
    #expect(missing.entries.map(\.state) == [.notSetUp])
    #expect(fetcher.calls == 0)
  }

  @Test func pinnedMissingIsServerRemovedWithoutFetch() async throws {
    let (files, dir) = F.container()
    defer { try? FileManager.default.removeItem(at: dir) }
    try F.write(F.mirror(), in: dir)
    let fetcher = SpyFetcher()
    let recorder = SpyRecorder()
    let timeline = await F.engine(files, fetcher: fetcher, recorder: recorder)
      .timeline(selection: .pinned(F.other), now: F.now)
    #expect(timeline.entries.map(\.state) == [.serverRemoved])
    #expect(timeline.entries.first?.server == nil)
    #expect(fetcher.calls == 0)
    #expect(recorder.records.first?.entry.server == F.other)
    #expect(recorder.records.first?.entry.selection == .pinned(F.other))
  }

  @Test func invalidEntityIsServerRemovedWithoutFetch() async throws {
    let (files, dir) = F.container()
    defer { try? FileManager.default.removeItem(at: dir) }
    try F.write(F.mirror(), in: dir)
    let fetcher = SpyFetcher()
    let recorder = SpyRecorder()
    let engine = F.engine(files, fetcher: fetcher, recorder: recorder)
    let timeline = await engine.timeline(selection: nil, now: F.now)
    #expect(timeline.entries.map(\.state) == [.serverRemoved])
    #expect(await engine.snapshot(selection: nil, now: F.now).state == .serverRemoved)
    #expect(fetcher.calls == 0)
    #expect(recorder.records.map(\.entry.selection) == [.active])
    #expect(recorder.records.first?.entry.lastState == .serverRemoved)
  }

  // MARK: Throttle

  @Test(arguments: [(59.0, 0), (60.0, 1), (600.0, 1)])
  func throttleCountsFailures(ago: TimeInterval, expected: Int) async throws {
    let (files, dir) = F.container()
    defer { try? FileManager.default.removeItem(at: dir) }
    try F.write(F.mirror(), in: dir)
    try F.write(F.snap(fetched: -600, attempt: -ago, error: .unreachable, writer: .widget), in: dir)
    let fetcher = SpyFetcher()
    _ = await F.engine(files, fetcher: fetcher).timeline(selection: .active, now: F.now)
    #expect(fetcher.calls == expected)
  }

  @Test func incompatibleHandshakeIsNeverFetched() async throws {
    let (files, dir) = F.container()
    defer { try? FileManager.default.removeItem(at: dir) }
    try F.write(F.mirror([F.server(outcome: "serverTooOld")]), in: dir)
    try F.write(F.snap(fetched: -600, attempt: -600, writer: .app), in: dir)
    let fetcher = SpyFetcher()
    let timeline = await F.engine(files, fetcher: fetcher).timeline(selection: .active, now: F.now)
    #expect(fetcher.calls == 0)
    #expect(timeline.entries.first?.state == .incompatible)
  }

  // MARK: Writes

  @Test func successWritesAFreshWidgetSnapshot() async throws {
    let (files, dir) = F.container()
    defer { try? FileManager.default.removeItem(at: dir) }
    try F.write(F.mirror(), in: dir)
    let fetcher = SpyFetcher()
    let timeline = await F.engine(files, fetcher: fetcher).timeline(selection: .active, now: F.now)
    let written = try #require(files.readSnapshots(for: F.key).widget)
    #expect(written.fetchedAt == F.now)
    #expect(written.lastAttemptAt == F.now)
    #expect(written.lastError == nil)
    #expect(written.writer == .widget)
    #expect(written.overview?.appVersion == "2.0.0")
    #expect(files.readSnapshots(for: F.key).app == nil)
    guard case .current(let shown) = timeline.entries.first?.state else {
      Issue.record("expected current, got \(String(describing: timeline.entries.first?.state))")
      return
    }
    #expect(shown.overview?.appVersion == "2.0.0")
  }

  @Test func failureKeepsTheNewerValuesAndSetsTheError() async throws {
    let (files, dir) = F.container()
    defer { try? FileManager.default.removeItem(at: dir) }
    try F.write(F.mirror(), in: dir)
    try F.write(F.snap(fetched: -300, attempt: -300, version: "app", writer: .app), in: dir)
    try F.write(F.snap(fetched: -900, attempt: -120, version: "widget", writer: .widget), in: dir)
    let fetcher = SpyFetcher(.answer(.failure(.unreachable)))
    let timeline = await F.engine(files, fetcher: fetcher).timeline(selection: .active, now: F.now)
    #expect(fetcher.calls == 1)
    let written = try #require(files.readSnapshots(for: F.key).widget)
    #expect(written.overview?.appVersion == "app")
    #expect(written.fetchedAt == F.now.addingTimeInterval(-300))
    #expect(written.lastAttemptAt == F.now)
    #expect(written.lastError == .unreachable)
    guard case .unreachable(let last) = timeline.entries.first?.state else {
      Issue.record("expected unreachable")
      return
    }
    #expect(last?.overview?.appVersion == "app")
  }

  @Test func failureWithNoPriorSnapshotHasNoValues() async throws {
    let (files, dir) = F.container()
    defer { try? FileManager.default.removeItem(at: dir) }
    try F.write(F.mirror(), in: dir)
    let fetcher = SpyFetcher(.answer(.failure(.timeout)))
    let timeline = await F.engine(files, fetcher: fetcher).timeline(selection: .active, now: F.now)
    let written = try #require(files.readSnapshots(for: F.key).widget)
    #expect(written.fetchedAt == nil)
    #expect(written.overview == nil)
    #expect(written.lastError == .timeout)
    #expect(timeline.entries.count == 1)
  }

  @Test func fetchTimeoutIsAFailure() async throws {
    let (files, dir) = F.container()
    defer { try? FileManager.default.removeItem(at: dir) }
    try F.write(F.mirror(), in: dir)
    let fetcher = SpyFetcher(.hang)
    _ = await F.engine(files, fetcher: fetcher, timeout: .milliseconds(50)).timeline(selection: .active, now: F.now)
    #expect(files.readSnapshots(for: F.key).widget?.lastError == .timeout)
  }

  @Test func cacheWriteFailureStillRenders() async throws {
    let (_, dir) = F.container()
    defer { try? FileManager.default.removeItem(at: dir) }
    try F.write(F.mirror(), in: dir)
    // A regular file where the widget cache directory goes makes the write fail.
    let blocker = dir.appending(path: GroupPaths.cacheDirectory(.widget))
    try FileManager.default.createDirectory(at: blocker.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("x".utf8).write(to: blocker)
    let files = GlanceGroupFiles(root: dir)
    let timeline = await F.engine(files, fetcher: SpyFetcher()).timeline(selection: .active, now: F.now)
    guard case .current = timeline.entries.first?.state else {
      Issue.record("expected current after a failed write")
      return
    }
  }

  // MARK: Entries and policy

  @Test func twoEntriesAndFifteenMinutePolicy() async throws {
    let (files, dir) = F.container()
    defer { try? FileManager.default.removeItem(at: dir) }
    try F.write(F.mirror(), in: dir)
    try F.write(F.snap(fetched: -600, attempt: -30, writer: .app), in: dir)
    let fetcher = SpyFetcher()
    let timeline = await F.engine(files, fetcher: fetcher).timeline(selection: .active, now: F.now)
    #expect(fetcher.calls == 0)
    let fetchedAt = F.now.addingTimeInterval(-600)
    #expect(timeline.entries.map(\.date) == [F.now, fetchedAt.addingTimeInterval(1800)])
    guard case .current = timeline.entries[0].state, case .stale = timeline.entries[1].state else {
      Issue.record("expected current then stale")
      return
    }
    #expect(timeline.policy == .after(F.now.addingTimeInterval(900)))
    #expect(timeline.entries.allSatisfy { $0.server == F.key && $0.nickname == F.server().nickname })
  }

  @Test func alreadyStaleHasOneEntry() async throws {
    let (files, dir) = F.container()
    defer { try? FileManager.default.removeItem(at: dir) }
    try F.write(F.mirror(), in: dir)
    try F.write(F.snap(fetched: -3600, attempt: -30, writer: .app), in: dir)
    let timeline = await F.engine(files, fetcher: SpyFetcher()).timeline(selection: .active, now: F.now)
    #expect(timeline.entries.count == 1)
  }

  @Test(arguments: [(-1.0, false), (0.0, true), (1.0, true)])
  func staleBoundary(offset: TimeInterval, stale: Bool) async throws {
    let (files, dir) = F.container()
    defer { try? FileManager.default.removeItem(at: dir) }
    try F.write(F.mirror(), in: dir)
    // Age = 1800 s + offset.
    try F.write(F.snap(fetched: -1800 - offset, attempt: -10, writer: .app), in: dir)
    let entry = await F.engine(files, fetcher: SpyFetcher()).snapshot(selection: .active, now: F.now)
    switch entry.state {
    case .stale: #expect(stale)
    case .current: #expect(!stale)
    default: Issue.record("unexpected \(entry.state)")
    }
  }

  @Test func secondEntryFlipsToStaleAtItsDate() async throws {
    let (files, dir) = F.container()
    defer { try? FileManager.default.removeItem(at: dir) }
    try F.write(F.mirror(), in: dir)
    try F.write(F.snap(fetched: -1799, attempt: -10, writer: .app), in: dir)
    let timeline = await F.engine(files, fetcher: SpyFetcher()).timeline(selection: .active, now: F.now)
    #expect(timeline.entries.map(\.date) == [F.now, F.now.addingTimeInterval(1)])
    guard case .stale = timeline.entries[1].state else {
      Issue.record("entry 2 should be stale")
      return
    }
  }

  @Test func pinnedElsewhereIsReported() async throws {
    let (files, dir) = F.container()
    defer { try? FileManager.default.removeItem(at: dir) }
    try F.write(F.mirror([F.server(), F.server(F.other)], active: F.key), in: dir)
    let entry = await F.engine(files, fetcher: SpyFetcher()).snapshot(selection: .pinned(F.other), now: F.now)
    #expect(entry.isPinnedElsewhere)
    #expect(entry.server == F.other)
  }

  // MARK: Record

  @Test func timelineRecordsOnce() async throws {
    let (files, dir) = F.container()
    defer { try? FileManager.default.removeItem(at: dir) }
    try F.write(F.mirror([F.server(), F.server(F.other)], active: F.key), in: dir)
    let recorder = SpyRecorder()
    let engine = F.engine(files, fetcher: SpyFetcher(), recorder: recorder, kind: .lock)
    _ = await engine.timeline(selection: .pinned(F.other), now: F.now)
    let records = recorder.records
    #expect(records.count == 1)
    let record = try #require(records.first)
    #expect(record.kind == .lock)
    #expect(record.entry.selection == .pinned(F.other))
    #expect(record.entry.server == F.other)
    #expect(record.entry.lastRefreshAt == F.now)
    #expect(record.entry.lastState == .current)
    #expect(record.entry.dataFetchedAt == F.now)
  }

  @Test func timelineRecordsOnceInEveryState() async throws {
    let (files, dir) = F.container()
    defer { try? FileManager.default.removeItem(at: dir) }
    try F.write(F.mirror(), in: dir)
    let recorder = SpyRecorder()
    let failing = F.engine(files, fetcher: SpyFetcher(.answer(.failure(.server))), recorder: recorder)
    _ = await failing.timeline(selection: .active, now: F.now)
    _ = await failing.timeline(selection: .pinned(F.other), now: F.now)
    _ = await failing.timeline(selection: nil, now: F.now)
    _ = await F.engine(nil, fetcher: SpyFetcher(), recorder: recorder).timeline(selection: .active, now: F.now)
    #expect(recorder.records.map(\.entry.lastState) == [.unreachable, .serverRemoved, .serverRemoved, .notSetUp])
    #expect(recorder.records[0].entry.dataFetchedAt == nil)
  }

  @Test func snapshotNeverRecords() async throws {
    let (files, dir) = F.container()
    defer { try? FileManager.default.removeItem(at: dir) }
    try F.write(F.mirror(), in: dir)
    let fetcher = SpyFetcher()
    let recorder = SpyRecorder()
    let engine = F.engine(files, fetcher: fetcher, recorder: recorder)
    for selection in [WidgetServerSelection.active, .pinned(F.other), nil] {
      _ = await engine.snapshot(selection: selection, now: F.now)
    }
    #expect(recorder.records.isEmpty)
    #expect(fetcher.calls == 0)
    #expect(files.readSnapshots(for: F.key).widget == nil)
    #expect(files.readRefreshRecord(kind: GlanceWidgetKind.home.rawValue) == nil)
  }

  @Test func snapshotDecidesFromTheMergedCache() async throws {
    let (files, dir) = F.container()
    defer { try? FileManager.default.removeItem(at: dir) }
    try F.write(F.mirror(), in: dir)
    #expect(await F.engine(files, fetcher: SpyFetcher()).snapshot(selection: .active, now: F.now).state == .loading)
    try F.write(F.snap(fetched: -60, attempt: -60, version: "app", writer: .app), in: dir)
    try F.write(F.snap(fetched: -30, attempt: -30, version: "widget", writer: .widget), in: dir)
    let entry = await F.engine(files, fetcher: SpyFetcher()).snapshot(selection: .active, now: F.now)
    guard case .current(let shown) = entry.state else {
      Issue.record("expected current")
      return
    }
    #expect(shown.overview?.appVersion == "widget")
  }

  @Test func placeholderIsLoadingWithNoServer() {
    let entry = GlanceEntry.placeholder(at: F.now)
    #expect(entry.state == .loading)
    #expect(entry.server == nil)
    #expect(entry.nickname == nil)
    #expect(!entry.isPinnedElsewhere)
  }
}
