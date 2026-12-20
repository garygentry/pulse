import Foundation
import NotificationsCore
import PulseKit
import PulseTestSupport
import Testing
@preconcurrency import UserNotifications
@testable import Notifications

/// Records every platform touch of an injected `NotificationsEntryPoint`, in order. Never touches `.shared`.
@MainActor
final class EntryPointRecorder {
  enum Step: Equatable {
    case centerDelegate
    case backgroundHandler
    case categories(Set<String>)
    case remoteRegistration
  }

  var steps: [Step] = []
  var lastCategories: Set<UNNotificationCategory> = []
  var programmerErrors: [String] = []
  var backgroundHandler: (@MainActor (any BackgroundRefreshTask) -> Void)?
  let suite = DefaultsSuite()

  func make() -> NotificationsEntryPoint {
    NotificationsEntryPoint(
      clock: TestClock(), hold: Timing.tapReadinessHold, defaults: suite.defaults(),
      setCenterDelegate: { [unowned self] _ in steps.append(.centerDelegate) },
      setLaunchCategories: { [unowned self] categories in
        steps.append(.categories(Set(categories.map(\.identifier))))
        lastCategories = categories
      },
      registerBackgroundTask: { [unowned self] handler in
        steps.append(.backgroundHandler)
        backgroundHandler = handler
      },
      onProgrammerError: { [unowned self] message in programmerErrors.append(message) })
  }

  func launch(_ entry: NotificationsEntryPoint) {
    entry.applicationDidFinishLaunching(registerForRemoteNotifications: { [unowned self] in
      steps.append(.remoteRegistration)
    })
  }
}

private struct APNsFailure: Error {}

@MainActor
@Suite("EntryPointTests", .timeLimit(.minutes(1)))
struct EntryPointTests {
  private static let token = Data(repeating: 0, count: 32)
  private static let tokenHex = String(repeating: "0", count: 64)

  @Test("a token before fill is forwarded on fill, and the buffer is adopted")
  func tokenBeforeFillForwardedOnFill() async throws {
    let h = try await CoordinatorHarness.start()
    let recorder = EntryPointRecorder()
    let entry = recorder.make()
    entry.didReceiveAPNsToken(Self.token)
    #expect(h.controller.apnsTokenHex == nil)
    entry.fill(h.coordinator)
    #expect(entry.coordinator === h.coordinator)
    #expect(h.coordinator.responseBuffer === entry.responses)
    #expect(h.controller.apnsTokenHex == Self.tokenHex)
    await h.stop()
  }

  @Test("a token then a failure forwards only the failure")
  func tokenThenFailureForwardsOnlyFailure() async throws {
    let h = try await CoordinatorHarness.start()
    let entry = EntryPointRecorder().make()
    let waiter = Task { @MainActor in await h.controller.tokenWaiter.wait(.seconds(30)) }
    #expect(await mainEventually { h.controller.tokenWaiter.waiterCount == 1 })
    entry.didReceiveAPNsToken(Self.token)
    entry.didFailAPNs(APNsFailure())
    entry.fill(h.coordinator)
    // The failure resumed the pending waiter with nil, and no token reached the controller.
    #expect(await waiter.value == nil)
    #expect(h.controller.apnsTokenHex == nil)
    await h.stop()
  }

  @Test("callbacks pass through after fill")
  func passThroughAfterFill() async throws {
    let h = try await CoordinatorHarness.start()
    let entry = EntryPointRecorder().make()
    entry.fill(h.coordinator)
    entry.didReceiveAPNsToken(Self.token)
    #expect(h.controller.apnsTokenHex == Self.tokenHex)

    let waiter = Task { @MainActor in await h.controller.tokenWaiter.wait(.seconds(30)) }
    #expect(await mainEventually { h.controller.tokenWaiter.waiterCount == 1 })
    entry.didFailAPNs(APNsFailure())
    #expect(await waiter.value == nil)
    await h.stop()
  }

