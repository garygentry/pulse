import AppShell
import ConnectionStore
import Foundation
import GlanceCore
import GlanceWidgetsUI
import Observation
import PulseKit
import StatusUI
import SwiftUI

/// What the Diagnostics › Glance group reads. Every member is main-actor state; none does I/O (the widget records
/// are loaded by `GlanceDiagnosticsModel`).
@MainActor
public struct GlanceDiagnosticsSources {
  /// The saved servers.
  public let store: ConnectionStore
  /// The push server id; nil while push is off.
  public let pushServerID: () -> ServerID?
  /// The current write hint per server.
  public let hint: (ServerID) -> DeviceWriteHint?
  /// The last write the coordinator finished.
  public let lastWrite: () -> GlanceWriteRecord?
  /// Followed alerts.
  public let follows: () -> [MirroredFollow]
  /// Widget refresh records.
  public let widgets: GlanceDiagnosticsModel

  /// Sources from their parts.
  public init(store: ConnectionStore, pushServerID: @escaping () -> ServerID?,
              hint: @escaping (ServerID) -> DeviceWriteHint?, lastWrite: @escaping () -> GlanceWriteRecord?,
              follows: @escaping () -> [MirroredFollow], widgets: GlanceDiagnosticsModel) {
    self.store = store
    self.pushServerID = pushServerID
    self.hint = hint
    self.lastWrite = lastWrite
    self.follows = follows
    self.widgets = widgets
  }

  /// The secret-free values the section shows now.
  func snapshot() -> GlanceDiagnosticsSnapshot {
    GlanceDiagnosticsSnapshot.make(
      servers: store.servers, pushServerID: pushServerID(), hint: hint, lastWrite: lastWrite(), follows: follows(),
      records: widgets.records, widgetProblem: widgets.loadProblem)
  }
}

/// Loads the widget refresh records (one file per widget kind). Read only: the widget extension is the single
/// writer of those files. The read runs off the main actor.
@MainActor @Observable
public final class GlanceDiagnosticsModel {
  /// Why the records could not be read.
  public enum LoadProblem: String, Sendable {
    /// The app-group container is unavailable.
    case containerUnavailable
    /// At least one record exists but could not be read (unknown format or undecodable).
    case unreadable
  }

  /// The records read by the last `reload()`, in widget-kind order.
  public private(set) var records: [WidgetRefreshRecord] = []
  /// Nil after a clean load; a closed reason otherwise.
  public private(set) var loadProblem: LoadProblem?
  /// Record files that exist but could not be read in the last `reload()`.
  public private(set) var skipped: Int = 0

  @ObservationIgnored private let files: GlanceGroupFiles?

  /// A model reading the container `groupStore` resolved; nil (no container) reports `.containerUnavailable`.
  public init(groupStore: GroupStore?) {
    self.files = groupStore.map { GlanceGroupFiles(root: $0.resolution.url) }
  }

  /// Reads every widget kind's record. Unknown `formatVersion` or undecodable files are skipped and counted.
  public func reload() async {
    guard let files else {
      records = []
      skipped = 0
      loadProblem = .containerUnavailable
      return
    }
    let loaded = await Task.detached(priority: .utility) { Self.load(files) }.value
    records = loaded.records
    skipped = loaded.skipped
    loadProblem = loaded.skipped > 0 ? .unreadable : nil
  }

  /// Reloads now and then every 5 s until the calling task is cancelled (attach with `.task` while visible).
  public func run() async {
    while !Task.isCancelled {
      await reload()
      try? await Task.sleep(for: .seconds(5))
    }
  }

  nonisolated static func load(_ files: GlanceGroupFiles) -> (records: [WidgetRefreshRecord], skipped: Int) {
    var records: [WidgetRefreshRecord] = []
    var skipped = 0
    for kind in GlanceWidgetKind.allCases {
      guard let path = GroupPaths.widgetRefresh(kind: kind.rawValue) else { continue }
      let exists = FileManager.default.fileExists(atPath: files.root.appending(path: path).path(percentEncoded: false))
      guard exists else { continue }
      if let record = files.readRefreshRecord(kind: kind.rawValue) {
        records.append(record)
      } else {
        skipped += 1
      }
    }
    return (records, skipped)
  }
}

