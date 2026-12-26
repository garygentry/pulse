import ActivityKit
import ConnectionStore
import Foundation
import GlanceCore
import GlanceWidgetsUI
import Notifications
import Observation
import OSLog
import PulseKit

// MARK: - Notice seam

/// The Live Activity's success and failure feedback: the same notices as notification actions. `GlanceNotices`
/// conforms. Copy, the `pulseGlance` userInfo and the notice tap router belong to the notices.
@MainActor public protocol LiveActivityNoticePosting: AnyObject {
  /// `.applied`: a passive "Acknowledged by you" notice. Every other outcome except `.alreadyInFlight`: a failure notice
  /// naming the alert, the action and the reason, with `retryKey`, tapping to alert detail.
  func postLiveActivityOutcome(_ outcome: WriteOutcome, server: ServerID, fingerprint: String, alertName: String,
                               retryKey: IdempotencyKey) async
  /// Start-up did not finish in time, so the acknowledge was not sent: a failure notice with `retryKey`, tapping to
  /// alert detail. `alertName` is nil when no activity names the alert.
  func postLiveActivityNotReady(server: ServerID, fingerprint: String, alertName: String?,
                                retryKey: IdempotencyKey) async
  /// A follow failure that happened while detail was not on screen (token rotation, reconciliation): a passive notice.
  func postFollowProblem(_ failure: FollowFailure, server: ServerID, fingerprint: String, alertName: String) async
}

// MARK: - FollowFailure

/// Why following failed. Each case has copy in `GlanceStrings.followFailure(_:server:)`. Never carries server message
/// text or tokens.
public enum FollowFailure: Sendable, Equatable, Hashable {
  /// `ActivityAuthorizationError.denied/.unentitled/.unsupported/.unsupportedTarget`.
  case activitiesDisabled
  /// `.globalMaximumExceeded/.targetMaximumExceeded`: the system's own limit.
  case systemLimit
  /// `.visibility`: requested while not in the foreground.
  case notForeground
  /// Any other ActivityKit error.
  case systemError
  /// No push token in time, or a token failing the hex/length check.
  case noToken
  /// No credential, or the server is no longer the push server.
  case notPushServer
  /// `FollowRefusal.limitReached` and no candidate could be offered.
  case followLimit
  /// `FollowRefusal.alertNotFound` (404 `alert-not-found`): the alert is no longer active.
  case alertGone
  /// `FollowRefusal.unauthorized` (401 envelope): this iPhone is no longer paired with the server.
  case unpaired
  /// `FollowRefusal.unavailable` (405/503), or the capability vanished.
  case unavailable
  /// `FollowRefusal.transport` from `.unreachable` or `.certificateUntrusted` (TLS).
  case unreachable
  /// `FollowRefusal.transport` from `.timeout` or `.cancelled`.
  case timedOut
  /// `FollowRefusal.rejected`: any other server error, decoding failure or non-Pulse response.
  case server

  /// Classifies a thrown follow error through `FollowRefusal(error)`, which reads `reason` first, then `code`; never
  /// the status alone and never the message. A 409 or 404 without its reason is never `.followLimit` or `.alertGone`.
  public init(_ error: PulseError) {
    switch FollowRefusal(error) {
    case .limitReached: self = .followLimit
    case .alertNotFound: self = .alertGone
    case .unauthorized: self = .unpaired
    case .unavailable: self = .unavailable
    case .rejected: self = .server
    case .transport: self = Self.transport(error)
    }
  }

  /// Splits a transport error by the underlying `PulseError`.
  private static func transport(_ error: PulseError) -> FollowFailure {
    switch error {
    case .unreachable, .certificateUntrusted: .unreachable
    case .timeout, .cancelled: .timedOut
    case .nonPulse, .notReady, .server, .bundle, .decoding, .incompatible: .server
    }
  }

  /// Classifies an ActivityKit request error; anything that is not an `ActivityAuthorizationError` → `.systemError`.
  public init(activityError: any Error) {
    guard let error = activityError as? ActivityAuthorizationError else {
      self = .systemError
      return
    }
    switch error {
    case .denied, .unentitled, .unsupported, .unsupportedTarget: self = .activitiesDisabled
    case .globalMaximumExceeded, .targetMaximumExceeded: self = .systemLimit
    case .visibility: self = .notForeground
    case .attributesTooLarge, .persistenceFailure, .missingProcessIdentifier, .malformedActivityIdentifier,
         .reconnectNotPermitted:
      self = .systemError
    @unknown default: self = .systemError
    }
  }
}

// MARK: - Availability and view state

/// Whether Follow is offered for one alert in detail. Pure.
public enum FollowAvailability: Sendable, Equatable {
  /// Offer "Follow".
  case available
  /// Already followed: offer "Unfollow".
  case following
  /// A follow flow for this alert is running: show progress, disabled.
  case inProgress
  /// Hidden: not the push server, or push is off.
  case notPushServer
  /// Hidden: the server does not advertise `live-activity`.
  case unsupported
  /// Shown disabled with "Live Activities are off in Settings".
  case activitiesDisabled
  /// Hidden: the alert is not active.
  case alertNotActive

  /// Rows evaluated top-down; first match wins: following, in progress, not the push server, no `live-activity`
  /// capability, activities disabled, alert not active, else available. The 3-follow limit does not hide Follow: a
  /// 4th tap opens the picker.
  public static func decide(server: ServerID, pushServer: ServerID?, capabilities: [ServerCapability],
                            activitiesEnabled: Bool, isFollowing: Bool, inProgress: Bool,
                            alertActive: Bool) -> FollowAvailability {
    if isFollowing { return .following }
    if inProgress { return .inProgress }
    guard let pushServer, pushServer == server else { return .notPushServer }
    guard capabilities.contains(KnownCapability.liveActivity) else { return .unsupported }
    guard activitiesEnabled else { return .activitiesDisabled }
    guard alertActive else { return .alertNotActive }
    return .available
  }
}

