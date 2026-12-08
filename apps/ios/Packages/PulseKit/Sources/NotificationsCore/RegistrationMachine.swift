import Foundation
import PulseKit

/// The relationship of an incoming pairing token to the current push server.
public enum PairingMode: Sendable, Equatable {
  /// No push server yet: nothing to release.
  case fresh
  /// The token is for the current push server: its old pairing is released first.
  case repair
  /// The token is for another server: the current push server is released first.
  case move(from: PushServerKey)
}

/// Why a refresh was triggered. Logged as the `reason` field.
public enum RefreshReason: String, Sendable, Equatable {
  case redeemed, tokenChanged, preferencesChanged, capabilityReturned, activation, background, retry, environmentUnknown
}

/// The machine's view of push. `generation` increments whenever the push server or its pairing changes, re-pair
/// included. During `.redeeming`, `server` is the redemption target; `.off` with a non-nil `server` means a turn-off
/// is in progress.
public struct PushState: Sendable, Equatable {
  /// The push server, or the redemption target during `.redeeming`; `nil` when push is off.
  public var server: PushServerKey?
  /// Increments (wrapping) whenever the push server or its pairing changes.
  public var generation: UInt64
  /// Where the machine is in the pairing and registration lifecycle.
  public var phase: Phase

  /// The machine's lifecycle phase.
  public enum Phase: Sendable, Equatable {
    /// Push is off, or a turn-off is in progress when `server` is non-nil.
    case off
    /// A redemption, or the release of the old pairing before it, is in progress.
    case redeeming(PairingMode)
    /// A `PUT` is in flight.
    case registering
    /// Paired and idle. Whether the server has confirmed lives in the pairing record, not here.
    case registered
    /// Paired, but the server no longer advertises push.
    case suspended
  }

  public init(server: PushServerKey?, generation: UInt64, phase: Phase) {
    self.server = server
    self.generation = generation
    self.phase = phase
  }

  /// No push server, generation zero.
  public static let initial = PushState(server: nil, generation: 0, phase: .off)
}

/// An input to the registration machine.
public enum PushEvent: Sendable, Equatable {
  /// The stored pairing was located (`nil` when none), with its suspended flag.
  case located(PushServerKey?, suspended: Bool)
  /// The operator asked to pair with `server`.
  case redeemRequested(server: PushServerKey, mode: PairingMode)
  /// The old pairing's `DELETE` ended, before a re-pair or move redeems.
  case oldReleased(unregisterSucceeded: Bool)
  /// A redemption attempt ended.
  case redeemFinished(RedeemOutcome)
  /// A registration refresh was triggered.
  case refreshRequested(RefreshReason)
  /// A registration `PUT` ended.
  case registrationFinished(RegistrationOutcome)
  /// The operator turned push off.
  case turnOffRequested
  /// The turn-off `DELETE` ended.
  case unregisterFinished(succeeded: Bool)
  /// The server is being removed and its `DELETE` has ended.
  case removalPrepared(PushServerKey, unregisterSucceeded: Bool)
  /// The server started or stopped advertising push.
  case capabilityChanged(PushServerKey, hasPush: Bool)
}

/// Work the controller performs, in the order returned.
public enum PushEffect: Sendable, Equatable {
  /// `deleteDevice` with the current credential (best effort).
  case unregister(PushServerKey)
  /// Delete both attachments for the server.
  case deleteAttachments(PushServerKey)
  /// Append an epoch; `nil` means push off.
  case appendEpoch(PushServerKey?)
  /// Remove delivered notifications and reset the badge.
  case cleanUp
  /// Redeem the pending token against the server.
  case redeem(server: PushServerKey)
  /// `putDevice` for the current server.
  case register(RefreshReason)
  /// Add an "old server may still send" warning for a server whose unregister failed.
  case recordWarning(oldServer: PushServerKey)
  /// Store the one-time removed notice for a revoked server.
  case postRemovedNotice(PushServerKey)
  /// Publish a device identity change.
  case publish(IdentityChangeKind)
  /// Set the pairing record's capability-suspended flag.
  case setSuspended(Bool)
}

