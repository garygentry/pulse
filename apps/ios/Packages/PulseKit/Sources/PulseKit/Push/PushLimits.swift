import Foundation

/// Push patterns and limits, mirrored from the web-data push contract constants and the `CONTRACT.md` limits table.
/// `PushLimitsSourceGuardTests` asserts each literal equals its source.
///
/// The patterns are computed properties: `Regex` is not assumed `Sendable` under Swift 6 strict concurrency, so a
/// stored `static let` is avoided. Callers use the `is…` predicates, which run `wholeMatch`.
public enum PushLimits {
  /// `PAIR_TOKEN_PATTERN`: 22 base64url characters.
  public static var pairTokenPattern: Regex<Substring> { #/^[A-Za-z0-9_-]{22}$/# }
  /// `DEVICE_CREDENTIAL_PATTERN`: 43 base64url characters.
  public static var deviceCredentialPattern: Regex<Substring> { #/^[A-Za-z0-9_-]{43}$/# }
  /// `DEVICE_ID_PATTERN`: `dev_` + 11 base64url characters.
  public static var deviceIDPattern: Regex<Substring> { #/^dev_[A-Za-z0-9_-]{11}$/# }
  /// `APNS_TOKEN_PATTERN`: 64–200 lowercase hex characters.
  public static var apnsTokenPattern: Regex<Substring> { #/^[0-9a-f]{64,200}$/# }
  /// `AM_FINGERPRINT_PATTERN`, used to validate payload fingerprints before routing.
  public static var fingerprintPattern: Regex<Substring> { #/^[0-9a-f]{16}$/# }

  /// `CONTRACT_LIMITS.push.displayNameBytes`.
  public static let displayNameBytes = 64
  /// `CONTRACT_LIMITS.request.bodyBytes`.
  public static let requestBodyBytes = 4096
  /// `CONTRACT_LIMITS.push.payloadBytes`.
  public static let payloadBytes = 4096
  /// `CONTRACT_LIMITS.push.titleBytes`.
  public static let titleBytes = 128
  /// `CONTRACT_LIMITS.push.bodyBytes`.
  public static let bodyBytes = 512
  /// Max characters of an APNs token hex string.
  public static let apnsTokenMaxChars = 200
  /// The alerts cap the badge count is clamped to (the contract's alerts collection cap).
  public static let badgeAlertCap = 1024

  /// Whole-string matches. `wholeMatch` (not `firstMatch`), so a trailing newline never satisfies `$`, as with
  /// JavaScript's non-multiline `$`. Every pattern is ASCII-only, so grapheme and scalar semantics agree.
  public static func isPairToken(_ s: String) -> Bool { s.wholeMatch(of: pairTokenPattern) != nil }
  /// `true` when `s` wholly matches `deviceCredentialPattern`.
  public static func isDeviceCredential(_ s: String) -> Bool { s.wholeMatch(of: deviceCredentialPattern) != nil }
  /// `true` when `s` wholly matches `deviceIDPattern`.
  public static func isDeviceID(_ s: String) -> Bool { s.wholeMatch(of: deviceIDPattern) != nil }
  /// `true` when `s` wholly matches `apnsTokenPattern`.
  public static func isAPNsToken(_ s: String) -> Bool { s.wholeMatch(of: apnsTokenPattern) != nil }
  /// `true` when `s` wholly matches `fingerprintPattern`.
  public static func isFingerprint(_ s: String) -> Bool { s.wholeMatch(of: fingerprintPattern) != nil }

  /// `DISPLAY_NAME_PATTERN` (`/^[\p{L}\p{N} '’.\-_()#]+$/u`) for one scalar: a Unicode letter (`L*`), a Unicode
  /// number (`N*`), or one of `displayNameLiterals`. A per-scalar predicate, because Swift Regex syntax for `\p{…}`
  /// classes differs from JavaScript's.
  public static func isDisplayNameScalar(_ s: Unicode.Scalar) -> Bool {
    if displayNameLiterals.contains(s) { return true }
    switch s.properties.generalCategory {
    case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,  // \p{L}
         .decimalNumber, .letterNumber, .otherNumber:                                          // \p{N}
      return true
    default:
      return false
    }
  }

  /// The literal members of the display-name class: space, `'`, `’` (U+2019), `.`, `-`, `_`, `(`, `)`, `#`.
  static let displayNameLiterals: Set<Unicode.Scalar> = [" ", "'", "\u{2019}", ".", "-", "_", "(", ")", "#"]
  /// The property classes of the display-name pattern, as written in the TypeScript literal.
  static let displayNameClasses: Set<String> = ["L", "N"]

  /// An already-trimmed name is valid: 1…`displayNameBytes` UTF-8 bytes and every scalar allowed.
  public static func isValidDisplayName(_ name: String) -> Bool {
    let bytes = name.utf8.count
    return bytes >= 1 && bytes <= displayNameBytes && name.unicodeScalars.allSatisfy(isDisplayNameScalar)
  }
}