/// One followed alert as the app tracks it (detail, picker, diagnostics). Holds no push token.
public struct FollowEntry: Sendable, Equatable, Identifiable {
  /// The fingerprint.
  public var id: String { fingerprint }
  /// The push server the follow is registered on.
  public var server: ServerID
  /// The followed alert's fingerprint.
  public var fingerprint: String
  /// ActivityKit's activity id.
  public var activityID: String
  /// When the activity started on the phone (the `startedAt` sent to the server).
  public var startedAt: Date
  /// Last time the app saw a content update (push or local); nil if none since start.
  public var lastUpdateAt: Date?
  /// The latest content.
  public var state: AlertActivityState
  /// The latest content's stale date has passed.
  public var isStale: Bool

  /// An entry.
  public init(server: ServerID, fingerprint: String, activityID: String, startedAt: Date, lastUpdateAt: Date?,
              state: AlertActivityState, isStale: Bool) {
    self.server = server
    self.fingerprint = fingerprint
    self.activityID = activityID
    self.startedAt = startedAt
    self.lastUpdateAt = lastUpdateAt
    self.state = state
    self.isStale = isStale
  }
}

extension FollowEntry {
  /// The follow as the shared mirror records it: no token, no content.
  public var mirrored: MirroredFollow {
    MirroredFollow(server: GlanceServerKey(server), fingerprint: fingerprint, activityID: activityID,
                   startedAt: startedAt, lastUpdateAt: lastUpdateAt)
  }
}

/// The "Stop following which?" prompt. Present while `LiveActivityController.limitPrompt != nil`.
public struct FollowLimitPrompt: Sendable, Equatable, Identifiable {
  public let id: UUID
  /// The alert the operator is trying to follow.
  public let pendingFingerprint: String
  /// Its name, for the prompt.
  public let pendingName: String
  /// The current follows on this server, oldest first; at most `LiveActivityLimits.maxFollowsPerDevice`.
  public let candidates: [FollowEntry]

  /// A prompt.
  public init(id: UUID = UUID(), pendingFingerprint: String, pendingName: String, candidates: [FollowEntry]) {
    self.id = id
    self.pendingFingerprint = pendingFingerprint
    self.pendingName = pendingName
    self.candidates = candidates
  }
}

/// The operator's answer to the prompt.
public enum FollowLimitChoice: Sendable, Equatable {
  /// Stop following this fingerprint, then retry the pending follow.
  case replace(fingerprint: String)
  /// Abandon the pending follow.
  case cancel
}

/// Result of a follow request, for the detail button.
public enum FollowStartResult: Sendable, Equatable {
  case following
  /// The picker is shown; the flow continues in `resolveLimitPrompt(_:)`.
  case needsChoice
  /// Ignored: a flow for this alert (or a pending prompt) is already running.
  case busy
  case failed(FollowFailure)
}

// MARK: - Seams

/// The two follow calls. `PulseClient` conforms.
public protocol FollowTransport: Sendable {
  func follow(fingerprint: String, activityToken: String, startedAt: Date,
              credential: DeviceCredential) async throws(PulseError) -> FollowResult
  func unfollow(fingerprint: String, credential: DeviceCredential) async throws(PulseError)
}

extension PulseClient: FollowTransport {}

/// The acknowledge write. `WriteCoordinator` conforms.
@MainActor public protocol AcknowledgeWriting: AnyObject {
  /// A deadline `budget` from now on the coordinator's clock.
  func deadline(after budget: Duration) -> WriteDeadline
  /// Performs one write; never throws.
  func perform(_ write: AlertWrite, on target: AlertWriteTarget, key: IdempotencyKey,
               deadline: WriteDeadline, origin: WriteOrigin) async -> WriteOutcome
}

extension WriteCoordinator: AcknowledgeWriting {}

/// Persists `glance/follows.json`. The controller supplies data; `MirrorPublisher` is the only writer.
@MainActor public protocol FollowsMirrorSink: AnyObject {
  /// Replace the persisted follows. Errors are logged by the publisher and never thrown here.
  func publishFollows(_ follows: [MirroredFollow]) async
  /// The persisted follows, or `[]` when absent or of an unknown format version.
  func loadFollows() async -> [MirroredFollow]
}

extension MirrorPublisher: FollowsMirrorSink {}

/// Everything the controller reads from the rest of the app. Built by `GlanceModule.install`.
@MainActor public struct LiveActivityDependencies {
  /// The push server (`DeviceIdentityProvider.identity?.server`).
  public var pushServer: @MainActor () -> ServerID?
  /// `DeviceIdentityProvider.credential(for:)`; read per call, never cached.
  public var credential: @MainActor (ServerID) -> DeviceCredential?
  /// `DeviceIdentityProvider.changes()`.
  public var identityChanges: @MainActor () -> AsyncStream<DeviceIdentityChange>
  /// `ConnectionStore.capabilities(of:)`.
  public var capabilities: @MainActor (ServerID) -> [ServerCapability]
  /// A client for the saved server, or nil if not saved.
  public var transport: @MainActor (ServerID) -> (any FollowTransport)?
  public var activities: any ActivityProviding
  public var mirror: any FollowsMirrorSink
  public var notices: any LiveActivityNoticePosting
  public var writes: any AcknowledgeWriting
  /// Starts the app if nothing has yet; returns at once.
  public var startApp: @MainActor () -> Void
  public var clock: any Clock<Duration>
  public var now: @Sendable () -> Date

