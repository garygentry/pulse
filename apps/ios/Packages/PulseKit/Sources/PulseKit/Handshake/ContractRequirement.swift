import Foundation

/// The contract version a server reports.
public struct ContractVersion: Codable, Sendable, Hashable, CustomStringConvertible {
  /// Contract major version.
  public let major: Int
  /// Contract minor version.
  public let minor: Int
  /// Creates a version.
  public init(major: Int, minor: Int) {
    self.major = major
    self.minor = minor
  }
  /// `"major.minor"`.
  public var description: String { "\(major).\(minor)" }
}

/// What this client requires: a major and the lowest minor whose additions it uses.
public struct ContractRequirement: Codable, Sendable, Hashable {
  /// The contract major this client speaks.
  public let major: Int
  /// The lowest minor whose additions this client uses.
  public let minMinor: Int
  /// Creates a requirement.
  public init(major: Int, minMinor: Int) {
    self.major = major
    self.minMinor = minMinor
  }
  /// This build relies on nothing added after 1.0.
  public static let current = ContractRequirement(major: 1, minMinor: 0)
  /// The `X-Pulse-Contract` header value, `"\(major).\(minMinor)"`.
  public var headerValue: String { "\(major).\(minMinor)" }
}
