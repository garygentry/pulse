import ConnectionStore
import Foundation
import NotificationsCore
import Observation
import PulseKit

/// This device's identity for the push server. `nil` while push is off.
public struct DeviceIdentity: Sendable, Equatable {
  /// The saved server push is enabled for.
  public let server: ServerID
  /// Non-secret; as shown in the server's device list.
  public let deviceID: DeviceID
  /// The name sent at redemption.
  public let displayName: String
  /// The resolved notification status.
  public let status: NotificationStatus
  /// The APNs environment last confirmed by the server.
  public let environment: PushEnvironment
  /// Local time of the last successful registration.
  public let lastRefreshAt: Date?

  init(server: ServerID, deviceID: DeviceID, displayName: String, status: NotificationStatus,
       environment: PushEnvironment, lastRefreshAt: Date?) {
    self.server = server
    self.deviceID = deviceID
    self.displayName = displayName
    self.status = status
    self.environment = environment
    self.lastRefreshAt = lastRefreshAt
  }
}

/// A change other features observe so they stop using a credential the moment it is deleted.
public enum DeviceIdentityChange: Sendable, Equatable {
  case enabled(ServerID)
  case moved(from: ServerID, to: ServerID?)
  case revoked(ServerID)
  case turnedOff(ServerID)
  case serverRemoved(ServerID)
  case statusChanged(NotificationStatus)
}

extension DeviceIdentityChange {
  /// Maps the core kind to the public change (same UUIDs).
  init(_ kind: IdentityChangeKind) {
    switch kind {
    case .enabled(let k): self = .enabled(ServerID(k))
    case .moved(let from, let to): self = .moved(from: ServerID(from), to: to.map(ServerID.init))
    case .revoked(let k): self = .revoked(ServerID(k))
    case .turnedOff(let k): self = .turnedOff(ServerID(k))
    case .serverRemoved(let k): self = .serverRemoved(ServerID(k))
    }
  }
}

/// Exposes this device's push identity and, for the push server only, its credential. The identity lives in the
/// app's own Keychain attachments and in memory only.
@MainActor @Observable
public final class DeviceIdentityProvider {
  public private(set) var identity: DeviceIdentity?

  @ObservationIgnored private let pairingStore: PairingStore
  @ObservationIgnored private var continuations: [UUID: AsyncStream<DeviceIdentityChange>.Continuation] = [:]

  /// Internal: only the module's install creates one.
  init(pairingStore: PairingStore) {
    self.pairingStore = pairingStore
  }

  /// The credential, only when `server` is the push server and the attachment reads. Read from the Keychain on
  /// every call and never cached.
  public func credential(for server: ServerID) -> DeviceCredential? {
    guard identity?.server == server else { return nil }
    do {
      return try pairingStore.credential(for: server)
    } catch {
      PushLog.storeFault("credential.read", error)
      return nil
    }
  }

  /// A new stream per caller, keeping the newest 8 changes. Finishes when its task is cancelled or the provider is
  /// deallocated.
  public func changes() -> AsyncStream<DeviceIdentityChange> {
    let (stream, continuation) = AsyncStream<DeviceIdentityChange>.makeStream(bufferingPolicy: .bufferingNewest(8))
    let id = UUID()
    continuations[id] = continuation
    continuation.onTermination = { [weak self] _ in
      Task { @MainActor in self?.continuations[id] = nil }
    }
    return stream
  }

  /// Replaces `identity` only when it differs, so observers see no spurious change.
  func update(_ identity: DeviceIdentity?) {
    guard identity != self.identity else { return }
    self.identity = identity
  }

  /// Yields to every live stream.
  func publish(_ change: DeviceIdentityChange) {
    for continuation in continuations.values { continuation.yield(change) }
  }

  /// The number of live streams (tests).
  var streamCount: Int { continuations.count }

  isolated deinit {
    for continuation in continuations.values { continuation.finish() }
  }
}

/// The identity for `server`'s pairing, or `nil` while push is off. An invalid stored device id is a store fault.
func makeIdentity(server: SavedServer?, record: PairingRecord?, status: NotificationStatus) -> DeviceIdentity? {
  guard let server, let record else { return nil }
  guard let deviceID = DeviceID(validating: record.deviceID) else {
    PushLog.storeFault("identity.deviceID", nil)
    return nil
  }
  return DeviceIdentity(server: server.id, deviceID: deviceID, displayName: record.displayName, status: status,
                        environment: record.environment, lastRefreshAt: record.lastRefreshAt)
}