  /// Dependencies, in declaration order.
  public init(pushServer: @escaping @MainActor () -> ServerID?,
              credential: @escaping @MainActor (ServerID) -> DeviceCredential?,
              identityChanges: @escaping @MainActor () -> AsyncStream<DeviceIdentityChange>,
              capabilities: @escaping @MainActor (ServerID) -> [ServerCapability],
              transport: @escaping @MainActor (ServerID) -> (any FollowTransport)?,
              activities: any ActivityProviding, mirror: any FollowsMirrorSink,
              notices: any LiveActivityNoticePosting, writes: any AcknowledgeWriting,
              startApp: @escaping @MainActor () -> Void = {},
              clock: any Clock<Duration> = ContinuousClock(), now: @escaping @Sendable () -> Date = { Date() }) {
    self.pushServer = pushServer
    self.credential = credential
    self.identityChanges = identityChanges
    self.capabilities = capabilities
    self.transport = transport
    self.activities = activities
    self.mirror = mirror
    self.notices = notices
    self.writes = writes
    self.startApp = startApp
    self.clock = clock
    self.now = now
  }
}

/// Timing local to Live Activities.
public enum LiveActivityTiming {
  /// Wait for the first push token after requesting an activity.
  public static let tokenWait: Duration = .seconds(10)
  /// Wait for `GlanceIntentHandlers` to be filled before an intent gives up.
  public static let handlerInstallWait: Duration = .seconds(1)
  /// Wait for start-up when a button on the activity launched the app. It counts against the write's deadline.
  public static let readinessHold: Duration = Timing.actionReadinessHold
}

/// DEBUG configuration. Release ignores it.
public struct LiveActivityConfiguration: Sendable {
  /// When set (DEBUG only), the system adapter yields an all-zero token if none arrived in this time.
  public var debugSyntheticTokenAfter: Duration?
  /// No debug behaviour.
  public static let standard = LiveActivityConfiguration(debugSyntheticTokenAfter: nil)

  /// A configuration.
  public init(debugSyntheticTokenAfter: Duration?) {
    self.debugSyntheticTokenAfter = debugSyntheticTokenAfter
  }
}

/// Why activities are being ended.
public enum LiveActivityEndCause: String, Sendable {
  case turnedOff, moved, revoked, serverRemoved, capabilityLost, pushServerMismatch
}

// MARK: - Controller

/// Owns every Live Activity this app starts. One per process, created by `GlanceModule.install`.
///
/// Concurrency: `@MainActor`. Activity tokens live only in memory, in the tracked activity; they are never logged,
/// persisted or shown.
@MainActor @Observable
public final class LiveActivityController {
  /// Current follows, oldest first.
  public private(set) var follows: [FollowEntry] = []
  /// Fingerprints with a follow or unfollow flow running.
  public private(set) var inProgress: Set<String> = []
  /// Shown by the stop-following picker while non-nil.
  public private(set) var limitPrompt: FollowLimitPrompt?
  /// The last follow failure per fingerprint, shown under the Follow button; cleared on the next attempt.
  public private(set) var failures: [String: FollowFailure] = [:]
  /// Mirrors `ActivityProviding.areActivitiesEnabled`.
  public private(set) var activitiesEnabled: Bool

  /// One activity the controller tracks. The token is held only here.
  final class TrackedActivity {
    let activity: any FollowedActivity
    let server: ServerID
    let startedAt: Date
    var lastToken: String?
    var lastUpdateAt: Date?
    var observers: [Task<Void, Never>] = []
    var endHandled = false
    /// Content re-issued by `refreshRenderedActivities()`; its echo on the content stream is not an update.
    var rerendered: ActivityContent<AlertActivityState>?

    init(activity: any FollowedActivity, server: ServerID, startedAt: Date, lastToken: String?, lastUpdateAt: Date?) {
      self.activity = activity
      self.server = server
      self.startedAt = startedAt
      self.lastToken = lastToken
      self.lastUpdateAt = lastUpdateAt
    }
  }

  @ObservationIgnored let deps: LiveActivityDependencies
  @ObservationIgnored let configuration: LiveActivityConfiguration
  /// Tracked activities by fingerprint.
  @ObservationIgnored private(set) var tracked: [String: TrackedActivity] = [:]
  /// Fingerprints whose DELETE failed; retried later, unless the alert is followed again.
  @ObservationIgnored private(set) var failedDeletes: Set<String> = []

  /// A follow suspended on the stop-following prompt.
  struct PendingFollow {
    let alert: ActiveAlert
    let silences: [ActiveSilence]
    let server: ServerID
    /// The requested activity and its first token; nil on the pre-check path (nothing requested yet).
    let activity: (any FollowedActivity)?
    let token: String?
  }

  /// The flow waiting on `limitPrompt`.
  @ObservationIgnored private(set) var pending: PendingFollow?
  /// The enablement and identity observers started by `start()`; nil before.
  @ObservationIgnored private var lifecycle: [Task<Void, Never>]?
  /// How many times `start()` ran its body (tests: install starts the controller once).
  @ObservationIgnored private(set) var startCount = 0
  /// Open once start-up knows the push server and this controller has adopted the running activities.
  @ObservationIgnored private let adopted = ReadinessGate()

  private static let log = Logger.pulse(.glance)

  /// A controller over `dependencies`.
  public init(dependencies: LiveActivityDependencies, configuration: LiveActivityConfiguration = .standard) {
    self.deps = dependencies
    self.configuration = configuration
    self.activitiesEnabled = dependencies.activities.areActivitiesEnabled
  }

  isolated deinit {
    for entry in tracked.values { entry.observers.forEach { $0.cancel() } }
    lifecycle?.forEach { $0.cancel() }
  }

  // MARK: Start

  /// Starts observing enablement and push identity changes, then reconciles running activities with the persisted
  /// follows. Idempotent: later calls return at once.
  public func start() async {
    guard lifecycle == nil else { return }
    startCount += 1
    let enablement = deps.activities.enablementUpdates()
    let changes = deps.identityChanges()
    lifecycle = [
      Task { @MainActor [weak self] in
        for await enabled in enablement { self?.activitiesEnabled = enabled }
      },
      Task { @MainActor [weak self] in
        for await change in changes { await self?.identityChanged(change) }
      },
    ]
    activitiesEnabled = deps.activities.areActivitiesEnabled
    await reconcile()
  }

