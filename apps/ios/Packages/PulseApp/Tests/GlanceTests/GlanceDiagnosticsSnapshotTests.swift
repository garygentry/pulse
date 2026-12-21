import ConnectionStore
import Foundation
import GlanceCore
import GlanceWidgetsUI
import PulseKit
import PulseTestSupport
import Testing
@testable import Glance

@MainActor
@Suite struct GlanceDiagnosticsSnapshotTests {
  nonisolated static let homeKey = GroupStoreTests.key
  nonisolated static let removedKey = GroupStoreTests.other
  nonisolated static let t0 = GroupStoreTests.t0
  static var homeID: ServerID { ServerID(homeKey) }

  static func server(nickname: String = "Home", baseURL: String = "https://pulse.example.com",
                     capabilities: [ServerCapability] = [KnownCapability.push, KnownCapability.writes])
    -> SavedServer {
    SavedServer(id: homeID, baseURL: URL(string: baseURL)!, nickname: nickname,
                lastHandshake: HandshakeRecord(outcome: .known(.compatible), contract: nil,
                                               capabilities: capabilities, at: t0))
  }

  static func snapshot(servers: [SavedServer] = [server()], push: ServerID? = nil,
                       hint: DeviceWriteHint? = nil, lastWrite: GlanceWriteRecord? = nil,
                       follows: [MirroredFollow] = [], records: [WidgetRefreshRecord] = [],
                       problem: GlanceDiagnosticsModel.LoadProblem? = nil) -> GlanceDiagnosticsSnapshot {
    GlanceDiagnosticsSnapshot.make(servers: servers, pushServerID: push, hint: { _ in hint }, lastWrite: lastWrite,
                                   follows: follows, records: records, widgetProblem: problem)
  }

  // MARK: Denial copy (every case)

  /// One exemplar per `WriteDenial` shape, with the expected copy. The switch in `shape(of:)` keeps it complete.
  nonisolated static var denialRows: [(WriteDenial, String)] {
    var rows: [(WriteDenial, String)] = DeviceWriteDenialCode.allCases.map { code in
      let text = switch code {
      case .deviceUnrecognised: "The server doesn't recognise this iPhone's pairing"
      case .authModeNone: "The server doesn't identify people, so phone writes are off"
      case .noTrustedIdentity: "The server couldn't identify you from this iPhone"
      case .pushInactive: "Notifications are not set up on the server"
      case .writePathDegraded: "Writes are unavailable on the server right now"
      case .capabilityFalse: "The server doesn't offer writes"
      }
      return (.server(.known(code)), text)
    }
    rows.append((.server(.unknown("future-code")), "The server doesn't offer writes"))
    rows.append((.credentialNotReceived,
                 "The server didn't receive this iPhone's pairing; check that the proxy forwards X-Pulse-Device"))
    rows.append((.crossOrigin,
                 "The server didn't receive this iPhone's pairing — the proxy may not forward X-Pulse-Device"))
    rows.append((.proxyRefused, "The proxy in front of the server refused this iPhone"))
    rows.append((.unsupported, "This server doesn't support phone writes"))
    rows.append((.notPushServer, "Writes are available on the server notifications are paired with"))
    rows += MutationRefusalReason.allCases.map { (.refused($0), "Last write was refused (\($0.rawValue))") }
    return rows
  }

  enum DenialShape: CaseIterable { case server, credentialNotReceived, crossOrigin, proxyRefused, unsupported,
                                         notPushServer, refused }

  nonisolated static func shape(of denial: WriteDenial) -> DenialShape {
    switch denial {
    case .server: .server
    case .credentialNotReceived: .credentialNotReceived
    case .crossOrigin: .crossOrigin
    case .proxyRefused: .proxyRefused
    case .unsupported: .unsupported
    case .notPushServer: .notPushServer
    case .refused: .refused
    }
  }

  @Test func exemplarsCoverEveryDenialShape() {
    #expect(Set(Self.denialRows.map { Self.shape(of: $0.0) }) == Set(DenialShape.allCases))
  }

  @Test func everyDenialHasItsCopy() {
    for (denial, expected) in Self.denialRows {
      #expect(GlanceDiagnosticsSnapshot.denialText(denial) == expected, "\(denial)")
    }
  }

  @Test func denialCopyHasNoDefault() throws {
    let source = try SourceTree.read("Packages/PulseApp/Sources/Glance/Diagnostics/GlanceDiagnosticsSection.swift")
    let start = try #require(source.range(of: "static func denialText(_ denial: WriteDenial) -> String {"))
    let end = try #require(source.range(of: "\n  }\n", range: start.upperBound..<source.endIndex))
    #expect(!source[start.lowerBound..<end.lowerBound].contains("default"))
  }

