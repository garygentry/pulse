import ConnectionStore
import Foundation
import GlanceCore
import Notifications
import Observation
import OSLog
import PulseKit

/// Derives the non-secret `GroupMirror` from app state and writes it. The only writer of `mirror.json` and
/// `follows.json`.
///
/// Concurrency: `@MainActor`. Reads `ConnectionStore`, `DeviceIdentityProvider` and `WriteHintStore` on the main actor;
/// file I/O runs on `GroupStore`. Publishes run one after another, so each compares against the previous write.
@MainActor
public final class MirrorPublisher {
  /// The last mirror written successfully, or nil.
  public private(set) var lastPublished: GroupMirror?
  /// The last group write failure (mirror or follows); cleared by a successful mirror write.
  public private(set) var lastError: GroupFileError?

  /// Called on the main actor after every successful mirror write (install: Live Activity capability checks).
  var onPublished: (@MainActor () -> Void)?

  /// Trailing debounce for publishes triggered by observation.
  public static let debounce: Duration = .milliseconds(250)

  /// Successful mirror writes so far (tests).
  private(set) var writeCount = 0
  /// Successful follows writes so far (tests).
  private(set) var followsWriteCount = 0

  private let store: ConnectionStore
  private let identity: DeviceIdentityProvider
  private let hints: WriteHintStore
  private let groupStore: GroupStore?
  private let reloader: WidgetReloadCoalescer
  private let clock: any Clock<Duration>
  private let wallClock: @Sendable () -> Date
  private let debugTransport: GroupMirror.DebugTransport?

  private var started = false
  private var pending: Task<Void, Never>?
  private var publishTail: Task<Void, Never>?
  private var identityTask: Task<Void, Never>?
  private var writtenFollows: [MirroredFollow]?

  private static let log = Logger.pulse(.glance)

  /// `debugTransport` is honoured in DEBUG builds only; Release always mirrors nil.
  init(store: ConnectionStore, identity: DeviceIdentityProvider, hints: WriteHintStore, groupStore: GroupStore?,
       reloader: WidgetReloadCoalescer, clock: any Clock<Duration> = ContinuousClock(),
       wallClock: @escaping @Sendable () -> Date = { Date() }, debugTransport: GroupMirror.DebugTransport? = nil) {
    self.store = store
    self.identity = identity
    self.hints = hints
    self.groupStore = groupStore
    self.reloader = reloader
    self.clock = clock
    self.wallClock = wallClock
    #if DEBUG
    self.debugTransport = debugTransport
    #else
    self.debugTransport = nil
    #endif
  }

  isolated deinit {
    pending?.cancel()
    identityTask?.cancel()
  }

  /// Arms observation and the identity stream, then publishes once when the store is loaded (the launch rewrite).
  /// Idempotent.
  func start() {
    guard !started else { return }
    started = true
    // Seed from the file already in the container, so an unchanged launch writes nothing and a failed load cannot
    // wipe the servers the widgets already know.
    if lastPublished == nil, let groupStore {
      publishTail = Task { @MainActor [weak self] in
        let existing = await groupStore.readMirror()
        guard let self, self.lastPublished == nil else { return }
        self.lastPublished = existing
      }
    }
    observe()
    let changes = identity.changes()
    identityTask = Task { @MainActor [weak self] in
      for await change in changes {
        if case .statusChanged = change { continue }
        self?.setNeedsPublish()
      }
    }
    if store.isLoaded { setNeedsPublish() }
  }

  /// Schedules a publish after `debounce`. Calls inside the window coalesce into that one publish, which reads the
  /// state current when it runs.
  public func setNeedsPublish() {
    guard pending == nil else { return }
    let clock = self.clock
    pending = Task { @MainActor [weak self] in
      do { try await clock.sleep(for: MirrorPublisher.debounce) } catch { return }
      guard let self else { return }
      self.pending = nil
      await self.enqueuePublish().value
    }
  }

  /// Publishes now, cancelling any pending debounce. Used by removal and tests.
  public func publishNow() async {
    pending?.cancel()
    pending = nil
    await enqueuePublish().value
  }

  /// Waits for every queued publish (tests).
  func settled() async {
    await publishTail?.value
  }

  /// A debounced publish is scheduled and has not started (tests).
  var hasPendingPublish: Bool { pending != nil }

  /// Replaces the followed alerts and writes `follows.json` when changed. Follows on servers that are not saved are
  /// dropped.
  public func publishFollows(_ follows: [MirroredFollow]) async {
    guard let groupStore else { return }
    let saved: Set<GlanceServerKey> = if let lastPublished {
      Set(lastPublished.servers.map(\.id))
    } else {
      Set(store.servers.map { GlanceServerKey($0.id) })
    }
    let next = follows.filter { saved.contains($0.server) }.sorted { $0.startedAt < $1.startedAt }
    if next == writtenFollows { return }
    do {
      try await groupStore.writeFollows(FollowsMirror(formatVersion: FollowsMirror.formatVersion, follows: next))
    } catch {
      lastError = error
      Self.log.error("glance.group.write.failed file=\("follows", privacy: .public)")
      return
    }
    writtenFollows = next
    followsWriteCount += 1
  }

