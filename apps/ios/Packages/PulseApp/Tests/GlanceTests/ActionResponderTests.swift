import ConnectionStore
import Foundation
import GlanceCore
import MonitoringCore
import Notifications
import NotificationsCore
import PulseKit
import Synchronization
import Testing
@preconcurrency import UserNotifications
@testable import Glance

/// Preparation, sending and reporting of the four notification actions.
@MainActor @Suite struct ActionResponderTests {
  // MARK: Fakes

  /// Records every deadline and write; answers a scripted outcome.
  @MainActor final class FakeWrites: ActionWriting {
    var budgets: [Duration] = []
    var performed: [(write: AlertWrite, target: AlertWriteTarget, key: IdempotencyKey, origin: WriteOrigin)] = []
    var deadlines: [WriteDeadline] = []
    /// The deadlines handed out are offset by this, so one computed elsewhere cannot match by chance.
    static let origin: Duration = .seconds(1000)
    var outcome: WriteOutcome
    init(outcome: WriteOutcome = .applied(nil)) { self.outcome = outcome }

    func deadline(after budget: Duration) -> WriteDeadline {
      budgets.append(budget)
      return WriteDeadline(offset: Self.origin + budget)
    }

    func perform(_ write: AlertWrite, on target: AlertWriteTarget, key: IdempotencyKey, deadline: WriteDeadline,
                 origin: WriteOrigin) async -> WriteOutcome {
      performed.append((write, target, key, origin))
      deadlines.append(deadline)
      return outcome
    }

    func retryKey(after outcome: WriteOutcome, sent key: IdempotencyKey) -> IdempotencyKey {
      outcome.isStoredByServer ? ActionResponderTests.freshKey : key
    }
  }

  /// Counts begins and ends.
  @MainActor final class FakeAssertions: BackgroundAssertionProviding {
    final class Assertion: BackgroundAssertion {
      unowned let owner: FakeAssertions
      init(owner: FakeAssertions) { self.owner = owner }
      func end() { owner.ended += 1 }
    }
    var names: [String] = []
    var ended = 0
    func begin(name: String) -> any BackgroundAssertion {
      names.append(name)
      return Assertion(owner: self)
    }
  }

  /// Counts minted keys.
  final class KeyCounter: Sendable {
    private let count = Mutex(0)
    var minted: Int { count.withLock { $0 } }
    func make() -> IdempotencyKey {
      count.withLock { $0 += 1 }
      return ActionResponderTests.fixedKey
    }
  }

  @MainActor struct Rig {
    let writes: FakeWrites
    let posting: GlanceNoticesTests.RecordingPosting
    let assertions: FakeAssertions
    let keys: KeyCounter
    let responder: ActionResponder

    init(outcome: WriteOutcome = .applied(nil)) {
      let writes = FakeWrites(outcome: outcome)
      let posting = GlanceNoticesTests.RecordingPosting()
      let assertions = FakeAssertions()
      let keys = KeyCounter()
      self.writes = writes
      self.posting = posting
      self.assertions = assertions
      self.keys = keys
      let notices = GlanceNotices(posting: posting, serverName: { _ in "Example" })
      responder = ActionResponder(dependencies: .init(
        writes: writes, notices: notices, serverName: { _ in "Example" }, estateClock: { _ in .utc },
        background: assertions, now: { ActionResponderTests.now }, makeKey: { keys.make() }))
    }
  }

  // MARK: Fixtures

  nonisolated static let now = Date(timeIntervalSince1970: 1_767_225_600)
  nonisolated static let serverKey = PushServerKey(raw: UUID(uuidString: "00000000-0000-4000-8000-000000000001")!)
  nonisolated static let server = ServerID(raw: serverKey.raw)
  nonisolated static let fingerprint = "0000000000000001"
  nonisolated static let fixedKey = IdempotencyKey(validating: String(repeating: "A", count: 32))!
  nonisolated static let freshKey = IdempotencyKey(validating: String(repeating: "B", count: 32))!
  nonisolated static let rationale = "Planned maintenance window"
  nonisolated static let scope: [[String: String]] = [
    ["name": "alertname", "value": "ExampleHostDown"],
    ["name": "host", "value": "host-1.example.com"],
  ]

  /// A firing-alert payload; `alert` replaces `pulse.alert` (nil removes it).
  nonisolated static func payload(alert: [String: Any]? = alertMember()) -> Data? {
    var pulse: [String: Any] = [
      "v": 1, "kind": "alert", "collapseId": "a-\(fingerprint)",
      "target": ["screen": "alert", "fingerprint": fingerprint],
    ]
    if let alert { pulse["alert"] = alert }
    let object: [String: Any] = [
      "aps": ["alert": ["title": "ExampleHostDown", "body": "host-1.example.com is down"]], "pulse": pulse,
    ]
    return try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
  }