/// The pure, secret-free values the section shows. No field can hold a credential, token, key, rationale, URL or
/// server message: there is no such field, and a write outcome is kept without its post-write alert.
struct GlanceDiagnosticsSnapshot: Equatable, Sendable {
  struct ServerRow: Equatable, Sendable, Identifiable {
    var id: ServerID
    var nickname: String
    var isPushServer: Bool
    var advertisesWrites: Bool
    var advertisesLiveActivity: Bool
    var ack: Bool
    var silence: Bool
    var denial: WriteDenial?
    var hintAt: Date?
  }

  struct WriteRow: Equatable, Sendable {
    /// The nickname, or "Removed server".
    var serverName: String
    var fingerprint: String
    var kind: AlertWriteKind
    /// Value-free: an applied outcome never carries the re-read alert.
    var outcome: WriteOutcome
    var at: Date
  }

  struct FollowRow: Equatable, Sendable, Identifiable {
    var id: String { fingerprint }
    var serverName: String
    var fingerprint: String
    var startedAt: Date
    var lastUpdateAt: Date?
  }

  struct WidgetRow: Equatable, Sendable, Identifiable {
    /// `<kind>/<selection>`.
    var id: String
    var kind: String
    var selection: WidgetServerSelection
    /// Nil when the configuration resolved to no server.
    var serverName: String?
    var lastRefreshAt: Date
    var lastState: WidgetRefreshRecord.StateSummary
  }

  var servers: [ServerRow]
  var lastWrite: WriteRow?
  var follows: [FollowRow]
  var widgets: [WidgetRow]
  var widgetProblem: GlanceDiagnosticsModel.LoadProblem?
  var hasPushServer: Bool

  /// Shown when a saved server advertises writes or Live Activities, a push server is set, a widget record exists,
  /// or the records could not be read; otherwise the section leaves no trace.
  var isVisible: Bool {
    hasPushServer || servers.contains { $0.advertisesWrites || $0.advertisesLiveActivity }
      || !widgets.isEmpty || widgetProblem != nil
  }

  static func make(servers: [SavedServer], pushServerID: ServerID?, hint: (ServerID) -> DeviceWriteHint?,
                   lastWrite: GlanceWriteRecord?, follows: [MirroredFollow], records: [WidgetRefreshRecord],
                   widgetProblem: GlanceDiagnosticsModel.LoadProblem?) -> GlanceDiagnosticsSnapshot {
    func name(_ key: GlanceServerKey) -> String {
      let id = ServerID(key)
      return servers.first { $0.id == id }?.nickname ?? String(localized: GlanceStrings.diagRemovedServer)
    }
    let serverRows = servers.map { server -> ServerRow in
      let capabilities = server.lastHandshake?.capabilities
      let serverHint = hint(server.id)
      let availability = WriteAvailability.decide(
        server: GlanceServerKey(server.id), isPushServer: server.id == pushServerID, capabilities: capabilities,
        hint: serverHint)
      return ServerRow(
        id: server.id, nickname: server.nickname, isPushServer: server.id == pushServerID,
        advertisesWrites: capabilities?.contains(KnownCapability.writes) ?? false,
        advertisesLiveActivity: capabilities?.contains(KnownCapability.liveActivity) ?? false,
        ack: availability.ack, silence: availability.silence, denial: availability.reason, hintAt: serverHint?.at)
    }
    let writeRow = lastWrite.map {
      WriteRow(serverName: name($0.server), fingerprint: $0.fingerprint, kind: $0.kind,
               outcome: valueFree($0.outcome), at: $0.at)
    }
    let followRows = follows.map {
      FollowRow(serverName: name($0.server), fingerprint: $0.fingerprint, startedAt: $0.startedAt,
                lastUpdateAt: $0.lastUpdateAt)
    }
    let widgetRows = records.flatMap { record in
      record.entries.map { entry in
        WidgetRow(id: "\(record.kind)/\(selectionID(entry.selection))", kind: record.kind,
                  selection: entry.selection, serverName: entry.server.map(name), lastRefreshAt: entry.lastRefreshAt,
                  lastState: entry.lastState)
      }
    }
    return GlanceDiagnosticsSnapshot(
      servers: serverRows, lastWrite: writeRow, follows: followRows, widgets: widgetRows,
      widgetProblem: widgetProblem, hasPushServer: pushServerID != nil)
  }

