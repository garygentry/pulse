# API Reference

Public API of the two iOS Monitoring targets. Signatures are copied from the source. Wire types (`OverviewSnapshotV2`, `AlertsPayload`, `EstatePayload`, `TimelinePayload`, `ActiveAlert`, `TargetRef`, `RangeID`, `PulseError`, …) come from `PulseKit`. Foundation types (`ConnectionStore`, `SavedServer`, `ServerID`, `SectionRegistry`, `RouteRegistry`, `Router`, `AppSection`) come from `ConnectionStore` and `AppShell`.

All `MonitoringCore` functions are pure, synchronous and total: no I/O, no logging, nothing traps on wire or route input. All `Monitoring` types are `@MainActor`.

---

## Monitoring: composition and runtime

### `MonitoringModule.install(store:sections:routes:router:) -> MonitoringCoordinator`

Registers the four section roots (Alerts with its tab badge), the five routes, and the preferences removal participant. Returns the coordinator to inject with `.environment`. It performs no I/O and starts no task. Call it once.

```swift
// Release
public static func install(store: ConnectionStore, sections: SectionRegistry, routes: RouteRegistry,
                           router: Router) -> MonitoringCoordinator
// Debug only: debugTimelinePausedOffset seeds each new session's Timeline as paused that far in the past
public static func install(store: ConnectionStore, sections: SectionRegistry, routes: RouteRegistry,
                           router: Router, debugTimelinePausedOffset: Duration? = nil) -> MonitoringCoordinator
```

**Example:**
```swift
import AppShell
import ConnectionStore
import Monitoring

let routes = RouteRegistry()
let sections = SectionRegistry()
let router = Router(store: store, routes: routes)
let monitoring = MonitoringModule.install(store: store, sections: sections, routes: routes, router: router)
```

### `MonitoringCoordinator`

`@MainActor @Observable public final class`. Owns the one session for the active server.

| Member | Description |
|---|---|
| `public private(set) var session: MonitoringSession?` | The current session; `nil` with no active server |
| `public let preferences: ViewPreferences` | Shared by every session |
| `public convenience init(store: ConnectionStore)` | Production: reads through `store.client`, `ContinuousClock`, the shared route inbox, `UserDefaults.standard` |
| `public func activeServerChanged() async` | Follows the active server. Idempotent for the same server; otherwise cancels the old session, builds a new one, carries the visible section, and calls `inbox.noteSessionBuilt(server:)` |
| `public func sceneBecameActive()` | Resumes live work. The first activation after launch is a no-op |
| `public func sceneEnteredBackground()` | Pauses live work and keeps every value |

### `MonitoringSession`

`@MainActor @Observable public final class`. All monitoring state for one server, discarded whole on a switch.

| Member | Description |
|---|---|
| `public let server: SavedServer` | The owning server |
| `public let overview: ViewStore<OverviewSnapshotV2>` | Started at session creation |
| `public let alerts: ViewStore<AlertsPayload>` | |
| `public let estate: ViewStore<EstatePayload>` | |
| `public let timeline: ViewStore<TimelinePayload>` | |
| `public var alertsTab: AlertsTab` | Default `.firing` |
| `public var alertFilters: FacetSelection` | Default `.none`. In memory only |
| `public var estateTab: EstateTab` | Default `.inventory` |
| `public var estateSearch: String` | Inventory search |
| `public var findingsFilter: FindingsFilter` | Default `.none` |
| `public var timelineRange: RangeID` | Default `.h24`. Propagates to every timeline-scope history loader |
| `public var timelinePausedAt: Date?` | `nil` is live. Pausing stops timeline loaders' refresh |
| `public var timelineSelection: String?` | Lane to scroll to after a route; cleared once shown |
| `public let detailMemory: DetailMemory` | Last-seen alerts and targets |
| `public var visibleSection: AppSection?` | Set by each root's `onAppear` |
| `public var badgeCount: Int?` | Overview firing count when overview data is shown and the server is active and compatible; `nil` otherwise. Never `0` |
| `public var clock: EstateClock` | From the latest overview's estate header, else `.utc` (with fallback marker) |
| `public convenience init(server: SavedServer, store: ConnectionStore)` | A session reading through `store.client` |
| `public func history(_ spec: ChartSpec) -> HistoryLoader` | The detail-scope loader for `spec`, created once and cached for the session |

