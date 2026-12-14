import Foundation
import PulseKit

/// One saved server as the extensions see it. Holds no secrets.
public struct MirroredServer: Codable, Sendable, Equatable {
  public var id: GlanceServerKey
  public var nickname: String
  /// The server's base URL. Operator-supplied; never log it `.public`.
  public var baseURL: URL
  /// The latest handshake: enough for the compatibility and capability checks.
  public var handshake: MirroredHandshake?

  public init(id: GlanceServerKey, nickname: String, baseURL: URL, handshake: MirroredHandshake?) {
    self.id = id
    self.nickname = nickname
    self.baseURL = baseURL
    self.handshake = handshake
  }
}

/// The handshake facts the extensions need.
public struct MirroredHandshake: Codable, Sendable, Equatable {
  /// The app's handshake outcome case name (open; see `OutcomeName`).
  public var outcome: String
  public var contract: ContractVersion?
  public var capabilities: [ServerCapability]
  public var at: Date

  public init(outcome: String, contract: ContractVersion?, capabilities: [ServerCapability], at: Date) {
    self.outcome = outcome
    self.contract = contract
    self.capabilities = capabilities
    self.at = at
  }
}

extension MirroredHandshake {
  /// The handshake outcome names that carry a compatibility verdict. They are the app's handshake outcome case
  /// names, written verbatim into `outcome`.
  public enum OutcomeName {
    public static let compatible = "compatible"
    public static let serverTooOld = "serverTooOld"
    public static let clientTooOld = "clientTooOld"
  }

  /// This handshake's compatibility verdict, or nil when the outcome is not a verdict (unreachable,
  /// certificateNotTrusted, nonPulse, serverUnhealthy, serverStarting, or an unknown name).
  public func compatibility(client: ContractRequirement) -> Compatibility? {
    switch outcome {
    case OutcomeName.serverTooOld: return .serverTooOld
    case OutcomeName.clientTooOld: return .clientTooOld
    case OutcomeName.compatible:
      // The decision table reads only `session.contract`; the other members are inert placeholders.
      let session = SessionPayload(
        authMode: OpenEnum(rawValue: AuthMode.none.rawValue),
        capabilities: SessionCapabilities(ack: false, proposeEstateEdit: false, silence: false),
        contract: contract.map { SessionContract(major: $0.major, minor: $0.minor, capabilities: capabilities) },
        identity: nil,
        device: nil)
      return Compatibility.decide(client: client, session: session)
    default: return nil
    }
  }
}

/// The non-secret app-group mirror (`glance/mirror.json`). Only the app writes it.
public struct GroupMirror: Codable, Sendable, Equatable {
  public static let formatVersion = 1

  /// DEBUG builds only: the mock transport the widget extension must use.
  public struct DebugTransport: Codable, Sendable, Equatable {
    /// Every loopback mock server the Debug app was started with.
    public var mockBaseURLs: [URL]

    public init(mockBaseURLs: [URL]) {
      self.mockBaseURLs = mockBaseURLs
    }
  }

  /// File format. An unknown value reads as no data.
  public var formatVersion: Int
  public var servers: [MirroredServer]
  public var activeID: GlanceServerKey?
  public var pushServerID: GlanceServerKey?
  /// Keyed by `GlanceServerKey.description`.
  public var writeHints: [String: DeviceWriteHint]
  public var publishedAt: Date
  /// DEBUG builds only. Always nil in Release.
  public var debugTransport: DebugTransport?

  public init(formatVersion: Int = GroupMirror.formatVersion, servers: [MirroredServer], activeID: GlanceServerKey?,
              pushServerID: GlanceServerKey?, writeHints: [String: DeviceWriteHint], publishedAt: Date,
              debugTransport: DebugTransport?) {
    self.formatVersion = formatVersion
    self.servers = servers
    self.activeID = activeID
    self.pushServerID = pushServerID
    self.writeHints = writeHints
    self.publishedAt = publishedAt
    self.debugTransport = debugTransport
  }
}

/// One followed alert, as the app mirrors it for diagnostics (`glance/follows.json`).
public struct MirroredFollow: Codable, Sendable, Equatable {
  /// The push server the follow was registered on.
  public var server: GlanceServerKey
  /// The followed alert's fingerprint.
  public var fingerprint: String
  /// ActivityKit's opaque activity id. Not a push token; the token never reaches this type.
  public var activityID: String
  /// When the activity started on the phone.
  public var startedAt: Date
  /// When the activity last received content; nil before the first update.
  public var lastUpdateAt: Date?

  public init(server: GlanceServerKey, fingerprint: String, activityID: String, startedAt: Date, lastUpdateAt: Date?) {
    self.server = server
    self.fingerprint = fingerprint
    self.activityID = activityID
    self.startedAt = startedAt
    self.lastUpdateAt = lastUpdateAt
  }
}

/// Every followed alert the app is tracking (`glance/follows.json`).
public struct FollowsMirror: Codable, Sendable, Equatable {
  public static let formatVersion = 1
  /// File format. An unknown value reads as no data.
  public var formatVersion: Int
  public var follows: [MirroredFollow]

  public init(formatVersion: Int = FollowsMirror.formatVersion, follows: [MirroredFollow]) {
    self.formatVersion = formatVersion
    self.follows = follows
  }
}