  /// Ends the activities a push-identity change leaves without a server registration.
  private func identityChanged(_ change: DeviceIdentityChange) async {
    switch change {
    case .turnedOff(let server): await endAll(on: server, cause: .turnedOff)
    case .revoked(let server): await endAll(on: server, cause: .revoked)
    case .serverRemoved(let server): await endAll(on: server, cause: .serverRemoved)
    case .moved(let from, _): await endAll(on: from, cause: .moved)
    case .enabled, .statusChanged: break
    }
  }

  /// Relaunch reconciliation: adopt running activities the mirror knows, end the rest, and DELETE follows that have no
  /// activity any more.
  private func reconcile() async {
    let mirrored = await deps.mirror.loadFollows()
    let push = deps.pushServer()
    var adoptedCount = 0, ended = 0, dropped = 0
    var running: Set<String> = []
    // Everything local first, so a button waiting on `adopted` never waits for the network.
    var adoptedEntries: [(fingerprint: String, entry: TrackedActivity)] = []
    var orphans: [String] = []

    for activity in deps.activities.current() where activity.phase == .active || activity.phase == .stale {
      let fp = activity.attributes.fingerprint
      if tracked[fp]?.activity.id == activity.id {
        running.insert(activity.id)
        continue
      }
      guard let push, activity.attributes.serverKey.map({ ServerID($0) }) == push else {
        await activity.end(ActivityContent(state: activity.content.state, staleDate: deps.now()),
                           dismissalPolicy: .immediate)
        ended += 1
        continue
      }
      if let follow = mirrored.first(where: { $0.activityID == activity.id }) {
        running.insert(activity.id)
        track(activity, fingerprint: fp, server: push, startedAt: follow.startedAt, token: nil,
              lastUpdateAt: follow.lastUpdateAt)
        adoptedCount += 1
        if let entry = tracked[fp] { adoptedEntries.append((fp, entry)) }
      } else {
        // An orphan (e.g. the app died between request and publish).
        await activity.end(nil, dismissalPolicy: .immediate)
        ended += 1
        orphans.append(fp)
      }
    }
    adopted.open()

    for (fp, entry) in adoptedEntries {
      // Re-PUT the current token: restores the server's copy after a rotation the app missed.
      if let data = entry.activity.pushToken { await tokenArrived(data, fingerprint: fp, entry: entry) }
    }
    if let push {
      for fp in orphans { await deleteIfPossible(fingerprint: fp, on: push) }
    }

    for follow in mirrored where !running.contains(follow.activityID) {
      dropped += 1
      await deleteIfPossible(fingerprint: follow.fingerprint, on: ServerID(follow.server))
    }
    if let push {
      for remembered in droppedFollows { await deleteIfPossible(fingerprint: remembered, on: push) }
    }
    await publishMirror()
    Self.log.info("""
      glance.la.reconcile adopted=\(adoptedCount, privacy: .public) ended=\(ended, privacy: .public) \
      dropped=\(dropped, privacy: .public)
      """)
  }

  /// A best-effort DELETE when `server` still has a credential and a client.
  private func deleteIfPossible(fingerprint: String, on server: ServerID) async {
    guard let credential = deps.credential(server), let transport = deps.transport(server) else { return }
    await bestEffortDelete(fingerprint: fingerprint, transport: transport, credential: credential)
  }

  // MARK: End-all

  /// Ends every activity on `server` for `cause`: the final content is the current state, stale now. Only a capability
  /// loss sends a (best-effort) DELETE. Idempotent.
  public func endAll(on server: ServerID, cause: LiveActivityEndCause) async {
    let now = deps.now()
    let dismissal: ActivityUIDismissalPolicy = switch cause {
    case .turnedOff, .moved, .revoked, .capabilityLost:
      .after(now.addingTimeInterval(Self.seconds(GlanceTiming.liveActivityDismissAfter)))
    case .serverRemoved, .pushServerMismatch:
      .immediate
    }
    if let pending, pending.server == server {
      self.pending = nil
      limitPrompt = nil
      if let activity = pending.activity { await activity.end(nil, dismissalPolicy: .immediate) }
    }
    let victims = follows.filter { $0.server == server }.map(\.fingerprint)
    for fp in victims {
      guard let entry = tracked[fp] else { continue }
      entry.endHandled = true
      await entry.activity.end(ActivityContent(state: entry.activity.content.state, staleDate: now),
                               dismissalPolicy: dismissal)
      drop(fp)
      if cause == .capabilityLost { await deleteIfPossible(fingerprint: fp, on: server) }
    }
    if !victims.isEmpty { await publishMirror() }
    Self.log.notice("""
      glance.la.end-all cause=\(cause.rawValue, privacy: .public) count=\(victims.count, privacy: .public)
      """)
  }

  /// The push server's handshake changed: end its activities when it no longer advertises Live Activities. An empty
  /// capability list (never handshaken) is not a loss.
  public func capabilitiesChanged() async {
    guard let push = deps.pushServer() else { return }
    let capabilities = deps.capabilities(push)
    guard !capabilities.isEmpty, !capabilities.contains(KnownCapability.liveActivity),
          follows.contains(where: { $0.server == push }) else { return }
    await endAll(on: push, cause: .capabilityLost)
  }

  // MARK: Re-render

  /// Re-issues the current content of every active or stale activity so the widget extension re-renders with the
  /// current write hint. Not an update: `lastUpdateAt` is unchanged.
  public func refreshRenderedActivities() async {
    for fp in follows.map(\.fingerprint) {
      guard let entry = tracked[fp], entry.activity.phase == .active || entry.activity.phase == .stale else { continue }
      let current = entry.activity.content
      let content = ActivityContent(state: current.state, staleDate: current.staleDate,
                                    relevanceScore: current.relevanceScore)
      entry.rerendered = content
      await entry.activity.update(content)
    }
  }

