import Foundation
import PulseKit

/// UTF-8 byte bounding on Unicode scalar boundaries. Shared by the payload interpreter and `DisplayName`.
enum UTF8Text {
  /// The longest prefix of `s` whose UTF-8 encoding is at most `maxBytes`, cut between scalars, so the result is
  /// always a valid `String`. No ellipsis is added. A scalar boundary may split a grapheme cluster (a ZWJ emoji or a
  /// base and its combining mark); that is accepted, because the result still renders. `maxBytes <= 0` gives `""`.
  static func truncated(_ s: String, maxBytes: Int) -> String {
    guard maxBytes > 0 else { return "" }
    if s.utf8.count <= maxBytes { return s }
    var used = 0
    var kept = String.UnicodeScalarView()
    for scalar in s.unicodeScalars {
      let width = UTF8.width(scalar)
      if used + width > maxBytes { break }
      used += width
      kept.append(scalar)
    }
    return String(kept)
  }
}

/// Why a display name cannot be sent. First problem wins: empty, then invalid characters, then too long.
public enum DisplayNameProblem: Sendable, Equatable { case empty, tooLong, invalidCharacters }

/// The phone's display name sent when pairing: a default derived from the device model, and the same validation the
/// pairing request applies.
public enum DisplayName {
  /// Used when sanitising leaves nothing.
  public static let fallback = "iPhone"

  /// A default name from the device model:
  /// 1. NFC-compose, so a decomposed letter plus combining mark becomes one letter scalar instead of losing the accent;
  /// 2. drop every scalar the display-name predicate rejects (emoji, symbols, uncomposable marks, control characters);
  /// 3. trim; truncate to `PushLimits.displayNameBytes` UTF-8 bytes on a scalar boundary; trim again (the cut can
  ///    expose a trailing space);
  /// 4. `fallback` if empty.
  /// The result always satisfies `validate(_:) == nil`.
  public static func sanitise(deviceModel: String) -> String {
    let composed = deviceModel.precomposedStringWithCanonicalMapping
    var kept = String.UnicodeScalarView()
    for scalar in composed.unicodeScalars where PushLimits.isDisplayNameScalar(scalar) { kept.append(scalar) }
    let trimmed = String(kept).trimmingCharacters(in: .whitespacesAndNewlines)
    let cut = UTF8Text.truncated(trimmed, maxBytes: PushLimits.displayNameBytes)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    return cut.isEmpty ? fallback : cut
  }

  /// Checks the name exactly as `PairingRedeemRequest(validatingToken:displayName:)` will (trim, then charset, then
  /// bytes). It does not normalise: what is validated is what is sent.
  public static func validate(_ name: String) -> DisplayNameProblem? {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty { return .empty }
    if !trimmed.unicodeScalars.allSatisfy(PushLimits.isDisplayNameScalar) { return .invalidCharacters }
    if trimmed.utf8.count > PushLimits.displayNameBytes { return .tooLong }
    return nil
  }
}