  /// `active` or the pinned server key.
  static func selectionID(_ selection: WidgetServerSelection) -> String {
    switch selection {
    case .active: "active"
    case .pinned(let key): key.description
    }
  }

  /// `outcome` without the post-write alert (labels, notes and silence comments never reach diagnostics).
  static func valueFree(_ outcome: WriteOutcome) -> WriteOutcome {
    if case .applied = outcome { return .applied(nil) }
    return outcome
  }
}

// MARK: - Copy

extension GlanceDiagnosticsSnapshot {
  /// The lines of one server row: nickname, Acknowledge, Silence, the denial (when any) and when it was checked.
  static func lines(_ row: ServerRow) -> [String] {
    var lines = [
      row.nickname,
      String(localized: row.ack ? GlanceStrings.diagAckAvailable : GlanceStrings.diagAckUnavailable),
      String(localized: row.silence ? GlanceStrings.diagSilenceAvailable : GlanceStrings.diagSilenceUnavailable),
    ]
    if let denial = row.denial { lines.append(denialText(denial)) }
    lines.append(checkedText(row.hintAt))
    return lines
  }

  /// "Checked <time>", or "Not checked yet" without a hint.
  static func checkedText(_ at: Date?) -> String {
    guard let at else { return String(localized: GlanceStrings.diagNotCheckedYet) }
    return String(localized: GlanceStrings.diagChecked(format(at)))
  }

  /// The last-write line, or "None".
  static func text(_ row: WriteRow?) -> String {
    guard let row else { return String(localized: GlanceStrings.diagNone) }
    return String(localized: GlanceStrings.diagLastWrite(
      kindText(row.kind), row.fingerprint, row.serverName, outcomeText(row.outcome), format(row.at)))
  }

  /// One followed alert's line.
  static func text(_ row: FollowRow) -> String {
    guard let updated = row.lastUpdateAt else {
      return String(localized: GlanceStrings.diagFollowNoUpdate(row.fingerprint, row.serverName))
    }
    return String(localized: GlanceStrings.diagFollowUpdated(row.fingerprint, row.serverName, format(updated)))
  }

  /// One widget configuration's line.
  static func text(_ row: WidgetRow) -> String {
    let server = row.serverName ?? String(localized: row.selection == .active
      ? GlanceStrings.diagActiveServer : GlanceStrings.diagNoServer)
    return String(localized: GlanceStrings.diagWidget(
      widgetName(row.kind), server, stateText(row.lastState), format(row.lastRefreshAt)))
  }

  /// "Widget records couldn't be read".
  static var problemText: String { String(localized: GlanceStrings.diagWidgetsProblem) }

  /// The copy for a write denial.
  static func denialText(_ denial: WriteDenial) -> String {
    switch denial {
    case .server(let code):
      switch code {
      case .known(.deviceUnrecognised): String(localized: GlanceStrings.diagDenialDeviceUnrecognised)
      case .known(.authModeNone): String(localized: GlanceStrings.diagDenialAuthModeNone)
      case .known(.noTrustedIdentity): String(localized: GlanceStrings.diagDenialNoTrustedIdentity)
      case .known(.pushInactive): String(localized: GlanceStrings.diagDenialPushInactive)
      case .known(.writePathDegraded): String(localized: GlanceStrings.diagDenialWritePathDegraded)
      case .known(.capabilityFalse), .unknown: String(localized: GlanceStrings.diagDenialCapabilityFalse)
      }
    case .credentialNotReceived: String(localized: GlanceStrings.diagDenialCredentialNotReceived)
    case .crossOrigin: String(localized: GlanceStrings.diagDenialCrossOrigin)
    case .proxyRefused: String(localized: GlanceStrings.diagDenialProxyRefused)
    case .unsupported: String(localized: GlanceStrings.diagDenialUnsupported)
    case .notPushServer: String(localized: GlanceStrings.diagDenialNotPushServer)
    case .refused(let reason): String(localized: GlanceStrings.diagDenialRefused(reason.rawValue))
    }
  }