/// The kind of identity change to publish. Releasing the old credential publishes `.moved(from: old, to: nil)`, then a
/// successful redeem publishes `.enabled(new)`; `moved` is never published with a non-nil `to`.
public enum IdentityChangeKind: Sendable, Equatable {
  case enabled(PushServerKey)
  case moved(from: PushServerKey, to: PushServerKey?)
  case revoked(PushServerKey)
  case turnedOff(PushServerKey)
  case serverRemoved(PushServerKey)
}

/// The pure reducer the push controller drives. No I/O, no clock. It never drops events by generation: an event for a
/// stale generation is the caller's to drop.
///
/// Effects are returned in execution order: release before acquire (`unregister` and `deleteAttachments` before any
/// `redeem`), `appendEpoch(nil)` before `cleanUp`, `recordWarning` after the local release, `publish` after the state
/// settles, and network acquisition (`redeem`, `register`) last.
public enum RegistrationMachine {
  /// The relationship of a pairing token's server to the current push server. Used to choose the confirmation, and by
  /// `reduce` to check that a request still matches the state.
  public static func pairingMode(for target: PushServerKey, current: PushServerKey?) -> PairingMode {
    guard let current else { return .fresh }
    return current == target ? .repair : .move(from: current)
  }

  public static func reduce(_ state: PushState, _ event: PushEvent) -> (PushState, [PushEffect]) {
    switch event {
    case .located(let server, let suspended): located(state, server, suspended)
    case .redeemRequested(let target, let mode): redeemRequested(state, target, mode)
    case .oldReleased(let succeeded): oldReleased(state, succeeded)
    case .redeemFinished(let outcome): redeemFinished(state, outcome)
    case .refreshRequested(let reason): refreshRequested(state, reason)
    case .registrationFinished(let outcome): registrationFinished(state, outcome)
    case .turnOffRequested: turnOffRequested(state)
    case .unregisterFinished(let succeeded): unregisterFinished(state, succeeded)
    case .removalPrepared(let server, let succeeded): removalPrepared(state, server, succeeded)
    case .capabilityChanged(let server, let hasPush): capabilityChanged(state, server, hasPush)
    }
  }

  /// The one place `server` changes. Bumps the generation (wrapping) when the server differs, or for a new pairing.
  static func transition(_ s: PushState, server: PushServerKey?, phase: PushState.Phase,
                         newPairing: Bool = false) -> PushState {
    let bump = newPairing || server != s.server
    return PushState(server: server, generation: bump ? s.generation &+ 1 : s.generation, phase: phase)
  }

  /// The shared tail of every "push ends for this server" sequence.
  static func release(_ server: PushServerKey, unregisterSucceeded: Bool?) -> [PushEffect] {
    var effects: [PushEffect] = [.deleteAttachments(server), .appendEpoch(nil), .cleanUp]
    if unregisterSucceeded == false { effects.append(.recordWarning(oldServer: server)) }
    return effects
  }

  /// Registered, suspended, or off with no turn-off in progress.
  static func isIdle(_ s: PushState) -> Bool {
    switch s.phase {
    case .registered, .suspended: true
    case .off: s.server == nil
    case .redeeming, .registering: false
    }
  }

  static func located(_ s: PushState, _ server: PushServerKey?, _ suspended: Bool) -> (PushState, [PushEffect]) {
    guard isIdle(s) else { return (s, []) }
    guard let server else { return (transition(s, server: nil, phase: .off), []) }
    return (transition(s, server: server, phase: suspended ? .suspended : .registered), [])
  }

  static func redeemRequested(_ s: PushState, _ target: PushServerKey,
                              _ mode: PairingMode) -> (PushState, [PushEffect]) {
    switch s.phase {
    case .redeeming: return (s, [])
    case .off where s.server != nil: return (s, [])   // turn-off in progress
    default: break
    }
    guard mode == pairingMode(for: target, current: s.server) else { return (s, []) }   // stale request
    switch mode {
    case .fresh:
      return (transition(s, server: target, phase: .redeeming(.fresh)), [.redeem(server: target)])
    case .repair:
      return (transition(s, server: target, phase: .redeeming(.repair), newPairing: true), [.unregister(target)])
    case .move(let from):
      return (transition(s, server: target, phase: .redeeming(.move(from: from))), [.unregister(from)])
    }
  }

