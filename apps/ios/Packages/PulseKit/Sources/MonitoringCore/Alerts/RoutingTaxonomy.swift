import Foundation
import PulseKit

/// One severity's routing policy in the vendored taxonomy.
public struct SeverityRouting: Sendable, Equatable, Codable {
  /// The channel summary text.
  public let channels: String
  /// The repeat interval; `nil` when unset.
  public let repeatInterval: String?
  /// The group window; `nil` when unset.
  public let groupWindow: String?
  /// Whether the severity bypasses quiet hours.
  public let bypassesQuietHours: Bool
  /// Whether resolved notifications are sent.
  public let sendsResolved: Bool

  public init(channels: String, repeatInterval: String?, groupWindow: String?, bypassesQuietHours: Bool,
              sendsResolved: Bool) {
    self.channels = channels
    self.repeatInterval = repeatInterval
    self.groupWindow = groupWindow
    self.bypassesQuietHours = bypassesQuietHours
    self.sendsResolved = sendsResolved
  }
}

/// Whether a severity is mirrored to the webhook.
public enum WebhookMirrorPolicy: String, Sendable, Equatable, Codable { case always, ifSelected = "if-selected", never }

/// The taxonomy's routing intent for one raw severity.
public struct RoutingIntent: Sendable, Equatable {
  /// The alert's raw severity, echoed.
  public let severity: String
  /// The raw severity exactly matches a taxonomy severity name (no normalisation).
  public let matched: Bool
  /// The expected response; `nil` when unmatched.
  public let response: String?
  /// The routing policy; `nil` when unmatched.
  public let routing: SeverityRouting?
  /// The webhook mirror policy; `nil` when unmatched.
  public let webhookMirror: WebhookMirrorPolicy?
  /// The taxonomy's contract version.
  public let contractVersion: Int
}

/// The vendored severity taxonomy (contract v1).
public enum RoutingTaxonomy {
  /// One taxonomy severity.
  public struct Entry: Sendable, Equatable {
    public let name: String
    public let response: String
    public let routing: SeverityRouting

    public init(name: String, response: String, routing: SeverityRouting) {
      self.name = name
      self.response = response
      self.routing = routing
    }
  }

  public static let contractVersion = 1

  public static let severities: [Entry] = [
    Entry(name: "critical", response: "immediate human action",
          routing: SeverityRouting(channels: "critical-human + webhook-mirror", repeatInterval: "30m",
                                   groupWindow: nil, bypassesQuietHours: true, sendsResolved: true)),
    Entry(name: "warning", response: "timely investigation",
          routing: SeverityRouting(channels: "non-paging ops", repeatInterval: nil,
                                   groupWindow: "15m", bypassesQuietHours: false, sendsResolved: true)),
    Entry(name: "info", response: "digest-only awareness",
          routing: SeverityRouting(channels: "daily digest 09:00 estate-tz", repeatInterval: nil,
                                   groupWindow: nil, bypassesQuietHours: false, sendsResolved: false)),
  ]

  public static let webhookMirror: [String: WebhookMirrorPolicy] =
    ["critical": .always, "warning": .ifSelected, "info": .never]

  /// The raw severity the heartbeat alert carries.
  public static let heartbeatSeverity = "deadman"

  /// The intent for a raw severity: an exact, case-sensitive match on the entry name. Unmatched severities have
  /// every optional field `nil`.
  public static func intent(for severity: String) -> RoutingIntent {
    let entry = severities.first { $0.name == severity }
    return RoutingIntent(severity: severity, matched: entry != nil, response: entry?.response,
                         routing: entry?.routing, webhookMirror: entry == nil ? nil : webhookMirror[severity],
                         contractVersion: contractVersion)
  }

  /// `nil` when the raw severity is in the taxonomy, `.heartbeat` for the heartbeat severity, else
  /// `.unknownSeverity`.
  static func specialCase(for severity: String) -> RoutingSpecialCase? {
    if severities.contains(where: { $0.name == severity }) { return nil }
    return severity == heartbeatSeverity ? .heartbeat : .unknownSeverity
  }
}
