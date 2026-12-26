import ConnectionStore
import Foundation
import GlanceCore
import MonitoringCore
import Notifications
import NotificationsCore
import OSLog
import PulseKit
import PulseTestSupport
import Synchronization
import Testing
@preconcurrency import UserNotifications
@testable import Glance

/// The in-place success re-post, failure notices and the Live Activity notice seam.
@MainActor @Suite struct GlanceNoticesTests {
  // MARK: Fakes

  /// Records every request it is asked to add.
  final class RecordingPosting: GlanceNotificationPosting {
    private let store = Mutex<[UNNotificationRequest]>([])
    let failing: Bool
    init(failing: Bool = false) { self.failing = failing }
    var requests: [UNNotificationRequest] { store.withLock { $0 } }
    func add(_ request: UNNotificationRequest) async throws {
      store.withLock { $0.append(request) }
      if failing { throw CocoaError(.featureUnsupported) }
    }
  }

  @MainActor struct Rig {
    let posting: RecordingPosting
    let notices: GlanceNotices
    init(failing: Bool = false, nickname: String? = "Example") {
      let posting = RecordingPosting(failing: failing)
      self.posting = posting
      notices = GlanceNotices(posting: posting, serverName: { _ in nickname })
    }
  }

  // MARK: Fixtures

  static let server = ServerID.make()
  static let fingerprint = "0000000000000001"
  static let payload: [String: Any] = [
    "aps": ["alert": ["title": "ExampleHostDown", "body": "host-1.example.com is down"]],
    "pulse": ["v": 1, "kind": "alert", "fingerprint": fingerprint],
  ]

  static func response(requestIdentifier: String = "collapse-0001", thread: String = "thread-1")
    -> CapturedActionResponse {
    let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
    let note = InterpretedNotification(kind: .alert, title: "ExampleHostDown", body: "down", severity: nil,
                                       status: nil, destination: .alert(fingerprint: fingerprint), badge: nil,
                                       deliveredAt: Date(timeIntervalSince1970: 1_767_225_600), collapseId: nil,
                                       formatVersion: 1, fallbacks: [])
    return CapturedActionResponse(actionIdentifier: GlanceActionID.ack.rawValue, userText: nil,
                                  requestIdentifier: requestIdentifier, threadIdentifier: thread,
                                  deliveredAt: note.deliveredAt, receivedAt: ContinuousClock.now,
                                  notification: note, userInfoJSON: data, attribution: nil)
  }

  static func target(key: IdempotencyKey = .make()) -> NoticeTarget {
    NoticeTarget(write: AlertWriteTarget(server: server, fingerprint: fingerprint, alertName: "ExampleHostDown"),
                 key: key)
  }

  static func plan(_ action: GlanceActionID, write: AlertWrite) -> ActionPlan {
    ActionPlan(action: action, target: target(), write: write, alertTitle: "ExampleHostDown")
  }

  static func sameJSON(_ a: [AnyHashable: Any], _ b: [AnyHashable: Any]) -> Bool {
    (a as NSDictionary).isEqual(to: b)
  }

  // MARK: Applied re-post

  @Test func appliedRepostKeepsIdentifierPassiveSilentNoCategorySameUserInfo() async throws {
    let rig = Rig()
    let response = Self.response()
    await rig.notices.repostApplied(response, plan: Self.plan(.ack, write: .ack(note: nil)), clock: .utc)
    let request = try #require(rig.posting.requests.first)
    #expect(rig.posting.requests.count == 1)
    #expect(request.identifier == "collapse-0001")
    #expect(request.trigger == nil)
    let content = request.content
    #expect(content.title == "ExampleHostDown")
    #expect(content.body == "Acknowledged by you")
    #expect(content.interruptionLevel == .passive)
    #expect(content.sound == nil)
    #expect(content.categoryIdentifier == "")
    #expect(content.threadIdentifier == "thread-1")
    #expect(Self.sameJSON(content.userInfo, response.userInfo()))
    #expect(content.userInfo["pulse"] != nil)
  }

  @Test func appliedSilenceBodyUsesEstateClock() {
    let endsAt = Date(timeIntervalSince1970: 1_767_229_200)
    let clock = EstateClock(timezone: "Europe/Berlin", fallback: false)
    let write = AlertWrite.silence(matchers: [SilenceMatcherInput(name: "alertname", value: "ExampleHostDown")],
                                   endsAt: endsAt, rationale: "Planned maintenance")
    let content = GlanceNotices.appliedContent(Self.response(), plan: Self.plan(.silence1h, write: write),
                                               clock: clock)
    #expect(content.body == "Silenced until \(clock.format(endsAt))")
    #expect(clock.format(endsAt) != EstateClock.utc.format(endsAt))
  }