### `ViewStore<Value: Sendable & Equatable>`

`@MainActor @Observable public final class`. One current view's data for the session's server.

```swift
public enum Phase: Equatable, Sendable { case idle, loading, loaded(receivedAt: Date) }

public let view: ViewKind
public private(set) var phase: Phase
public private(set) var value: Value?            // last good value, kept across failures
public private(set) var lastFailure: PulseError? // cleared on the next applied value; never .cancelled
public private(set) var isStarted: Bool

public func ensureStarted()   // fetch, then follow identityChanged(view) for the session's life; idempotent
public func refresh() async   // fetch now; returns when applied or dropped, or at once if no fetch may be issued
```

A result applies only when it is newer than the last applied one, the server is still active, and the answering reader is still current. See [Fetch and Apply Discipline](./architecture.md#fetch-and-apply-discipline).

### `HistoryLoader`

`@MainActor @Observable public final class`. One chart's data on one screen. Get one from `MonitoringSession.history(_:)`.

```swift
public enum Data: Sendable, Equatable {
  case series(HistoryPayload)               // target or estate series
  case intervals(IntervalHistoryPayload)    // alert history
  case endpoint(EndpointHistoryPayload)     // check results for one endpoint
}
public enum Phase: Equatable, Sendable { case idle, loading, loaded, failed(HistoryFailure), omitted }

public let spec: ChartSpec
public private(set) var phase: Phase
public private(set) var data: Data?   // kept while refreshing and across failures
public var range: RangeID?            // explicit choice; nil uses spec.defaultRange. Setting it refetches when visible

public func appear()      // start fetching and the 60 s refresh; balanced by disappear()
public func disappear()   // when the last screen leaves: cancel request, timer and overloaded wait
public func retry()       // only when the failure is retryable and no overloaded wait is pending
public func refresh()     // pull to refresh: fetch now and restart the timer
```

**Example:**
```swift
import MonitoringCore
import Monitoring
import SwiftUI

struct AlertHistorySection: View {
  let session: MonitoringSession
  var body: some View {
    let spec = ChartSpecs.alertHistory(timeline: session.timeline.value)
    HistoryChart(loader: session.history(spec), clock: session.clock)
  }
}
```

### `DetailMemory`

`@MainActor public final class`. Last-seen alerts (≤ 1,024) and targets (≤ 400) for the session, oldest evicted. In memory only. The session feeds it from every applied overview, alerts and estate value.

```swift
public init()
public func remember(alerts incoming: [ActiveAlert])
public func remember(overview: OverviewSnapshotV2?, estate: EstatePayload?)
public func alert(_ fingerprint: String) -> ActiveAlert?
public func target(_ key: TargetKey) -> TargetFacts?
```

### `ViewPreferences`

`@MainActor public final class`. Overview grouping and sort (global) and collapsed groups (per server), stored as JSON in `UserDefaults`. Invalid stored values read as "no preference" and are removed. Nothing throws or logs.

```swift
public struct Overview: Codable, Sendable, Equatable {
  public var formatVersion: Int   // always 1 on write
  public var groupBy: GroupMode
  public var sortBy: SortMode
  public static let defaults: Overview   // groupBy: .class, sortBy: .status
}
public nonisolated static let overviewKey: String                       // "monitoring.overview.v1"
public nonisolated static func collapsedKey(_ server: ServerID) -> String // "monitoring.overview.collapsed.v1.<uuid>"
public nonisolated static let maxCollapsedIDs: Int, maxIDLength: Int   // 256, 512

public init(defaults: UserDefaults = .standard)
public var overview: Overview
public func collapsed(for server: ServerID) -> Set<String>
public func setCollapsed(_ ids: Set<String>, for server: ServerID)   // an invalid set is not written
public func reconcile(server: ServerID, existing: Set<String>)       // drops ids no longer present
```

### `MonitoringReader`

The reads `ViewStore` and `HistoryLoader` make. `PulseClient` conforms. Tests substitute a stub actor.

```swift
public protocol MonitoringReader: AnyObject, Sendable {
  nonisolated var baseURL: URL { get }
  func overview() async throws(PulseError) -> OverviewSnapshotV2
  func alerts() async throws(PulseError) -> AlertsPayload
  func estate() async throws(PulseError) -> EstatePayload
  func timeline() async throws(PulseError) -> TimelinePayload
  func targetHistory(drilldownID: String, query: OpenEnum<TargetQueryID>, range: RangeID?)
    async throws(PulseError) -> HistoryPayload
  func alertHistory(range: RangeID?) async throws(PulseError) -> IntervalHistoryPayload
  func checkHistory(endpoint: String, range: RangeID?) async throws(PulseError) -> EndpointHistoryPayload
  func estateHistory(_ query: OpenEnum<EstateQueryID>, range: RangeID?) async throws(PulseError) -> HistoryPayload
}
```

### `MonitoringTiming`

```swift
public enum MonitoringTiming {
  public static let historyRefresh: Duration        // 60 s
  public static let routeIntentHold: Duration       // 10 s
  public static let overloadedRetryFloor: Duration  // 1 s
  public static let selectionHighlight: Duration    // 2 s
  public static let timelineNowTick: Duration       // 60 s
}
```

---

## Monitoring: screens

Every root and detail view reads `MonitoringCoordinator`, `ConnectionStore` and (where it navigates) `Router` from the environment, and shows `StateView.loading` while there is no session. `MonitoringHost` installs `.monitoringDestinations()` around each root, so it can push alert and target detail.

```swift
public struct OverviewRoot: View { public init() }
public struct AlertsRoot: View { public init() }
public struct EstateRoot: View { public init() }
public struct TimelineRoot: View { public init() }
public struct AlertDetailView: View { public init(fingerprint: String) }
public struct TargetDetailView: View { public init(key: TargetKey) }
public struct HistoryChart: View {
  public init(loader: HistoryLoader, clock: EstateClock, alertKey: AlertLaneKey? = nil)
}
```

`HistoryChart` with an `alertKey` draws alert intervals and highlights the alert's own lanes (`AlertLaneMatching`).

**Example**, hosting Overview in another surface:
```swift
import AppShell
import ConnectionStore
import Monitoring
import SwiftUI

struct EmbeddedOverview: View {
  let store: ConnectionStore
  let router: Router
  let coordinator: MonitoringCoordinator

  var body: some View {
    NavigationStack { OverviewRoot() }
      .environment(store)
      .environment(router)
      .environment(coordinator)
      .task(id: store.active?.id) { await coordinator.activeServerChanged() }
  }
}
```

### `MonitoringDestination`

```swift
public enum MonitoringDestination: Hashable, Codable, Sendable {
  case alert(fingerprint: String)
  case target(TargetKey)
}
```

The only value Monitoring puts on a navigation path, whether from `NavigationLink(value:)` or a route destination.

---

## Monitoring: routes

### `MonitoringRoutes.register(in:)`

```swift
@MainActor public static func register(in registry: RouteRegistry)
```

Registers `alert`, `target`, `alerts`, `estate` and `timeline`. `install` already calls this, and a second registration is the registry's Debug trap. Detail routes return a destination path and clear the inbox. List routes return the section and post a `RouteIntent`. A rejected parameter throws `RouteError.invalidParameters(name)`.

### `RouteIntent`

```swift
public enum RouteIntent: Sendable, Equatable {
  case alerts(tab: AlertsTab, filters: FacetSelection)   // replaces tab and filters
  case estate(tab: EstateTab)                            // replaces the tab only
  case timeline(range: RangeID, selected: String?)       // range, resume live, scroll to and highlight lane
  public var section: AppSection { get }
}
```

### `MonitoringRouteInbox`

`@MainActor @Observable public final class`. Carries list-route intents from handlers to section roots.

```swift
public struct Entry: Sendable, Equatable {
  public let server: ServerID
  public let intent: RouteIntent
  public let postedAt: Duration
}
public static let shared: MonitoringRouteInbox
public private(set) var pending: [AppSection: Entry]   // at most one entry

public func post(_ intent: RouteIntent, server: ServerID)          // clears every older entry
public func supersede()                                            // clears every entry
public func noteSessionBuilt(server: ServerID)                     // keeps only entries for `server` within the hold
public func take(section: AppSection, server: ServerID) -> RouteIntent?   // consume once; drops stale entries
```

---

## MonitoringCore: common

### `PartState`

```swift
public enum PartState: Sendable, Equatable {
  case current
  case stale(lastGoodAt: Date?, message: String?)
  case unavailable(lastGoodAt: Date?, message: String?)
  case notConfigured

  public init(_ availability: DataAvailability)     // unknown wire state → .unavailable
  public init(compat: SourceHealthCompat)           // legacy overview sources: ok → .current, else .unavailable
  public var isCurrent: Bool { get }
  public var lastGoodAt: Date? { get }
}
```

### `ContentState.decide(hasValue:totalCount:visibleCount:activeFilterCount:part:reason:) -> ContentState`

The one decision every list uses. Rules, in order: no value → `.loading`; rows visible → `.content`; rows exist but filters hide them → `.filteredEmpty(activeFilterCount:)`; nothing and the part is current → `.empty(reason)`; otherwise → `.content`, so the part marker shows instead of an empty message.

```swift
import MonitoringCore
import PulseKit

func firingState(_ payload: AlertsPayload?, selection: FacetSelection) -> ContentState {
  guard let payload else {
    return ContentState.decide(hasValue: false, totalCount: 0, visibleCount: 0, activeFilterCount: 0,
                               part: .current, reason: .noFiringAlerts)
  }
  let part = PartState(payload.alertmanager)
  return ContentState.decide(hasValue: true, totalCount: payload.alerts.count,
                             visibleCount: FiringList.visibleRows(payload, selection: selection).count,
                             activeFilterCount: selection.activeCount, part: part, reason: .noFiringAlerts)
}
```

`EmptyReason` cases: `noFiringAlerts`, `noRules`, `noSilences`, `noHosts`, `noInventory`, `noCoverageRows`, `noFindings`, `noLanes`, `noAlertHistory`, `noRelatedAlerts`, `noSignals`, `noChecks`, `noTargetAlerts`.

### `EffectiveStatus`

```swift
public static func of(_ evidence: TargetStatusEvidence) -> TargetStatus      // overview rule
public static func estate(base: TargetStatus, stale: Bool) -> TargetStatus   // estate rule: stale && .ok → .unknown
```

### `SeverityKey`

```swift
public enum SeverityKey: String, Sendable, Hashable, CaseIterable, Codable { case critical, warning, info, unknown }
public static func normalise(_ raw: String) -> SeverityKey   // exact, case-sensitive; anything else → .unknown
public init(_ overview: OpenEnum<OverviewSeverity>)
public init(_ history: OpenEnum<HistorySeverity>)
```

Raw values equal the shell's alert-severity keys, so screens pass `rawValue` to `StatusTables.alertSeverity`.

### `TargetKey`

```swift
public struct TargetKey: Hashable, Codable, Sendable, CustomStringConvertible {
  public enum Kind: String, Codable, Sendable, CaseIterable { case host, service }
  public let kind: Kind
  public let id: String              // opaque drilldown id; compared and passed back, never parsed
  public init(kind: Kind, id: String)
  public init?(_ ref: TargetRef)     // nil for endpoint and unknown kinds
}
```

### `EstateClock`

```swift
public struct EstateClock: Sendable, Equatable {
  public static let fallbackMarker: String   // "TZ not configured — showing UTC"
  public static let unparseable: String      // "—"
  public static let utc: EstateClock         // UTC with the fallback marker
  public init(timezone: String, fallback: Bool)   // unknown or empty zone → UTC with marker
  public func format(_ instant: Date) -> String   // "YYYY-MM-DD HH:MM:SS <abbr>", web-identical abbreviation
  public func relative(_ instant: Date, now: Date) -> String   // "just now", "12s ago", "5m ago", "3h ago", "2d ago"
  public var showsFallbackMarker: Bool { get }
  public var zoneIdentifier: String { get }
}
```

```swift
import Foundation
import MonitoringCore

let clock = EstateClock(timezone: "Europe/London", fallback: false)
let text = clock.format(Date(timeIntervalSince1970: 1_767_225_600))   // "2026-01-01 00:00:00 GMT+0"
```

### `ContractLimits` and `ListCompleteness`

```swift
public enum ContractLimits {
  public static let alerts = 1024, rules = 2048, silences = 1024
  public static let overviewHosts = 100, overviewServices = 300, overviewAlerts = 1024, targetActiveAlerts = 1024
  public static let signals = 4096, recentChecks = 2048, targetChecks = 2048, hostAddresses = 64
  public static let liveTargets = 2048, findings = 1024, declaredVersusScraped = 4096
  public static let timelineTargets = 2048, timelineDomains = 512, checkEndpoints = 511
}
public enum ListCompleteness {
  public static func mayBeIncomplete(count: Int, cap: Int) -> Bool   // cap > 0 && count >= cap
}
```

### `TextOrdering`

`compare(_:_:) -> ComparisonResult` and `areInIncreasingOrder(_:_:) -> Bool`: the web's locale-independent text ordering, used wherever names are sorted.

---

## MonitoringCore: Overview

### `OverviewSummary`

```swift
public static let coverageUnavailableMessage: String
public static func stats(_ snapshot: OverviewSnapshotV2) -> OverviewStats
public static func firingCount(_ snapshot: OverviewSnapshotV2) -> Int          // snapshot.alerts.count; badge source
public static func worstStatus(_ snapshot: OverviewSnapshotV2) -> TargetStatus // .unknown with no hosts
public static func health(_ snapshot: OverviewSnapshotV2) -> EstateHealth
```

`OverviewStats` has `hosts`/`services: StatusCounts`, `firing: SeverityCounts`, `silenced`, `inhibited`, `coverage: CoverageStat`, `engine: EngineStat` and `alertsPart: PartState`. `EstateHealth` has `worst: TargetStatus`, `firingCount: Int` and `alertsPart: PartState`. When `alertsPart` isn't current, the count may be stale.

### `OverviewGrid`

```swift
public enum GroupMode: String, Codable, Sendable, CaseIterable { case `class`, status, name }
public enum SortMode: String, Codable, Sendable, CaseIterable { case `class`, status, name }
public static let sortOrder: [TargetStatus]   // critical, warning, unknown, ok, suppressed
public static func statusRank(_ status: TargetStatus) -> Int
public static func groups(_ snapshot: OverviewSnapshotV2, groupBy: GroupMode, sortBy: SortMode) -> [OverviewGroup]
public static func rollupReason(_ host: HostStatus) -> RollupReason?
```

`OverviewGroup` has `id`, `label: GroupLabel` and `hosts: [HostRow]`. Each `HostRow` nests `ServiceRow`s in server order. `OverviewPreferencesModel.validCollapsedIDs(_:maxCount:maxLength:)` and `reconcile(collapsed:groups:)` validate and prune stored collapsed ids.

### `FiringStrip`

```swift
public static func decide(_ snapshot: OverviewSnapshotV2, viewIsLive: Bool) -> FiringStripState
public static func detailText(_ lastGood: FiringStripState.LastGood, clock: EstateClock) -> String
```

`FiringStripState` has `rows`, `notice` (none, or stale/unavailable with last-good detail), `ackedCount` and `mayBeIncomplete`.

---

## MonitoringCore: Alerts

### `Facet` and `FacetSelection`

```swift
public enum Facet: String, Codable, Sendable, CaseIterable {
  case severity, state, group, hostService, ruleFamily, ack
  public var queryKey: String { get }   // sev, state, group, hs, family, ack
}
public struct FacetSelection: Hashable, Codable, Sendable {
  public var values: [Facet: Set<String>]
  public static let none: FacetSelection
  public init(values: [Facet: Set<String>] = [:])
  public var activeCount: Int { get }
  public var isEmpty: Bool { get }
  public mutating func toggle(_ value: String, in facet: Facet)
}
```

Values are ORed within a facet and ANDed across facets.

### `AlertFacets`

```swift
public static let acked: String, unacked: String
public static func values(_ payload: AlertsPayload) -> [Facet: [String]]   // facet options present in the payload
public static func value(of alert: ActiveAlert, for facet: Facet, families: RuleFamilyIndex) -> String?
public static func matches(_ alert: ActiveAlert, _ selection: FacetSelection, in payload: AlertsPayload) -> Bool
public static func matches(_ alert: ActiveAlert, _ selection: FacetSelection, families: RuleFamilyIndex) -> Bool
public static func hostServiceValue(_ target: TargetRef?) -> String?
public static func resolveTargetAlias(_ id: String, available: [String]) -> Set<String>
```

### `FiringList`

```swift
public static let heartbeatAlertName: String   // "DeadMansSwitch"
public static func rows(_ payload: AlertsPayload) -> [ActiveAlert]   // server order, heartbeat included
public static func visibleRows(_ payload: AlertsPayload, selection: FacetSelection) -> [ActiveAlert]
public static func heartbeatNames(_ payload: AlertsPayload) -> Set<String>
public static func mayBeIncomplete(_ payload: AlertsPayload) -> Bool
```

### Rule catalog, silences and related alerts

```swift
RuleFamilyIndex(_ rules: [RuleState]); func family(of name: String) -> String   // "ungrouped" when none
AlertRows.ruleRows(_ payload: AlertsPayload) -> [RuleRow]
AlertRows.keyValues(_ alert: ActiveAlert) -> [AlertKeyValue]   // labels then annotations
AlertRows.ageText(startsAt: WireTimestamp, now: Date) -> String
AlertRows.summaryText(_ alert: ActiveAlert) -> String
SilenceResolution.resolve(_ alert: ActiveAlert, silences: [ActiveSilence]) -> SilenceResolution   // matched, missingCount
SilenceResolution.matcherExpression(_ matcher: SilenceMatcher) -> String
RelatedAlerts.related(to alert: ActiveAlert, in alerts: [ActiveAlert]) -> [ActiveAlert]   // same target, server order
AlertsSourceSummary.firing / catalog / silences(_ payload: AlertsPayload) -> SourceHeadline?
AlertsSourceSummary.text(_ headline: SourceHeadline, clock: EstateClock) -> String
```

### `RoutingExplanation.explain(alert:estate:estatePart:) -> RoutingExplanationResult`

```swift
public static func explain(alert: ActiveAlert, estate: EstatePayload?, estatePart: PartState)
  -> RoutingExplanationResult
```

The result has these fields:

- `intent: RoutingIntent`: the taxonomy row for the severity (channels, repeat interval, group window, quiet-hours bypass).
- `expected: [String]?`: the union of channels over the estate's `routingOverrides` for the alert's raw severity, sorted; `nil` when none is declared.
- `expectedPart: PartState`
- `actual: [String]`: `alert.receivers`.
- `mismatch: RoutingMismatch?`: `.missing([String])` or `.noReceivers`.
- `specialCase: RoutingSpecialCase?`: `.heartbeat` or `.unknownSeverity`.

`RoutingTaxonomy` holds the pinned severity table (`severities`, `webhookMirror`, `heartbeatSeverity`, `intent(for:)`).

### `AlertDetailModel.build(...) -> AlertDetailModel`

```swift
public static func build(fingerprint: String, alerts: AlertsPayload?, alertsPart: PartState,
                         estate: EstatePayload?, estatePart: PartState,
                         memory: ActiveAlert?) -> AlertDetailModel
```

`presence` is `.active(ActiveAlert)` or `.noLongerActive(lastSeen: ActiveAlert?)`. The model also carries `related`, `silences`, `missingSilenceCount`, `routing` (`nil` when no alert is known), `historyKey: AlertLaneKey?` (`nil` with no history reference) and `alertsPart`.

```swift
import MonitoringCore
import PulseKit

func isStillFiring(_ fp: String, alerts: AlertsPayload?) -> Bool {
  let model = AlertDetailModel.build(fingerprint: fp, alerts: alerts, alertsPart: .current,
                                     estate: nil, estatePart: .notConfigured, memory: nil)
  if case .active = model.presence { return true }
  return false
}
```

---

## MonitoringCore: Estate and target detail

```swift
InventoryTree.model(_ payload: EstatePayload, search: String) -> InventoryModel   // class groups, orphans, counts, coveragePart
InventoryTree.label(_ classification: CoverageClassification, staleness: CoverageStaleness?) -> CoverageLabelKey
EstateSearch.filter(_ model: WebEstateModel, query: String) -> FilteredEstate
Relationships.rows(_ model: WebEstateModel) -> RelationshipRows                 // channels, overrides, suppressions
CoverageModel.make(_ payload: EstatePayload) -> CoverageModelValue               // buckets, class totals, comparison rows
FindingsModel.make(_ payload: EstatePayload, filter: FindingsFilter) -> FindingsModelValue
DeclaredFacts.host(_ host: EstateHost) -> [DeclaredFact]
DeclaredFacts.service(_ service: EstateService) -> [DeclaredFact]
ScrapeHealth.rows(host: EstateHost, payload: EstatePayload) -> [ScrapeTargetRow]
CredentialText.display(_ ref: CredentialRef?) -> String?                         // a reference label, never a secret
```

### `TargetDetailModel.build(...) -> TargetDetailModel`

```swift
public static func build(key: TargetKey, overview: OverviewSnapshotV2?, overviewPart: PartState,
                         estate: EstatePayload?, timeline: TimelinePayload?, memory: TargetFacts?) -> TargetDetailModel
public static func build(key: TargetKey, overview: OverviewSnapshotV2?, estate: EstatePayload?,
                         timeline: TimelinePayload?, memory: TargetFacts?) -> TargetDetailModel
```

`presence` is `.present` or `.notInEstate(lastSeen: TargetFacts?)`. Fields: `status` (overview rule; `.unknown` when absent), `evidence: PartState`, `suppression`, `live: Bool?`, `signals`/`alerts`/`checks` each with a `…MayBeIncomplete` flag, `facts`, `charts: [ChartSpec]`, `links: [ExternalLink]`, `children: [TargetKey]` (hosts) and `parent: TargetKey?` (services).

`TargetDetailFacts.alertsFilter(_ key: TargetKey) -> FacetSelection` gives the Firing filter for "alerts on this target". `TargetFacts.capture(_:overview:estate:)` snapshots one target for `DetailMemory`.

### `ExternalLinkPolicy.openable(_:) -> URL?`

Accepts a Grafana or ingress URL only when it parses as given, uses `http`/`https`, has a non-empty host and carries no user or password.

---

## MonitoringCore: Timeline

```swift
LaneTree.build(overview: OverviewSnapshotV2, timeline: TimelinePayload?) -> LaneTree   // hosts → services, domains
LaneTree.node(for ref: TargetRef) -> LaneNode?
LaneTree.destination(_ node: LaneNode) -> TargetKey
ProblemOrder.apply(_ tree: LaneTree, lanes: [AlertHistoryLane], window: DateInterval) -> LaneTree
HostOrderMemo.order(tree:range:pausedAt:alertsFetchedAt:lanes:window:) -> [LaneNode]   // stable problem-first order
LaneEvidence.input(node:expanded:alertLanes:checks:noData:window:) -> LaneEvidenceInput
LaneEvidence.segments(_ input: LaneEvidenceInput) -> LaneEvidenceResult   // worst of alert and check per instant
LaneSummary.make(_ result: LaneEvidenceResult) -> LaneProblemSummary      // VoiceOver summary
SeverityRows.build(lanes: IntervalHistoryPayload, tree: LaneTree?, window: DateInterval) -> [SeverityRow]
IntervalNavigation.target(for: SwimInterval, in: IntervalHistoryPayload, alerts: [ActiveAlert]) -> IntervalTarget
```

`IntervalTarget` is `.alertDetail(fingerprint:)` when exactly one current alert owns the interval's lane, else `.firing(FacetSelection)` filtered to the interval's target or severity.

### `TimelineWindow`

```swift
public struct TimelineWindow: Sendable, Equatable {
  public var range: RangeID
  public var end: Date?   // nil is live
  public init(range: RangeID, end: Date?)
  public func interval(now: Date) -> DateInterval
  public func outsideHistory(now: Date) -> Bool   // a paused window older than servable history
  public static func duration(of range: RangeID) -> Duration
}
```

---

## MonitoringCore: History

### `ChartSource` and `ChartSpec`

```swift
public enum ChartSource: Sendable, Hashable {
  case target(drilldownID: String, query: TargetQueryID)
  case alerts
  case checks(endpoint: String)
  case estate(query: EstateQueryID)   // Timeline no-data probe only
}
public struct ChartSpec: Sendable, Hashable, Identifiable {
  public let source: ChartSource
  public let offeredRanges: [RangeID]
  public let defaultRange: RangeID?   // nil = server default; .h24 for alert history
  public init(source: ChartSource, offeredRanges: [RangeID], defaultRange: RangeID?)
  public var id: String { get }          // contains a drilldown id or endpoint: never log it
  public var failureKey: String { get }  // query id, "alerts" or "checks": safe to log
}
```

```swift
ChartSpecs.forTarget(_ key: TargetKey, timeline: TimelinePayload?) -> [ChartSpec]
ChartSpecs.alertHistory(timeline: TimelinePayload?) -> ChartSpec
HistoryRanges.offered(for source: ChartSource, timeline: TimelinePayload?) -> [RangeID]
```

A host gets CPU, memory, disk, load and liveness charts. A service gets deep health and backup age, then check latency for each endpoint it parents. Every chart appears only when the timeline index lists that query for the target.

### `HistoryFailure.classify(_:offered:current:) -> HistoryFailure?`

Maps a `PulseError` to a chart failure. It returns `nil` for `.cancelled` (render nothing) and `.incompatible` (the chrome handles it). Cases: `overloaded(retryAfter:)`, `rangeUnsupported(suggested:)`, `sourceUnavailable`, `sourceTimeout`, `targetNotFound`, `notApplicable`, `modelChanged`, `limitExceeded`, `cancelledByServer`, `omitted`, `bundle(kind:)`, `generic(message:)`, `transport`. `isRetryable` is `false` only for `targetNotFound`, `notApplicable` and `omitted`. `code` gives the web error code.

### Series and summaries

```swift
ChartSeries.make(_ payload: HistoryPayload, fallbackLabel: String) -> ChartData
ChartSeries.make(_ payload: EndpointHistoryPayload, fallbackLabel: String) -> ChartData
ChartSeries.nearest(_ segments: [ChartSegment], to t: Date, maxDistance: TimeInterval) -> (t: Date, v: Double)?   // scrub readout
ChartSeries.formatValue(_ v: Double, unit: OpenEnum<MetricUnit>) -> String                      // web formatChartValue
ChartSummary.make(_ payload: HistoryPayload / IntervalHistoryPayload, lanes: / EndpointHistoryPayload) -> ChartSummary
AlertLaneMatching.lanes(for key: AlertLaneKey, in payload: IntervalHistoryPayload) -> AlertLaneMatch
AlertLaneMatching.isOwnLane(_ lane: AlertHistoryLane, key: AlertLaneKey) -> Bool
```

`ChartData.hasData` is `false` when every value is `nil`. The chart then says "no data in range" rather than drawing a flat line.

---

## MonitoringCore: links

### `MonitoringRoute`

```swift
public enum MonitoringRoute: Sendable, Equatable {
  case alert(fingerprint: String)
  case target(TargetKey)
  case alerts(tab: AlertsTab, filters: FacetSelection)
  case estate(tab: EstateTab)
  case timeline(range: RangeID, selected: String?)
}
public struct RouteParameterError: Error, Sendable, Equatable { public let name: String }  // never the value
public enum PushTargetRoute: Sendable, Equatable { case home, route(MonitoringRoute) }
public enum AlertsTab: String, Codable, Sendable, CaseIterable { case firing, catalog, silences }
public enum EstateTab: String, Codable, Sendable, CaseIterable { case inventory, coverage, findings }
```

### `MonitoringRouteGrammar`

```swift
public static func parse(path: String, params: [String: String]) -> Result<MonitoringRoute, RouteParameterError>
public static func encode(_ route: MonitoringRoute) -> (path: String, params: [String: String])
public static func query(path: String, params: [String: String]) -> String
public static func url(for route: MonitoringRoute, server: String?) -> URL?   // nil when > 2,048 bytes
public static func pushRoute(screen: String, fingerprint: String?) -> PushTargetRoute
public static func expandTargetAlias(_ id: String) -> [String]
public static func resolveTargetAlias(_ filters: FacetSelection, available: Set<String>?) -> FacetSelection
public static func normaliseLegacyRef(_ ref: String) -> String
```

`Path` (`alert`, `target`, `alerts`, `estate`, `timeline`, `all`), `Key` and `Limits` hold the grammar's constants.

```swift
import MonitoringCore

let route = MonitoringRoute.alerts(tab: .firing, filters: FacetSelection(values: [.severity: ["critical"]]))
let url = MonitoringRouteGrammar.url(for: route, server: nil)
// pulse://open/alerts?tab=firing&sev=critical

switch MonitoringRouteGrammar.pushRoute(screen: "alert", fingerprint: "0123456789abcdef") {
case .route(let r): print(MonitoringRouteGrammar.url(for: r, server: nil)!)   // pulse://open/alert?fp=0123456789abcdef
case .home: break
}
```
