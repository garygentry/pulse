import Foundation
import NotificationsCore
import PulseKit
import Testing

/// Keys and builders shared by the registration machine suites.
enum MachineFixtures {
  static let a = PushServerKey(raw: UUID(uuidString: "00000000-0000-0000-0000-0000000000A1")!)
  static let b = PushServerKey(raw: UUID(uuidString: "00000000-0000-0000-0000-0000000000B1")!)
  static let c = PushServerKey(raw: UUID(uuidString: "00000000-0000-0000-0000-0000000000C1")!)

  /// The incoming generation of every transition row.
  static let g: UInt64 = 7

  static func state(_ phase: PushState.Phase, _ server: PushServerKey?, _ generation: UInt64 = g) -> PushState {
    PushState(server: server, generation: generation, phase: phase)
  }

  /// The shared release tail, written out so the rows stay independent of the production helper.
  static func released(_ s: PushServerKey, warning: Bool = false) -> [PushEffect] {
    [.deleteAttachments(s), .appendEpoch(nil), .cleanUp] + (warning ? [.recordWarning(oldServer: s)] : [])
  }

  static let refusals: [RedeemOutcome] = [
    .tokenRefused, .capReached, .rateLimited, .pushUnavailable, .notSetUp, .unreachable, .timedOut, .serverError,
  ]
}

/// One data row of the transition table: `row` is the table row it covers.
struct TransitionRow: Sendable, CustomTestStringConvertible {
  let row: Int
  let note: String
  let state: PushState
  let event: PushEvent
  let expectedState: PushState
  let expectedEffects: [PushEffect]

  var testDescription: String { "row \(row): \(note)" }

  /// A row that leaves the state unchanged with no effects.
  static func noop(_ row: Int, _ note: String, _ state: PushState, _ event: PushEvent) -> TransitionRow {
    TransitionRow(row: row, note: note, state: state, event: event, expectedState: state, expectedEffects: [])
  }
}

@Suite struct RegistrationMachineTransitionTests {
  typealias F = MachineFixtures
  static let a = F.a, b = F.b, c = F.c, g = F.g

