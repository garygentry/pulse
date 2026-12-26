import ActivityKit
import ConnectionStore
import Foundation
import GlanceCore
import GlanceWidgetsUI
import Notifications
import PulseKit
import PulseTestSupport
import Synchronization
@testable import Glance

/// Multi-subscriber stream source: every `stream()` call gets its own stream; `yield` reaches all live ones.
@MainActor
final class FakeBroadcast<Element: Sendable> {
  private var continuations: [UUID: AsyncStream<Element>.Continuation] = [:]

  func stream() -> AsyncStream<Element> {
    let (stream, continuation) = AsyncStream.makeStream(of: Element.self)
    let id = UUID()
    continuations[id] = continuation
    continuation.onTermination = { [weak self] _ in Task { @MainActor in self?.continuations[id] = nil } }
    return stream
  }

  func yield(_ value: Element) { continuations.values.forEach { $0.yield(value) } }
  func finish() { continuations.values.forEach { $0.finish() } }
  var subscriberCount: Int { continuations.count }
}

/// A scripted Live Activity.
@MainActor
final class FakeActivity: FollowedActivity {
  let id: String
  let attributes: AlertActivityAttributes
  var phase: FollowedActivityPhase = .active
  var content: ActivityContent<AlertActivityState>
  var pushToken: Data?
  let tokens = FakeBroadcast<Data>()
  let contents = FakeBroadcast<ActivityContent<AlertActivityState>>()
  let phases = FakeBroadcast<FollowedActivityPhase>()
  private(set) var updates: [ActivityContent<AlertActivityState>] = []
  private(set) var ends: [(content: ActivityContent<AlertActivityState>?, policy: ActivityUIDismissalPolicy)] = []

  init(id: String = UUID().uuidString, attributes: AlertActivityAttributes, content: ActivityContent<AlertActivityState>) {
    self.id = id
    self.attributes = attributes
    self.content = content
  }

  func pushTokenUpdates() -> AsyncStream<Data> { tokens.stream() }
  func contentUpdates() -> AsyncStream<ActivityContent<AlertActivityState>> { contents.stream() }
  func phaseUpdates() -> AsyncStream<FollowedActivityPhase> { phases.stream() }

  func update(_ content: ActivityContent<AlertActivityState>) async {
    updates.append(content)
    self.content = content
  }

  func end(_ content: ActivityContent<AlertActivityState>?, dismissalPolicy: ActivityUIDismissalPolicy) async {
    ends.append((content, dismissalPolicy))
    phase = .ended
  }

  /// A token from ActivityKit (first token or rotation).
  func emitToken(_ token: Data) {
    pushToken = token
    tokens.yield(token)
  }

  /// A content push.
  func emitContent(_ content: ActivityContent<AlertActivityState>) {
    self.content = content
    contents.yield(content)
  }

  func emitPhase(_ phase: FollowedActivityPhase) {
    self.phase = phase
    phases.yield(phase)
  }
}

/// A scripted ActivityKit entry point.
@MainActor
final class FakeActivityProvider: ActivityProviding {
  var areActivitiesEnabled = true
  var running: [FakeActivity] = []
  var requestError: (any Error)?
  /// Token the requested activity already holds at request time (nil: none yet).
  var immediateToken: Data?
  private(set) var requests: [(attributes: AlertActivityAttributes, content: ActivityContent<AlertActivityState>)] = []
  private(set) var requested: [FakeActivity] = []
  let enablement = FakeBroadcast<Bool>()

  func enablementUpdates() -> AsyncStream<Bool> { enablement.stream() }
  func current() -> [any FollowedActivity] { running }

  func request(attributes: AlertActivityAttributes,
               content: ActivityContent<AlertActivityState>) throws -> any FollowedActivity {
    requests.append((attributes, content))
    if let requestError { throw requestError }
    let activity = FakeActivity(id: "activity-\(requests.count)", attributes: attributes, content: content)
    activity.pushToken = immediateToken
    requested.append(activity)
    running.append(activity)
    return activity
  }
}

/// A scripted follow transport. Answers succeed unless scripted. A cancelled caller sends nothing, as with the real one.
final class FakeFollowTransport: FollowTransport {
  struct FollowCall: Sendable, Equatable {
    let fingerprint: String
    let token: String
    let startedAt: Date
  }

  private struct State {
    var follows: [FollowCall] = []
    var unfollows: [String] = []
    var followAnswers: [Result<Void, PulseError>] = []
    var unfollowAnswers: [Result<Void, PulseError>] = []
  }

  private let state = Mutex(State())

  var followCalls: [FollowCall] { state.withLock { $0.follows } }
  var unfollowCalls: [String] { state.withLock { $0.unfollows } }

  /// Queues answers for the next follow calls (FIFO); an empty queue succeeds.
  func scriptFollow(_ answers: Result<Void, PulseError>...) { state.withLock { $0.followAnswers += answers } }
  func scriptUnfollow(_ answers: Result<Void, PulseError>...) { state.withLock { $0.unfollowAnswers += answers } }

