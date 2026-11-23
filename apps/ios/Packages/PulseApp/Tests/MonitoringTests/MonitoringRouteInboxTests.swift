import AppShell
import ConnectionStore
import Foundation
import MonitoringCore
import Observation
import PulseKit
import PulseTestSupport
import Testing
@testable import Monitoring

/// Inbox lifecycle rules, each on its own `TestClock`. X and Y are the fixture servers; Z is an invented id.
@MainActor
@Suite("MonitoringRouteInbox")
struct MonitoringRouteInboxTests {
  let clock = TestClock()
  let inbox: MonitoringRouteInbox

  static let x = Fixtures.a.id
  static let y = Fixtures.b.id
  static let z = ServerID("ABCDEF01-2345-6789-ABCD-EF0123456789")!

  static let alertsIntent = RouteIntent.alerts(tab: .catalog, filters: FacetSelection(values: [.severity: ["critical"]]))
  static let estateIntent = RouteIntent.estate(tab: .findings)
  static let timelineIntent = RouteIntent.timeline(range: .h6, selected: "host:web01")

  init() {
    inbox = MonitoringRouteInbox(clock: clock)
  }

  /// `pending` never holds more than one entry.
  func expectAtMostOne(sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(inbox.pending.count <= 1, sourceLocation: sourceLocation)
  }

  @Test("Rule 1: same server is taken once")
  func rule1SameServer() {
    inbox.post(Self.alertsIntent, server: Self.x)
    expectAtMostOne()
    let first = inbox.take(section: .alerts, server: Self.x)
    #expect(first == Self.alertsIntent)
    let second = inbox.take(section: .alerts, server: Self.x)
    #expect(second == nil)
    #expect(inbox.pending.isEmpty)
  }

  @Test("Rule 1: another section's take does not consume the entry")
  func otherSectionTakeIsNil() {
    inbox.post(Self.estateIntent, server: Self.x)
    let wrong = inbox.take(section: .alerts, server: Self.x)
    #expect(wrong == nil)
    let right = inbox.take(section: .estate, server: Self.x)
    #expect(right == Self.estateIntent)
  }

  @Test("Rule 2: another server's take is nil and the entry stays")
  func rule2OtherServerWaits() {
    inbox.post(Self.alertsIntent, server: Self.x)
    let taken = inbox.take(section: .alerts, server: Self.y)
    #expect(taken == nil)
    #expect(inbox.pending[.alerts]?.server == Self.x)
    expectAtMostOne()
  }

  @Test("Rule 2: noteSessionBuilt for the entry's server at 9.999 s keeps it")
  func rule2KeptJustInside() async {
    inbox.post(Self.alertsIntent, server: Self.x)
    _ = inbox.take(section: .alerts, server: Self.y)
    await clock.advance(by: .milliseconds(9_999))
    inbox.noteSessionBuilt(server: Self.x)
    #expect(inbox.pending.count == 1)
    let taken = inbox.take(section: .alerts, server: Self.x)
    #expect(taken == Self.alertsIntent)
  }

  @Test("Rule 2: exactly 10 s is still within the hold")
  func rule2KeptAtExactlyHold() async {
    inbox.post(Self.alertsIntent, server: Self.x)
    await clock.advance(by: MonitoringTiming.routeIntentHold)
    inbox.noteSessionBuilt(server: Self.x)
    #expect(inbox.pending.count == 1)
    let taken = inbox.take(section: .alerts, server: Self.x)
    #expect(taken == Self.alertsIntent)
  }

  @Test("Rule 3: noteSessionBuilt for another server drops the entry")
  func rule3OtherSessionDrops() {
    inbox.post(Self.alertsIntent, server: Self.x)
    inbox.noteSessionBuilt(server: Self.z)
    #expect(inbox.pending.isEmpty)
    let taken = inbox.take(section: .alerts, server: Self.x)
    #expect(taken == nil)
  }

  @Test("Rule 3: 10 s + 1 ms expires at take")
  func rule3ExpiryViaTake() async {
    inbox.post(Self.alertsIntent, server: Self.x)
    await clock.advance(by: .seconds(10) + .milliseconds(1))
    let taken = inbox.take(section: .alerts, server: Self.x)
    #expect(taken == nil)
    #expect(inbox.pending.isEmpty)
  }

  @Test("Rule 3: 10 s + 1 ms expires at take, even for another server")
  func rule3ExpiryViaTakeOtherServer() async {
    inbox.post(Self.alertsIntent, server: Self.x)
    await clock.advance(by: .seconds(10) + .milliseconds(1))
    let taken = inbox.take(section: .alerts, server: Self.y)
    #expect(taken == nil)
    #expect(inbox.pending.isEmpty)
  }

  @Test("Rule 3: 10 s + 1 ms expires at noteSessionBuilt")
  func rule3ExpiryViaNoteSessionBuilt() async {
    inbox.post(Self.alertsIntent, server: Self.x)
    await clock.advance(by: .seconds(10) + .milliseconds(1))
    inbox.noteSessionBuilt(server: Self.x)
    #expect(inbox.pending.isEmpty)
  }

