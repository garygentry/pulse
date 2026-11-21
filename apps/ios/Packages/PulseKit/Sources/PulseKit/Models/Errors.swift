// Error response bodies.

/// The body of every non-bundle error response.
public struct ErrorEnvelope: Codable, Sendable, Equatable {
  /// Branch on this, never on `message`.
  public let code: OpenEnum<APIErrorCode>
  /// Human-readable text; shown only for unknown codes.
  public let message: String
  /// Optional structured detail.
  public let details: [String: JSONScalar]?

  public init(code: OpenEnum<APIErrorCode>, message: String, details: [String: JSONScalar]?) {
    self.code = code
    self.message = message
    self.details = details
  }
}

/// The 503 body when the estate bundle failed to load (`code` prefixed `ESTATE_BUNDLE_`).
public struct BundleErrorBody: Codable, Sendable, Equatable {
  /// The `ESTATE_BUNDLE_*` code (raw string).
  public let code: String
  /// Which bundle failure; unknown kinds show a generic message.
  public let kind: OpenEnum<BundleErrorKind>
  /// Server-reported reason, shown as the unhealthy reason.
  public let message: String
  /// The bundle path the server tried to load.
  public let path: String

  public init(code: String, kind: OpenEnum<BundleErrorKind>, message: String, path: String) {
    self.code = code
    self.kind = kind
    self.message = message
    self.path = path
  }
}
