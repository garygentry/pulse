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
}
