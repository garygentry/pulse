import NotificationsCore
import Testing
@testable import Notifications

/// One (origin, state) row: the starting state, the request, and the expected decision and resulting state.
struct CoalescerRow: Sendable, CustomTestStringConvertible {
  let origin: RefreshCoalescer.Origin
  let inFlight: Bool
  let queued: Bool
  /// The follow-up already recorded (only reachable while in flight).
  let followUp: RefreshReason?
  let decision: RefreshCoalescer.Decision
  let afterInFlight: Bool
  let afterQueued: Bool
  let afterFollowUp: RefreshReason?

  var testDescription: String {
    "\(origin) inFlight=\(inFlight) queued=\(queued) followUp=\(followUp?.rawValue ?? "nil") → \(decision)"
  }

  /// Builds the starting state through the public API only.
  func start() -> RefreshCoalescer {
    var c = RefreshCoalescer()
    if queued { _ = c.request(.activation, origin: .activation) }
    if inFlight { c.began() }
    if let followUp { _ = c.request(followUp, origin: .demand) }
    return c
  }
}

@Suite("RefreshCoalescer")
struct RefreshCoalescerTests {
  /// The request is always `.preferencesChanged`; an existing follow-up is `.tokenChanged`, so latest-wins shows.
  nonisolated static let rows: [CoalescerRow] = [
    // activation
    .init(origin: .activation, inFlight: false, queued: false, followUp: nil, decision: .enqueue,
          afterInFlight: false, afterQueued: true, afterFollowUp: nil),
    .init(origin: .activation, inFlight: false, queued: true, followUp: nil, decision: .skipped,
          afterInFlight: false, afterQueued: true, afterFollowUp: nil),
    .init(origin: .activation, inFlight: true, queued: false, followUp: nil, decision: .skipped,
          afterInFlight: true, afterQueued: false, afterFollowUp: nil),
    .init(origin: .activation, inFlight: true, queued: true, followUp: nil, decision: .skipped,
          afterInFlight: true, afterQueued: true, afterFollowUp: nil),
    .init(origin: .activation, inFlight: true, queued: false, followUp: .tokenChanged, decision: .skipped,
          afterInFlight: true, afterQueued: false, afterFollowUp: .tokenChanged),
    .init(origin: .activation, inFlight: true, queued: true, followUp: .tokenChanged, decision: .skipped,
          afterInFlight: true, afterQueued: true, afterFollowUp: .tokenChanged),
    // demand
    .init(origin: .demand, inFlight: false, queued: false, followUp: nil, decision: .enqueue,
          afterInFlight: false, afterQueued: true, afterFollowUp: nil),
    .init(origin: .demand, inFlight: false, queued: true, followUp: nil, decision: .absorbed,
          afterInFlight: false, afterQueued: true, afterFollowUp: nil),
    .init(origin: .demand, inFlight: true, queued: false, followUp: nil, decision: .followUp,
          afterInFlight: true, afterQueued: false, afterFollowUp: .preferencesChanged),
    .init(origin: .demand, inFlight: true, queued: true, followUp: nil, decision: .followUp,
          afterInFlight: true, afterQueued: true, afterFollowUp: .preferencesChanged),
    .init(origin: .demand, inFlight: true, queued: false, followUp: .tokenChanged, decision: .followUp,
          afterInFlight: true, afterQueued: false, afterFollowUp: .preferencesChanged),
    .init(origin: .demand, inFlight: true, queued: true, followUp: .tokenChanged, decision: .followUp,
          afterInFlight: true, afterQueued: true, afterFollowUp: .preferencesChanged),
  ]

  @Test("The table covers every origin × reachable state")
  func tableIsComplete() {
    // A follow-up exists only while in flight (finished clears it), so 6 reachable states per origin.
    #expect(Self.rows.count == 12)
    let keys = Set(Self.rows.map { "\($0.origin)-\($0.inFlight)-\($0.queued)-\($0.followUp != nil)" })
    #expect(keys.count == 12)
  }

  @Test("request decides per origin and state", arguments: rows)
  func requestTable(_ row: CoalescerRow) {
    var c = row.start()
    #expect(c.inFlight == row.inFlight)
    #expect(c.queued == row.queued)
    #expect(c.followUpReason == row.followUp)
    let decision = c.request(.preferencesChanged, origin: row.origin)
    #expect(decision == row.decision)
    #expect(c.inFlight == row.afterInFlight)
    #expect(c.queued == row.afterQueued)
    #expect(c.followUpReason == row.afterFollowUp)
    #expect(c.followUpNeeded == (row.afterFollowUp != nil))
    #expect(c.isBusy == (row.afterInFlight || row.afterQueued))
  }

  @Test("finished returns the latest follow-up once and marks it queued")
  func finishedReturnsLatestFollowUpOnce() {
    var c = RefreshCoalescer()
    #expect(c.request(.activation, origin: .activation) == .enqueue)
    c.dequeued()
    c.began()
    #expect(c.request(.tokenChanged, origin: .demand) == .followUp)
    #expect(c.request(.capabilityReturned, origin: .demand) == .followUp)
    #expect(c.finished() == .capabilityReturned)
    #expect(!c.inFlight)
    #expect(c.queued)
    #expect(!c.followUpNeeded)
    // The follow-up job runs and finishes with nothing new requested.
    c.dequeued()
    c.began()
    #expect(c.finished() == nil)
    #expect(c == RefreshCoalescer())
  }

  @Test("finished with no follow-up returns nil and leaves nothing queued")
  func finishedWithoutFollowUp() {
    var c = RefreshCoalescer()
    c.began()
    #expect(c.finished() == nil)
    #expect(!c.isBusy)
  }

  @Test("dequeued clears queued so the next request enqueues again")
  func dequeuedClearsQueued() {
    var c = RefreshCoalescer()
    #expect(c.request(.retry, origin: .activation) == .enqueue)
    #expect(c.queued)
    c.dequeued()
    #expect(!c.queued)
    #expect(!c.isBusy)
    #expect(c.request(.tokenChanged, origin: .demand) == .enqueue)
  }

  @Test("Activation requests are skipped while queued or in flight")
  func activationSkippedWhileBusy() {
    var c = RefreshCoalescer()
    #expect(c.request(.activation, origin: .activation) == .enqueue)
    #expect(c.request(.background, origin: .activation) == .skipped)
    c.dequeued()
    c.began()
    #expect(c.request(.environmentUnknown, origin: .activation) == .skipped)
    #expect(!c.followUpNeeded)
    #expect(c.finished() == nil)
    #expect(c.request(.activation, origin: .activation) == .enqueue)
  }
}
