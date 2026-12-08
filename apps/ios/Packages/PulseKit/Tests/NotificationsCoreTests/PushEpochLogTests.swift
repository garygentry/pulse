import Foundation
import NotificationsCore
import Testing

enum EpochFixtures {
  static let a = PushServerKey(raw: UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!)
  static let b = PushServerKey(raw: UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!)
  static let c = PushServerKey(raw: UUID(uuidString: "00000000-0000-0000-0000-00000000000C")!)

  static let t0 = Date(timeIntervalSince1970: 1_000_000)
  static let t1 = Date(timeIntervalSince1970: 1_001_000)
  /// The redeem that follows the release of a move, a few seconds after `t1`.
  static let t1Prime = Date(timeIntervalSince1970: 1_001_005)
  static let t2 = Date(timeIntervalSince1970: 1_002_000)
  static let t3 = Date(timeIntervalSince1970: 1_003_000)
  static let t4 = Date(timeIntervalSince1970: 1_004_000)

  static func at(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: seconds) }

  static func isNonDecreasing(_ log: [PushEpoch]) -> Bool {
    zip(log, log.dropFirst()).allSatisfy { $0.since <= $1.since }
  }
}

@Suite struct EpochLogAppendTests {
  typealias F = EpochFixtures

  @Test("Appending to an empty log gives one entry")
  func empty() {
    let epoch = PushEpoch(server: F.a, since: F.t0)
    #expect(PushEpochLog.appending(epoch, to: []) == [epoch])
  }

  @Test("In-order appends keep every entry unchanged")
  func inOrder() {
    let first = PushEpoch(server: F.a, since: F.t0)
    let second = PushEpoch(server: nil, since: F.t1)
    let third = PushEpoch(server: F.b, since: F.t2)
    let log = PushEpochLog.appending(third, to: PushEpochLog.appending(second, to: [first]))
    #expect(log == [first, second, third])
  }

  @Test("An older epoch is clamped to the last entry's since")
  func outOfOrderClamp() {
    let log = PushEpochLog.appending(PushEpoch(server: F.b, since: F.t0), to: [PushEpoch(server: F.a, since: F.t2)])
    #expect(log == [PushEpoch(server: F.a, since: F.t2), PushEpoch(server: F.b, since: F.t2)])
  }

  @Test("Equal since is allowed and not de-duplicated")
  func equalSince() {
    let release = PushEpoch(server: nil, since: F.t1)
    let repair = PushEpoch(server: F.b, since: F.t1)
    #expect(PushEpochLog.appending(repair, to: [release]) == [release, repair])
    #expect(PushEpochLog.appending(release, to: [release]) == [release, release])
  }

  @Test("Capacity is 16")
  func capacity() {
    #expect(PushEpochLog.capacity == 16)
  }

  static func log(count: Int) -> [PushEpoch] {
    (0..<count).reduce(into: [PushEpoch]()) { log, index in
      let server = index.isMultiple(of: 2) ? F.a : nil
      log = PushEpochLog.appending(PushEpoch(server: server, since: F.at(Double(index) * 10)), to: log)
    }
  }

  @Test("15, 16 and 17 entries: trimmed to 16, dropping from the front", arguments: [15, 16, 17])
  func trim(count: Int) {
    let log = Self.log(count: count)
    #expect(log.count == min(count, 16))
    #expect(log.last?.since == F.at(Double(count - 1) * 10))
    let firstKept = max(0, count - 16)
    #expect(log.first?.since == F.at(Double(firstKept) * 10))
  }

  @Test("The 17th entry drops exactly the first")
  func seventeenthDropsFirst() {
    let sixteen = Self.log(count: 16)
    let added = PushEpoch(server: F.b, since: F.at(1_000))
    let seventeen = PushEpochLog.appending(added, to: sixteen)
    #expect(seventeen == Array(sixteen.dropFirst()) + [added])
  }

  @Test("The log stays non-decreasing after any appends")
  func staysNonDecreasing() {
    // A deterministic mix of forward and backward dates, longer than the capacity.
    let offsets: [TimeInterval] = [50, 10, 70, 70, 20, 90, 0, 100, 30, 110, 110, 5, 120, 60, 130, 1, 140, 40, 150, 2]
    var log: [PushEpoch] = []
    for (index, offset) in offsets.enumerated() {
      let server: PushServerKey? = [F.a, F.b, nil][index % 3]
      log = PushEpochLog.appending(PushEpoch(server: server, since: F.at(offset)), to: log)
      #expect(EpochFixtures.isNonDecreasing(log), "after append \(index)")
      #expect(log.count <= PushEpochLog.capacity)
    }
    #expect(log.count == 16)
  }
}

