import Foundation
import PulseKit

/// The web's collator order: `Intl.Collator(undefined, {numeric: true, sensitivity: "base"})`, then UTF-16 code
/// units as the tie-break.
///
/// Deterministic: the collation locale is fixed (`en`), never the device locale.
public enum TextOrdering {
  /// The fixed collation locale.
  static let collationLocale = Locale(identifier: "en")

  /// A numeric, case- and diacritic-insensitive comparison in the fixed `en` locale, then, on `.orderedSame`, a
  /// lexicographic comparison of UTF-16 code units.
  public static func compare(_ lhs: String, _ rhs: String) -> ComparisonResult {
    let primary = lhs.compare(rhs, options: [.numeric, .caseInsensitive, .diacriticInsensitive],
                              range: nil, locale: collationLocale)
    if primary != .orderedSame { return primary }
    return codeUnitCompare(lhs, rhs)
  }

  /// `compare(lhs, rhs) == .orderedAscending`, for `sorted(by:)`.
  public static func areInIncreasingOrder(_ lhs: String, _ rhs: String) -> Bool {
    compare(lhs, rhs) == .orderedAscending
  }

  /// JavaScript `<` on strings: lexicographic over UTF-16 code units. Unlike Swift `String <`, it does not apply
  /// canonical equivalence.
  static func codeUnitCompare(_ lhs: String, _ rhs: String) -> ComparisonResult {
    if lhs.utf16.elementsEqual(rhs.utf16) { return .orderedSame }
    return lhs.utf16.lexicographicallyPrecedes(rhs.utf16) ? .orderedAscending : .orderedDescending
  }
}
