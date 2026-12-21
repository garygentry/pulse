import AppShell
@testable import ConnectionStore
import Foundation
import GlanceCore
import Monitoring
import Notifications
import Onboarding
import PulseKit
import PulseTestSupport
import Testing
@testable import Glance

/// Real Glance dependencies over an in-memory store (Home active, Lab), a notifications module installed with a stub
/// platform, a temporary app-group container and a recording reloader. The store is not started until
/// `startStore()`.
@MainActor
final class GlanceHarness {
  nonisolated static let credential = String(repeating: "A", count: 43)

  let secure: InMemorySecureStore
  let store: ConnectionStore
  let router: Router
  let monitoring: MonitoringCoordinator
  let notices = NoticeCenter()
  let notifications: NotificationsCoordinator
  let reloader = RecordingReloader()
  /// Stands in for ActivityKit, so installs never touch real Live Activities.
  let activities = FakeActivityProvider()
  let container: URL
  let groupStore: GroupStore
  let suiteName = "glance.\(UUID().uuidString)"

  /// - Parameters:
  ///   - storeClock: drives the store's timers and the removal deadline.
  ///   - prepare: runs against the seeded secure store (with the saved ids) before the store is built.
  init(storeClock: any Clock<Duration> = ContinuousClock(),
       prepare: (InMemorySecureStore, _ home: ServerID, _ lab: ServerID) -> Void = { _, _, _ in }) throws {
    let secure = InMemorySecureStore.seeded(servers: [
      (baseURL: URL(string: "https://127.0.0.1:9")!, nickname: "Home"),
      (baseURL: URL(string: "https://127.0.0.1:19")!, nickname: "Lab"),
    ])
    let bytes = try #require(secure.snapshot()[ServerListRecord.account])
    let record = try JSONDecoder().decode(ServerListRecord.self, from: bytes)
    prepare(secure, record.servers[0].id, record.servers[1].id)
    self.secure = secure
    store = ConnectionStore(dependencies: .inMemory(store: secure, clock: storeClock, transport: .httpsOnly))
    router = Router(store: store, routes: RouteRegistry())
    monitoring = MonitoringCoordinator(store: store)
    let store = self.store
    notifications = NotificationsModule.install(
      store: store,
      onboarding: OnboardingCoordinator(store: store,
                                        pipeline: AddServerPipeline(store: store, probe: PulseServerProbe(store: store)),
                                        broker: LinkParameterBroker(), makeScanner: { StubCodeScanner(payloads: []) }),
      router: router, monitoring: monitoring, notices: notices, otherModalPresented: { false },
      platform: StubPlatform.make(suiteName: suiteName))
    container = FileManager.default.temporaryDirectory
      .appending(path: "glance-\(UUID().uuidString)", directoryHint: .isDirectory)
    groupStore = GroupStore(resolution: .entitlement(container))
  }

  deinit {
    try? FileManager.default.removeItem(at: container)
    UserDefaults().removePersistentDomain(forName: suiteName)
  }

  var homeServer: ServerID { store.servers.first { $0.nickname == "Home" }!.id }
  var lab: ServerID { store.servers.first { $0.nickname == "Lab" }!.id }

  func dependencies() -> GlanceDependencies {
    GlanceDependencies(store: store, router: router, monitoring: monitoring, notifications: notifications,
                       notices: notices, bundle: Bundle(for: BundleToken.self), reloader: reloader)
  }

  /// Installs with the temporary container.
  func install() -> GlanceCoordinator {
    GlanceModule.install(dependencies(), groupStore: groupStore, activities: activities)
  }

  /// Starts the store and waits for Home's launch handshake (it fails, nothing listens) to be recorded, so it
  /// cannot land mid-test.
  func startStore() async {
    await store.start()
    let homeID = homeServer
    for _ in 0..<500 where store.server(homeID)?.lastHandshake == nil {
      try? await Task.sleep(for: .milliseconds(10))
    }
  }

  func settle() async {
    for _ in 0..<200 { await Task.yield() }
  }

  /// Polls `condition` every 10 ms for up to `seconds`.
  func eventually(_ seconds: Double = 3, _ condition: () -> Bool) async -> Bool {
    for _ in 0..<Int(seconds * 100) {
      if condition() { return true }
      try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
  }

  /// Every regular file under the container, relative to it.
  func files() -> [String] {
    guard let walker = FileManager.default.enumerator(at: container, includingPropertiesForKeys: [.isRegularFileKey])
    else { return [] }
    let base = container.resolvingSymlinksInPath().path
    return walker.compactMap { item -> String? in
      guard let url = item as? URL,
            (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { return nil }
      return String(url.resolvingSymlinksInPath().path.dropFirst(base.count)).trimmingCharacters(in: ["/"])
    }
  }

  func exists(_ relative: String) -> Bool {
    FileManager.default.fileExists(atPath: container.appending(path: relative).path)
  }

  func fileMirror() -> GroupMirror? {
    guard let data = try? Data(contentsOf: container.appending(path: GroupPaths.mirror)),
          case .value(let mirror) = GroupFiles.decode(GroupMirror.self, from: data) else { return nil }
    return mirror
  }

  /// Writes both caches for `server` (an app snapshot through the store, a widget snapshot directly).
  func writeCaches(for server: ServerID) async throws {
    let key = GlanceServerKey(server)
    try await groupStore.writeAppSnapshot(GlanceSnapshot(server: key, fetchedAt: nil, lastAttemptAt: Date(),
                                                         overview: nil, lastError: nil, writer: .app))
    try writeWidgetCache(for: server)
  }

  func writeWidgetCache(for server: ServerID) throws {
    let key = GlanceServerKey(server)
    let data = try GroupFiles.encode(GlanceSnapshot(server: key, fetchedAt: nil, lastAttemptAt: Date(), overview: nil,
                                                    lastError: nil, writer: .widget))
    try GroupFiles.write(data, to: container.appending(path: GroupPaths.cache(.widget, server: key)))
  }
}

/// Locates the test bundle, whose Info.plist has no app-group key.
final class BundleToken {}
