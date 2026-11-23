import Foundation
import PulseKit

/// A host or service subject: the identity target detail, detail memory and target routes use.
///
/// `id` is the server's opaque `drilldownId` (for example `host:web01`). It is never constructed or parsed by the
/// app, only compared and passed back to `PulseClient`, which percent-encodes it.
public struct TargetKey: Hashable, Codable, Sendable, CustomStringConvertible {
  /// Whether the subject is a host or a service. Endpoint targets are never a `TargetKey`.
  public enum Kind: String, Codable, Sendable, CaseIterable { case host, service }

  /// Host or service.
  public let kind: Kind
  /// The opaque drilldown id.
  public let id: String

  /// Creates a key. No validation: route input is validated by the route grammar first.
  public init(kind: Kind, id: String) {
    self.kind = kind
    self.id = id
  }

  /// The key for a wire `TargetRef`, or `nil` when its kind is `endpoint` or unknown.
  public init?(_ ref: TargetRef) {
    switch ref.kind.known {
    case .host: self.init(kind: .host, id: ref.id)
    case .service: self.init(kind: .service, id: ref.id)
    case .endpoint, nil: return nil
    }
  }

  /// `"<kind>:<id>"`. Used in test names only, never logged.
  public var description: String { "\(kind.rawValue):\(id)" }
}