  /// The copy for a write kind.
  static func kindText(_ kind: AlertWriteKind) -> String {
    switch kind {
    case .ack: String(localized: GlanceStrings.diagKindAck)
    case .removeAck: String(localized: GlanceStrings.diagKindRemoveAck)
    case .silence: String(localized: GlanceStrings.diagKindSilence)
    case .expireSilence: String(localized: GlanceStrings.diagKindExpireSilence)
    }
  }

  /// The copy for an outcome: the write outcome text (without a server name) for failures.
  static func outcomeText(_ outcome: WriteOutcome) -> String {
    switch outcome {
    case .applied: return String(localized: GlanceStrings.diagOutcomeApplied)
    case .alreadyInFlight: return String(localized: GlanceStrings.diagOutcomeInFlight)
    case .timedOut, .unreachable, .refused, .failed, .invalid, .notPermitted:
      return WriteOutcomeText.failureText(outcome, server: nil)?.text
        ?? String(localized: GlanceStrings.outcomeServerError)
    }
  }

  /// The widget state text.
  static func stateText(_ state: WidgetRefreshRecord.StateSummary) -> String {
    switch state {
    case .notSetUp: String(localized: GlanceWidgetsStrings.stateNotSetUp)
    case .serverRemoved: String(localized: GlanceWidgetsStrings.stateServerRemoved)
    case .loading: String(localized: GlanceWidgetsStrings.stateLoading)
    case .incompatible: String(localized: GlanceWidgetsStrings.stateIncompatible)
    case .unreachable: String(localized: GlanceWidgetsStrings.stateUnreachable)
    case .alertDataNotCurrent: String(localized: GlanceWidgetsStrings.stateAlertDataNotCurrent)
    case .stale: String(localized: GlanceWidgetsStrings.stateStale)
    case .current: String(localized: GlanceStrings.diagStateCurrent)
    }
  }

  /// The display name of a widget kind; an unknown kind shows as its raw value.
  static func widgetName(_ kind: String) -> String {
    switch GlanceWidgetKind(rawValue: kind) {
    case .home: String(localized: GlanceWidgetsStrings.homeDisplayName)
    case .lock: String(localized: GlanceWidgetsStrings.lockDisplayName)
    case .firingControl: String(localized: GlanceWidgetsStrings.controlDisplayName)
    case nil: kind
    }
  }

  /// Every string the section would show for this snapshot, header included.
  var renderedStrings: [String] {
    var out = [String(localized: GlanceStrings.diagHeader)]
    for row in servers { out += Self.lines(row) }
    out.append(Self.text(lastWrite))
    out += follows.map(Self.text)
    out += widgets.map(Self.text)
    if widgetProblem != nil { out.append(Self.problemText) }
    return out
  }

  static func format(_ date: Date) -> String { date.formatted(date: .abbreviated, time: .standard) }
}

// MARK: - View

extension GlanceModule {
  /// The Diagnostics › Glance group, after Notifications (order 100).
  @MainActor public static func diagnosticsContribution(_ deps: GlanceDiagnosticsSources) -> DiagnosticsContribution {
    DiagnosticsContribution(id: "glance", order: 110) { AnyView(GlanceDiagnosticsSection(sources: deps)) }
  }
}

/// The Diagnostics › Glance group. Re-evaluated once a second by Diagnostics, so the body only reads main-actor
/// state; the widget records are reloaded by the model's task (on appear, then every 5 s while visible). Shows no
/// trace of the feature when nothing advertises writes or Live Activities and no widget record exists.
struct GlanceDiagnosticsSection: View {
  let sources: GlanceDiagnosticsSources

  var body: some View {
    let snapshot = sources.snapshot()
    if snapshot.isVisible {
      GlanceDiagnosticsContent(snapshot: snapshot, widgets: sources.widgets)
    } else {
      EmptyView()
    }
  }
}

/// The visible group: one `Section` with a row per server, the last write, each follow and each widget record.
private struct GlanceDiagnosticsContent: View {
  let snapshot: GlanceDiagnosticsSnapshot
  let widgets: GlanceDiagnosticsModel

