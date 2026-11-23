import AppShell
import ConnectionStore
import Foundation
@testable import Monitoring
@testable import MonitoringCore
import PulseKit
import PulseMock
import Testing

/// Monitoring's English copy equals the web strings pinned in `web-monitoring-copy.json`. The file is generated; a
/// mismatch is a string defect to fix in `MonitoringStrings` or its catalog, never in the file.
@Suite("Monitoring copy equals the web pin")
struct CopyParityTests {
  /// The twelve history error codes the web has a message for.
  nonisolated static let historyCodes = [
    "INVALID_REQUEST", "QUERY_NOT_FOUND", "TARGET_NOT_FOUND", "QUERY_NOT_APPLICABLE", "RANGE_UNSUPPORTED",
    "HISTORY_OVERLOADED", "SOURCE_UNAVAILABLE", "SOURCE_TIMEOUT", "HISTORY_LIMIT_EXCEEDED", "HISTORY_CANCELLED",
    "MODEL_CHANGED", "INTERNAL_ERROR",
  ]
  /// The six estate bundle error kinds, as web error codes.
  nonisolated static let bundleCodes = BundleErrorKind.allCases.map { "ESTATE_BUNDLE_" + $0.rawValue.uppercased() }

  /// Every pinned constant and template row of the `copy` area, by case id.
  nonisolated static var requiredCopyIDs: Set<String> {
    var ids: Set<String> = [
      "NO_FIRING_ALERTS_TEXT", "ALERT_STATE_STALE_TEXT", "TZ_FALLBACK_MARKER", "COVERAGE_UNAVAILABLE_MESSAGE",
      "UNNAMED_ALERT", "STAT_UNAVAILABLE_TEXT", "LAST_GOOD_UNAVAILABLE_TEXT", "NO_RATIONALE", "NO_TARGET_ALERTS_TEXT",
      "NO_HOSTS_TITLE", "HISTORY_UNAVAILABLE_MESSAGE", "lastGoodLabel/at", "lastGoodLabel/unavailable",
      "evidenceQualifier/stale", "evidenceQualifier/notCurrent", "formatLastGood/timeUnknown",
      "formatLastGood/fallback", "sourceStatusViews/0", "sourceStatusViews/1", "MAX_COLLAPSED_GROUP_IDS",
      "MAX_PREFERENCE_ID_LENGTH", "cellLabel/typical", "rollupReason/typical", "serviceLabel/typical",
      "swimIntervalText/unmatched",
    ]
    ids.formUnion(AvailabilityState.allCases.map { "AVAILABILITY_LABEL/\($0.rawValue)" })
    ids.formUnion(historyCodes.map { "historyErrorMessage/\($0)" })
    ids.formUnion(bundleCodes.map { "ERROR_MESSAGES/\($0)" })
    ids.formUnion(AvailabilityState.allCases.map { "sourceStatusHeadline/\($0.rawValue)" })
    ids.formUnion(RangeID.allCases.map { "pausedWindowOutOfHistoryText/\($0.rawValue)" })
    return ids
  }

  // MARK: Format

  @Test func formatAndAreas() throws {
    _ = try #require(CopyCorpus.resourceURL, "web-monitoring-copy.json missing from MonitoringTests bundle")
    let file = try CopyCorpus.loaded.get()
    #expect(file.formatVersion == 1)
    #expect(Set(file.cases.keys) == CopyCorpus.knownAreas)
    #expect(file.differences.isEmpty)
    for area in CopyCorpus.knownAreas {
      let ids = (file.cases[area] ?? []).map(\.id)
      #expect(!ids.isEmpty, "area \(area) has no cases")
      #expect(Set(ids).count == ids.count, "area \(area) has duplicate case ids")
    }
  }

  @Test func everyPinnedRowHasACase() throws {
    let file = try CopyCorpus.loaded.get()
    let copy = Set((file.cases["copy"] ?? []).map(\.id))
    #expect(copy == Self.requiredCopyIDs, "missing: \(Self.requiredCopyIDs.subtracting(copy).sorted()); extra: \(copy.subtracting(Self.requiredCopyIDs).sorted())")
    let messages = Set((file.cases["historyMessages"] ?? []).map(\.id))
    let required = Set(Self.historyCodes.map { "historyError/\($0)" } + Self.bundleCodes.map { "bundleError/\($0)" })
    #expect(messages == required)
    #expect(Self.historyCodes.count == 12)
    #expect(Self.bundleCodes.count == 6)
    let ranges = Set((file.cases["timelineText"] ?? []).map(\.id))
    #expect(ranges == Set(RangeID.allCases.map(\.rawValue)))
  }