  // MARK: Server rows

  @Test func missingHintIsNotCheckedYet() {
    let snap = Self.snapshot(push: Self.homeID, hint: nil)
    let lines = GlanceDiagnosticsSnapshot.lines(snap.servers[0])
    #expect(lines.last == "Not checked yet")
    #expect(lines.contains("Acknowledge: unavailable"))
    #expect(lines.contains("Silence: unavailable"))
  }

  @Test func hintGivesAvailabilityAndCheckedTime() {
    let hint = DeviceWriteHint(ack: true, silence: true, denial: nil, at: Self.t0)
    let row = Self.snapshot(push: Self.homeID, hint: hint).servers[0]
    #expect(row.ack && row.silence && row.denial == nil && row.isPushServer && row.advertisesWrites)
    let lines = GlanceDiagnosticsSnapshot.lines(row)
    #expect(lines == ["Home", "Acknowledge: available", "Silence: available",
                      "Checked \(GlanceDiagnosticsSnapshot.format(Self.t0))"])
  }

  @Test func deniedHintShowsDenialCopy() {
    let hint = DeviceWriteHint(ack: false, silence: false, denial: .credentialNotReceived, at: Self.t0)
    let lines = GlanceDiagnosticsSnapshot.lines(Self.snapshot(push: Self.homeID, hint: hint).servers[0])
    #expect(lines.contains(GlanceDiagnosticsSnapshot.denialText(.credentialNotReceived)))
  }

  @Test func nonPushServerIsNotPushServerDenial() {
    let row = Self.snapshot(push: nil).servers[0]
    #expect(row.denial == .notPushServer)
    #expect(!row.isPushServer)
  }

  // MARK: Removed servers

  @Test func writeAndFollowOnRemovedServerNameRemovedServer() {
    let write = GlanceWriteRecord(server: Self.removedKey, fingerprint: "0000000000000001", kind: .ack,
                                  origin: .detail, outcome: .timedOut, at: Self.t0)
    let follow = MirroredFollow(server: Self.removedKey, fingerprint: "0000000000000002", activityID: "act",
                                startedAt: Self.t0, lastUpdateAt: nil)
    let snap = Self.snapshot(lastWrite: write, follows: [follow])
    #expect(snap.lastWrite?.serverName == "Removed server")
    #expect(snap.follows.first?.serverName == "Removed server")
    #expect(GlanceDiagnosticsSnapshot.text(snap.follows[0]) == "0000000000000002 · Removed server · no update yet")
    let line = GlanceDiagnosticsSnapshot.text(snap.lastWrite)
    #expect(line.hasPrefix("Acknowledge on 0000000000000001 · Removed server · Didn't hear back."))
  }

  @Test func savedServerKeepsItsNickname() {
    let follow = MirroredFollow(server: Self.homeKey, fingerprint: "0000000000000002", activityID: "act",
                                startedAt: Self.t0, lastUpdateAt: Self.t0)
    let snap = Self.snapshot(follows: [follow])
    #expect(GlanceDiagnosticsSnapshot.text(snap.follows[0])
            == "0000000000000002 · Home · updated \(GlanceDiagnosticsSnapshot.format(Self.t0))")
  }

  @Test func noWriteIsNone() {
    #expect(GlanceDiagnosticsSnapshot.text(Self.snapshot().lastWrite) == "None")
  }

  @Test func appliedOutcomeKeepsNoAlert() {
    let after = AlertSnapshotAfterWrite(alert: WriteFixtures.alert(), silences: [], readAt: Self.t0)
    let write = GlanceWriteRecord(server: Self.homeKey, fingerprint: "0000000000000001", kind: .silence,
                                  origin: .notificationAction, outcome: .applied(after), at: Self.t0)
    let row = Self.snapshot(lastWrite: write).lastWrite
    #expect(row?.outcome == .applied(nil))
    #expect(GlanceDiagnosticsSnapshot.text(row).contains("Silence on 0000000000000001 · Home · Applied"))
  }

  // MARK: Widgets

  static func record(_ kind: GlanceWidgetKind, entries: [WidgetRefreshRecord.Entry]) -> WidgetRefreshRecord {
    entries.reduce(WidgetRefreshRecord(kind: kind.rawValue)) { $0.recording($1) }
  }

  @Test func widgetRowsNameServers() {
    let entries = [
      WidgetRefreshRecord.Entry(selection: .active, server: Self.homeKey, lastRefreshAt: Self.t0,
                                lastState: .current, dataFetchedAt: Self.t0),
      WidgetRefreshRecord.Entry(selection: .pinned(Self.removedKey), server: Self.removedKey,
                                lastRefreshAt: Self.t0.addingTimeInterval(-60), lastState: .serverRemoved,
                                dataFetchedAt: nil),
    ]
    let snap = Self.snapshot(records: [Self.record(.home, entries: entries)])
    #expect(snap.widgets.map(\.id) == ["PulseHomeWidget/active", "PulseHomeWidget/\(Self.removedKey.description)"])
    #expect(snap.widgets.map(\.serverName) == ["Home", "Removed server"])
    let first = GlanceDiagnosticsSnapshot.text(snap.widgets[0])
    #expect(first.hasSuffix("· Home · Current · refreshed \(GlanceDiagnosticsSnapshot.format(Self.t0))"))
    #expect(first.hasPrefix(String(localized: GlanceWidgetsStrings.homeDisplayName)))
  }

  @Test func widgetWithoutServerNamesNoServerOrActive() {
    let entries = [
      WidgetRefreshRecord.Entry(selection: .active, server: nil, lastRefreshAt: Self.t0, lastState: .notSetUp,
                                dataFetchedAt: nil),
    ]
    let snap = Self.snapshot(records: [Self.record(.lock, entries: entries)])
    #expect(GlanceDiagnosticsSnapshot.text(snap.widgets[0]).contains("· Active server ·"))
    let pinned = GlanceDiagnosticsSnapshot.WidgetRow(id: "x", kind: "PulseLockWidget",
                                                     selection: .pinned(Self.removedKey), serverName: nil,
                                                     lastRefreshAt: Self.t0, lastState: .serverRemoved)
    #expect(GlanceDiagnosticsSnapshot.text(pinned).contains("· No server ·"))
  }

  @Test func everyStateHasText() {
    for state in WidgetRefreshRecord.StateSummary.allCases {
      #expect(!GlanceDiagnosticsSnapshot.stateText(state).isEmpty)
    }
  }

  @Test func widgetProblemRow() {
    let snap = Self.snapshot(servers: [], problem: .unreadable)
    #expect(snap.isVisible)
    #expect(snap.renderedStrings.contains("Widget records couldn't be read"))
    #expect(!Self.snapshot(servers: []).renderedStrings.contains("Widget records couldn't be read"))
  }

  // MARK: Visibility

  @Test func hiddenWithoutWritesLiveActivityPushOrWidgets() {
    #expect(!Self.snapshot(servers: [Self.server(capabilities: [KnownCapability.push])]).isVisible)
    #expect(!Self.snapshot(servers: []).isVisible)
  }

  @Test func shownForEachReason() {
    #expect(Self.snapshot(servers: [Self.server(capabilities: [KnownCapability.writes])]).isVisible)
    #expect(Self.snapshot(servers: [Self.server(capabilities: [KnownCapability.liveActivity])]).isVisible)
    #expect(Self.snapshot(servers: [Self.server(capabilities: [])], push: Self.homeID).isVisible)
    let entry = WidgetRefreshRecord.Entry(selection: .active, server: nil, lastRefreshAt: Self.t0,
                                          lastState: .loading, dataFetchedAt: nil)
    #expect(Self.snapshot(servers: [], records: [Self.record(.home, entries: [entry])]).isVisible)
    #expect(Self.snapshot(servers: [], problem: .containerUnavailable).isVisible)
  }

  // MARK: No secrets

  @Test func noSecretInAnyRenderedString() throws {
    let credential = String(repeating: "A", count: 43)
    let token = String(repeating: "0", count: 64)
    let key = IdempotencyKey.make().rawValue
    let rationale = "pulse-diag-rationale-probe-7c1"
    let secrets = [credential, token, key, rationale]
    let seeded = "\(credential) \(token) \(key) \(rationale)"

    let server = Self.server(baseURL: "https://pulse.example.com/\(credential)?t=\(token)&k=\(key)",
                             capabilities: [KnownCapability.writes, KnownCapability.liveActivity])
    let alert = ActiveAlert(ack: AlertAck(at: "2026-01-01T00:00:00.000Z", by: credential, note: rationale),
                            annotations: ["summary": seeded], fingerprint: "0000000000000001", group: seeded,
                            historyRef: nil, inhibitedBy: [], labels: ["alertname": seeded], name: seeded,
                            receivers: [seeded], severity: "critical", silencedBy: [key],
                            startsAt: "2026-01-01T00:00:00.000Z", state: .known(.firing), target: nil)
    let silence = ActiveSilence(comment: "[pulse] \(rationale)", createdBy: credential,
                                endsAt: "2026-01-01T01:00:00.000Z", id: key,
                                matchers: [SilenceMatcher(isEqual: true, isRegex: false, name: "alertname",
                                                          value: seeded)],
                                startsAt: "2026-01-01T00:00:00.000Z", state: .known(.active))
    let outcomes: [WriteOutcome] = [
      .applied(AlertSnapshotAfterWrite(alert: alert, silences: [silence], readAt: Self.t0)),
      .refused(.server(.deviceUnauthorized)), .unreachable, .timedOut, .invalid(.rationaleTooShort),
      .notPermitted(.unavailable(.credentialNotReceived)), .alreadyInFlight, .failed(.silenceGone),
    ]
    let follow = MirroredFollow(server: Self.homeKey, fingerprint: "0000000000000002",
                                activityID: "\(credential)-\(token)", startedAt: Self.t0, lastUpdateAt: nil)
    let entry = WidgetRefreshRecord.Entry(selection: .pinned(Self.homeKey), server: Self.homeKey,
                                          lastRefreshAt: Self.t0, lastState: .stale, dataFetchedAt: Self.t0)
    let hint = DeviceWriteHint(ack: false, silence: true, denial: .refused(.untrustedIdentity), at: Self.t0)

    var rendered: [String] = Self.denialRows.map { GlanceDiagnosticsSnapshot.denialText($0.0) }
    for outcome in outcomes {
      let write = GlanceWriteRecord(server: Self.homeKey, fingerprint: "0000000000000001", kind: .silence,
                                    origin: .liveActivity, outcome: outcome, at: Self.t0)
      let snap = Self.snapshot(servers: [server], push: Self.homeID, hint: hint, lastWrite: write,
                               follows: [follow], records: [Self.record(.home, entries: [entry])],
                               problem: .unreadable)
      rendered += snap.renderedStrings
      rendered += Self.mirrorStrings(snap)
      rendered.append(GlanceDiagnosticsSnapshot.outcomeText(outcome))
    }
    for state in WidgetRefreshRecord.StateSummary.allCases { rendered.append(GlanceDiagnosticsSnapshot.stateText(state)) }
    for kind in [AlertWriteKind.ack, .removeAck, .silence, .expireSilence] {
      rendered.append(GlanceDiagnosticsSnapshot.kindText(kind))
    }

    #expect(rendered.count > 50)
    for text in rendered {
      for secret in secrets { #expect(!text.contains(secret), "secret in \(text)") }
      #expect(!text.lowercased().contains("http"), "URL in \(text)")
    }
  }

  /// Every leaf value reachable from `value` through `Mirror`, rendered with `String(describing:)`.
  static func mirrorStrings(_ value: Any) -> [String] {
    let mirror = Mirror(reflecting: value)
    if mirror.children.isEmpty { return [String(describing: value)] }
    return mirror.children.flatMap { mirrorStrings($0.value) }
  }
}