  nonisolated static let rows: [TransitionRow] = {
    func s(_ phase: PushState.Phase, _ server: PushServerKey?, _ generation: UInt64 = F.g) -> PushState {
      F.state(phase, server, generation)
    }
    var rows: [TransitionRow] = []
    func add(_ row: Int, _ note: String, _ state: PushState, _ event: PushEvent, _ next: PushState,
             _ effects: [PushEffect] = []) {
      rows.append(TransitionRow(row: row, note: note, state: state, event: event, expectedState: next,
                                expectedEffects: effects))
    }
    func noop(_ row: Int, _ note: String, _ state: PushState, _ event: PushEvent) {
      rows.append(.noop(row, note, state, event))
    }

    // 1–3: located while idle.
    add(1, "registered → none", s(.registered, a), .located(nil, suspended: false), s(.off, nil, g + 1))
    add(1, "suspended → none", s(.suspended, a), .located(nil, suspended: true), s(.off, nil, g + 1))
    add(1, "off → none", s(.off, nil), .located(nil, suspended: false), s(.off, nil))
    add(2, "off → A", s(.off, nil), .located(a, suspended: false), s(.registered, a, g + 1))
    add(2, "registered A → A", s(.registered, a), .located(a, suspended: false), s(.registered, a))
    add(2, "suspended A → A", s(.suspended, a), .located(a, suspended: false), s(.registered, a))
    add(2, "registered B → A", s(.registered, b), .located(a, suspended: false), s(.registered, a, g + 1))
    add(3, "off → A suspended", s(.off, nil), .located(a, suspended: true), s(.suspended, a, g + 1))
    add(3, "registered A → A suspended", s(.registered, a), .located(a, suspended: true), s(.suspended, a))
    add(3, "registered B → A suspended", s(.registered, b), .located(a, suspended: true), s(.suspended, a, g + 1))

    // 4: located while busy.
    noop(4, "redeeming", s(.redeeming(.fresh), b), .located(a, suspended: false))
    noop(4, "redeeming move", s(.redeeming(.move(from: a)), b), .located(nil, suspended: false))
    noop(4, "registering", s(.registering, a), .located(nil, suspended: false))
    noop(4, "turning off", s(.off, a), .located(a, suspended: false))

    // 5–7: accepted redeem requests.
    add(5, "fresh", s(.off, nil), .redeemRequested(server: b, mode: .fresh), s(.redeeming(.fresh), b, g + 1),
        [.redeem(server: b)])
    for phase: PushState.Phase in [.registered, .registering, .suspended] {
      add(6, "repair from \(phase)", s(phase, b), .redeemRequested(server: b, mode: .repair),
          s(.redeeming(.repair), b, g + 1), [.unregister(b)])
      add(7, "move from \(phase)", s(phase, a), .redeemRequested(server: b, mode: .move(from: a)),
          s(.redeeming(.move(from: a)), b, g + 1), [.unregister(a)])
    }

    // 8: stale requests.
    noop(8, "repair with no push server", s(.off, nil), .redeemRequested(server: b, mode: .repair))
    noop(8, "fresh while paired", s(.registered, a), .redeemRequested(server: b, mode: .fresh))
    noop(8, "move from the wrong server", s(.registered, a), .redeemRequested(server: b, mode: .move(from: c)))
    noop(8, "fresh for the current server", s(.registered, b), .redeemRequested(server: b, mode: .fresh))
    noop(8, "move to the current server", s(.registered, a), .redeemRequested(server: a, mode: .move(from: a)))

    // 9: redeeming or turning off.
    noop(9, "redeeming fresh", s(.redeeming(.fresh), b), .redeemRequested(server: c, mode: .move(from: b)))
    noop(9, "redeeming repair", s(.redeeming(.repair), b), .redeemRequested(server: b, mode: .repair))
    noop(9, "redeeming move", s(.redeeming(.move(from: a)), b), .redeemRequested(server: b, mode: .repair))
    noop(9, "turning off", s(.off, a), .redeemRequested(server: a, mode: .repair))

    // 10–12: old pairing released.
    add(10, "repair ok", s(.redeeming(.repair), b), .oldReleased(unregisterSucceeded: true),
        s(.redeeming(.fresh), b), F.released(b) + [.publish(.moved(from: b, to: nil)), .redeem(server: b)])
    add(10, "repair failed", s(.redeeming(.repair), b), .oldReleased(unregisterSucceeded: false),
        s(.redeeming(.fresh), b),
        F.released(b, warning: true) + [.publish(.moved(from: b, to: nil)), .redeem(server: b)])
    add(11, "move ok", s(.redeeming(.move(from: a)), b), .oldReleased(unregisterSucceeded: true),
        s(.redeeming(.fresh), b), F.released(a) + [.publish(.moved(from: a, to: nil)), .redeem(server: b)])
    add(11, "move failed", s(.redeeming(.move(from: a)), b), .oldReleased(unregisterSucceeded: false),
        s(.redeeming(.fresh), b),
        F.released(a, warning: true) + [.publish(.moved(from: a, to: nil)), .redeem(server: b)])
    noop(12, "redeeming fresh", s(.redeeming(.fresh), b), .oldReleased(unregisterSucceeded: true))
    noop(12, "registered", s(.registered, a), .oldReleased(unregisterSucceeded: true))
    noop(12, "off", s(.off, nil), .oldReleased(unregisterSucceeded: false))
    noop(12, "turning off", s(.off, a), .oldReleased(unregisterSucceeded: true))

    // 13–16: redemption ended.
    add(13, "redeemed", s(.redeeming(.fresh), b), .redeemFinished(.redeemed), s(.registering, b),
        [.appendEpoch(b), .publish(.enabled(b)), .register(.redeemed)])
    add(14, "storage failed", s(.redeeming(.fresh), b), .redeemFinished(.storageFailed), s(.off, nil, g + 1),
        [.unregister(b), .deleteAttachments(b)])
    for outcome in F.refusals {
      add(15, "refusal \(outcome)", s(.redeeming(.fresh), b), .redeemFinished(outcome), s(.off, nil, g + 1))
    }
    noop(16, "redeeming repair", s(.redeeming(.repair), b), .redeemFinished(.redeemed))
    noop(16, "redeeming move", s(.redeeming(.move(from: a)), b), .redeemFinished(.tokenRefused))
    noop(16, "registered", s(.registered, a), .redeemFinished(.redeemed))
    noop(16, "off", s(.off, nil), .redeemFinished(.storageFailed))

    // 17–18: refresh.
    add(17, "registered", s(.registered, a), .refreshRequested(.activation), s(.registering, a),
        [.register(.activation)])
    add(17, "registered, preferences", s(.registered, a), .refreshRequested(.preferencesChanged), s(.registering, a),
        [.register(.preferencesChanged)])
    noop(18, "registering", s(.registering, a), .refreshRequested(.activation))
    noop(18, "suspended", s(.suspended, a), .refreshRequested(.activation))
    noop(18, "redeeming", s(.redeeming(.fresh), b), .refreshRequested(.retry))
    noop(18, "off", s(.off, nil), .refreshRequested(.background))
    noop(18, "turning off", s(.off, a), .refreshRequested(.tokenChanged))

    // 19–23: registration ended.
    add(19, "ok", s(.registering, a), .registrationFinished(.ok), s(.registered, a))
    add(20, "transient", s(.registering, a), .registrationFinished(.transient(.unreachable)), s(.registered, a))
    add(20, "transient apns", s(.registering, a), .registrationFinished(.transient(.apnsUnavailable)),
        s(.registered, a))
    add(21, "capability lost", s(.registering, a), .registrationFinished(.capabilityLost), s(.suspended, a),
        [.setSuspended(true)])
    for phase: PushState.Phase in [.registering, .suspended] {
      add(22, "revoked in \(phase)", s(phase, a), .registrationFinished(.revoked), s(.off, nil, g + 1),
          F.released(a) + [.postRemovedNotice(a), .publish(.revoked(a))])
    }
    noop(23, "registered ok", s(.registered, a), .registrationFinished(.ok))
    noop(23, "registered revoked", s(.registered, a), .registrationFinished(.revoked))
    noop(23, "suspended ok", s(.suspended, a), .registrationFinished(.ok))
    noop(23, "suspended capability lost", s(.suspended, a), .registrationFinished(.capabilityLost))
    noop(23, "off revoked", s(.off, nil), .registrationFinished(.revoked))
    noop(23, "turning off revoked", s(.off, a), .registrationFinished(.revoked))
    noop(23, "redeeming revoked", s(.redeeming(.fresh), b), .registrationFinished(.revoked))

    // 24–25: turn off.
    for phase: PushState.Phase in [.registered, .registering, .suspended] {
      add(24, "from \(phase)", s(phase, a), .turnOffRequested, s(.off, a), [.unregister(a)])
    }
    noop(25, "off", s(.off, nil), .turnOffRequested)
    noop(25, "turning off", s(.off, a), .turnOffRequested)
    noop(25, "redeeming", s(.redeeming(.move(from: a)), b), .turnOffRequested)

    // 26–27: turn-off DELETE ended.
    add(26, "ok", s(.off, a), .unregisterFinished(succeeded: true), s(.off, nil, g + 1),
        F.released(a) + [.publish(.turnedOff(a))])
    add(26, "failed", s(.off, a), .unregisterFinished(succeeded: false), s(.off, nil, g + 1),
        F.released(a, warning: true) + [.publish(.turnedOff(a))])
    noop(27, "off after storage failure", s(.off, nil), .unregisterFinished(succeeded: true))
    noop(27, "registered", s(.registered, a), .unregisterFinished(succeeded: false))
    noop(27, "redeeming", s(.redeeming(.repair), b), .unregisterFinished(succeeded: true))

    // 28–30: removal.
    let removalPhases: [PushState.Phase] = [
      .registered, .registering, .suspended, .off, .redeeming(.fresh), .redeeming(.repair),
    ]
    for phase in removalPhases {
      add(28, "ok in \(phase)", s(phase, a), .removalPrepared(a, unregisterSucceeded: true), s(.off, nil, g + 1),
          F.released(a) + [.publish(.serverRemoved(a))])
    }
    add(28, "failed", s(.registered, a), .removalPrepared(a, unregisterSucceeded: false), s(.off, nil, g + 1),
        F.released(a, warning: true) + [.publish(.serverRemoved(a))])
    add(29, "move target removed, ok", s(.redeeming(.move(from: a)), b), .removalPrepared(b, unregisterSucceeded: true),
        s(.registered, a, g + 1))
    add(29, "move target removed, failed", s(.redeeming(.move(from: a)), b),
        .removalPrepared(b, unregisterSucceeded: false), s(.registered, a, g + 1))
    noop(30, "another server", s(.registered, a), .removalPrepared(b, unregisterSucceeded: true))
    noop(30, "no push server", s(.off, nil), .removalPrepared(a, unregisterSucceeded: false))
    noop(30, "move source during move", s(.redeeming(.move(from: a)), b), .removalPrepared(a, unregisterSucceeded: true))

    // 31–33: capability.
    add(31, "registered", s(.registered, a), .capabilityChanged(a, hasPush: false), s(.suspended, a),
        [.setSuspended(true)])
    add(31, "registering", s(.registering, a), .capabilityChanged(a, hasPush: false), s(.suspended, a),
        [.setSuspended(true)])
    add(32, "suspended", s(.suspended, a), .capabilityChanged(a, hasPush: true), s(.registering, a),
        [.setSuspended(false), .register(.capabilityReturned)])
    noop(33, "registered regained", s(.registered, a), .capabilityChanged(a, hasPush: true))
    noop(33, "suspended lost", s(.suspended, a), .capabilityChanged(a, hasPush: false))
    noop(33, "another server", s(.registered, a), .capabilityChanged(b, hasPush: false))
    noop(33, "off", s(.off, nil), .capabilityChanged(a, hasPush: true))
    noop(33, "turning off", s(.off, a), .capabilityChanged(a, hasPush: false))
    noop(33, "redeeming", s(.redeeming(.fresh), a), .capabilityChanged(a, hasPush: false))
    return rows
  }()

  @Test("Every row of the transition table has at least one data row")
  func tableIsComplete() {
    #expect(!Self.rows.isEmpty)
    #expect(Set(Self.rows.map(\.row)) == Set(1...33))
  }

  @Test("Transition", arguments: rows)
  func transition(_ row: TransitionRow) {
    let (next, effects) = RegistrationMachine.reduce(row.state, row.event)
    #expect(next == row.expectedState)
    #expect(effects == row.expectedEffects)
  }

  @Test("pairingMode classifies the token's server against the current push server")
  func pairingMode() {
    #expect(RegistrationMachine.pairingMode(for: Self.b, current: nil) == .fresh)
    #expect(RegistrationMachine.pairingMode(for: Self.b, current: Self.b) == .repair)
    #expect(RegistrationMachine.pairingMode(for: Self.b, current: Self.a) == .move(from: Self.a))
  }

  @Test("The initial state is off with no server at generation zero")
  func initial() {
    #expect(PushState.initial == PushState(server: nil, generation: 0, phase: .off))
  }
}
