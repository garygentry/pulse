import Foundation

/// Client announcement sent on the session request. Header names match the contract's announcement constants
/// (HTTP header names are case-insensitive).
public enum ClientAnnouncement {
  /// The client-name header.
  public static let clientHeader = "X-Pulse-Client"
  /// The contract-requirement header.
  public static let contractHeader = "X-Pulse-Contract"
  /// The first-party client name for the app. Matches `^[a-z0-9-]{1,32}$`.
  public static let clientName = "ios"
}

/// A server capability name (`push`, …). Unknown names are tolerated.
public typealias ServerCapability = String

/// Server capability names this build knows.
public enum KnownCapability {
  /// Push notifications are available on the server.
  public static let push: ServerCapability = "push"
  /// The server supports phone writes (contract 1.2).
  public static let writes: ServerCapability = "writes"
  /// The server accepts follows and pushes Live Activity updates (contract 1.2).
  public static let liveActivity: ServerCapability = "live-activity"
}
