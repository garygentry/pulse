import Foundation

/// The handshake outcome.
public enum Compatibility: Sendable, Hashable {
  /// The server speaks a contract this client can use.
  case compatible
  /// The server is older than this client needs; includes a session with no `contract` member.
  case serverTooOld
  /// The server speaks a newer major than this client.
  case clientTooOld
}

/// Which side must be updated for an incompatible pair.
public enum IncompatibleSide: String, Codable, Sendable, Hashable {
  case updateApp, updateServer
}

extension Compatibility {
  /// The decision table, rows top to bottom, first match wins. Never fails.
  /// 1. no `contract` → serverTooOld; 2. server.major > client.major → clientTooOld;
  /// 3. server.major < client.major → serverTooOld; 4. server.minor < client.minMinor → serverTooOld;
  /// 5. otherwise compatible.
  public static func decide(client: ContractRequirement, session: SessionPayload) -> Compatibility {
    guard let server = session.contract else { return .serverTooOld }   // 1
    if server.major > client.major { return .clientTooOld }              // 2
    if server.major < client.major { return .serverTooOld }              // 3
    if server.minor < client.minMinor { return .serverTooOld }           // 4
    return .compatible                                                   // 5
  }

  /// The contract fixture index string: `"compatible"`, `"server-too-old"`, `"client-too-old"`.
  public var fixtureName: String {
    switch self {
    case .compatible: "compatible"
    case .serverTooOld: "server-too-old"
    case .clientTooOld: "client-too-old"
    }
  }

  /// The side to update, or `nil` when compatible.
  public var sideToUpdate: IncompatibleSide? {
    switch self {
    case .compatible: nil
    case .serverTooOld: .updateServer
    case .clientTooOld: .updateApp
    }
  }
}

extension SessionContract {
  /// The server's contract version, for the handshake record.
  public var version: ContractVersion { ContractVersion(major: major, minor: minor) }
}
