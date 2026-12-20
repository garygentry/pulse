import Foundation
import NotificationsCore
import Synchronization
import Testing
import UserNotifications
@testable import Notifications

/// Records the order of completion and sink calls, and the captured responses.
final class CaptureRecorder: Sendable {
  private let state = Mutex<(events: [String], responses: [CapturedResponse])>(([], []))
  var events: [String] { state.withLock { $0.events } }
  var responses: [CapturedResponse] { state.withLock { $0.responses } }
  func note(_ event: String) { state.withLock { $0.events.append(event) } }
  func record(_ response: CapturedResponse) {
    state.withLock {
      $0.events.append("sink")
      $0.responses.append(response)
    }
  }
}

@Suite("NotificationDelegate capture")
struct NotificationDelegateCaptureTests {
  static let deliveredAt = Date(timeIntervalSince1970: 1_800_000_000)
  static var alert: [AnyHashable: Any] { [
    "aps": ["alert": ["title": "ExampleHostDown", "body": "b"], "sound": "default"],
    "pulse": ["v": 1, "kind": "alert",
              "target": ["screen": "alert", "fingerprint": "0000000000000001"],
              "alert": ["fingerprint": "0000000000000001", "severity": "critical", "status": "firing"]],
  ] }

  func make() -> (NotificationDelegate, CaptureRecorder) {
    let recorder = CaptureRecorder()
    return (NotificationDelegate { recorder.record($0) }, recorder)
  }

  @Test("The completion handler runs before the sink")
  func completionBeforeSink() {
    let (delegate, recorder) = make()
    delegate.capture(userInfo: Self.alert, deliveredAt: Self.deliveredAt,
                     actionIdentifier: UNNotificationDefaultActionIdentifier) { recorder.note("completion") }
    #expect(recorder.events == ["completion", "sink"])
  }

  @Test("deliveredAt reaches the interpreted notification")
  func deliveredAtPropagated() throws {
    let (delegate, recorder) = make()
    delegate.capture(userInfo: Self.alert, deliveredAt: Self.deliveredAt,
                     actionIdentifier: UNNotificationDefaultActionIdentifier) {}
    let response = try #require(recorder.responses.first)
    #expect(response.notification.deliveredAt == Self.deliveredAt)
    #expect(response.notification == PayloadInterpreter.interpret(userInfo: Self.alert, deliveredAt: Self.deliveredAt))
  }

  @Test("Sequences increase in arrival order")
  func sequencesIncrease() {
    let (delegate, recorder) = make()
    for _ in 0..<5 {
      delegate.capture(userInfo: Self.alert, deliveredAt: Self.deliveredAt, actionIdentifier: "x") {}
    }
    #expect(recorder.responses.map(\.sequence) == [1, 2, 3, 4, 5])
  }

  @Test("Action identifiers map to open, dismiss and custom")
  func actionMappings() {
    #expect(ResponseAction(identifier: UNNotificationDefaultActionIdentifier) == .open)
    #expect(ResponseAction(identifier: UNNotificationDismissActionIdentifier) == .dismiss)
    #expect(ResponseAction(identifier: "PULSE_ACK") == .custom("PULSE_ACK"))
    let (delegate, recorder) = make()
    delegate.capture(userInfo: Self.alert, deliveredAt: Self.deliveredAt, actionIdentifier: "PULSE_ACK") {}
    #expect(recorder.responses.first?.action == .custom("PULSE_ACK"))
  }

  static func malformedInput(_ index: Int) -> [AnyHashable: Any] {
    switch index {
    case 0: [:]
    case 1: ["aps": "x"]
    case 2: ["pulse": Double.nan]
    case 3: ["pulse": Date()]
    case 4: [1: "non-string key"]
    default: ["aps": ["alert": [[[["nested"]]]]], "pulse": ["kind": 3]]
    }
  }

  @Test("A malformed userInfo gives .undecodable without trapping", arguments: 0..<6)
  func malformed(_ index: Int) throws {
    let userInfo = Self.malformedInput(index)
    let (delegate, recorder) = make()
    delegate.capture(userInfo: userInfo, deliveredAt: Self.deliveredAt,
                     actionIdentifier: UNNotificationDefaultActionIdentifier) {}
    let response = try #require(recorder.responses.first)
    #expect(response.notification.kind == .undecodable)
    #expect(response.notification.decodeOutcome == .undecodable)
  }

  // MARK: Action sink

  /// Records pending actions handed to the action sink, and keeps their completion handlers.
  final class ActionRecorder: Sendable {
    private let state = Mutex<(pending: [PendingAction], completions: [@Sendable () -> Void])>(([], []))
    var pending: [PendingAction] { state.withLock { $0.pending } }
    var completions: [@Sendable () -> Void] { state.withLock { $0.completions } }
    func receive(_ action: PendingAction, _ completion: @escaping @Sendable () -> Void) {
      state.withLock {
        $0.pending.append(action)
        $0.completions.append(completion)
      }
    }
  }