  // MARK: Areas

  @Test(arguments: CopyCorpus.cases("copy"))
  func constants(_ c: ParityCase) throws {
    if let expected = c.expected["value"] {
      let value: Int = switch c.id {
      case "MAX_COLLAPSED_GROUP_IDS": ViewPreferences.maxCollapsedIDs
      case "MAX_PREFERENCE_ID_LENGTH": ViewPreferences.maxIDLength
      default: -1
      }
      let pinned = try expected.decode(Double.self)
      #expect(Double(value) == pinned, "\(c.id)")
      return
    }
    let expected = try Self.text(c)
    let actual = try Self.copyText(c)
    #expect(actual == expected, "\(c.id)")
  }

  @Test(arguments: CopyCorpus.cases("sourceHeadlines"))
  func sourceHeadlines(_ c: ParityCase) throws {
    let clock = try Self.clock(c.args)
    let expected = try #require(c.expected["headlines"]).decode([String?].self)
    let sources: [(label: String, availability: DataAvailability)]
    switch c.input {
    case .fixture(let ref):
      let payload = try Self.fixture(ref, as: AlertsPayload.self)
      sources = [(Self.english(MonitoringStrings.sourceAlertmanager), payload.alertmanager),
                 (Self.english(MonitoringStrings.sourceVmalert), payload.vmalert)]
    case .inline(_, let value):
      let label = try #require(value["label"]).decode(String.self)
      sources = [(label, try #require(value["availability"]).decode(DataAvailability.self))]
    default:
      Issue.record("unexpected input for \(c.id)")
      return
    }
    try #require(sources.count == expected.count)
    for (source, pinned) in zip(sources, expected) {
      let actual = Self.headline(label: source.label, availability: source.availability, clock: clock)
      if let pinned {
        #expect(actual == pinned, "\(c.id) \(source.label)")
      } else {
        // The web shows no headline for an availability state it does not know; the app resolves the state to
        // unavailable (the contract fallback) and says so.
        #expect(source.availability.state.known == nil, "\(c.id) \(source.label)")
        #expect(PartState(source.availability) == .unavailable(lastGoodAt: source.availability.lastGoodAt?.date,
                                                                message: source.availability.message))
      }
      // The core summary text agrees with the catalog copy for every non-current source.
      let part = PartState(source.availability)
      if !part.isCurrent, let name = SourceHeadline.Source(rawValue: source.label) {
        let headline = SourceHeadline(source: name, part: part, lastGoodAtRaw: source.availability.lastGoodAt,
                                      message: source.availability.message)
        #expect(AlertsSourceSummary.text(headline, clock: clock) == actual, "\(c.id) \(source.label)")
      }
    }
  }

  @Test(arguments: CopyCorpus.cases("historyMessages"))
  func historyMessages(_ c: ParityCase) throws {
    let expected = try Self.text(c)
    let actual: String
    if let code = c.args["code"] {
      actual = Self.english(MonitoringStrings.historyError(code: try code.decode(String.self)))
    } else {
      actual = Self.english(MonitoringStrings.bundleError(kind: try Self.bundleKind(c.args)))
    }
    #expect(actual == expected, "\(c.id)")
  }

  @Test(arguments: CopyCorpus.cases("availabilityLabels"))
  func availabilityLabels(_ c: ParityCase) throws {
    let raw = try Self.string(c.args, "state")
    let state = try #require(AvailabilityState(rawValue: raw))
    let expected = try Self.text(c)
    #expect(Self.english(StatusTables.availability(.known(state)).label) == expected, "\(c.id)")
  }

