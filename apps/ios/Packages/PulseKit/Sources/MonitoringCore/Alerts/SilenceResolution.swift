import Foundation
import PulseKit

/// The silences an alert names, resolved against the payload's silences.
public struct SilenceResolution: Sendable, Equatable {
  /// Silences named by `alert.silencedBy`, in `silencedBy` order; a repeated id is listed again.
  public let matched: [ActiveSilence]
  /// `silencedBy` ids absent from `silences`, each occurrence counted.
  public let missingCount: Int

  /// Resolves `alert.silencedBy` against `silences`. When two silences share an id, the last one wins.
  public static func resolve(_ alert: ActiveAlert, silences: [ActiveSilence]) -> SilenceResolution {
    var byID: [String: ActiveSilence] = [:]
    byID.reserveCapacity(silences.count)
    for silence in silences { byID[silence.id] = silence }
    var matched: [ActiveSilence] = []
    var missing = 0
    for id in alert.silencedBy {
      if let silence = byID[id] { matched.append(silence) } else { missing += 1 }
    }
    return SilenceResolution(matched: matched, missingCount: missing)
  }

  /// `name="v"`, `name!="v"`, `name=~"v"`, `name!~"v"`. The value is not escaped.
  public static func matcherExpression(_ matcher: SilenceMatcher) -> String {
    let op = matcher.isRegex ? (matcher.isEqual ? "=~" : "!~") : (matcher.isEqual ? "=" : "!=")
    return "\(matcher.name)\(op)\"\(matcher.value)\""
  }
}
