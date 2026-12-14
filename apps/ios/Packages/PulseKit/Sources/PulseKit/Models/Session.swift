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
  /// The per-request device verdict; present only when the request carried `X-Pulse-Device` (contract 1.2).
  /// A hint, never authority. Absent from 1.0/1.1 servers and from requests without the header.
  public let device: SessionDevice?

  public init(authMode: OpenEnum<AuthMode>, capabilities: SessionCapabilities, contract: SessionContract?,
              identity: SessionIdentity?, device: SessionDevice? = nil) {
    self.authMode = authMode
    self.capabilities = capabilities
    self.contract = contract
    self.identity = identity
    self.device = device
  }
}

/// `device-write-denial`: why phone writes are unavailable, as the server reports it. Open; an unknown value is
/// treated as `.writePathDegraded`.
public enum DeviceWriteDenialCode: String, ContractFallback {
  case deviceUnrecognised = "device-unrecognised"
  case authModeNone = "auth-mode-none"
  case noTrustedIdentity = "no-trusted-identity"
  case pushInactive = "push-inactive"
  case writePathDegraded = "write-path-degraded"
  case capabilityFalse = "capability-false"
  public static let contractFallback: Self = .writePathDegraded
}

/// The per-request device block of `GET /api/session` (present only when `X-Pulse-Device` was sent).
/// `id` is untrusted and never logged or shown.
public struct SessionDevice: Codable, Sendable, Equatable {
  /// Per-write availability.
  public struct Writes: Codable, Sendable, Equatable {
    /// Acknowledge and remove acknowledgement.
    public let ack: Bool
    /// Create and expire silence.
    public let silence: Bool

    public init(ack: Bool, silence: Bool) {
      self.ack = ack
      self.silence = silence
    }
  }

  /// True when the credential resolved to a live device.
  public let recognised: Bool
  /// `dev_…` when recognised.
  public let id: String?
  /// Availability for this device and this request's identity.
  public let writes: Writes
  /// Nil exactly when both writes are true.
  public let denial: OpenEnum<DeviceWriteDenialCode>?

  public init(recognised: Bool, id: String?, writes: Writes, denial: OpenEnum<DeviceWriteDenialCode>?) {
    self.recognised = recognised
    self.id = id
    self.writes = writes
    self.denial = denial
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