  /// The persisted follows, or `[]` when absent, undecodable or of an unknown format version.
  public func loadFollows() async -> [MirroredFollow] {
    await groupStore?.readFollows()?.follows ?? []
  }

  /// Pure derivation. Never reads a secret; the handshake's device hint is not copied (hints travel only in
  /// `writeHints`).
  static func derive(servers: [SavedServer], pendingRemovals: Set<ServerID>, activeID: ServerID?,
                     pushServerID: ServerID?, hints: [GlanceServerKey: DeviceWriteHint], now: Date,
                     debugTransport: GroupMirror.DebugTransport?) -> GroupMirror {
    let kept = servers.filter { !pendingRemovals.contains($0.id) }
    let ids = Set(kept.map(\.id))
    let mirrored = kept.map { server in
      MirroredServer(
        id: GlanceServerKey(server.id), nickname: server.nickname, baseURL: server.baseURL,
        handshake: server.lastHandshake.map {
          MirroredHandshake(outcome: $0.outcome.rawValue, contract: $0.contract, capabilities: $0.capabilities,
                            at: $0.at)
        })
    }
    let keys = Set(mirrored.map(\.id))
    var writeHints: [String: DeviceWriteHint] = [:]
    for (key, hint) in hints where keys.contains(key) { writeHints[key.description] = hint }
    return GroupMirror(
      formatVersion: GroupMirror.formatVersion,
      servers: mirrored,
      activeID: activeID.flatMap { ids.contains($0) ? GlanceServerKey($0) : nil },
      pushServerID: pushServerID.flatMap { ids.contains($0) ? GlanceServerKey($0) : nil },
      writeHints: writeHints,
      publishedAt: now,
      debugTransport: debugTransport)
  }

  /// True when `next` differs from `previous` in what widgets are configured against: the server list, a nickname,
  /// the active server or the push server.
  static func isStructural(from previous: GroupMirror?, to next: GroupMirror) -> Bool {
    guard let previous else { return true }
    return previous.servers.map(\.id) != next.servers.map(\.id)
      || previous.servers.map(\.nickname) != next.servers.map(\.nickname)
      || previous.activeID != next.activeID
      || previous.pushServerID != next.pushServerID
  }

  // MARK: Private

  private func observe() {
    withObservationTracking {
      _ = store.servers
      _ = store.active?.id
      _ = store.pendingRemovals
      _ = store.isLoaded
      _ = store.lastStoreError
      _ = identity.identity?.server
    } onChange: { [weak self] in
      Task { @MainActor in
        guard let self else { return }
        self.observe()
        self.setNeedsPublish()
      }
    }
  }

  private func enqueuePublish() -> Task<Void, Never> {
    let previous = publishTail
    let task = Task { @MainActor [weak self] in
      await previous?.value
      await self?.publish()
    }
    publishTail = task
    return task
  }

  private func publish() async {
    guard let groupStore, store.isLoaded else { return }
    // A failed load must not wipe a mirror that still lists servers.
    if store.servers.isEmpty, store.lastStoreError != nil, lastPublished?.servers.isEmpty == false { return }
    let next = Self.derive(servers: store.servers, pendingRemovals: store.pendingRemovals, activeID: store.active?.id,
                           pushServerID: identity.identity?.server, hints: hints.allHints(), now: wallClock(),
                           debugTransport: debugTransport)
    if var previous = lastPublished {
      previous.publishedAt = next.publishedAt
      if previous == next { return }
    }
    do {
      try await groupStore.writeMirror(next)
    } catch {
      lastError = error
      Self.log.error("glance.group.write.failed file=\("mirror", privacy: .public)")
      return
    }
    let structural = Self.isStructural(from: lastPublished, to: next)
    lastPublished = next
    lastError = nil
    writeCount += 1
    let active = next.activeID?.description ?? "none"
    let push = next.pushServerID?.description ?? "none"
    Self.log.info("glance.mirror.published servers=\(next.servers.count, privacy: .public) active=\(active, privacy: .public) push=\(push, privacy: .public) hints=\(next.writeHints.count, privacy: .public)")
    if structural {
      reloader.reloadAll()
    } else {
      reloader.request(.allKinds)
    }
    onPublished?()
    await groupStore.sweepOrphanCaches(keeping: Set(next.servers.map(\.id)))
  }
}
