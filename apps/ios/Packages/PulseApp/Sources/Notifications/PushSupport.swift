import ConnectionStore
import Foundation
import NotificationsCore
import OSLog
import PulseKit

extension PushServerKey {
  /// Total: the push key carries the same UUID as the saved server's id.
  init(_ id: ServerID) { self.init(raw: id.raw) }
}

extension ServerID {
  /// Total: the saved server's id carries the same UUID as the push key.
  init(_ key: PushServerKey) { self.init(raw: key.raw) }

  /// The server's id as it appears in log lines (a UUID, never a secret).
  var logID: String { raw.uuidString }
}

extension PushServerKey {
  /// The server's id as it appears in log lines (a UUID, never a secret).
  var logID: String { raw.uuidString }
}

extension Duration {
  /// Seconds as `TimeInterval`. PulseKit's own conversion is internal to that module.
  var pushSeconds: TimeInterval {
    let c = components
    return TimeInterval(c.seconds) + TimeInterval(c.attoseconds) / 1e18
  }
}

/// Races `body` against `limit` on `clock`. Returns `nil` when the deadline wins, and cancels `body`.
///
/// Used where a call has no per-call timeout of its own (for example a DELETE that must finish inside a bounded
/// cleanup window). A cancelled body's result is discarded.
enum Deadline {
  static func run<T: Sendable>(_ limit: Duration, clock: any Clock<Duration>,
                               _ body: @escaping @Sendable () async -> T) async -> T? {
    await withTaskGroup(of: T?.self) { group in
      group.addTask { await body() }
      group.addTask {
        try? await clock.sleep(for: limit)
        return nil
      }
      let first = await group.next() ?? nil
      group.cancelAll()
      return first
    }
  }
}

/// Logging helpers for the notifications category. Server ids and enum names are public; no host, credential,
/// pairing token or full APNs token is ever interpolated.
enum PushLog {
  static let logger = Logger.pulse(.notifications)

  /// The last 6 hex characters, as in the server's device list; `"none"` without a token.
  static func tokenSuffix(_ hex: String?) -> String { hex.map { String($0.suffix(6)) } ?? "none" }

  /// `push.store.fault op=<op> status=<OSStatus>`; `status=0` when not a Keychain status.
  static func storeFault(_ op: String, _ error: PairingStoreError?) {
    let status: Int32 = if case .keychain(let s)? = error { s } else { 0 }
    logger.fault("push.store.fault op=\(op, privacy: .public) status=\(status, privacy: .public)")
  }
}

extension RegistrationOutcome {
  /// `ok`, `revoked`, `capabilityLost`, `transient.<code>`.
  var logName: String {
    switch self {
    case .ok: "ok"
    case .revoked: "revoked"
    case .capabilityLost: "capabilityLost"
    case .transient(let code): "transient.\(code.rawValue)"
    }
  }
}

extension RedeemOutcome {
  /// The case name. No case carries a payload.
  var logName: String { String(describing: self) }
}

extension PushLog {
  /// `push.generation.drop op=<op>`: a lane job stopped because the push server changed underneath it.
  static func drop(_ op: String) { logger.info("push.generation.drop op=\(op, privacy: .public)") }
}