  #if DEBUG
  // MARK: Debug

  /// Applies a Live Activity push locally, as APNs would, to every tracked running (active or stale) activity, and
  /// returns how many it touched. `update` replaces the content with a stale date of now + the stale interval; `end`
  /// ends with that content and a dismissal after now + the dismiss interval. An end is not marked handled, so the
  /// phase observer reacts to it exactly as to a pushed end. A `staleDate` already in the past is used as given, so
  /// the stale state is reachable. Debug only.
  @discardableResult
  public func debugApply(state: AlertActivityState, event: AlertActivityEvent, staleDate: Date? = nil) async -> Int {
    let now = deps.now()
    let stale = staleDate.flatMap { $0 <= now ? $0 : nil }
      ?? now.addingTimeInterval(Self.seconds(GlanceTiming.liveActivityStaleAfter))
    let content = ActivityContent(state: state, staleDate: stale)
    var count = 0
    for fp in follows.map(\.fingerprint) {
      guard let entry = tracked[fp], entry.activity.phase == .active || entry.activity.phase == .stale else { continue }
      switch event {
      case .update:
        await entry.activity.update(content)
      case .end:
        await entry.activity.end(content, dismissalPolicy:
          .after(now.addingTimeInterval(Self.seconds(GlanceTiming.liveActivityDismissAfter))))
      }
      count += 1
    }
    return count
  }
  #endif

  /// `FollowAvailability.decide` with this controller's state.
  public func availability(for alert: ActiveAlert, on server: ServerID) -> FollowAvailability {
    decideAvailability(fingerprint: alert.fingerprint, server: server, inProgress: inProgress.contains(alert.fingerprint))
  }

  private func decideAvailability(fingerprint: String, server: ServerID, inProgress: Bool) -> FollowAvailability {
    // An `ActiveAlert` comes from the server's active list, so it is active by definition.
    FollowAvailability.decide(server: server, pushServer: deps.pushServer(), capabilities: deps.capabilities(server),
                              activitiesEnabled: activitiesEnabled, isFollowing: tracked[fingerprint] != nil,
                              inProgress: inProgress, alertActive: true)
  }

  // MARK: Follow

  /// The follow flow: request an activity, wait for its push token, register it with the server, then track it.
  public func follow(_ alert: ActiveAlert, silences: [ActiveSilence], on server: ServerID) async -> FollowStartResult {
    let fp = alert.fingerprint
    // 1. One flow per alert, and none while the picker is up.
    guard !inProgress.contains(fp), limitPrompt == nil else { return .busy }
    inProgress.insert(fp)
    failures[fp] = nil
    defer { inProgress.remove(fp) }

    // 2. Availability.
    switch decideAvailability(fingerprint: fp, server: server, inProgress: false) {
    case .available: break
    case .following: return .following
    case .inProgress: return .busy
    case .notPushServer: return fail(.notPushServer, fingerprint: fp)
    case .unsupported: return fail(.unavailable, fingerprint: fp)
    case .activitiesDisabled: return fail(.activitiesDisabled, fingerprint: fp)
    case .alertNotActive: return fail(.alertGone, fingerprint: fp)
    }
    // Already at the per-device limit: ask which follow to stop before requesting an activity.
    let local = follows.filter { $0.server == server }
    if local.count >= LiveActivityLimits.maxFollowsPerDevice {
      return prompt(PendingFollow(alert: alert, silences: silences, server: server, activity: nil, token: nil),
                    candidates: local)
    }
    return await requestAndRegister(alert, silences: silences, on: server)
  }

  /// Steps 3–5 (request an activity, await its first token), then registration.
  private func requestAndRegister(_ alert: ActiveAlert, silences: [ActiveSilence],
                                  on server: ServerID) async -> FollowStartResult {
    let fp = alert.fingerprint
    // 3. Attributes and the first local content (goes stale on its own if no push ever arrives).
    let attributes = AlertActivityAttributes(server: GlanceServerKey(server), fingerprint: fp)
    let content = ActivityContent(state: AlertActivityStateBuilder.state(for: alert, silences: silences),
                                  staleDate: deps.now().addingTimeInterval(Self.seconds(GlanceTiming.liveActivityStaleAfter)),
                                  relevanceScore: Self.relevance(alert.severity))

    // 4. Request.
    let activity: any FollowedActivity
    do {
      activity = try deps.activities.request(attributes: attributes, content: content)
    } catch {
      let failure = FollowFailure(activityError: error)
      Self.log.error("glance.la.follow.request-failed reason=\(String(describing: failure), privacy: .public)")
      return fail(failure, fingerprint: fp)
    }

    // 5. First token.
    guard let data = await firstToken(of: activity), let token = Self.hex(data) else {
      await activity.end(nil, dismissalPolicy: .immediate)
      return fail(.noToken, fingerprint: fp)
    }
    return await register(PendingFollow(alert: alert, silences: silences, server: server, activity: activity,
                                        token: token))
  }

