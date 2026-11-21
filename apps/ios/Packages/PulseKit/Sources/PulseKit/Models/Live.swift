// The live event stream's tick payload and the views it names.

/// The `data` of an SSE `tick` event. Only `identities` is decoded; everything else in the event is ignored.
public struct LiveTick: Codable, Sendable, Equatable {
  /// View identity per view key. Unknown keys (including `engine`) are kept and ignored.
  public let identities: [String: String]

  public init(identities: [String: String]) {
    self.identities = identities
  }

  /// The identity for a modelled view, or `nil` when the key is absent.
  public func identity(of view: ViewKind) -> String? { identities[view.rawValue] }
}

/// The four current views this client reads and can refetch by identity.
public enum ViewKind: String, CaseIterable, Sendable, Hashable { case overview, alerts, estate, timeline }
