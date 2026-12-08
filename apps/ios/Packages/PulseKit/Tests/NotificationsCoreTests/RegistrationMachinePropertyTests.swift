import Foundation
import NotificationsCore
import PulseKit
import Testing

/// The generation rule: it changes exactly when `server` changes or an accepted re-pair request arrives, and then by
/// one (wrapping).
enum GenerationRule {
  static func isRepair(_ event: PushEvent) -> Bool {
    if case .redeemRequested(_, .repair) = event { return true }
    return false
  }

  static func check(_ before: PushState, _ event: PushEvent, _ after: PushState) -> Bool {
    let accepted = after != before
    let shouldChange = after.server != before.server || (isRepair(event) && accepted)
    return shouldChange ? after.generation == before.generation &+ 1 : after.generation == before.generation
  }
}

@Suite struct RegistrationMachineTotalityTests {
  typealias F = MachineFixtures

  static let phases: [PushState.Phase] = [
    .off, .redeeming(.fresh), .redeeming(.repair), .redeeming(.move(from: F.c)), .registering, .registered,
    .suspended,
  ]

  /// Every phase with and without a server.
  static let states: [PushState] = phases.flatMap { phase in
    [PushState(server: nil, generation: 3, phase: phase), PushState(server: F.a, generation: 3, phase: phase)]
  }

  /// Representative events of every `PushEvent` case (`caseName` keeps this list complete).
  static let events: [PushEvent] = [
    .located(nil, suspended: false), .located(F.a, suspended: false), .located(F.b, suspended: true),
    .redeemRequested(server: F.b, mode: .fresh), .redeemRequested(server: F.a, mode: .repair),
    .redeemRequested(server: F.b, mode: .move(from: F.a)),
    .oldReleased(unregisterSucceeded: true), .oldReleased(unregisterSucceeded: false),
    .redeemFinished(.redeemed), .redeemFinished(.storageFailed), .redeemFinished(.tokenRefused),
    .refreshRequested(.activation),
    .registrationFinished(.ok), .registrationFinished(.revoked), .registrationFinished(.capabilityLost),
    .registrationFinished(.transient(.timeout)),
    .turnOffRequested,
    .unregisterFinished(succeeded: true), .unregisterFinished(succeeded: false),
    .removalPrepared(F.a, unregisterSucceeded: true), .removalPrepared(F.c, unregisterSucceeded: false),
    .capabilityChanged(F.a, hasPush: false), .capabilityChanged(F.a, hasPush: true),
  ]

  static func caseName(_ event: PushEvent) -> String {
    switch event {
    case .located: "located"
    case .redeemRequested: "redeemRequested"
    case .oldReleased: "oldReleased"
    case .redeemFinished: "redeemFinished"
    case .refreshRequested: "refreshRequested"
    case .registrationFinished: "registrationFinished"
    case .turnOffRequested: "turnOffRequested"
    case .unregisterFinished: "unregisterFinished"
    case .removalPrepared: "removalPrepared"
    case .capabilityChanged: "capabilityChanged"
    }
  }

  @Test("The events cover every PushEvent case and the states every phase")
  func inputsAreComplete() {
    #expect(Set(Self.events.map(Self.caseName)).count == 10)
    #expect(Self.states.count == 14)
  }

  @Test("Every state × event returns, and the generation follows the rule", arguments: states)
  func generationRule(_ state: PushState) {
    for event in Self.events {
      let (next, _) = RegistrationMachine.reduce(state, event)
      #expect(GenerationRule.check(state, event, next), "\(state) + \(event) → \(next)")
    }
  }

  @Test("A re-pair bumps the generation although the server is unchanged")
  func repairBumps() {
    let start = PushState(server: F.a, generation: 3, phase: .registered)
    let (next, _) = RegistrationMachine.reduce(start, .redeemRequested(server: F.a, mode: .repair))
    #expect(next.server == F.a)
    #expect(next.generation == 4)
  }

  @Test("At UInt64.max the generation wraps to 0 without trapping", arguments: states)
  func wraps(_ state: PushState) {
    let start = PushState(server: state.server, generation: .max, phase: state.phase)
    for event in Self.events {
      let (next, _) = RegistrationMachine.reduce(start, event)
      #expect(next.generation == .max || next.generation == 0)
      #expect(GenerationRule.check(start, event, next))
    }
  }

  @Test("Removal at UInt64.max wraps to 0")
  func removalWraps() {
    let start = PushState(server: F.a, generation: .max, phase: .registered)
    let (next, _) = RegistrationMachine.reduce(start, .removalPrepared(F.a, unregisterSucceeded: true))
    #expect(next == PushState(server: nil, generation: 0, phase: .off))
  }
}

@Suite struct RegistrationMachineInvariantTests {
  @Test("The sequence table is not empty")
  func nonEmpty() {
    #expect(!MachineSequence.all.isEmpty)
  }

  @Test("No redeem comes before the deleteAttachments of the server it released", arguments: MachineSequence.all)
  func releaseBeforeAcquire(_ sequence: MachineSequence) {
    let effects = sequence.run().effects
    for (i, effect) in effects.enumerated() {
      guard case .redeem = effect else { continue }
      for (j, earlier) in effects[..<i].enumerated() {
        guard case .unregister(let released) = earlier else { continue }
        let deleted = effects[(j + 1)..<i].contains(.deleteAttachments(released))
        #expect(deleted, "\(sequence.name): redeem before deleteAttachments(\(released))")
      }
    }
  }

  @Test("appendEpoch(nil) precedes every cleanUp", arguments: MachineSequence.all)
  func epochBeforeCleanUp(_ sequence: MachineSequence) {
    let effects = sequence.run().effects
    var lastCleanUp = -1
    for (i, effect) in effects.enumerated() where effect == .cleanUp {
      #expect(effects[(lastCleanUp + 1)..<i].contains(.appendEpoch(nil)), "\(sequence.name)")
      lastCleanUp = i
    }
  }

  @Test("At most one redeem per sequence", arguments: MachineSequence.all)
  func atMostOneRedeem(_ sequence: MachineSequence) {
    let redeems = sequence.run().effects.filter { if case .redeem = $0 { true } else { false } }
    #expect(redeems.count <= 1)
  }

  @Test("The generation follows the rule at every step", arguments: MachineSequence.all)
  func generationPerStep(_ sequence: MachineSequence) {
    let states = sequence.run().states
    for (i, event) in sequence.events.enumerated() {
      #expect(GenerationRule.check(states[i], event, states[i + 1]), "\(sequence.name) step \(i)")
    }
  }
}