  static func oldReleased(_ s: PushState, _ succeeded: Bool) -> (PushState, [PushEffect]) {
    guard case .redeeming(let mode) = s.phase, let target = s.server else { return (s, []) }
    let old: PushServerKey
    switch mode {
    case .fresh: return (s, [])   // nothing to release; duplicate event
    case .repair: old = target
    case .move(let from): old = from
    }
    let effects = release(old, unregisterSucceeded: succeeded)
      + [.publish(.moved(from: old, to: nil)), .redeem(server: target)]
    return (PushState(server: target, generation: s.generation, phase: .redeeming(.fresh)), effects)
  }

  static func redeemFinished(_ s: PushState, _ outcome: RedeemOutcome) -> (PushState, [PushEffect]) {
    guard s.phase == .redeeming(.fresh), let target = s.server else { return (s, []) }
    switch outcome {
    case .redeemed:
      return (PushState(server: target, generation: s.generation, phase: .registering),
              [.appendEpoch(target), .publish(.enabled(target)), .register(.redeemed)])
    case .storageFailed:
      // The new credential is held only by the running operation: unregister with it, then remove whatever was
      // written (the credential may be stored while the pairing record failed).
      return (transition(s, server: nil, phase: .off), [.unregister(target), .deleteAttachments(target)])
    case .tokenRefused, .capReached, .rateLimited, .pushUnavailable, .notSetUp, .unreachable, .timedOut,
         .serverError:
      return (transition(s, server: nil, phase: .off), [])
    }
  }

  static func refreshRequested(_ s: PushState, _ reason: RefreshReason) -> (PushState, [PushEffect]) {
    guard s.phase == .registered, let server = s.server else { return (s, []) }
    return (PushState(server: server, generation: s.generation, phase: .registering), [.register(reason)])
  }

  static func registrationFinished(_ s: PushState, _ outcome: RegistrationOutcome) -> (PushState, [PushEffect]) {
    guard let server = s.server else { return (s, []) }
    switch (s.phase, outcome) {
    case (.registering, .ok), (.registering, .transient):
      return (PushState(server: server, generation: s.generation, phase: .registered), [])
    case (.registering, .capabilityLost):
      return (PushState(server: server, generation: s.generation, phase: .suspended), [.setSuspended(true)])
    case (.registering, .revoked), (.suspended, .revoked):
      return (transition(s, server: nil, phase: .off),
              release(server, unregisterSucceeded: nil)
                + [.postRemovedNotice(server), .publish(.revoked(server))])
    default:
      return (s, [])
    }
  }

  static func turnOffRequested(_ s: PushState) -> (PushState, [PushEffect]) {
    guard let server = s.server else { return (s, []) }
    switch s.phase {
    case .registered, .registering, .suspended:
      return (PushState(server: server, generation: s.generation, phase: .off), [.unregister(server)])
    case .off, .redeeming:
      return (s, [])
    }
  }

  static func unregisterFinished(_ s: PushState, _ succeeded: Bool) -> (PushState, [PushEffect]) {
    guard s.phase == .off, let server = s.server else { return (s, []) }
    return (transition(s, server: nil, phase: .off),
            release(server, unregisterSucceeded: succeeded) + [.publish(.turnedOff(server))])
  }

  static func removalPrepared(_ s: PushState, _ removed: PushServerKey,
                              _ succeeded: Bool) -> (PushState, [PushEffect]) {
    guard s.server == removed else { return (s, []) }
    if case .redeeming(.move(let from)) = s.phase {
      // The move target was removed before the old server was released: keep it and drop the move (the running
      // operation sees the new generation).
      return (transition(s, server: from, phase: .registered), [])
    }
    return (transition(s, server: nil, phase: .off),
            release(removed, unregisterSucceeded: succeeded) + [.publish(.serverRemoved(removed))])
  }

  static func capabilityChanged(_ s: PushState, _ server: PushServerKey,
                                _ hasPush: Bool) -> (PushState, [PushEffect]) {
    guard s.server == server else { return (s, []) }
    switch (s.phase, hasPush) {
    case (.registered, false), (.registering, false):
      return (PushState(server: server, generation: s.generation, phase: .suspended), [.setSuspended(true)])
    case (.suspended, true):
      return (PushState(server: server, generation: s.generation, phase: .registering),
              [.setSuspended(false), .register(.capabilityReturned)])
    default:
      return (s, [])
    }
  }
}