  func makeWithActions() -> (NotificationDelegate, CaptureRecorder, ActionRecorder) {
    let recorder = CaptureRecorder()
    let actions = ActionRecorder()
    let delegate = NotificationDelegate(sink: { recorder.record($0) },
                                        actionSink: { actions.receive($0, $1) })
    return (delegate, recorder, actions)
  }

  @Test("With an action sink, a custom action does not complete in capture")
  func customActionWithActionSinkDoesNotCompleteInCapture() throws {
    let (delegate, recorder, actions) = makeWithActions()
    delegate.capture(userInfo: Self.alert, deliveredAt: Self.deliveredAt,
                     actionIdentifier: "PULSE_ACK") { recorder.note("completion") }
    #expect(recorder.events.isEmpty)
    #expect(recorder.responses.isEmpty)
    let pending = try #require(actions.pending.first)
    #expect(actions.pending.count == 1)
    #expect(pending.actionIdentifier == "PULSE_ACK")
    #expect(pending.notification == PayloadInterpreter.interpret(userInfo: Self.alert, deliveredAt: Self.deliveredAt))
    #expect(pending.tapResponse.action == .custom("PULSE_ACK"))
    #expect(pending.tapResponse.sequence == pending.sequence)
    actions.completions.first?()
    #expect(recorder.events == ["completion"])
  }

  @Test("Open and dismiss still complete before the sink when an action sink is set",
        arguments: [UNNotificationDefaultActionIdentifier, UNNotificationDismissActionIdentifier])
  func openAndDismissStillCompleteFirstWithActionSink(_ identifier: String) {
    let (delegate, recorder, actions) = makeWithActions()
    delegate.capture(userInfo: Self.alert, deliveredAt: Self.deliveredAt,
                     actionIdentifier: identifier) { recorder.note("completion") }
    #expect(recorder.events == ["completion", "sink"])
    #expect(actions.pending.isEmpty)
  }

  @Test("userText, request and thread identifiers are copied into the pending action")
  func userTextRequestAndThreadIdentifiersCopied() throws {
    let (delegate, _, actions) = makeWithActions()
    let received = ContinuousClock.now
    delegate.capture(userInfo: Self.alert, deliveredAt: Self.deliveredAt, actionIdentifier: "PULSE_SILENCE_1H",
                     requestIdentifier: "request-1", threadIdentifier: "thread-1",
                     userText: "Planned maintenance window", receivedAt: received) {}
    let pending = try #require(actions.pending.first)
    #expect(pending.userText == "Planned maintenance window")
    #expect(pending.requestIdentifier == "request-1")
    #expect(pending.threadIdentifier == "thread-1")
    #expect(pending.receivedAt == received)
    #expect(pending.deliveredAt == Self.deliveredAt)
    let captured = pending.captured(attribution: .pushOff)
    #expect(captured.userText == "Planned maintenance window")
    #expect(captured.requestIdentifier == "request-1")
    #expect(captured.threadIdentifier == "thread-1")
    #expect(captured.attribution == .pushOff)
  }

  @Test("userInfoJSON is nil for malformed inputs 2–4, without trapping", arguments: 2...4)
  func userInfoJSONNilForMalformedInputs2to4WithoutTrapping(_ index: Int) throws {
    let userInfo = Self.malformedInput(index)
    let (delegate, recorder, actions) = makeWithActions()
    delegate.capture(userInfo: userInfo, deliveredAt: Self.deliveredAt,
                     actionIdentifier: UNNotificationDefaultActionIdentifier) {}
    #expect(try #require(recorder.responses.first).userInfoJSON == nil)
    delegate.capture(userInfo: userInfo, deliveredAt: Self.deliveredAt, actionIdentifier: "PULSE_ACK") {}
    let pending = try #require(actions.pending.first)
    #expect(pending.userInfoJSON == nil)
    #expect(pending.captured(attribution: nil).userInfo().isEmpty)
  }

  @Test("userInfo round-trips through CapturedActionResponse")
  func userInfoRoundTripsThroughCapturedActionResponse() throws {
    let (delegate, recorder, actions) = makeWithActions()
    delegate.capture(userInfo: Self.alert, deliveredAt: Self.deliveredAt, actionIdentifier: "PULSE_ACK") {}
    let pending = try #require(actions.pending.first)
    let json = try #require(pending.userInfoJSON)
    let userInfo = pending.captured(attribution: nil).userInfo()
    let original = Self.alert as NSDictionary
    #expect((userInfo as NSDictionary).isEqual(original))
    // The same bytes are carried on a plain tap.
    delegate.capture(userInfo: Self.alert, deliveredAt: Self.deliveredAt,
                     actionIdentifier: UNNotificationDefaultActionIdentifier) {}
    #expect(try #require(recorder.responses.first).userInfoJSON == json)
    // Keys are sorted.
    let text = try #require(String(data: json, encoding: .utf8))
    let aps = try #require(text.range(of: "\"aps\""))
    let pulse = try #require(text.range(of: "\"pulse\""))
    #expect(aps.lowerBound < pulse.lowerBound)
    #expect(UserInfoJSON.decode(nil).isEmpty)
    #expect(UserInfoJSON.decode(Data("not json".utf8)).isEmpty)
  }
}
