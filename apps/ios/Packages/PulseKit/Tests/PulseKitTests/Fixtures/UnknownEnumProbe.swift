import Foundation
@testable import PulseKit
import PulseMock

/// Type-erased view of any `OpenEnum`, for the Mirror walk.
protocol OpenEnumProbe {
  var probeIsUnknown: Bool { get }
  var probeKnownType: ObjectIdentifier { get }
}

extension OpenEnum: OpenEnumProbe {
  var probeIsUnknown: Bool { known == nil }
  var probeKnownType: ObjectIdentifier { ObjectIdentifier(Known.self) }
}

/// Every `unknown-enum-<group>` scenario must prove that the unknown value decoded as `.unknown(raw)` in the Swift
/// type for `<group>`. That is the precondition for its fallback or display rule, and it catches a known case that
/// silently swallows a new value. The walk uses `Mirror`, so it needs no per-fixture field paths.
enum UnknownEnumProbe {
  static let prefix = "unknown-enum-"

  /// CONTRACT.md group → the Swift known-value type that carries it.
  static let groups: [String: ObjectIdentifier] = [
    "target-status": ObjectIdentifier(TargetStatus.self), "target-kind": ObjectIdentifier(TargetKind.self),
    "overview-severity": ObjectIdentifier(OverviewSeverity.self),
    "availability-state": ObjectIdentifier(AvailabilityState.self), "source-id": ObjectIdentifier(SourceID.self),
    "collection-class": ObjectIdentifier(CollectionClass.self), "unit": ObjectIdentifier(MetricUnit.self),
    "alert-state": ObjectIdentifier(AlertState.self), "rule-health": ObjectIdentifier(RuleHealth.self),
    "silence-state": ObjectIdentifier(SilenceState.self), "coverage-kind": ObjectIdentifier(CoverageKind.self),
    "suppression-class": ObjectIdentifier(SuppressionClass.self),
    "declared-scrape-health": ObjectIdentifier(DeclaredScrapeHealth.self),
    "declared-scrape-state": ObjectIdentifier(DeclaredScrapeState.self),
    "credential-kind": ObjectIdentifier(CredentialKind.self), "channel-kind": ObjectIdentifier(ChannelKind.self),
    "deadman-kind": ObjectIdentifier(DeadmanKind.self), "command-output": ObjectIdentifier(CommandOutput.self),
    "delivery-form": ObjectIdentifier(DeliveryForm.self), "finding-severity": ObjectIdentifier(FindingSeverity.self),
    "finding-code": ObjectIdentifier(FindingCode.self), "health-state": ObjectIdentifier(HealthState.self),
    "range-id": ObjectIdentifier(RangeID.self), "query-id": ObjectIdentifier(QueryID.self),
    "attribution": ObjectIdentifier(Attribution.self), "interval-state": ObjectIdentifier(IntervalState.self),
    "provenance": ObjectIdentifier(IntervalProvenance.self),
    "history-severity": ObjectIdentifier(HistorySeverity.self),
    "bundle-error-kind": ObjectIdentifier(BundleErrorKind.self), "api-error-code": ObjectIdentifier(APIErrorCode.self),
    "auth-mode": ObjectIdentifier(AuthMode.self),
    // Push payload groups. `push-environment` is absent on purpose: its only unknown-enum fixture is a request the
    // client must reject, so the probe never sees it.
    "push-alert-status": ObjectIdentifier(PushAlertStatus.self), "push-category": ObjectIdentifier(PushCategory.self),
    "push-interruption-level": ObjectIdentifier(PushInterruptionLevel.self),
    "push-kind": ObjectIdentifier(PushKind.self), "push-severity": ObjectIdentifier(PushSeverity.self),
    "push-target-screen": ObjectIdentifier(PushTargetScreen.self),
    // Contract 1.2 groups. `alert-activity-event` has no PulseKit type (ActivityKit consumes `aps.event`); the probe
    // uses the test-side `PushFixtureCheck.AlertActivityEvent`.
    "device-write-denial": ObjectIdentifier(DeviceWriteDenialCode.self),
    "mutation-reason": ObjectIdentifier(MutationRefusalReason.self),
    "alert-activity-status": ObjectIdentifier(AlertActivityStatus.self),
    "alert-activity-event": ObjectIdentifier(PushFixtureCheck.AlertActivityEvent.self),
  ]

  /// For `unknown-enum-*` scenarios of decoded kinds: at least one `.unknown` of the group's type was decoded.
  static func verify(_ entry: FixtureEntry, decoded value: Any) throws {
    guard entry.scenario.hasPrefix(prefix) else { return }
    let group = String(entry.scenario.dropFirst(prefix.count))
    guard let type = groups[group] else {
      throw FixtureCheckFailure.unknownEnumGroupUnmapped(entry: entry.description, group: group)
    }
    var found = Set<ObjectIdentifier>()
    collectUnknown(value, into: &found)
    guard found.contains(type) else {
      throw FixtureCheckFailure.unknownEnumNotObserved(entry: entry.description, group: group)
    }
  }

  /// `unknown-enum-view-id` (and every `event`): keys outside `ViewKind` are kept and ignored.
  static func verifyViewIdentities(_ entry: FixtureEntry, tick: LiveTick) throws {
    let modelled = Set(ViewKind.allCases.map(\.rawValue))
    for view in ViewKind.allCases where tick.identities[view.rawValue] != nil {
      _ = tick.identity(of: view)
    }
    if entry.scenario == "\(prefix)view-id", !tick.identities.keys.contains(where: { !modelled.contains($0) }) {
      throw FixtureCheckFailure.unknownEnumNotObserved(entry: entry.description, group: "view-id")
    }
  }

  /// Depth-first walk over structs, enums with payloads, arrays, dictionaries and optionals.
  static func collectUnknown(_ value: Any, into found: inout Set<ObjectIdentifier>) {
    if let probe = value as? any OpenEnumProbe {
      if probe.probeIsUnknown { found.insert(probe.probeKnownType) }
      return
    }
    for child in Mirror(reflecting: value).children { collectUnknown(child.value, into: &found) }
  }
}
