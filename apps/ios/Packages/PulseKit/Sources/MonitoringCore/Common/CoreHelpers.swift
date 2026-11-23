import Foundation
import PulseKit

/// Time helpers shared by the estate, timeline and history logic. All windows are epoch seconds.
enum CoreTime {
  /// The wire timestamp as epoch seconds; `nil` when unparseable.
  static func seconds(_ ts: WireTimestamp) -> Double? {
    ts.date?.timeIntervalSince1970
  }

  /// `[s, e)` clipped to `window`; `nil` when the clipped span is empty.
  static func clip(_ s: Double, _ e: Double, to window: ClosedRange<Double>) -> ClosedRange<Double>? {
    let lower = max(s, window.lowerBound)
    let upper = min(e, window.upperBound)
    guard lower.isFinite, upper.isFinite, lower < upper else { return nil }
    return lower...upper
  }
}

/// JavaScript `<` on strings: lexicographic over UTF-16 code units (used where the web does not use the collator).
enum CodeUnitOrder {
  static func less(_ a: String, _ b: String) -> Bool {
    a.utf16.lexicographicallyPrecedes(b.utf16)
  }

  /// `true` when `needle` occurs contiguously in `haystack`, compared as UTF-16 code units (JavaScript
  /// `String.prototype.includes`). An empty needle is always contained.
  static func contains(_ haystack: String, _ needle: String) -> Bool {
    let n = Array(needle.utf16)
    guard !n.isEmpty else { return true }
    let h = Array(haystack.utf16)
    guard h.count >= n.count else { return false }
    for start in 0...(h.count - n.count) where h[start] == n[0] {
      var index = 1
      while index < n.count, h[start + index] == n[index] { index += 1 }
      if index == n.count { return true }
    }
    return false
  }
}

extension TargetRef {
  /// The web's canonical target reference: `"endpoint:" + id` for endpoints, else `id`.
  var canonicalRef: String {
    kind.known == .endpoint ? "endpoint:" + id : id
  }
}