@Suite struct EpochSeedTests {
  typealias F = EpochFixtures

  @Test("Empty log with a current server seeds {current, distantPast}")
  func emptyWithCurrent() {
    #expect(PushEpochLog.seeded([], current: F.a) == [PushEpoch(server: F.a, since: .distantPast)])
  }

  @Test("Empty log with no current server stays empty")
  func emptyWithoutCurrent() {
    #expect(PushEpochLog.seeded([], current: nil) == [])
  }

  @Test("A non-empty log is unchanged")
  func nonEmpty() {
    let log = [PushEpoch(server: F.b, since: F.t0), PushEpoch(server: nil, since: F.t1)]
    #expect(PushEpochLog.seeded(log, current: F.a) == log)
    #expect(PushEpochLog.seeded(log, current: nil) == log)
  }
}

@Suite struct AttributionTests {
  typealias F = EpochFixtures

  static func attribute(_ at: Date, _ epochs: [PushEpoch], current: PushServerKey?,
                        saved: Set<PushServerKey> = [EpochFixtures.a, EpochFixtures.b]) -> PushAttribution {
    PushEpochLog.attribute(deliveredAt: at, epochs: epochs, current: current, saved: saved)
  }

  // MARK: Table rows

  @Test("Empty log, current saved → pushServer(current)")
  func emptyCurrentSaved() {
    #expect(Self.attribute(F.t0, [], current: F.a) == .pushServer(F.a))
  }

  @Test("Empty log, current not saved → pushOff")
  func emptyCurrentUnsaved() {
    #expect(Self.attribute(F.t0, [], current: F.c) == .pushOff)
  }

  @Test("Empty log, no current → pushOff")
  func emptyNoCurrent() {
    #expect(Self.attribute(F.t0, [], current: nil) == .pushOff)
  }

  @Test("Every epoch later than deliveredAt → pushOff, whatever current is", arguments: [nil, EpochFixtures.a])
  func allLater(current: PushServerKey?) {
    let log = [PushEpoch(server: F.a, since: F.t1)]
    #expect(Self.attribute(F.t0, log, current: current) == .pushOff)
  }

  @Test("Epoch in force has no server → pushOff", arguments: [nil, EpochFixtures.a])
  func nilEpoch(current: PushServerKey?) {
    let log = [PushEpoch(server: F.a, since: F.t0), PushEpoch(server: nil, since: F.t1)]
    #expect(Self.attribute(F.t2, log, current: current) == .pushOff)
  }

  @Test("{S}, current S, saved → pushServer(S)")
  func sameServerSaved() {
    #expect(Self.attribute(F.t1, [PushEpoch(server: F.a, since: F.t0)], current: F.a) == .pushServer(F.a))
  }

  @Test("{S}, current S, not saved → formerServer(S)")
  func sameServerUnsaved() {
    #expect(Self.attribute(F.t1, [PushEpoch(server: F.a, since: F.t0)], current: F.a, saved: []) == .formerServer(F.a))
  }

  @Test("{S}, current T or nil → formerServer(S), saved or not",
        arguments: [EpochFixtures.b, nil] as [PushServerKey?], [true, false])
  func otherCurrent(current: PushServerKey?, sSaved: Bool) {
    let saved: Set<PushServerKey> = sSaved ? [F.a, F.b] : [F.b]
    let log = [PushEpoch(server: F.a, since: F.t0)]
    #expect(Self.attribute(F.t1, log, current: current, saved: saved) == .formerServer(F.a))
  }

  // MARK: epochInForce

  @Test("epochInForce: greatest since <= at, ties to the later entry, nil when none")
  func epochInForce() {
    let log = [PushEpoch(server: F.a, since: F.t0), PushEpoch(server: nil, since: F.t1),
               PushEpoch(server: F.b, since: F.t1)]
    #expect(PushEpochLog.epochInForce(at: F.t0 - 1, in: log) == nil)
    #expect(PushEpochLog.epochInForce(at: F.t0, in: log) == log[0])
    #expect(PushEpochLog.epochInForce(at: F.t1, in: log) == log[2])
    #expect(PushEpochLog.epochInForce(at: F.t4, in: []) == nil)
  }