  @Test func emptyRequestIdentifierSkipsAndLogs() async throws {
    let start = Date()
    let rig = Rig()
    await rig.notices.repostApplied(Self.response(requestIdentifier: ""),
                                    plan: Self.plan(.ack, write: .ack(note: nil)), clock: .utc)
    #expect(rig.posting.requests.isEmpty)
    #expect(rig.notices.skippedReposts == 1)
    #expect(try await GlanceLogReader.contains("glance.notice.repostSkipped action=PULSE_ACK", since: start))
  }

  // MARK: Failure notices

  @Test func failureHasEmptyCategoryAndGlanceNoticeInfoWhenTargeted() async throws {
    let rig = Rig()
    let key = IdempotencyKey.make()
    await rig.notices.postFailure(.outcome(.timedOut), action: .silence4h, alertTitle: "ExampleHostDown",
                                  serverName: "Example", target: Self.target(key: key))
    let request = try #require(rig.posting.requests.first)
    #expect(request.identifier == "pulse.glance.notice.\(Self.fingerprint).PULSE_SILENCE_4H")
    let content = request.content
    #expect(content.title == "ExampleHostDown", "the alert name has the title to itself")
    #expect(content.subtitle == "Silence 4 h")
    #expect(content.body == WriteOutcomeText.failureText(.timedOut, server: "Example")?.text)
    #expect(content.interruptionLevel == .active)
    #expect(content.sound == nil)
    #expect(content.categoryIdentifier == "")
    #expect(content.userInfo["pulse"] == nil)
    let info = try #require(GlanceNoticeInfo(userInfo: content.userInfo))
    #expect(info == GlanceNoticeInfo(server: GlanceServerKey(Self.server), fingerprint: Self.fingerprint,
                                     retryKey: key, action: .silence))
  }

  @Test func failureWithoutTargetHasEmptyUserInfoAndNoPulseKey() async throws {
    let rig = Rig()
    await rig.notices.postFailure(.notReady, action: .ack, alertTitle: nil, serverName: nil, target: nil)
    let request = try #require(rig.posting.requests.first)
    #expect(request.identifier == "pulse.glance.notice.none.PULSE_ACK")
    #expect(request.content.userInfo.isEmpty)
    #expect(request.content.title == "Alert")
    #expect(request.content.subtitle == "Acknowledge")
    // A tap cannot open the alert, so the text does not say so.
    #expect(request.content.body == "Pulse was still starting, so nothing was sent. Open Pulse to try again.")
  }

  @Test func repeatedFailureReplacesSameIdentifier() async {
    let rig = Rig()
    await rig.notices.postFailure(.outcome(.unreachable), action: .ack, alertTitle: "A", serverName: nil,
                                  target: Self.target())
    await rig.notices.postFailure(.outcome(.timedOut), action: .ack, alertTitle: "A", serverName: nil,
                                  target: Self.target())
    let ids = rig.posting.requests.map(\.identifier)
    #expect(ids.count == 2)
    #expect(Set(ids).count == 1)
  }

  @Test func postFailedLoggedWhenAddThrows() async throws {
    let start = Date()
    let rig = Rig(failing: true)
    await rig.notices.postFailure(.noScope, action: .silence24h, alertTitle: "A", serverName: nil, target: nil)
    #expect(rig.notices.failedPosts == 1)
    #expect(try await GlanceLogReader.contains("glance.notice.postFailed kind=failure action=PULSE_SILENCE_24H",
                                               since: start))
  }

  // MARK: Reason copy

  enum FailureShape: CaseIterable { case outcome, notReady, invalidNotification, noScope }

  static func shape(of failure: ActionFailure) -> FailureShape {
    switch failure {
    case .outcome: .outcome
    case .notReady: .notReady
    case .invalidNotification: .invalidNotification
    case .noScope: .noScope
    }
  }

  static let failureExemplars: [ActionFailure] =
    [.outcome(.timedOut), .notReady, .invalidNotification, .noScope]

  @Test func everyActionFailureHasText() {
    #expect(Set(Self.failureExemplars.map(Self.shape(of:))) == Set(FailureShape.allCases))
    let expected: [FailureShape: String] = [
      .notReady: "Pulse was still starting, so nothing was sent. Open the alert to try again.",
      .invalidNotification: "This notification was invalid, so nothing was sent.",
      .noScope: "Open the alert to silence it",
    ]
    for failure in Self.failureExemplars {
      let text = GlanceNotices.reason(failure, serverName: "Example", opensAlert: true)
      #expect(!text.isEmpty, "\(failure)")
      if let want = expected[Self.shape(of: failure)] { #expect(text == want) }
    }
  }

  @Test func everyNonAppliedWriteOutcomeHasText() {
    let skipped: Set<WriteOutcomeTextTests.OutcomeShape> = [.applied, .alreadyInFlight]
    let outcomes = WriteOutcomeTextTests.outcomeExemplars.filter { !skipped.contains(WriteOutcomeTextTests.shape(of: $0)) }
    #expect(Set(outcomes.map(WriteOutcomeTextTests.shape(of:))).count
      == WriteOutcomeTextTests.OutcomeShape.allCases.count - 2)
    for outcome in outcomes {
      let text = GlanceNotices.reason(.outcome(outcome), serverName: nil, opensAlert: true)
      #expect(text == WriteOutcomeText.failureText(outcome, server: "the server")?.text, "\(outcome)")
      #expect(!text.isEmpty)
    }
    // An unknown nickname renders as "the server".
    #expect(GlanceNotices.reason(.outcome(.unreachable), serverName: nil, opensAlert: true).contains("the server"))
  }

  @Test func noDefaultInGlanceNoticesSource() throws {
    let source = try SourceTree.read("Packages/PulseApp/Sources/Glance/Actions/GlanceNotices.swift")
    #expect(!source.contains("default:"))
    #expect(!source.contains("default :"))
  }

  // MARK: LiveActivityNoticePosting

  @Test func appliedPostsAcknowledgedByYou() async throws {
    let rig = Rig()
    await rig.notices.postLiveActivityOutcome(.applied(nil), server: Self.server, fingerprint: Self.fingerprint,
                                              alertName: "ExampleHostDown", retryKey: .make())
    let request = try #require(rig.posting.requests.first)
    #expect(request.identifier == "pulse.glance.la.\(Self.fingerprint)")
    #expect(request.content.title == "ExampleHostDown")
    #expect(request.content.body == "Acknowledged by you")
    #expect(request.content.interruptionLevel == .passive)
    #expect(request.content.categoryIdentifier == "")
  }

  @Test func alreadyInFlightPostsNothing() async {
    let rig = Rig()
    await rig.notices.postLiveActivityOutcome(.alreadyInFlight, server: Self.server, fingerprint: Self.fingerprint,
                                              alertName: "ExampleHostDown", retryKey: .make())
    #expect(rig.posting.requests.isEmpty)
  }

  @Test func failurePostsTargetedNotice() async throws {
    let rig = Rig(nickname: "Example")
    let key = IdempotencyKey.make()
    await rig.notices.postLiveActivityOutcome(.unreachable, server: Self.server, fingerprint: Self.fingerprint,
                                              alertName: "ExampleHostDown", retryKey: key)
    let request = try #require(rig.posting.requests.first)
    #expect(request.identifier == "pulse.glance.notice.\(Self.fingerprint).PULSE_ACK")
    #expect(request.content.title == "ExampleHostDown")
    #expect(request.content.subtitle == "Acknowledge")
    #expect(request.content.body == WriteOutcomeText.failureText(.unreachable, server: "Example")?.text)
    let info = try #require(GlanceNoticeInfo(userInfo: request.content.userInfo))
    #expect(info.retryKey == key)
    #expect(info.action == .ack)
    #expect(info.server == GlanceServerKey(Self.server))
  }

  @Test func followProblemPassiveNoCategoryEmptyUserInfo() async throws {
    let rig = Rig(nickname: "Example")
    await rig.notices.postFollowProblem(.unpaired, server: Self.server, fingerprint: Self.fingerprint,
                                        alertName: "ExampleHostDown")
    let request = try #require(rig.posting.requests.first)
    #expect(request.identifier == "pulse.glance.follow.\(Self.fingerprint)")
    #expect(request.content.title == "ExampleHostDown")
    #expect(request.content.body == String(localized: GlanceStrings.followFailure(.unpaired, server: "Example")))
    #expect(request.content.interruptionLevel == .passive)
    #expect(request.content.sound == nil)
    #expect(request.content.categoryIdentifier == "")
    #expect(request.content.userInfo.isEmpty)
  }
}

/// Reads this process's own `glance` log entries. Presence checks only.
enum GlanceLogReader {
  /// Waits up to 5 s for an entry written since `start` whose message contains `fragment`.
  static func contains(_ fragment: String, since start: Date) async throws -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now + .seconds(5)
    repeat {
      let store = try OSLogStore(scope: .currentProcessIdentifier)
      let found = try store.getEntries(at: store.position(date: start))
        .compactMap { $0 as? OSLogEntryLog }
        .contains { $0.category == LogCategory.glance.rawValue && $0.composedMessage.contains(fragment) }
      if found { return true }
      try await Task.sleep(for: .milliseconds(50))
    } while clock.now < deadline
    return false
  }
}