  @Test(arguments: CopyCorpus.cases("a11yLabels"))
  func a11yLabels(_ c: ParityCase) throws {
    guard case .fixture(let ref) = c.input else {
      Issue.record("unexpected input for \(c.id)")
      return
    }
    let snapshot = try Self.fixture(ref, as: OverviewSnapshotV2.self)
    let hosts = try #require(c.expected["hosts"]).decode([String: HostLabels].self)
    let services = try #require(c.expected["services"]).decode([String: String].self)
    #expect(snapshot.hosts.count == hosts.count, "\(c.id)")
    #expect(snapshot.hosts.reduce(0) { $0 + $1.services.count } == services.count, "\(c.id)")
    for host in snapshot.hosts {
      let pinned = try #require(hosts[host.drilldownId], "\(c.id) \(host.drilldownId)")
      // The web prints `undefined` for a status it does not know; the app reads it as unknown.
      let cell = pinned.cell.replacingOccurrences(of: ", undefined", with: ", unknown")
      #expect(MonitoringA11y.cellLabel(host) == cell, "\(c.id) \(host.drilldownId)")
      #expect(MonitoringA11y.rollupReason(host) == pinned.rollupReason, "\(c.id) \(host.drilldownId)")
      for service in host.services {
        let text = try #require(services[service.drilldownId], "\(c.id) \(service.drilldownId)")
        #expect(MonitoringA11y.serviceLabel(service) == text, "\(c.id) \(service.drilldownId)")
      }
    }
  }

