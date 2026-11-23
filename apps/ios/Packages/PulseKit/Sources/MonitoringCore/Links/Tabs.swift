import Foundation
import PulseKit

/// Alerts tabs. Raw values are the route `tab` values.
public enum AlertsTab: String, Codable, Sendable, CaseIterable { case firing, catalog, silences }

/// Estate tabs. Raw values are the route `tab` values.
public enum EstateTab: String, Codable, Sendable, CaseIterable { case inventory, coverage, findings }