  /// Steps 6–9: register the requested activity (with its token) with the server.
  private func register(_ pending: PendingFollow) async -> FollowStartResult {
    let fp = pending.alert.fingerprint
    let server = pending.server
    guard let activity = pending.activity, let token = pending.token else { return fail(.noToken, fingerprint: fp) }

    // 6. Register with the server.
    let startedAt = deps.now()
    guard let credential = deps.credential(server), let transport = deps.transport(server) else {
      await activity.end(nil, dismissalPolicy: .immediate)
      return fail(.notPushServer, fingerprint: fp)
    }
    var failure = await put(fp, token: token, startedAt: startedAt, credential: credential, transport: transport)

    // 8. The server's per-device limit.
    if failure == .followLimit {
      // The server may hold follows this app has already dropped: retry the DELETEs that failed earlier, then the PUT,
      // once, before asking the operator to give up a follow.
      let candidates = follows.filter { $0.server == server }
      if !candidates.isEmpty, droppedFollows.isEmpty { return prompt(pending, candidates: candidates) }
      for remembered in droppedFollows {
        await bestEffortDelete(fingerprint: remembered, transport: transport, credential: credential)
      }
      failure = await put(fp, token: token, startedAt: startedAt, credential: credential, transport: transport)
      if failure == .followLimit {
        let remaining = follows.filter { $0.server == server }
        if !remaining.isEmpty { return prompt(pending, candidates: remaining) }
      }
    }

    guard let failure else {
      // 7. Track and publish.
      track(activity, fingerprint: fp, server: server, startedAt: startedAt, token: token, lastUpdateAt: nil)
      await publishMirror()
      Self.log.info("""
        glance.la.follow.started fp=\(fp, privacy: .public) server=\(GlanceServerKey(server).description, privacy: .public)
        """)
      return .following
    }

    // 9. End the requested activity; a PUT that may have reached the server gets a best-effort DELETE.
    await activity.end(nil, dismissalPolicy: .immediate)
    switch failure {
    case .timedOut, .server, .unreachable:
      await bestEffortDelete(fingerprint: fp, transport: transport, credential: credential)
    case .activitiesDisabled, .systemLimit, .notForeground, .systemError, .noToken, .notPushServer, .followLimit,
         .alertGone, .unpaired, .unavailable:
      break
    }
    return fail(failure, fingerprint: fp)
  }

  /// One PUT; nil on success, else its classified failure.
  private func put(_ fp: String, token: String, startedAt: Date, credential: DeviceCredential,
                   transport: any FollowTransport) async -> FollowFailure? {
    do {
      _ = try await transport.follow(fingerprint: fp, activityToken: token, startedAt: startedAt,
                                     credential: credential)
      failedDeletes.remove(fp)
      return nil
    } catch {
      return FollowFailure(error)
    }
  }

  /// Suspends `pending` on the stop-following prompt.
  private func prompt(_ pending: PendingFollow, candidates: [FollowEntry]) -> FollowStartResult {
    self.pending = pending
    limitPrompt = FollowLimitPrompt(pendingFingerprint: pending.alert.fingerprint, pendingName: pending.alert.name,
                                    candidates: candidates)
    Self.log.notice("glance.la.follow.limit-prompt count=\(candidates.count, privacy: .public)")
    return .needsChoice
  }

  // MARK: Limit prompt

  /// Continue or abandon the flow waiting on `limitPrompt`.
  public func resolveLimitPrompt(_ choice: FollowLimitChoice) async -> FollowStartResult {
    guard limitPrompt != nil, let pending else { return .busy }
    limitPrompt = nil
    self.pending = nil
    switch choice {
    case .cancel:
      // The PUT was refused (or never sent), so there is nothing to DELETE. A cancel is not an error to show.
      if let activity = pending.activity { await activity.end(nil, dismissalPolicy: .immediate) }
      return .failed(.followLimit)
    case .replace(let victim):
      let fp = pending.alert.fingerprint
      let inserted = inProgress.insert(fp).inserted
      defer { if inserted { inProgress.remove(fp) } }
      await unfollow(fingerprint: victim, on: pending.server)
      if pending.activity != nil { return await register(pending) }
      return await requestAndRegister(pending.alert, silences: pending.silences, on: pending.server)
    }
  }

  // MARK: Unfollow

  /// Unfollow from detail or from the activity: end it now, drop it, then DELETE. Never throws; a DELETE failure is
  /// logged, remembered and retried later.
  public func unfollow(fingerprint fp: String, on server: ServerID) async {
    let inserted = inProgress.insert(fp).inserted
    defer { if inserted { inProgress.remove(fp) } }
    Self.log.info("glance.la.unfollow fp=\(fp, privacy: .public)")
    if let entry = tracked[fp] {
      // Marked first, so the phase observer does not treat this end as external and DELETE again.
      entry.endHandled = true
      await entry.activity.end(ActivityContent(state: entry.activity.content.state, staleDate: deps.now()),
                               dismissalPolicy: .immediate)
      drop(fp)
      await publishMirror()
    } else {
      // Not adopted (start-up has not finished): still take it off the screen. The persisted follows are left alone,
      // so the next reconciliation deletes this one from the server.
      for activity in running(fp, on: server) { await activity.end(nil, dismissalPolicy: .immediate) }
    }
    guard let credential = deps.credential(server), let transport = deps.transport(server) else {
      Self.log.notice("glance.la.unfollow.no-credential fp=\(fp, privacy: .public)")
      return
    }
    await bestEffortDelete(fingerprint: fp, transport: transport, credential: credential)
  }

  // MARK: Buttons on the activity

  /// The Acknowledge button's handler: starts the app if needed, waits (bounded) until the push server is known, then
  /// acknowledges. When start-up takes too long nothing is sent and a notice says so.
  public func handleAcknowledgeIntent(_ ref: LiveActivityAlertRef, receivedAt: ContinuousClock.Instant) async {
    guard await ready() else {
      let server = ServerID(ref.server)
      Self.log.notice("glance.la.ack fp=\(ref.fingerprint, privacy: .public) outcome=\("notReady", privacy: .public)")
      await deps.notices.postLiveActivityNotReady(server: server, fingerprint: ref.fingerprint,
                                                  alertName: activityName(ref.fingerprint, on: server),
                                                  retryKey: .make())
      return
    }
    await acknowledgeFromActivity(ref, receivedAt: receivedAt)
  }

  /// The Unfollow button's handler: starts the app if needed and waits (bounded) so the server can be told. The
  /// activity ends either way.
  public func handleUnfollowIntent(_ ref: LiveActivityAlertRef) async {
    _ = await ready()
    await unfollow(fingerprint: ref.fingerprint, on: ServerID(ref.server))
  }