  var body: some View {
    Section {
      ForEach(snapshot.servers) { row in
        VStack(alignment: .leading, spacing: 4) {
          Text(verbatim: row.nickname)
          StatusLabel(Self.availability(row.ack, available: GlanceStrings.diagAckAvailable,
                                        unavailable: GlanceStrings.diagAckUnavailable))
          StatusLabel(Self.availability(row.silence, available: GlanceStrings.diagSilenceAvailable,
                                        unavailable: GlanceStrings.diagSilenceUnavailable))
          if let denial = row.denial { StatusLabel(Self.denial(denial)) }
          Text(GlanceStrings.writeLine(GlanceDiagnosticsSnapshot.checkedText(row.hintAt)))
            .font(.footnote).foregroundStyle(Tone.supportingText)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("diagnostics.glance.server.\(row.id)")
      }
      Group {
        if let write = snapshot.lastWrite {
          StatusLabel(StatusPresentation(tone: Self.tone(write.outcome),
                                         label: GlanceStrings.writeLine(GlanceDiagnosticsSnapshot.text(write)),
                                         symbol: Self.symbol(Self.tone(write.outcome))))
        } else {
          Text(GlanceStrings.writeLine(GlanceDiagnosticsSnapshot.text(nil)))
        }
      }
      .accessibilityElement(children: .combine)
      .accessibilityIdentifier("diagnostics.glance.lastWrite")
      ForEach(snapshot.follows) { row in
        Text(GlanceStrings.writeLine(GlanceDiagnosticsSnapshot.text(row)))
          .accessibilityIdentifier("diagnostics.glance.follow.\(row.fingerprint)")
      }
      ForEach(snapshot.widgets) { row in
        StatusLabel(StatusPresentation(tone: Self.tone(row.lastState),
                                       label: GlanceStrings.writeLine(GlanceDiagnosticsSnapshot.text(row)),
                                       symbol: Self.symbol(Self.tone(row.lastState))))
          .accessibilityElement(children: .combine)
          .accessibilityIdentifier(
            "diagnostics.glance.widget.\(row.kind).\(GlanceDiagnosticsSnapshot.selectionID(row.selection))")
      }
      if snapshot.widgetProblem != nil {
        StatusLabel(StatusPresentation(tone: .warn,
                                       label: GlanceStrings.writeLine(GlanceDiagnosticsSnapshot.problemText),
                                       symbol: Self.symbol(.warn)))
          .accessibilityElement(children: .combine)
          .accessibilityIdentifier("diagnostics.glance.widgets.problem")
      }
    } header: {
      Text(GlanceStrings.diagHeader)
        .foregroundStyle(Tone.supportingText)
        .accessibilityIdentifier("diagnostics.glance.header")
        // One task per visible group: reload on appear, then every 5 s until the group leaves the screen.
        .task { await widgets.run() }
    }
  }

  static func availability(_ available: Bool, available on: LocalizedStringResource,
                           unavailable off: LocalizedStringResource) -> StatusPresentation {
    available
      ? StatusPresentation(tone: .ok, label: on, symbol: symbol(.ok))
      : StatusPresentation(tone: .warn, label: off, symbol: symbol(.warn))
  }

  static func denial(_ denial: WriteDenial) -> StatusPresentation {
    let tone: Tone = if case .refused = denial { .danger } else { .warn }
    return StatusPresentation(tone: tone, label: GlanceStrings.writeLine(GlanceDiagnosticsSnapshot.denialText(denial)),
                              symbol: symbol(tone))
  }

  /// ok for applied, danger for refused or unreachable, warn otherwise.
  static func tone(_ outcome: WriteOutcome) -> Tone {
    switch outcome {
    case .applied: .ok
    case .alreadyInFlight: .pending
    case .refused, .unreachable, .failed: .danger
    case .timedOut, .invalid, .notPermitted: .warn
    }
  }

  /// ok for current, warn for stale data, danger for unreachable or incompatible.
  static func tone(_ state: WidgetRefreshRecord.StateSummary) -> Tone {
    switch state {
    case .current: .ok
    case .stale, .alertDataNotCurrent, .loading: .warn
    case .unreachable, .incompatible: .danger
    case .notSetUp, .serverRemoved: .neutral
    }
  }

  static func symbol(_ tone: Tone) -> String {
    switch tone {
    case .ok: "checkmark.circle"
    case .warn: "exclamationmark.triangle"
    case .danger: "xmark.octagon"
    case .info: "info.circle"
    case .pending: "clock"
    case .neutral: "minus.circle"
    }
  }
}