  @Test("a background task launched before fill is run on fill, and passes through after")
  func backgroundTaskBufferedThenForwarded() async throws {
    let h = try await CoordinatorHarness.start()
    let recorder = EntryPointRecorder()
    let entry = recorder.make()
    recorder.launch(entry)
    let handler = try #require(recorder.backgroundHandler)
    let early = StubBackgroundTask()
    handler(early)
    await drainMainActor()
    #expect(early.completions.isEmpty)
    entry.fill(h.coordinator)
    #expect(await mainWithin(seconds: 20) { early.completions.count == 1 })

    let late = StubBackgroundTask()
    handler(late)
    #expect(await mainWithin(seconds: 20) { late.completions.count == 1 })
    #expect(early.completions == [true])
    #expect(late.completions == [true])
    await h.stop()
  }

  @Test("launch order: delegate, background handler, four categories; no remote registration without push")
  func launchOrder() {
    let recorder = EntryPointRecorder()
    recorder.launch(recorder.make())
    defer { recorder.suite.remove() }
    let ids = Set(NotificationCategoryID.allCases.map(\.rawValue))
    #expect(ids.count == 4)
    #expect(recorder.steps == [.centerDelegate, .backgroundHandler, .categories(ids)])
  }

  @Test("launch registers for remote notifications last when the last epoch names a server")
  func launchRegistersWhenPushWasOn() throws {
    let recorder = EntryPointRecorder()
    try Self.write(epochs: [PushEpoch(server: PushServerKey(raw: UUID()), since: Date(timeIntervalSince1970: 100))],
                   to: recorder.suite.defaults())
    recorder.launch(recorder.make())
    defer { recorder.suite.remove() }
    #expect(recorder.steps.count == 4)
    #expect(recorder.steps.last == .remoteRegistration)
  }

  @Test("pushWasEnabled truth table")
  func pushWasEnabledTruthTable() throws {
    let key = PushServerKey(raw: UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!)
    let t0 = Date(timeIntervalSince1970: 100)
    let t1 = Date(timeIntervalSince1970: 200)
    let rows: [(String, (UserDefaults) throws -> Void, Bool)] = [
      ("missing", { _ in }, false),
      ("undecodable", { $0.set(Data("not json".utf8), forKey: PushDefaults.key) }, false),
      ("wrong type", { $0.set("text", forKey: PushDefaults.key) }, false),
      ("empty log", { try Self.write(epochs: [], to: $0) }, false),
      ("last epoch off", { try Self.write(epochs: [PushEpoch(server: key, since: t0), PushEpoch(server: nil, since: t1)],
                                          to: $0) }, false),
      ("last epoch on", { try Self.write(epochs: [PushEpoch(server: key, since: t0)], to: $0) }, true),
      ("off then on", { try Self.write(epochs: [PushEpoch(server: nil, since: t0), PushEpoch(server: key, since: t1)],
                                       to: $0) }, true),
    ]
    #expect(!rows.isEmpty)
    for (name, seed, expected) in rows {
      let suite = DefaultsSuite()
      defer { suite.remove() }
      try seed(suite.defaults())
      #expect(NotificationsEntryPoint.pushWasEnabled(in: suite.defaults()) == expected, "\(name)")
    }
  }

  @Test("a second fill with a different coordinator hits the programmer-error hook; the same one is a no-op")
  func refill() async throws {
    let a = try await CoordinatorHarness.start()
    let b = try await CoordinatorHarness.start()
    let recorder = EntryPointRecorder()
    let entry = recorder.make()
    entry.fill(a.coordinator)
    entry.fill(a.coordinator)
    #expect(recorder.programmerErrors.isEmpty)
    #expect(entry.coordinator === a.coordinator)

    entry.fill(b.coordinator)
    #expect(recorder.programmerErrors.count == 1)
    #expect(entry.coordinator === a.coordinator)
    #expect(b.coordinator.responseBuffer == nil)
    await a.stop()
    await b.stop()
  }