  @Test(arguments: CopyCorpus.cases("swimText"))
  func swimText(_ c: ParityCase) throws {
    let parts: [String: ParityFixtureRef?]
    switch c.input {
    case .fixtures(let refs): parts = refs
    case .inline: parts = try #require(c.args["parts"]).decode([String: ParityFixtureRef?].self)
    default:
      Issue.record("unexpected input for \(c.id)")
      return
    }
    let overviewRef = try #require(parts["overview"] ?? nil)
    let overview = try Self.fixture(overviewRef, as: OverviewSnapshotV2.self)
    let timeline = try (parts["timeline"] ?? nil).map { try Self.fixture($0, as: TimelinePayload.self) }
    let tree = LaneTree.build(overview: overview, timeline: timeline)
    let interval = try Self.interval(try #require(c.args["interval"]))
    let actual = MonitoringA11y.swimIntervalText(interval, tree: tree, clock: try Self.clock(c.args))
    let expected = try Self.text(c)
    #expect(actual == expected, "\(c.id)")
  }

  @Test(arguments: CopyCorpus.cases("timelineText"))
  func timelineText(_ c: ParityCase) throws {
    let range = try Self.string(c.args, "range")
    let expected = try Self.text(c)
    #expect(Self.english(MonitoringStrings.pausedWindowOutOfHistory(range: range)) == expected, "\(c.id)")
  }

  @MainActor
  @Test(arguments: CopyCorpus.cases("overviewPreferences"))
  func overviewPreferences(_ c: ParityCase) throws {
    if c.id == "limits" {
      let maxIDs = try #require(c.expected["maxCollapsedIds"]).decode(Int.self)
      let maxLength = try #require(c.expected["maxIdLength"]).decode(Int.self)
      #expect(ViewPreferences.maxCollapsedIDs == maxIDs)
      #expect(ViewPreferences.maxIDLength == maxLength)
      return
    }
    guard case .fixture(let ref) = c.input else {
      Issue.record("unexpected input for \(c.id)")
      return
    }
    let snapshot = try Self.fixture(ref, as: OverviewSnapshotV2.self)
    let groupRaw = try Self.string(c.args, "groupBy")
    let sortRaw = try Self.string(c.args, "sortBy")
    let groupBy = try #require(GroupMode(rawValue: groupRaw))
    let sortBy = try #require(SortMode(rawValue: sortRaw))
    let existing = Set(OverviewGrid.groups(snapshot, groupBy: groupBy, sortBy: sortBy).map(\.id))
    let stored = try #require(c.args["collapsed"]).decode([String].self)
    let pinned = try #require(c.expected["collapsed"]).decode([String].self)
    let server = Fixtures.a.id
    try TestDefaults.with { store in
      store.defaults.set(try JSONEncoder().encode(stored), forKey: ViewPreferences.collapsedKey(server))
      let preferences = ViewPreferences(defaults: store.defaults)
      preferences.reconcile(server: server, existing: existing)
      let kept = preferences.collapsed(for: server)
      if OverviewPreferencesModel.validCollapsedIDs(stored, maxCount: ViewPreferences.maxCollapsedIDs,
                                                    maxLength: ViewPreferences.maxIDLength) == nil {
        // The web drops only the offending ids; the app rejects a stored list that breaks a cap as a whole.
        #expect(kept.isEmpty, "\(c.id)")
        #expect(store.defaults.object(forKey: ViewPreferences.collapsedKey(server)) == nil, "\(c.id)")
        #expect(Set(pinned).isSubset(of: existing), "\(c.id)")
      } else {
        // The web keeps duplicate ids; the app stores a set, so it keeps each pinned id once.
        #expect(kept == Set(pinned), "\(c.id)")
      }
    }
  }

  // MARK: Helpers

  struct HostLabels: Decodable { let cell: String; let rollupReason: String? }

  /// Resolves `resource` in English.
  static func english(_ resource: LocalizedStringResource) -> String {
    var resource = resource
    resource.locale = Locale(identifier: "en")
    return String(localized: resource)
  }

  /// The pinned `expected.text`.
  static func text(_ c: ParityCase) throws -> String {
    try #require(c.expected["text"], "\(c.id) has no expected text").decode(String.self)
  }

  static func string(_ args: ParityJSON, _ key: String) throws -> String {
    try #require(args[key], "missing arg \(key)").decode(String.self)
  }

  static func clock(_ args: ParityJSON) throws -> EstateClock {
    EstateClock(timezone: try string(args, "timezone"),
                fallback: try #require(args["tzFallback"]).decode(Bool.self))
  }

  static func bundleKind(_ args: ParityJSON) throws -> OpenEnum<BundleErrorKind> {
    let code = try string(args, "kind")
    let kind = BundleErrorKind.allCases.first { "ESTATE_BUNDLE_" + $0.rawValue.uppercased() == code }
    let known = try #require(kind, "unknown bundle kind \(code)")
    return .known(known)
  }

  static func fixture<T: Decodable>(_ ref: ParityFixtureRef, as type: T.Type) throws -> T {
    let catalog = try FixtureCatalog.locate()
    let entry = try catalog.entry(operation: ref.operation, kind: .response, scenario: ref.scenario)
    return try JSONDecoder().decode(type, from: catalog.data(for: entry))
  }

  static func interval(_ json: ParityJSON) throws -> SwimInterval {
    let severity = try #require(SeverityKey(rawValue: try string(json, "severity")))
    let target: TargetRef? = switch json["target"] {
    case nil, .null?: nil
    case let value?: try value.decode(TargetRef.self)
    }
    return SwimInterval(laneID: try string(json, "laneId"), alertname: try string(json, "alertname"),
                        severity: severity, target: target,
                        unmatched: try #require(json["unmatched"]).decode(Bool.self),
                        start: try #require(json["start"]).decode(Double.self),
                        end: try #require(json["end"]).decode(Double.self))
  }

  /// A source headline built from catalog copy, as the Alerts part markers show it.
  static func headline(label: String, availability: DataAvailability, clock: EstateClock) -> String {
    let at: String
    if let date = availability.lastGoodAt?.date {
      let formatted = clock.format(date)
      at = clock.showsFallbackMarker ? english(MonitoringStrings.timeWithFallback(formatted)) : formatted
    } else {
      at = english(MonitoringStrings.timeUnknown)
    }
    return switch PartState(availability) {
    case .current: english(MonitoringStrings.sourceCurrent(label))
    case .stale: english(MonitoringStrings.sourceStale(label, at))
    case .unavailable: english(MonitoringStrings.sourceUnreachable(label, at))
    case .notConfigured: english(MonitoringStrings.sourceNotConfigured(label))
    }
  }

  /// The app's text for one `copy` case.
  static func copyText(_ c: ParityCase) throws -> String {
    let id = c.id
    let args = c.args
    switch id {
    case "NO_FIRING_ALERTS_TEXT": return english(MonitoringStrings.noFiringAlerts)
    case "ALERT_STATE_STALE_TEXT": return english(MonitoringStrings.alertStateStale)
    case "TZ_FALLBACK_MARKER": return english(MonitoringStrings.tzFallbackMarker)
    case "COVERAGE_UNAVAILABLE_MESSAGE": return english(MonitoringStrings.coverageUnavailableMessage)
    case "UNNAMED_ALERT": return english(MonitoringStrings.unnamedAlert)
    case "STAT_UNAVAILABLE_TEXT": return english(MonitoringStrings.statUnavailable)
    case "LAST_GOOD_UNAVAILABLE_TEXT", "lastGoodLabel/unavailable": return english(MonitoringStrings.lastGoodUnavailable)
    case "NO_RATIONALE": return english(MonitoringStrings.noRationale)
    case "NO_TARGET_ALERTS_TEXT": return english(MonitoringStrings.noTargetAlerts)
    case "NO_HOSTS_TITLE": return english(MonitoringStrings.noHosts)
    case "HISTORY_UNAVAILABLE_MESSAGE": return english(MonitoringStrings.historyUnavailable)
    case "lastGoodLabel/at": return english(MonitoringStrings.lastGood(try string(args, "time")))
    case "evidenceQualifier/stale": return english(MonitoringStrings.evidenceStale(try string(args, "lastGood")))
    case "evidenceQualifier/notCurrent":
      return english(MonitoringStrings.evidenceNotCurrent(try string(args, "lastGood")))
    case "formatLastGood/timeUnknown": return english(MonitoringStrings.timeUnknown)
    case "formatLastGood/fallback": return english(MonitoringStrings.timeWithFallback(try string(args, "time")))
    case "sourceStatusViews/0": return english(MonitoringStrings.sourceAlertmanager)
    case "sourceStatusViews/1": return english(MonitoringStrings.sourceVmalert)
    case "cellLabel/typical", "rollupReason/typical":
      let wanted = try string(args, "drilldownId")
      let hosts = try TestPayloads.overview().hosts
      let host = try #require(hosts.first { $0.drilldownId == wanted })
      if id.hasPrefix("cell") { return MonitoringA11y.cellLabel(host) }
      return try #require(MonitoringA11y.rollupReason(host))
    case "serviceLabel/typical":
      let wanted = try string(args, "drilldownId")
      let services = try TestPayloads.overview().hosts.flatMap(\.services)
      let service = try #require(services.first { $0.drilldownId == wanted })
      return MonitoringA11y.serviceLabel(service)
    case "swimIntervalText/unmatched":
      guard case .inline(_, let value) = c.input else { throw CopyCaseError.unmapped(id) }
      return MonitoringA11y.swimIntervalText(try interval(value), tree: nil, clock: try clock(args))
    default: break
    }
    let (symbol, variant) = splitID(id)
    switch symbol {
    case "AVAILABILITY_LABEL":
      let state = try #require(AvailabilityState(rawValue: variant))
      return english(StatusTables.availability(.known(state)).label)
    case "historyErrorMessage": return english(MonitoringStrings.historyError(code: variant))
    case "ERROR_MESSAGES": return english(MonitoringStrings.bundleError(kind: try bundleKind(args)))
    case "pausedWindowOutOfHistoryText": return english(MonitoringStrings.pausedWindowOutOfHistory(range: variant))
    case "sourceStatusHeadline":
      let label = try string(args, "label")
      let time = try string(args, "time")
      switch variant {
      case "current": return english(MonitoringStrings.sourceCurrent(label))
      case "stale": return english(MonitoringStrings.sourceStale(label, time))
      case "unavailable": return english(MonitoringStrings.sourceUnreachable(label, time))
      case "not-configured": return english(MonitoringStrings.sourceNotConfigured(label))
      default: throw CopyCaseError.unmapped(id)
      }
    default: throw CopyCaseError.unmapped(id)
    }
  }

  static func splitID(_ id: String) -> (String, String) {
    guard let slash = id.firstIndex(of: "/") else { return (id, "") }
    return (String(id[..<slash]), String(id[id.index(after: slash)...]))
  }

  enum CopyCaseError: Error, CustomStringConvertible {
    case unmapped(String)
    var description: String {
      switch self { case .unmapped(let id): "copy case \(id) has no MonitoringStrings mapping" }
    }
  }
}
