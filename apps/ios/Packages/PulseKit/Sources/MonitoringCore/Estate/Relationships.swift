import Foundation
import PulseKit

/// One channel row: Channel, Kind, Credential (display text only), Source.
public struct ChannelRow: Sendable, Equatable, Identifiable {
  /// `"channel:<index>"`.
  public let id: String
  public let name: String
  /// An unknown kind is shown as its raw text.
  public let kind: OpenEnum<ChannelKind>
  public let credentialDisplay: String
  public let provenance: Provenance
}

/// One routing override row: Severity (raw), Channels, Source.
public struct RoutingOverrideRow: Sendable, Equatable, Identifiable {
  /// `"routing:<index>"`.
  public let id: String
  public let severity: String
  public let channels: [String]
  public let provenance: Provenance
}

/// One suppression row: Target, Class (raw text for unknown), Rationale, Source.
public struct SuppressionRow: Sendable, Equatable, Identifiable {
  /// `"suppression:<index>"`.
  public let id: String
  public let target: String
  public let suppressionClass: OpenEnum<SuppressionClass>
  public let rationale: String
  public let provenance: Provenance
}

/// The three relationship sections of the Inventory tab.
public struct RelationshipRows: Sendable, Equatable {
  public let channels: [ChannelRow]
  public let routingOverrides: [RoutingOverrideRow]
  public let suppressions: [SuppressionRow]
}

/// Channels, routing overrides and suppressions, shown beside the host tree.
public enum Relationships {
  /// From the unfiltered model, model order. A search never filters these rows.
  public static func rows(_ model: WebEstateModel) -> RelationshipRows {
    RelationshipRows(
      channels: model.channels.enumerated().map { index, channel in
        ChannelRow(id: "channel:\(index)", name: channel.name, kind: channel.kind,
                   credentialDisplay: CredentialText.display(channel.credential) ?? "",
                   provenance: channel.provenance)
      },
      routingOverrides: model.routingOverrides.enumerated().map { index, override in
        RoutingOverrideRow(id: "routing:\(index)", severity: override.severity, channels: override.channels,
                           provenance: override.provenance)
      },
      suppressions: model.suppressions.enumerated().map { index, rule in
        SuppressionRow(id: "suppression:\(index)", target: rule.target, suppressionClass: rule.class,
                       rationale: rule.rationale, provenance: rule.provenance)
      })
  }

  /// Hidden while a search is active and the host tree is empty.
  public static func isHidden(search: String, treeIsEmpty: Bool) -> Bool {
    !EstateSearch.normalise(search).isEmpty && treeIsEmpty
  }
}