  @Test("launch categories come from launchContributors")
  func launchCategoriesFromLaunchContributors() throws {
    let recorder = EntryPointRecorder()
    let entry = recorder.make()
    defer { recorder.suite.remove() }
    entry.launchContributors = { [ActionContributor(category: .alertFiring, identifiers: ["PULSE_ACK"])] }
    recorder.launch(entry)
    let ids = Set(NotificationCategoryID.allCases.map(\.rawValue))
    #expect(recorder.steps == [.centerDelegate, .backgroundHandler, .categories(ids)])
    let byID = Dictionary(uniqueKeysWithValues: recorder.lastCategories.map { ($0.identifier, $0) })
    #expect(try #require(byID["PULSE_ALERT_FIRING"]).actions.map(\.identifier) == ["PULSE_ACK"])
    for id in ids.subtracting(["PULSE_ALERT_FIRING"]) {
      #expect(try #require(byID[id]).actions.isEmpty, "\(id)")
    }
  }

  @Test("fill adopts the action gate beside the response buffer")
  func fillAdoptsTheGate() async throws {
    let h = try await CoordinatorHarness.start()
    let entry = EntryPointRecorder().make()
    #expect(h.coordinator.actionGate == nil)
    entry.fill(h.coordinator)
    #expect(h.coordinator.actionGate === entry.actions)
    #expect(h.coordinator.responseBuffer === entry.responses)
    await h.stop()
  }

  @Test("a responder registered before fill reaches the gate on fill")
  func responderRegisteredBeforeFillReachesGate() async throws {
    let h = try await CoordinatorHarness.start()
    let entry = EntryPointRecorder().make()
    let responder = ActionResponseGateTests.Responder("PULSE_ACK")
    h.coordinator.register(actionResponder: responder)
    #expect(entry.actions.responders.isEmpty)
    entry.fill(h.coordinator)
    #expect(entry.actions.responders.count == 1)
    #expect(entry.actions.responders.first as? ActionResponseGateTests.Responder === responder)
    await h.stop()
  }

  @Test("a responder registered after fill reaches the gate at once")
  func responderRegisteredAfterFillReachesGate() async throws {
    let h = try await CoordinatorHarness.start()
    let entry = EntryPointRecorder().make()
    entry.fill(h.coordinator)
    let first = ActionResponseGateTests.Responder("PULSE_ACK")
    let second = ActionResponseGateTests.Responder("PULSE_SILENCE_1H")
    h.coordinator.register(actionResponder: first)
    h.coordinator.register(actionResponder: second)
    #expect(entry.actions.responders.compactMap { ($0 as? ActionResponseGateTests.Responder)?.identifier }
      == ["PULSE_ACK", "PULSE_SILENCE_1H"])
    await h.stop()
  }

  @Test("debugDeliverAction runs the real capture path and returns after the completion handler")
  func debugDeliverActionReturnsAfterCompletion() async throws {
    let h = try await CoordinatorHarness.start()
    let entry = EntryPointRecorder().make()
    entry.fill(h.coordinator)
    let responder = ActionResponseGateTests.Responder("PULSE_ACK")
    h.coordinator.register(actionResponder: responder)
    entry.actions.markReady { _ in .pushOff }
    await entry.debugDeliverAction(userInfo: [:], requestIdentifier: "req-1",
                                   deliveredAt: Date(timeIntervalSince1970: 1_000),
                                   actionIdentifier: "PULSE_ACK", userText: "reason text")
    let handled = try #require(responder.handled.first)
    #expect(responder.handled.count == 1)
    #expect(handled.requestIdentifier == "req-1")
    #expect(handled.userText == "reason text")
    #expect(handled.attribution == .pushOff)
    await h.stop()
  }

  private static func write(epochs: [PushEpoch], to defaults: UserDefaults) throws {
    var value = PushDefaults.empty
    value.epochs = epochs
    defaults.set(try PushRecordCoding.encoder().encode(value), forKey: PushDefaults.key)
  }
}
