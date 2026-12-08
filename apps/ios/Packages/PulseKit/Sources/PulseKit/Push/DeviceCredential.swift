import Foundation

/// The per-device secret returned by redemption (43 base64url characters). Not printable, not reflectable, not
/// `Codable`, not `Equatable`. The raw value is read only through `revealForAuthorization()`, so every read is
/// greppable.
public struct DeviceCredential: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
  /// The secret. Read only through `revealForAuthorization()`.
  private let raw: String

  /// `nil` unless `raw` wholly matches `PushLimits.deviceCredentialPattern`.
  public init?(validating raw: String) {
    guard PushLimits.isDeviceCredential(raw) else { return nil }
    self.raw = raw
  }

  /// The raw value, for the `Authorization: Bearer` header and the Keychain write. The only read.
  public func revealForAuthorization() -> String { raw }

  /// Always `"<redacted>"`.
  public var description: String { "<redacted>" }
  /// Always `"<redacted>"`.
  public var debugDescription: String { "<redacted>" }
  /// A mirror with no children.
  public var customMirror: Mirror { Mirror(self, children: [], displayStyle: .struct) }
}
