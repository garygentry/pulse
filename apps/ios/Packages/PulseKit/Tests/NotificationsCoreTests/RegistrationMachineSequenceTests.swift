import Foundation
import NotificationsCore
import PulseKit
import Testing

/// One sequence: start state, events in order, and the expected final state and concatenated effects.
struct MachineSequence: Sendable, CustomTestStringConvertible {
  let name: String
  let start: PushState
  let events: [PushEvent]
  let final: PushState
  let effects: [PushEffect]

  var testDescription: String { name }

  /// Feeds every event, returning each intermediate state (start first) and the concatenated effects.
  func run() -> (states: [PushState], effects: [PushEffect]) {
    var states = [start]
    var effects: [PushEffect] = []
    for event in events {
      let (next, produced) = RegistrationMachine.reduce(states[states.count - 1], event)
      states.append(next)
      effects += produced
    }
    return (states, effects)
  }

  nonisolated static let all: [MachineSequence] = {
    typealias F = MachineFixtures
    let a = F.a, b = F.b
    func s(_ phase: PushState.Phase, _ server: PushServerKey?, _ generation: UInt64) -> PushState {
      PushState(server: server, generation: generation, phase: phase)
    }
    let enableEffects: [PushEffect] = [
      .redeem(server: b), .appendEpoch(b), .publish(.enabled(b)), .register(.redeemed),
    ]
    func moveEffects(warning: Bool) -> [PushEffect] {
      [.unregister(a)] + F.released(a, warning: warning)
        + [.publish(.moved(from: a, to: nil)), .redeem(server: b)]
        + [.appendEpoch(b), .publish(.enabled(b)), .register(.redeemed)]
    }
    return [
      MachineSequence(
        name: "Enable", start: .initial,
        events: [.redeemRequested(server: b, mode: .fresh), .redeemFinished(.redeemed), .registrationFinished(.ok)],
        final: s(.registered, b, 1), effects: enableEffects),
      MachineSequence(
        name: "Enable, first PUT fails", start: .initial,
        events: [
          .redeemRequested(server: b, mode: .fresh), .redeemFinished(.redeemed),
          .registrationFinished(.transient(.unreachable)),
        ],
        final: s(.registered, b, 1), effects: enableEffects),
      MachineSequence(
        name: "Re-pair, old reachable", start: s(.registered, b, 1),
        events: [
          .redeemRequested(server: b, mode: .repair), .oldReleased(unregisterSucceeded: true),
          .redeemFinished(.redeemed),
        ],
        final: s(.registering, b, 2),
        effects: [.unregister(b)] + F.released(b) + [.publish(.moved(from: b, to: nil)), .redeem(server: b)]
          + [.appendEpoch(b), .publish(.enabled(b)), .register(.redeemed)]),
      MachineSequence(
        name: "Re-pair, redeem refused", start: s(.registered, b, 1),
        events: [
          .redeemRequested(server: b, mode: .repair), .oldReleased(unregisterSucceeded: true),
          .redeemFinished(.tokenRefused),
        ],
        final: s(.off, nil, 3),
        effects: [.unregister(b)] + F.released(b) + [.publish(.moved(from: b, to: nil)), .redeem(server: b)]),
      MachineSequence(
        name: "Move, A reachable", start: s(.registered, a, 4),
        events: [
          .redeemRequested(server: b, mode: .move(from: a)), .oldReleased(unregisterSucceeded: true),
          .redeemFinished(.redeemed),
        ],
        final: s(.registering, b, 5), effects: moveEffects(warning: false)),
      MachineSequence(
        name: "Move, A unreachable", start: s(.registered, a, 4),
        events: [
          .redeemRequested(server: b, mode: .move(from: a)), .oldReleased(unregisterSucceeded: false),
          .redeemFinished(.redeemed),
        ],
        final: s(.registering, b, 5), effects: moveEffects(warning: true)),
      MachineSequence(
        name: "Move, B refuses", start: s(.registered, a, 4),
        events: [
          .redeemRequested(server: b, mode: .move(from: a)), .oldReleased(unregisterSucceeded: true),
          .redeemFinished(.capReached),
        ],
        final: s(.off, nil, 6),
        effects: [.unregister(a)] + F.released(a) + [.publish(.moved(from: a, to: nil)), .redeem(server: b)]),
      MachineSequence(
        name: "Turn off, DELETE ok", start: s(.registered, a, 1),
        events: [.turnOffRequested, .unregisterFinished(succeeded: true)],
        final: s(.off, nil, 2), effects: [.unregister(a)] + F.released(a) + [.publish(.turnedOff(a))]),
      MachineSequence(
        name: "Turn off, DELETE fails", start: s(.registered, a, 1),
        events: [.turnOffRequested, .unregisterFinished(succeeded: false)],
        final: s(.off, nil, 2),
        effects: [.unregister(a)] + F.released(a, warning: true) + [.publish(.turnedOff(a))]),
      MachineSequence(
        name: "Revoke on refresh", start: s(.registered, a, 1),
        events: [.refreshRequested(.activation), .registrationFinished(.revoked)],
        final: s(.off, nil, 2),
        effects: [.register(.activation)] + F.released(a) + [.postRemovedNotice(a), .publish(.revoked(a))]),
      MachineSequence(
        name: "Revoke on DELETE (turn off)", start: s(.registered, a, 1),
        events: [
          .turnOffRequested,
          .unregisterFinished(succeeded: RefusalMapping.unregisterSucceeded(.revoked)),
        ],
        final: s(.off, nil, 2), effects: [.unregister(a)] + F.released(a) + [.publish(.turnedOff(a))]),
      MachineSequence(
        name: "Capability lost and regained", start: s(.registered, a, 1),
        events: [
          .capabilityChanged(a, hasPush: false), .refreshRequested(.activation),
          .capabilityChanged(a, hasPush: true), .registrationFinished(.ok),
        ],
        final: s(.registered, a, 1),
        effects: [.setSuspended(true), .setSuspended(false), .register(.capabilityReturned)]),
      MachineSequence(
        name: "405 on PUT", start: s(.registering, a, 1),
        events: [.registrationFinished(.capabilityLost)],
        final: s(.suspended, a, 1), effects: [.setSuspended(true)]),
      MachineSequence(
        name: "Server removal", start: s(.registered, a, 1),
        events: [.removalPrepared(a, unregisterSucceeded: false)],
        final: s(.off, nil, 2), effects: F.released(a, warning: true) + [.publish(.serverRemoved(a))]),
      MachineSequence(
        name: "Removal of another server", start: s(.registered, a, 1),
        events: [.removalPrepared(b, unregisterSucceeded: true)],
        final: s(.registered, a, 1), effects: []),
    ]
  }()
}

@Suite struct RegistrationMachineSequenceTests {
  @Test("The sequence table covers every listed sequence")
  func tableIsComplete() {
    #expect(MachineSequence.all.count == 15)
    #expect(Set(MachineSequence.all.map(\.name)).count == MachineSequence.all.count)
  }

  @Test("Sequence", arguments: MachineSequence.all)
  func sequence(_ sequence: MachineSequence) {
    let (states, effects) = sequence.run()
    #expect(states.last == sequence.final)
    #expect(effects == sequence.effects)
  }

  @Test("No effect ever publishes moved with a non-nil target")
  func movedNeverHasTarget() {
    for sequence in MachineSequence.all {
      for effect in sequence.run().effects {
        if case .publish(.moved(_, let to)) = effect { #expect(to == nil, "\(sequence.name)") }
      }
    }
  }
}
