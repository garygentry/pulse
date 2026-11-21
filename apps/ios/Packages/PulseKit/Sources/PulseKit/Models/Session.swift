// `GET /api/session`.

/// `GET /api/session`. A missing `contract` means the server is too old; that is a handshake decision, never a decode failure.
public struct SessionPayload: Codable, Sendable, Equatable {
  /// How the server identifies callers. Its presence is what marks a body as a Pulse session.
  public let authMode: OpenEnum<AuthMode>
  /// Per-identity write permissions. Unrelated to `contract.capabilities`.
  public let capabilities: SessionCapabilities
  /// The handshake. `nil` means the server is too old.
  public let contract: SessionContract?
  /// The proxy-header identity, or `nil` when anonymous.
  public let identity: SessionIdentity?

  public init(authMode: OpenEnum<AuthMode>, capabilities: SessionCapabilities, contract: SessionContract?, identity: SessionIdentity?) {
    self.authMode = authMode
    self.capabilities = capabilities
    self.contract = contract
    self.identity = identity
  }
}

/// `SessionPayload.capabilities`.
public struct SessionCapabilities: Codable, Sendable, Equatable {
  public let ack: Bool
  public let proposeEstateEdit: Bool
  public let silence: Bool

  public init(ack: Bool, proposeEstateEdit: Bool, silence: Bool) {
    self.ack = ack
    self.proposeEstateEdit = proposeEstateEdit
    self.silence = silence
  }
}

/// The server's contract version and its optional-feature list.
public struct SessionContract: Codable, Sendable, Equatable {
  public let major: Int
  public let minor: Int
  /// Optional features available now. Unknown names are kept and ignored.
  public let capabilities: [String]

  public init(major: Int, minor: Int, capabilities: [String]) {
    self.major = major
    self.minor = minor
    self.capabilities = capabilities
  }
}

/// `SessionPayload.identity`.
public struct SessionIdentity: Codable, Sendable, Equatable {
  public let displayName: String
  /// Constant `proxy-header`; decoded without a value check.
  public let source: String
  public let subject: String

  public init(displayName: String, source: String, subject: String) {
    self.displayName = displayName
    self.source = source
    self.subject = subject
  }
}
