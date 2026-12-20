import Foundation

/// PulseKit's only error type. Every public PulseKit `async` API uses `throws(PulseError)`. Callers branch on cases,
/// never on messages.
public enum PulseError: Error, Sendable, Equatable {
  /// No route to the server.
  case unreachable(UnreachableCause)
  /// The request's bound elapsed (session 8 s, read 15 s, stream connect 10 s).
  case timeout
  /// TLS trust failed. Never bypassed.
  case certificateUntrusted
  /// The response is not a Pulse response.
  case nonPulse(NonPulseCause)
  /// 503 `NOT_READY`: before the server's first cycle.
  case notReady
  /// Any other `ErrorEnvelope` response. `reason` is the envelope's well-formed `details.reason` string (a
  /// lower-case kebab token), or `nil` when the body carries none.
  case server(status: Int, code: OpenEnum<APIErrorCode>, message: String, retryAfter: Duration?, reason: String? = nil)
  /// 503 `BundleErrorBody`.
  case bundle(kind: OpenEnum<BundleErrorKind>, message: String)
  /// A 2xx body failed to decode.
  case decoding(DecodingDiagnostics)
  /// The handshake returned an incompatible outcome (raised by `ConnectionStore`, not by `PulseClient`).
  case incompatible(Compatibility)
  /// The task was cancelled. Never surfaced as a connection state.
  case cancelled
}

/// Why a server could not be reached.
public enum UnreachableCause: String, Sendable, Equatable {
  case noRoute, dns, refused, lost, offline
}

/// Why a response is not a Pulse response.
public enum NonPulseCause: Sendable, Equatable {
  /// A 3xx; redirects are refused.
  case redirect(status: Int)
  /// 401 or 403.
  case unauthorized(status: Int)
  /// The `Content-Type` was not JSON (or not `text/event-stream` for SSE), or a session lacked `authMode`.
  case notJSON(contentType: String?)
}

/// Where a decode failed. Holds paths and type names only, never values.
public struct DecodingDiagnostics: Sendable, Equatable, CustomStringConvertible {
  /// The operation whose body failed to decode.
  public let operation: ContractOperation
  /// Coding path as dotted keys and indices, e.g. `hosts[3].services[0].status`.
  public let codingPath: String
  /// `typeMismatch`, `valueNotFound`, `keyNotFound` or `dataCorrupted`, plus the expected type name.
  public let kind: String

  /// Creates diagnostics from already-rendered parts. Callers outside PulseKit (test fakes of a connection) use it to
  /// stand in for a decode failure.
  public init(operation: ContractOperation, codingPath: String, kind: String) {
    self.operation = operation
    self.codingPath = codingPath
    self.kind = kind
  }
}

extension DecodingDiagnostics {
  /// `"GET /api/overview: typeMismatch(Int) at hosts[3].services[0].status"`; `<root>` for an empty path.
  public var description: String {
    "\(operation.rawValue): \(kind) at \(codingPath.isEmpty ? "<root>" : codingPath)"
  }
}

extension PulseError {
  /// A stable, value-free name for log entries. Holds no address, message or body content.
  public var logName: String {
    switch self {
    case .unreachable(let cause): "unreachable.\(cause.rawValue)"
    case .timeout: "timeout"
    case .certificateUntrusted: "certificateUntrusted"
    case .nonPulse(.redirect(let status)): "nonPulse.redirect.\(status)"
    case .nonPulse(.unauthorized(let status)): "nonPulse.unauthorized.\(status)"
    case .nonPulse(.notJSON(let contentType)): "nonPulse.notJSON.\(Classifier.mediaType(of: contentType) ?? "none")"
    case .notReady: "notReady"
    case .server(let status, let code, _, _, let reason):
      reason.map { "server.\(status).\(code.rawValue).\($0)" } ?? "server.\(status).\(code.rawValue)"
    case .bundle(let kind, _): "bundle.\(kind.rawValue)"
    case .decoding: "decoding"
    case .incompatible(let outcome): "incompatible.\(outcome.fixtureName)"
    case .cancelled: "cancelled"
    }
  }
}