  func follow(fingerprint: String, activityToken: String, startedAt: Date,
              credential: DeviceCredential) async throws(PulseError) -> FollowResult {
    if Task.isCancelled { throw .cancelled }
    let answer: Result<Void, PulseError> = state.withLock {
      $0.follows.append(FollowCall(fingerprint: fingerprint, token: activityToken, startedAt: startedAt))
      return $0.followAnswers.isEmpty ? .success(()) : $0.followAnswers.removeFirst()
    }
    if case .failure(let error) = answer { throw error }
    return FollowResult(fingerprint: fingerprint, endsAt: "2026-01-01T08:00:00.000Z")
  }

  func unfollow(fingerprint: String, credential: DeviceCredential) async throws(PulseError) {
    if Task.isCancelled { throw .cancelled }
    let answer: Result<Void, PulseError> = state.withLock {
      $0.unfollows.append(fingerprint)
      return $0.unfollowAnswers.isEmpty ? .success(()) : $0.unfollowAnswers.removeFirst()
    }
    if case .failure(let error) = answer { throw error }
  }
}

/// Records follows publishes.
@MainActor
final class FakeFollowsSink: FollowsMirrorSink {
  private(set) var published: [[MirroredFollow]] = []
  var stored: [MirroredFollow] = []

  func publishFollows(_ follows: [MirroredFollow]) async {
    published.append(follows)
    stored = follows
  }

  func loadFollows() async -> [MirroredFollow] { stored }
}

/// Records Live Activity notices.
@MainActor
final class FakeLiveActivityNotices: LiveActivityNoticePosting {
  private(set) var outcomes: [(outcome: WriteOutcome, fingerprint: String)] = []
  private(set) var notReady: [(server: ServerID, fingerprint: String, alertName: String?)] = []
  private(set) var problems: [(failure: FollowFailure, fingerprint: String)] = []

  func postLiveActivityOutcome(_ outcome: WriteOutcome, server: ServerID, fingerprint: String, alertName: String,
                               retryKey: IdempotencyKey) async {
    outcomes.append((outcome, fingerprint))
  }

  func postLiveActivityNotReady(server: ServerID, fingerprint: String, alertName: String?,
                                retryKey: IdempotencyKey) async {
    notReady.append((server, fingerprint, alertName))
  }

  func postFollowProblem(_ failure: FollowFailure, server: ServerID, fingerprint: String, alertName: String) async {
    problems.append((failure, fingerprint))
  }
}

/// Records acknowledge writes and answers a scripted outcome.
@MainActor
final class FakeAckWrites: AcknowledgeWriting {
  var outcome: WriteOutcome = .applied(nil)
  private(set) var budgets: [Duration] = []
  private(set) var performed: [(write: AlertWrite, target: AlertWriteTarget, origin: WriteOrigin)] = []

  func deadline(after budget: Duration) -> WriteDeadline {
    budgets.append(budget)
    return WriteDeadline(offset: budget)
  }

  func perform(_ write: AlertWrite, on target: AlertWriteTarget, key: IdempotencyKey, deadline: WriteDeadline,
               origin: WriteOrigin) async -> WriteOutcome {
    performed.append((write, target, origin))
    return outcome
  }
}

/// A controller over fakes, with a test clock and a settable wall clock.
@MainActor
final class LiveActivityRig {
  nonisolated static let serverKey = GlanceServerKey(validating: "00000000-0000-4000-8000-0000000000a1")!
  nonisolated static let server = ServerID(raw: serverKey.raw)
  nonisolated static let otherServer = ServerID(raw: GlanceServerKey(validating: "00000000-0000-4000-8000-0000000000a2")!.raw)
  nonisolated static let base = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01T00:00:00Z
  nonisolated static let token = Data(repeating: 0, count: 32)

  let clock = TestClock()
  let activities = FakeActivityProvider()
  let transport = FakeFollowTransport()
  let sink = FakeFollowsSink()
  let notices = FakeLiveActivityNotices()
  let writes = FakeAckWrites()
  let wall = WallBox(LiveActivityRig.base)
  var pushServer: ServerID? = LiveActivityRig.server
  var capabilities: [ServerCapability] = ["push", KnownCapability.liveActivity]
  var credentialValue: DeviceCredential? = DeviceCredential(validating: String(repeating: "A", count: 43))
  var transportAvailable = true
  let identity = FakeBroadcast<DeviceIdentityChange>()
  /// Runs when a button handler asks for start-up.
  var onStartApp: () -> Void = {}
  private(set) var startRequests = 0
  private(set) var controller: LiveActivityController!

  init() {
    let wall = self.wall
    let deps = LiveActivityDependencies(
      pushServer: { [weak self] in self?.pushServer },
      credential: { [weak self] _ in self?.credentialValue },
      identityChanges: { [weak self] in self?.identity.stream() ?? AsyncStream { $0.finish() } },
      capabilities: { [weak self] _ in self?.capabilities ?? [] },
      transport: { [weak self] _ in (self?.transportAvailable ?? false) ? self?.transport : nil },
      activities: activities, mirror: sink, notices: notices, writes: writes,
      startApp: { [weak self] in
        self?.startRequests += 1
        self?.onStartApp()
      }, clock: clock,
      now: { wall.now })
    controller = LiveActivityController(dependencies: deps)
  }

  func advanceWall(by seconds: TimeInterval) { wall.advance(seconds) }
  var now: Date { wall.now }

  /// Lets main-actor tasks run.
  func settle() async {
    for _ in 0..<200 { await Task.yield() }
  }
}