  nonisolated static func alertMember(fingerprint: String = fingerprint, name: Any? = "ExampleHostDown",
                                      scope: Any? = scope) -> [String: Any] {
    var alert: [String: Any] = ["fingerprint": fingerprint, "status": "firing", "severity": "critical"]
    if let name { alert["name"] = name }
    if let scope { alert["scope"] = scope }
    return alert
  }

  nonisolated static func response(_ action: GlanceActionID = .ack, text: String? = nil,
                                   attribution: PushAttribution? = .pushServer(serverKey),
                                   status: PushAlertStatus? = .firing,
                                   destination: TapDestination = .alert(fingerprint: fingerprint),
                                   json: Data? = payload(),
                                   receivedAt: ContinuousClock.Instant = .now) -> CapturedActionResponse {
    let note = InterpretedNotification(kind: .alert, title: "ExampleHostDown", body: "down", severity: .critical,
                                       status: status, destination: destination, badge: nil, deliveredAt: now,
                                       collapseId: "a-\(fingerprint)", formatVersion: 1, fallbacks: [])
    return CapturedActionResponse(actionIdentifier: action.rawValue, userText: text,
                                  requestIdentifier: "a-\(fingerprint)", threadIdentifier: "thread-1",
                                  deliveredAt: now, receivedAt: receivedAt, notification: note, userInfoJSON: json,
                                  attribution: attribution)
  }

  nonisolated static var target: NoticeTarget {
    NoticeTarget(write: AlertWriteTarget(server: server, fingerprint: fingerprint, alertName: "ExampleHostDown"),
                 key: fixedKey)
  }

  static func prepare(_ response: CapturedActionResponse) -> ActionPreparation {
    ActionResponder.prepare(response, action: GlanceActionID(rawValue: response.actionIdentifier)!, now: now,
                            makeKey: { fixedKey })
  }

  // MARK: prepare rows

  /// One pre-send failure row: its response and the preparation it must give.
  struct FailRow: Sendable, CustomStringConvertible {
    let description: String
    let response: CapturedActionResponse
    let expected: ActionPreparation
  }

  nonisolated static let failRows: [FailRow] = {
    let title = "ExampleHostDown"
    let invalid = ActionPreparation.fail(.invalidNotification, alertTitle: title, target: nil)
    return [
      FailRow(description: "notReady", response: response(attribution: nil),
              expected: .fail(.notReady, alertTitle: title, target: nil)),
      FailRow(description: "pushOff", response: response(attribution: .pushOff),
              expected: .fail(.outcome(.notPermitted(.pushOff)), alertTitle: title, target: nil)),
      FailRow(description: "formerServer", response: response(attribution: .formerServer(serverKey)),
              expected: .fail(.outcome(.notPermitted(.pushOff)), alertTitle: title, target: nil)),
      FailRow(description: "notFiring", response: response(status: .resolved), expected: invalid),
      FailRow(description: "badFingerprint",
              response: response(json: payload(alert: alertMember(fingerprint: "NOT-A-FINGERPRINT"))),
              expected: invalid),
      FailRow(description: "undecodablePulseAlert", response: response(json: payload(alert: nil)), expected: invalid),
      FailRow(description: "malformedScopeFailsWholeDecode",
              response: response(.silence1h, text: rationale,
                                 json: payload(alert: alertMember(scope: [["name": 1, "value": true]]))),
              expected: invalid),
      FailRow(description: "scopeInvalid",
              response: response(json: payload(alert: alertMember(scope: [["name": "alertname", "value": "Other"]]))),
              expected: invalid),
      FailRow(description: "fingerprintMismatch",
              response: response(json: payload(alert: alertMember(fingerprint: "0000000000000002"))),
              expected: invalid),
      FailRow(description: "silenceWithoutScope",
              response: response(.silence1h, text: rationale, json: payload(alert: alertMember(scope: nil))),
              expected: .fail(.noScope, alertTitle: title,
                              target: NoticeTarget(write: AlertWriteTarget(server: server, fingerprint: fingerprint,
                                                                           alertName: nil), key: fixedKey))),
      FailRow(description: "rationaleTooShort", response: response(.silence4h, text: "  short  "),
              expected: .fail(.outcome(.invalid(.rationaleTooShort)), alertTitle: title, target: target)),
    ]
  }()