  @Test("Rule 3: a newer post for another section clears the older entry")
  func rule3NewerPostClears() {
    inbox.post(Self.alertsIntent, server: Self.x)
    inbox.post(Self.timelineIntent, server: Self.y)
    expectAtMostOne()
    #expect(inbox.pending[.alerts] == nil)
    let old = inbox.take(section: .alerts, server: Self.x)
    #expect(old == nil)
    let new = inbox.take(section: .timeline, server: Self.y)
    #expect(new == Self.timelineIntent)
  }

  @Test("Rule 3: a newer post for the same section replaces the entry")
  func newerPostSameSectionReplaces() {
    let other = RouteIntent.alerts(tab: .firing, filters: .none)
    inbox.post(Self.alertsIntent, server: Self.x)
    inbox.post(other, server: Self.x)
    expectAtMostOne()
    let taken = inbox.take(section: .alerts, server: Self.x)
    #expect(taken == other)
  }

  @Test("Rule 3: supersede clears every entry")
  func rule3SupersedeClears() {
    inbox.post(Self.estateIntent, server: Self.x)
    inbox.supersede()
    #expect(inbox.pending.isEmpty)
    let taken = inbox.take(section: .estate, server: Self.x)
    #expect(taken == nil)
  }

  @Test("V-018: confirmed at 12 s, the new session finds nothing")
  func v018SlowConfirmation() async {
    inbox.post(Self.alertsIntent, server: Self.x)
    _ = inbox.take(section: .alerts, server: Self.y)
    await clock.advance(by: .seconds(12))
    inbox.noteSessionBuilt(server: Self.x)
    let taken = inbox.take(section: .alerts, server: Self.x)
    #expect(taken == nil)
    #expect(inbox.pending.isEmpty)
  }

  @Test("Declined, then a manual switch at 15 s applies nothing")
  func declinedThenLateSwitch() async {
    inbox.post(Self.alertsIntent, server: Self.x)
    _ = inbox.take(section: .alerts, server: Self.y)
    await clock.advance(by: .seconds(15))
    inbox.noteSessionBuilt(server: Self.x)
    #expect(inbox.pending.isEmpty)
    let taken = inbox.take(section: .alerts, server: Self.x)
    #expect(taken == nil)
  }

  @Test("Residual 1: declined, then a manual switch at 5 s applies the intent")
  func residualManualSwitchWithinHold() async {
    inbox.post(Self.alertsIntent, server: Self.x)
    _ = inbox.take(section: .alerts, server: Self.y)
    await clock.advance(by: .seconds(5))
    inbox.noteSessionBuilt(server: Self.x)
    expectAtMostOne()
    let taken = inbox.take(section: .alerts, server: Self.x)
    #expect(taken == Self.alertsIntent)
  }

  @Test("postedAt is the elapsed time on the inbox clock")
  func postedAtIsElapsed() async {
    await clock.advance(by: .seconds(3))
    inbox.post(Self.estateIntent, server: Self.x)
    #expect(inbox.pending[.estate]?.postedAt == .seconds(3))
  }

  @Test("supersede on an empty inbox is a no-op")
  func supersedeOnEmptyIsNoOp() {
    let ticks = TickCounter()
    withObservationTracking {
      _ = inbox.pending
    } onChange: {
      ticks.increment()
    }
    inbox.supersede()
    #expect(ticks.count == 0)
    #expect(inbox.pending.isEmpty)
  }

  @Test("noteSessionBuilt that keeps everything causes no observation tick")
  func noteSessionBuiltKeepingIsNoOp() {
    inbox.post(Self.alertsIntent, server: Self.x)
    let ticks = TickCounter()
    withObservationTracking {
      _ = inbox.pending
    } onChange: {
      ticks.increment()
    }
    inbox.noteSessionBuilt(server: Self.x)
    #expect(ticks.count == 0)
    #expect(inbox.pending.count == 1)
  }

  @Test("V-017: a detail route for the same server supersedes an earlier list intent")
  func v017DetailSupersedes() throws {
    inbox.post(Self.alertsIntent, server: Self.x)
    let request = RouteRequest(
      path: "alert", server: Self.x, params: ["fp": "0000000000000001"], origin: .external)
    _ = try MonitoringRoutes.handle(request, inbox: inbox)
    inbox.noteSessionBuilt(server: Self.x)
    #expect(inbox.pending.isEmpty)
    let taken = inbox.take(section: .alerts, server: Self.x)
    #expect(taken == nil)
  }

  @Test("A malformed route posts nothing and keeps an earlier entry")
  func malformedKeepsEarlierEntry() {
    inbox.post(Self.estateIntent, server: Self.x)
    let request = RouteRequest(path: "alerts", server: Self.x, params: ["tab": "bogus"], origin: .external)
    #expect(throws: RouteError.invalidParameters("tab")) {
      try MonitoringRoutes.handle(request, inbox: inbox)
    }
    expectAtMostOne()
    let taken = inbox.take(section: .estate, server: Self.x)
    #expect(taken == Self.estateIntent)
  }
}

/// Counts observation change callbacks, which may arrive on any thread.
final class TickCounter: @unchecked Sendable {
  private let lock = NSLock()
  private var value = 0
  var count: Int { lock.withLock { value } }
  func increment() { lock.withLock { value += 1 } }
}
