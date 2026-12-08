import ConnectionStore
import Foundation
import NotificationsCore

// MARK: - PairingTokenBox

/// Holds the revealed pairing token for one run. The `String` exists only here, from the moment the pairing link is
/// received until `take()` (by the push controller, at lane entry) or `discard()` (every other exit). Not printable,
/// not reflectable, not `Codable`, not `Equatable`, and never logged.
///
/// Concurrency domain: `@MainActor` (so it is `Sendable` and can ride in `PushOperation`).
///
/// "Cleared" means the last reference to the `String` is dropped. Swift gives no guarantee that the bytes are
/// overwritten, and this type does not claim it.
@MainActor
final class PairingTokenBox: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
  private var value: String?
  /// `true` once `take()` has returned a value. A taken box can no longer be withdrawn (the run is committed).
  private(set) var isTaken = false

  /// Created with a value that already matched `PushLimits.pairTokenPattern`.
  init(_ value: String) { self.value = value }

  /// Returns the token once and clears it. Later calls, and calls after `discard()`, return `nil`.
  func take() -> String? {
    guard let v = value else { return nil }
    value = nil
    isTaken = true
    return v
  }

  /// Clears the token without using it. Idempotent.
  func discard() { value = nil }

  /// `true` while the token is still held (neither taken nor discarded).
  var isLive: Bool { value != nil }

  nonisolated var description: String { "<redacted>" }
  nonisolated var debugDescription: String { "<redacted>" }
  nonisolated var customMirror: Mirror { Mirror(self, children: [:]) }
}

// MARK: - PairingLane

/// The part of `PushController` the pairing flow uses. Tests may supply a fake.
@MainActor
protocol PairingLane: AnyObject {
  /// The located push server, or `nil` when push is off.
  var pushServer: ServerID? { get }
  /// Returns once start-up has located the pairing and seeded the epoch log. Returns at once afterwards. Returns
  /// early (without starting) if the calling task is cancelled.
  func waitUntilStarted() async
  /// Enqueues `op` on the serial lane and returns its result when the job finishes.
  func enqueue(_ op: PushOperation) async -> PushOperationResult
}

// MARK: - PairingRedeemJob

/// Everything one redemption needs. Built by the flow after permission was granted.
struct PairingRedeemJob: Sendable {
  /// Taken once by the controller at lane entry, before any effect. `nil` from `take()` drops the job.
  let token: PairingTokenBox
  let server: ServerID
  /// Trimmed and validated. The controller re-validates it when it builds the request.
  let displayName: String
  /// The relationship the operator confirmed. Checked against the located push server at lane entry.
  let mode: PairingMode
  /// The permission read after the prompt, so the first status resolve has it without waiting for an activation.
  let permission: PermissionSnapshot
}