  @Test(arguments: failRows)
  func prepareFails(_ row: FailRow) {
    #expect(Self.prepare(row.response) == row.expected)
  }

  /// Scope and window rules cannot come out of `prepare` (the scope is validated before and the durations are fixed),
  /// so the step-9 classification is pinned directly.
  @Test func scopeRuleIsInvalidNotification() {
    for rule in ActionResponder.scopeRules {
      #expect(ActionResponder.verdict([rule]) == .invalidNotification)
      #expect(ActionResponder.verdict([.rationaleTooShort, rule]) == .invalidNotification)
    }
  }

  @Test(arguments: [MutationValidator.Rule.endsAtNotFuture, .endsAtTooFar])
  func endsAtRuleIsInvalidRule(_ rule: MutationValidator.Rule) {
    #expect(ActionResponder.verdict([rule]) == .outcome(.invalid(rule)))
    #expect(ActionResponder.verdict([]) == nil)
  }

  @Test func ackPreparesWithoutNote() {
    guard case .send(let plan) = Self.prepare(Self.response(.ack)) else { Issue.record("not sent"); return }
    #expect(plan.write == .ack(note: nil))
    #expect(plan.target == Self.target)
    #expect(plan.alertTitle == "ExampleHostDown")
  }

  @Test func ackWorksWithoutScope() {
    guard case .send(let plan) = Self.prepare(Self.response(.ack, json: Self.payload(alert: Self.alertMember(scope: nil))))
    else { Issue.record("not sent"); return }
    #expect(plan.target.write.alertName == nil)
  }

  @Test func oneKeyPerAction() async {
    let rig = Rig()
    await rig.responder.handle(Self.response(.silence1h, text: Self.rationale))
    #expect(rig.keys.minted == 1)
    #expect(rig.writes.performed.map(\.key) == [Self.fixedKey])
  }

