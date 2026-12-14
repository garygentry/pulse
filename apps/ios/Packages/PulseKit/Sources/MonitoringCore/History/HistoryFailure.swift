import Foundation
import PulseKit

/// A history error classified for one chart. Never reported to the connection state.
public enum HistoryFailure: Sendable, Equatable {
  /// `HISTORY_OVERLOADED`: automatic retry after `max(retryAfter ?? 1 s, 1 s)`.
  case overloaded(retryAfter: Duration?)
  /// `RANGE_UNSUPPORTED`: offers `suggested` (the largest offered range shorter than the current one), if any.
  case rangeUnsupported(suggested: RangeID?)
  /// `SOURCE_UNAVAILABLE`.
  case sourceUnavailable
  /// `SOURCE_TIMEOUT`.
  case sourceTimeout
  /// `TARGET_NOT_FOUND`: no retry.
  case targetNotFound
  /// `QUERY_NOT_APPLICABLE`: no retry.
  case notApplicable
  /// `MODEL_CHANGED`: one automatic refetch, message only if it repeats.
  case modelChanged
  /// `HISTORY_LIMIT_EXCEEDED`: retryable.
  case limitExceeded
  /// `HISTORY_CANCELLED` from the server: message and retry.
  case cancelledByServer
  /// `QUERY_NOT_FOUND`: the chart is omitted.
  case omitted
  /// The estate bundle failed to load.
  case bundle(kind: OpenEnum<BundleErrorKind>)
  /// `INVALID_REQUEST`, `INTERNAL_ERROR`, any other code and `.decoding`: the server's message (empty for
  /// `.decoding`) and retry.
  case generic(message: String)
  /// Transport failures: a generic retryable message.
  case transport
}

extension HistoryFailure {
  /// Classifies a read error for a chart. `nil` for `.cancelled` (render nothing) and `.incompatible` (the chrome
  /// handles it). `offered` and `current` feed `.rangeUnsupported(suggested:)`.
  public static func classify(_ error: PulseError, offered: [RangeID], current: RangeID?) -> HistoryFailure? {
    switch error {
    case .server(_, let code, let message, let retryAfter, _):
      switch code.known {
      case .historyOverloaded: return .overloaded(retryAfter: retryAfter)
      case .rangeUnsupported: return .rangeUnsupported(suggested: suggestion(offered: offered, current: current))
      case .sourceUnavailable: return .sourceUnavailable
      case .sourceTimeout: return .sourceTimeout
      case .targetNotFound: return .targetNotFound
      case .queryNotApplicable: return .notApplicable
      case .modelChanged: return .modelChanged
      case .historyLimitExceeded: return .limitExceeded
      case .historyCancelled: return .cancelledByServer
      case .queryNotFound: return .omitted
      default: return .generic(message: message)
      }
    case .bundle(let kind, _): return .bundle(kind: kind)
    case .decoding: return .generic(message: "")
    case .unreachable, .timeout, .certificateUntrusted, .nonPulse, .notReady: return .transport
    case .cancelled, .incompatible: return nil
    }
  }

  /// Whether the chart offers a Retry button (overloaded and model-changed retry automatically).
  public var isRetryable: Bool {
    switch self {
    case .targetNotFound, .notApplicable, .omitted: false
    default: true
    }
  }

  /// The web error code, for parity and logs; `nil` only for `.transport`.
  public var code: String? {
    switch self {
    case .overloaded: APIErrorCode.historyOverloaded.rawValue
    case .rangeUnsupported: APIErrorCode.rangeUnsupported.rawValue
    case .sourceUnavailable: APIErrorCode.sourceUnavailable.rawValue
    case .sourceTimeout: APIErrorCode.sourceTimeout.rawValue
    case .targetNotFound: APIErrorCode.targetNotFound.rawValue
    case .notApplicable: APIErrorCode.queryNotApplicable.rawValue
    case .modelChanged: APIErrorCode.modelChanged.rawValue
    case .limitExceeded: APIErrorCode.historyLimitExceeded.rawValue
    case .cancelledByServer: APIErrorCode.historyCancelled.rawValue
    case .omitted: APIErrorCode.queryNotFound.rawValue
    case .bundle, .generic: APIErrorCode.internalError.rawValue
    case .transport: nil
    }
  }

  /// The largest offered range strictly shorter than `current`; `nil` when `current` is `nil` or none is shorter.
  static func suggestion(offered: [RangeID], current: RangeID?) -> RangeID? {
    guard let current else { return nil }
    let limit = TimelineWindow.seconds(current)
    return offered.filter { TimelineWindow.seconds($0) < limit }.max { TimelineWindow.seconds($0) < TimelineWindow.seconds($1) }
  }
}