// MARK: - Model

@MainActor
@Suite struct GlanceDiagnosticsModelTests {
  @Test func noContainerIsContainerUnavailable() async {
    let model = GlanceDiagnosticsModel(groupStore: nil)
    await model.reload()
    #expect(model.loadProblem == .containerUnavailable)
    #expect(model.records.isEmpty)
  }

  @Test func readsRecordsAndCountsSkippedFiles() async throws {
    let (store, dir) = GroupStoreTests.makeStore()
    let files = GlanceGroupFiles(root: dir)
    let entry = WidgetRefreshRecord.Entry(selection: .active, server: GroupStoreTests.key,
                                          lastRefreshAt: GroupStoreTests.t0, lastState: .current, dataFetchedAt: nil)
    try files.writeRefreshRecord(WidgetRefreshRecord(kind: GlanceWidgetKind.home.rawValue).recording(entry))
    // An unknown format version and an undecodable file.
    let lock = dir.appending(path: try #require(GroupPaths.widgetRefresh(kind: GlanceWidgetKind.lock.rawValue)))
    try Data(#"{"formatVersion":2,"kind":"PulseLockWidget","entries":[]}"#.utf8).write(to: lock)
    let control = dir.appending(path: try #require(
      GroupPaths.widgetRefresh(kind: GlanceWidgetKind.firingControl.rawValue)))
    try Data("not json".utf8).write(to: control)

    let model = GlanceDiagnosticsModel(groupStore: store)
    await model.reload()
    #expect(model.records.map(\.kind) == [GlanceWidgetKind.home.rawValue])
    #expect(model.skipped == 2)
    #expect(model.loadProblem == .unreadable)
  }

  @Test func emptyContainerIsClean() async {
    let (store, _) = GroupStoreTests.makeStore()
    let model = GlanceDiagnosticsModel(groupStore: store)
    await model.reload()
    #expect(model.records.isEmpty && model.skipped == 0 && model.loadProblem == nil)
  }
}