  @Test(arguments: [GlanceActionID.silence1h, .silence4h, .silence24h])
  func silenceEndsAtIsNowPlusDuration(_ action: GlanceActionID) throws {
    guard case .send(let plan) = Self.prepare(Self.response(action, text: "  \(Self.rationale)\n"))
    else { Issue.record("not sent"); return }
    let (seconds, _) = try #require(action.silenceDuration).components
    let matchers = Self.scope.map { SilenceMatcherInput(name: $0["name"]!, value: $0["value"]!) }
    #expect(plan.write == .silence(matchers: matchers, endsAt: Self.now.addingTimeInterval(TimeInterval(seconds)),
                                   rationale: Self.rationale))
  }

  // MARK: handle

  @Test func deadlineIsWriteDeadlineMinusElapsedFromReceipt() async throws {
    let rig = Rig()
    await rig.responder.handle(Self.response(receivedAt: .now - .seconds(1)))
    let budget = try #require(rig.writes.budgets.first)
    #expect(budget <= .milliseconds(3000))
    #expect(budget > .milliseconds(2500))
    // The write gets exactly that deadline.
    #expect(rig.writes.deadlines == [WriteDeadline(offset: FakeWrites.origin + budget)])

    let late = Rig()
    await late.responder.handle(Self.response(receivedAt: .now - .seconds(10)))
    #expect(late.writes.budgets == [.zero])
  }

  @Test func originIsNotificationAction() async {
    let rig = Rig()
    await rig.responder.handle(Self.response(.silence24h, text: Self.rationale))
    #expect(rig.writes.performed.map(\.origin) == [.notificationAction])
    #expect(rig.writes.performed.first?.target == Self.target.write)
  }

  @Test func appliedReposts() async throws {
    let rig = Rig(outcome: .applied(nil))
    await rig.responder.handle(Self.response(.ack))
    let request = try #require(rig.posting.requests.first)
    #expect(rig.posting.requests.count == 1)
    #expect(request.identifier == "a-\(Self.fingerprint)")
    #expect(request.content.body == "Acknowledged by you")
    #expect(request.content.interruptionLevel == .passive)
  }

  @Test func alreadyInFlightPostsNothing() async {
    let rig = Rig(outcome: .alreadyInFlight)
    await rig.responder.handle(Self.response(.ack))
    #expect(rig.writes.performed.count == 1)
    #expect(rig.posting.requests.isEmpty)
  }

  @Test(arguments: [WriteOutcome.timedOut, .unreachable, .refused(.crossOrigin), .refused(.server(.deviceUnauthorized)),
                    .notPermitted(.noDevice), .failed(.alertNotFiring), .invalid(.rationaleTooShort)])
  func otherOutcomesPostOneNotice(_ outcome: WriteOutcome) async throws {
    let rig = Rig(outcome: outcome)
    await rig.responder.handle(Self.response(.ack))
    #expect(rig.writes.performed.count == 1)
    let request = try #require(rig.posting.requests.first)
    #expect(rig.posting.requests.count == 1)
    #expect(request.identifier == "pulse.glance.notice.\(Self.fingerprint).PULSE_ACK")
    #expect(request.content.body == GlanceNotices.reason(.outcome(outcome), serverName: "Example", opensAlert: true))
    let info = try #require(GlanceNoticeInfo(userInfo: request.content.userInfo))
    // Never a key the server would answer with the same failure.
    #expect(info.retryKey == (outcome.isStoredByServer ? Self.freshKey : Self.fixedKey))
  }

  @Test(arguments: failRows)
  func noWriteOnAnyPreSendFailure(_ row: FailRow) async {
    let rig = Rig()
    await rig.responder.handle(row.response)
    #expect(rig.writes.performed.isEmpty)
    #expect(rig.writes.budgets.isEmpty)
    #expect(rig.posting.requests.count == 1)
    #expect(rig.keys.minted <= 1)
  }

  @Test func backgroundAssertionBegunAndEndedOnce() async {
    for response in [Self.response(.ack), Self.response(attribution: nil)] {
      let rig = Rig()
      await rig.responder.handle(response)
      #expect(rig.assertions.names == ["pulse.glance.action"])
      #expect(rig.assertions.ended == 1)
    }
    let unknown = Rig()
    let other = CapturedActionResponse(
      actionIdentifier: "PULSE_OTHER", userText: nil, requestIdentifier: "x", threadIdentifier: "",
      deliveredAt: Self.now, receivedAt: .now, notification: Self.response().notification, userInfoJSON: nil,
      attribution: nil)
    await unknown.responder.handle(other)
    #expect(unknown.assertions.names.isEmpty)
    #expect(unknown.posting.requests.isEmpty)
  }

  @Test func claimsExactlyTheFourIdentifiers() {
    let rig = Rig()
    for action in GlanceActionID.allCases {
      #expect(rig.responder.claims(actionIdentifier: action.rawValue))
    }
    #expect(GlanceActionID.allCases.count == 4)
    for other in ["", "pulse_ack", "PULSE_ALERT_FIRING", "PULSE_SILENCE_2H",
                  UNNotificationDefaultActionIdentifier, UNNotificationDismissActionIdentifier] {
      #expect(!rig.responder.claims(actionIdentifier: other))
    }
  }

  // MARK: Payload reader

  @Test func payloadReaderReadsTheContractFixture() throws {
    let json = #"{"aps":{"alert":{"body":"b","title":"t"}},"pulse":{"alert":{"fingerprint":"0000000000000006","name":"ExampleHostDown","scope":[{"name":"alertname","value":"ExampleHostDown"}],"severity":"critical","status":"firing"},"collapseId":"a-0000000000000006","kind":"alert","target":{"fingerprint":"0000000000000006","screen":"alert"},"v":1}}"#
    let info = try #require(GlancePayloadReader.alertInfo(Data(json.utf8)))
    #expect(info.name == "ExampleHostDown")
    #expect(info.scope == [SilenceMatcherInput(name: "alertname", value: "ExampleHostDown")])
    #expect(GlancePayloadReader.alertInfo(nil) == nil)
    #expect(GlancePayloadReader.alertInfo(Data("{".utf8)) == nil)
    #expect(GlancePayloadReader.alertInfo(Self.payload(alert: Self.alertMember(scope: "nope"))) == nil)
    #expect(GlancePayloadReader.alertInfo(Self.payload(alert: Self.alertMember(scope: nil))) != nil)
  }

  /// The server is not known yet, so the notice carries the delivered payload and a tap opens the alert from it.
  @Test func notReadyNoticeOpensTheAlert() async throws {
    let rig = Rig()
    let response = Self.response(.ack, attribution: nil)
    await rig.responder.handle(response)
    let request = try #require(rig.posting.requests.first)
    #expect(request.identifier == "pulse.glance.notice.\(Self.fingerprint).PULSE_ACK")
    #expect(request.content.body == "Pulse was still starting, so nothing was sent. Open the alert to try again.")
    #expect(request.content.categoryIdentifier == "")
    let sent = try JSONSerialization.data(withJSONObject: request.content.userInfo, options: [.sortedKeys])
    #expect(sent == Self.payload())
  }
}