  /// Asks for start-up unless the running activities are already adopted, then waits up to `readinessHold`.
  private func ready() async -> Bool {
    if adopted.isOpen { return true }
    deps.startApp()
    return await adopted.wait(atMost: LiveActivityTiming.readinessHold, clock: deps.clock)
  }

  /// The system's activities on screen for this alert, tracked or not.
  private func running(_ fp: String, on server: ServerID) -> [any FollowedActivity] {
    deps.activities.current().filter {
      ($0.phase == .active || $0.phase == .stale) && $0.attributes.fingerprint == fp
        && $0.attributes.serverKey.map { ServerID($0) } == server
    }
  }

  /// The alert's name from its activity; nil when none is on screen.
  private func activityName(_ fp: String, on server: ServerID) -> String? {
    tracked[fp]?.activity.content.state.name ?? running(fp, on: server).first?.content.state.name
  }

  // MARK: Acknowledge

  /// Acknowledges the alert of a Live Activity (the `AcknowledgeAlertIntent` handler). The write gets the standard
  /// write budget measured from `receivedAt`, when the intent started. Every outcome but `.alreadyInFlight` posts a
  /// notice; an applied write updates the activity from the server's re-read. Never throws.
  public func acknowledgeFromActivity(_ ref: LiveActivityAlertRef, receivedAt: ContinuousClock.Instant) async {
    let elapsed = receivedAt.duration(to: ContinuousClock.now)
    let deadline = deps.writes.deadline(after: GlanceTiming.writeDeadline - elapsed)
    let server = ServerID(ref.server)
    let fp = ref.fingerprint
    let name = activityName(fp, on: server) ?? fp
    let target = AlertWriteTarget(server: server, fingerprint: fp, alertName: name)
    let key = IdempotencyKey.make()
    let outcome = await deps.writes.perform(.ack(note: nil), on: target, key: key, deadline: deadline,
                                            origin: .liveActivity)
    if case .alreadyInFlight = outcome {
      // Another write for this alert is running; it reports its own outcome.
    } else {
      await deps.notices.postLiveActivityOutcome(outcome, server: server, fingerprint: fp, alertName: name,
                                                 retryKey: outcome.retryKey(sent: key))
    }
    if case .applied(let snapshot) = outcome, let alert = snapshot?.alert, let entry = tracked[fp],
       entry.server == server {
      let current = entry.activity.content
      let state = AlertActivityStateBuilder.state(for: alert, silences: snapshot?.silences ?? [],
                                                  fallbackSilencedUntil: current.state.silencedUntil)
      let staleDate = deps.now().addingTimeInterval(Self.seconds(GlanceTiming.liveActivityStaleAfter))
      await entry.activity.update(ActivityContent(state: state, staleDate: staleDate,
                                                  relevanceScore: current.relevanceScore))
    }
    let durationMs = Self.milliseconds(receivedAt.duration(to: ContinuousClock.now))
    Self.log.notice("""
      glance.la.ack fp=\(fp, privacy: .public) outcome=\(WriteCoordinator.outcomeName(outcome), privacy: .public) \
      durationMs=\(durationMs, privacy: .public)
      """)
  }

  /// Records a failure for detail, logs it, and returns it.
  private func fail(_ failure: FollowFailure, fingerprint: String) -> FollowStartResult {
    failures[fingerprint] = failure
    Self.log.notice("""
      glance.la.follow.failed fp=\(fingerprint, privacy: .public) reason=\(String(describing: failure), privacy: .public)
      """)
    return .failed(failure)
  }

  /// The current token, or the first one ActivityKit delivers within `LiveActivityTiming.tokenWait`.
  private func firstToken(of activity: any FollowedActivity) async -> Data? {
    if let token = activity.pushToken { return token }
    let stream = activity.pushTokenUpdates()
    let clock = deps.clock
    return await withTaskGroup(of: Data?.self) { group in
      group.addTask {
        var iterator = stream.makeAsyncIterator()
        return await iterator.next()
      }
      group.addTask {
        try? await clock.sleep(for: LiveActivityTiming.tokenWait)
        return nil
      }
      let first = await group.next() ?? nil
      group.cancelAll()
      return first
    }
  }

  /// The follows the server may still hold although this app dropped them. A tracked one is live and never deleted here.
  private var droppedFollows: [String] { failedDeletes.filter { tracked[$0] == nil }.sorted() }

  private func bestEffortDelete(fingerprint: String, transport: any FollowTransport,
                                credential: DeviceCredential) async {
    do {
      try await transport.unfollow(fingerprint: fingerprint, credential: credential)
      failedDeletes.remove(fingerprint)
    } catch {
      Self.log.error("""
        glance.la.unfollow.delete-failed fp=\(fingerprint, privacy: .public) error=\(error.logName, privacy: .public)
        """)
      failedDeletes.insert(fingerprint)
    }
  }

  // MARK: Tracking

  /// Starts tracking `activity`: token rotations, content and phase.
  private func track(_ activity: any FollowedActivity, fingerprint fp: String, server: ServerID, startedAt: Date,
                     token: String?, lastUpdateAt: Date?) {
    let entry = TrackedActivity(activity: activity, server: server, startedAt: startedAt, lastToken: token,
                                lastUpdateAt: lastUpdateAt)
    tracked[fp] = entry
    follows.removeAll { $0.fingerprint == fp }
    follows.append(FollowEntry(server: server, fingerprint: fp, activityID: activity.id, startedAt: startedAt,
                               lastUpdateAt: lastUpdateAt, state: activity.content.state,
                               isStale: activity.phase == .stale))
    follows.sort { $0.startedAt < $1.startedAt }

    let tokens = activity.pushTokenUpdates()
    let contents = activity.contentUpdates()
    let phases = activity.phaseUpdates()
    entry.observers = [
      Task { @MainActor [weak self] in
        for await data in tokens { await self?.tokenArrived(data, fingerprint: fp, entry: entry) }
      },
      Task { @MainActor [weak self] in
        for await content in contents { await self?.contentArrived(content, fingerprint: fp, entry: entry) }
      },
      Task { @MainActor [weak self] in
        for await phase in phases { await self?.phaseArrived(phase, fingerprint: fp, entry: entry) }
      },
    ]
  }

