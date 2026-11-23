import Foundation

/// Monotonic request tokens for one store or one chart. Internal value type; each owner keeps one and touches it only
/// on the main actor, so no locking is needed.
///
/// Failures do not advance `lastApplied`: an older success arriving after a newer failure is still newer than what
/// is shown, so it applies.
struct RequestSequencer: Sendable, Equatable {
  /// A token; larger is newer. Never reused within the owner's life.
  struct Token: Sendable, Hashable, Comparable {
    let raw: UInt64
    static func < (lhs: Token, rhs: Token) -> Bool { lhs.raw < rhs.raw }
  }

  /// The last token issued; `0` before the first.
  private(set) var lastIssued: UInt64 = 0
  /// The newest token whose response was applied; `nil` before the first apply.
  private(set) var lastApplied: Token?

  /// Issues the next token. Traps on `UInt64` overflow, which cannot happen in practice.
  mutating func issue() -> Token {
    lastIssued += 1
    return Token(raw: lastIssued)
  }

  /// `true` when `token` is newer than the last applied token (or nothing was applied yet).
  func isNewer(_ token: Token) -> Bool {
    guard let lastApplied else { return true }
    return token > lastApplied
  }

  /// Records `token` as applied. Precondition (Debug assert): `isNewer(token)`.
  mutating func markApplied(_ token: Token) {
    assert(isNewer(token))
    lastApplied = token
  }

  /// `true` when `token` is the most recently issued one (used where only the latest request counts).
  func isLatestIssued(_ token: Token) -> Bool { token.raw == lastIssued }
}