  @Test("epochInForce is defined for an out-of-order log")
  func epochInForceOutOfOrder() {
    let log = [PushEpoch(server: F.b, since: F.t2), PushEpoch(server: F.a, since: F.t0),
               PushEpoch(server: nil, since: F.t3)]
    #expect(PushEpochLog.epochInForce(at: F.t1, in: log) == log[1])
    #expect(PushEpochLog.epochInForce(at: F.t2, in: log) == log[0])
    #expect(PushEpochLog.epochInForce(at: F.t4, in: log) == log[2])
  }

  // MARK: Worked examples

  static let moveAndTurnOff = [
    PushEpoch(server: EpochFixtures.a, since: EpochFixtures.t0),
    PushEpoch(server: nil, since: EpochFixtures.t1),
    PushEpoch(server: EpochFixtures.b, since: EpochFixtures.t1Prime),
    PushEpoch(server: nil, since: EpochFixtures.t3),
  ]

  @Test("Enable, move, turn off")
  func enableMoveTurnOff() {
    let log = Self.moveAndTurnOff
    #expect(Self.attribute(F.t0 - 1, log, current: nil) == .pushOff)
    #expect(Self.attribute(F.t0 + 1, log, current: nil) == .formerServer(F.a))
    #expect(Self.attribute(F.t1 + 1, log, current: nil) == .pushOff)
    #expect(Self.attribute(F.t2, log, current: nil) == .formerServer(F.b))
    #expect(Self.attribute(F.t4, log, current: nil) == .pushOff)
  }

  @Test("The same log before the turn-off")
  func beforeTurnOff() {
    let log = Array(Self.moveAndTurnOff.prefix(3))
    #expect(Self.attribute(F.t2, log, current: F.b) == .pushServer(F.b))
    #expect(Self.attribute(F.t0 + 1, log, current: F.b) == .formerServer(F.a))
  }

  @Test("Re-pair same server")
  func repairSameServer() {
    let log = [PushEpoch(server: F.a, since: F.t0), PushEpoch(server: nil, since: F.t1),
               PushEpoch(server: F.a, since: F.t1Prime)]
    #expect(Self.attribute(F.t0 + 1, log, current: F.a) == .pushServer(F.a))
    #expect(Self.attribute(F.t1 + 1, log, current: F.a) == .pushOff)
    #expect(Self.attribute(F.t2, log, current: F.a) == .pushServer(F.a))
  }

  @Test("Server no longer saved")
  func serverNoLongerSaved() {
    let before = [PushEpoch(server: F.a, since: F.t0)]
    #expect(Self.attribute(F.t0 + 1, before, current: F.a, saved: []) == .formerServer(F.a))
    let after = PushEpochLog.appending(PushEpoch(server: nil, since: F.t2), to: before)
    #expect(Self.attribute(F.t0 + 1, after, current: nil, saved: []) == .formerServer(F.a))
    #expect(Self.attribute(F.t2 + 1, after, current: nil, saved: []) == .pushOff)
  }

  @Test("Reinstall: a seeded log attributes every delivery to the located server",
        arguments: [Date.distantPast, EpochFixtures.t0, EpochFixtures.t4])
  func reinstall(at: Date) {
    let log = PushEpochLog.seeded([], current: F.a)
    #expect(log == [PushEpoch(server: F.a, since: .distantPast)])
    #expect(Self.attribute(at, log, current: F.a) == .pushServer(F.a))
  }

  @Test("Clock moved back: the clamped later entry wins")
  func clockMovedBack() {
    let log = PushEpochLog.appending(PushEpoch(server: F.b, since: F.t0), to: [PushEpoch(server: F.a, since: F.t2)])
    #expect(log == [PushEpoch(server: F.a, since: F.t2), PushEpoch(server: F.b, since: F.t2)])
    #expect(Self.attribute(F.t3, log, current: F.b) == .pushServer(F.b))
  }

  @Test("Trim: a delivery before the new first entry is pushOff")
  func trim() {
    let sixteen = EpochLogAppendTests.log(count: 16)
    let dropped = sixteen[0]
    let trimmed = PushEpochLog.appending(PushEpoch(server: F.a, since: F.at(1_000)), to: sixteen)
    #expect(trimmed.count == 16)
    let deliveredAt = dropped.since + 1
    #expect(deliveredAt < trimmed[0].since)
    #expect(Self.attribute(deliveredAt, trimmed, current: F.a) == .pushOff)
    // Before the trim the same delivery attributed to A.
    #expect(Self.attribute(deliveredAt, sixteen, current: F.a) == .pushServer(F.a))
  }
}