  /// A token (possibly a rotation): re-PUT with the original `startedAt` when it differs from the one sent.
  private func tokenArrived(_ data: Data, fingerprint fp: String, entry: TrackedActivity) async {
    guard tracked[fp] === entry, let token = Self.hex(data), token != entry.lastToken else { return }
    guard let credential = deps.credential(entry.server), let transport = deps.transport(entry.server) else {
      Self.log.error("glance.la.token.reput-failed fp=\(fp, privacy: .public) error=\("noCredential", privacy: .public)")
      return
    }
    do {
      _ = try await transport.follow(fingerprint: fp, activityToken: token, startedAt: entry.startedAt,
                                     credential: credential)
      entry.lastToken = token
      failedDeletes.remove(fp)
    } catch {
      let failure = FollowFailure(error)
      switch failure {
      case .unpaired, .alertGone:
        let name = entry.activity.content.state.name
        entry.endHandled = true
        await entry.activity.end(nil, dismissalPolicy: .immediate)
        dropFromObserver(fp) { controller in
          await controller.publishMirror()
          await controller.deps.notices.postFollowProblem(failure, server: entry.server, fingerprint: fp,
                                                          alertName: name)
        }
      case .activitiesDisabled, .systemLimit, .notForeground, .systemError, .noToken, .notPushServer, .followLimit,
           .unavailable, .unreachable, .timedOut, .server:
        Self.log.error("""
          glance.la.token.reput-failed fp=\(fp, privacy: .public) error=\(error.logName, privacy: .public)
          """)
      }
    }
  }

  /// A content change: record it and republish.
  private func contentArrived(_ content: ActivityContent<AlertActivityState>, fingerprint fp: String,
                              entry: TrackedActivity) async {
    guard tracked[fp] === entry else { return }
    if let echo = entry.rerendered {
      entry.rerendered = nil
      if echo.state == content.state, echo.staleDate == content.staleDate,
         echo.relevanceScore == content.relevanceScore { return }
    }
    let now = deps.now()
    entry.lastUpdateAt = now
    if let index = follows.firstIndex(where: { $0.fingerprint == fp }) {
      follows[index].state = content.state
      follows[index].lastUpdateAt = now
      follows[index].isStale = content.staleDate.map { $0 <= now } ?? false
    }
    await publishMirror()
  }

  /// A phase change: stale marks the entry; an end outside the app drops the follow and DELETEs it.
  private func phaseArrived(_ phase: FollowedActivityPhase, fingerprint fp: String, entry: TrackedActivity) async {
    guard tracked[fp] === entry else { return }
    switch phase {
    case .active, .stale:
      if let index = follows.firstIndex(where: { $0.fingerprint == fp }) { follows[index].isStale = phase == .stale }
    case .ended, .dismissed:
      guard !entry.endHandled else { return }
      entry.endHandled = true
      let resolved = entry.activity.content.state.status == .known(.resolved)
      Self.log.info("glance.la.ended-externally fp=\(fp, privacy: .public) phase=\(String(describing: phase), privacy: .public)")
      dropFromObserver(fp) { controller in
        await controller.publishMirror()
        // A resolved alert's follow is already gone on the server; anything else gets an idempotent DELETE.
        if !resolved { await controller.deleteIfPossible(fingerprint: fp, on: entry.server) }
      }
    }
  }

  /// `drop(fp)` for callers that run inside one of the entry's observers. Dropping cancels the observer itself, and a
  /// cancelled task sends no request, so what follows the drop runs in a task of its own.
  private func dropFromObserver(_ fp: String, then work: @escaping @MainActor (LiveActivityController) async -> Void) {
    drop(fp)
    Task { @MainActor in await work(self) }
  }

  /// Stops tracking `fp` and cancels its observers.
  private func drop(_ fp: String) {
    guard let entry = tracked.removeValue(forKey: fp) else { return }
    entry.observers.forEach { $0.cancel() }
    follows.removeAll { $0.fingerprint == fp }
  }

  /// Publishes the follows (no tokens) through the mirror sink.
  private func publishMirror() async {
    await deps.mirror.publishFollows(follows.map(\.mirrored))
  }

  // MARK: Helpers

  private static let nibbles: [Character] = Array("0123456789abcdef")

  /// Lowercase hex of every byte, or nil when the result is empty, of odd length, or longer than
  /// `LiveActivityLimits.tokenMaxChars`. Never logged.
  public static func hex(_ token: Data) -> String? {
    var characters: [Character] = []
    characters.reserveCapacity(token.count * 2)
    for byte in token {
      characters.append(nibbles[Int(byte >> 4)])
      characters.append(nibbles[Int(byte & 0x0F)])
    }
    return checkedToken(String(characters))
  }

  /// `hex` when it is non-empty, of even length and at most `LiveActivityLimits.tokenMaxChars`; else nil.
  static func checkedToken(_ hex: String) -> String? {
    guard !hex.isEmpty, hex.count.isMultiple(of: 2), hex.count <= LiveActivityLimits.tokenMaxChars else { return nil }
    return hex
  }

  /// Relevance for the system's ordering: critical 100, warning 50, anything else 10.
  static func relevance(_ severity: String) -> Double {
    let level = severity.lowercased()
    return level == "critical" ? 100 : level == "warning" ? 50 : 10
  }

  static func milliseconds(_ duration: Duration) -> Int {
    let parts = duration.components
    return Int(parts.seconds) * 1000 + Int(parts.attoseconds / 1_000_000_000_000_000)
  }

  static func seconds(_ duration: Duration) -> TimeInterval {
    let parts = duration.components
    return TimeInterval(parts.seconds) + TimeInterval(parts.attoseconds) / 1e18
  }
}
