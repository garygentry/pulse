import Foundation
import PulseKit

/// The mismatch between the estate's expected receivers and the alert's actual ones.
public enum RoutingMismatch: Sendable, Equatable {
  /// Expected channels (sorted with `TextOrdering`) that are not in `alert.receivers`.
  case missing([String])
  /// `alert.receivers` is empty.
  case noReceivers
}

/// The routing special cases.
public enum RoutingSpecialCase: String, Sendable, Equatable { case heartbeat, unknownSeverity }

/// What alert detail's routing section shows.
public struct RoutingExplanationResult: Sendable, Equatable {
  /// The taxonomy intent for the alert's raw severity.
  public let intent: RoutingIntent
  /// Union of channels over the estate routing overrides for the alert's raw severity, sorted; `nil` when no
  /// override exists or the estate value is absent.
  public let expected: [String]?
  /// The estate part's state, so a stale or unavailable `expected` is marked.
  public let expectedPart: PartState
  /// `alert.receivers`, in server order.
  public let actual: [String]
  /// The mismatch; `nil` when they agree or `expected` is `nil` (and receivers exist).
  public let mismatch: RoutingMismatch?
  /// `.heartbeat` for an unmatched `"deadman"` severity, `.unknownSeverity` for any other unmatched one.
  public let specialCase: RoutingSpecialCase?
}

/// Explains an alert's routing against the taxonomy and the estate's overrides.
public enum RoutingExplanation {
  /// - Parameters:
  ///   - estate: the current estate value, or `nil` when none has been applied.
  ///   - estatePart: the estate's part state, passed through as `expectedPart`.
  public static func explain(alert: ActiveAlert, estate: EstatePayload?, estatePart: PartState)
    -> RoutingExplanationResult {
    let intent = RoutingTaxonomy.intent(for: alert.severity)
    let overrides = estate?.estate.routingOverrides.filter { $0.severity == alert.severity } ?? []
    let expected: [String]? = overrides.isEmpty
      ? nil
      : Array(Set(overrides.flatMap(\.channels))).sorted(by: TextOrdering.areInIncreasingOrder)
    let actual = alert.receivers
    let mismatch: RoutingMismatch?
    if actual.isEmpty {
      mismatch = .noReceivers
    } else if let expected {
      let received = Set(actual)
      let missing = expected.filter { !received.contains($0) }
      mismatch = missing.isEmpty ? nil : .missing(missing)
    } else {
      mismatch = nil
    }
    return RoutingExplanationResult(intent: intent, expected: expected, expectedPart: estatePart, actual: actual,
                                    mismatch: mismatch,
                                    specialCase: RoutingTaxonomy.specialCase(for: alert.severity))
  }
}
