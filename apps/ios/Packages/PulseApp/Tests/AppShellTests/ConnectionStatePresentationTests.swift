import ConnectionStore
import Foundation
import PulseKit
import PulseTestSupport
import Testing
import UIKit
@testable import AppShell

@Suite("Connection-state presentation and wording")
struct ConnectionStatePresentationTests {
  static let heard = Date(timeIntervalSince1970: 1_795_132_800)

  struct Row: Sendable, CustomTestStringConvertible {
    let state: ConnectionState
    let tone: Tone
    let symbol: String
    let label: String
    let labelKey: String
    var testDescription: String { "\(state)" }
  }

  /// One value of every `ConnectionState` case (both `loading` flags, every `UnhealthyReason`, both sides).
  static let rows: [Row] = [
    Row(state: .loading(serverStarting: false), tone: .pending, symbol: "hourglass", label: "Connecting",
        labelKey: "connection.loading"),
    Row(state: .loading(serverStarting: true), tone: .pending, symbol: "hourglass", label: "Server is starting",
        labelKey: "connection.loading.starting"),
    Row(state: .live(lastHeard: heard), tone: .ok, symbol: "checkmark.circle", label: "Live",
        labelKey: "connection.live"),
    Row(state: .stale(lastHeard: heard), tone: .warn, symbol: "clock", label: "Stale", labelKey: "connection.stale"),
    Row(state: .unreachable, tone: .danger, symbol: "xmark.circle", label: "Unreachable",
        labelKey: "connection.unreachable"),
    Row(state: .certificateNotTrusted, tone: .danger, symbol: "exclamationmark.octagon",
        label: "Certificate not trusted", labelKey: "connection.certificate"),
    Row(state: .serverUnhealthy(reason: .bundle(kind: "missing", message: "bundle.json not found")), tone: .danger,
        symbol: "exclamationmark.triangle", label: "Server unhealthy", labelKey: "connection.unhealthy"),
    Row(state: .serverUnhealthy(reason: .api(code: "CYCLE_BUILD_FAILED", message: "cycle failed")), tone: .danger,
        symbol: "exclamationmark.triangle", label: "Server unhealthy", labelKey: "connection.unhealthy"),
    Row(state: .serverUnhealthy(reason: .decoding), tone: .danger, symbol: "exclamationmark.triangle",
        label: "Server unhealthy", labelKey: "connection.unhealthy"),
    Row(state: .serverUnhealthy(reason: .nonPulse), tone: .danger, symbol: "exclamationmark.triangle",
        label: "Server unhealthy", labelKey: "connection.unhealthy"),
    Row(state: .incompatible(.updateApp), tone: .neutral, symbol: "arrow.up.circle",
        label: "Incompatible: update app", labelKey: "connection.incompatible.updateApp"),
    Row(state: .incompatible(.updateServer), tone: .neutral, symbol: "arrow.up.circle",
        label: "Incompatible: update server", labelKey: "connection.incompatible.updateServer"),
  ]

  static func english(_ resource: LocalizedStringResource) -> String {
    var resource = resource
    resource.locale = Locale(identifier: "en")
    return String(localized: resource)
  }

  /// Fails to compile when `ConnectionState` gains a case, so `rows` must be revisited.
  static func caseName(_ state: ConnectionState) -> String {
    switch state {
    case .loading: "loading"
    case .live: "live"
    case .stale: "stale"
    case .unreachable: "unreachable"
    case .certificateNotTrusted: "certificateNotTrusted"
    case .serverUnhealthy: "serverUnhealthy"
    case .incompatible: "incompatible"
    }
  }

  @Test func rowsCoverEveryCase() {
    #expect(Set(Self.rows.map { Self.caseName($0.state) }) ==
            ["loading", "live", "stale", "unreachable", "certificateNotTrusted", "serverUnhealthy", "incompatible"])
  }

  @Test(arguments: rows) func presentation(_ row: Row) {
    let p = row.state.presentation
    #expect(p.tone == row.tone)
    #expect(p.symbol == row.symbol)
    #expect(p.variant == .soft)
    #expect(p.label.key == row.labelKey)
    #expect(Self.english(p.label) == row.label)
  }

  @Test(arguments: rows) func symbolExists(_ row: Row) {
    #expect(UIImage(systemName: row.state.presentation.symbol) != nil, "\(row.state.presentation.symbol)")
  }

  @Test func liveAndConnectingHaveNoMessage() {
    #expect(ConnectionState.live(lastHeard: Self.heard).message == nil)
    #expect(ConnectionState.loading(serverStarting: false).message == nil)
  }

  @Test func startingMessageOffersNoRetry() throws {
    let m = try #require(ConnectionState.loading(serverStarting: true).message)
    #expect(m.kind == .starting)
    #expect(!m.offersRetry)
    #expect(Self.english(m.title) == "Server is starting")
    #expect(Self.english(m.message).contains("Pulse keeps trying"))
  }

  @Test func staleMessage() throws {
    let m = try #require(ConnectionState.stale(lastHeard: Self.heard).message)
    #expect(m.kind == .stale && m.offersRetry)
    #expect(Self.english(m.title) == "Live updates paused")
    #expect(Self.english(m.message) == "The server has gone quiet. This is the last data received.")
  }

  @Test func unreachableNamesBothCauses() throws {
    let m = try #require(ConnectionState.unreachable.message)
    let text = Self.english(m.message)
    #expect(m.kind == .unreachable && m.offersRetry)
    #expect(Self.english(m.title) == "Can't reach the server")
    #expect(text.contains("private network"))
    #expect(text.contains("server may be down"))
  }

  @Test func certificateSaysNotTrustedAndHowToFix() throws {
    let m = try #require(ConnectionState.certificateNotTrusted.message)
    let text = Self.english(m.message)
    #expect(m.kind == .certificate && m.offersRetry)
    #expect(Self.english(m.title) == "Certificate not trusted")
    #expect(text.contains("not trusted by this device"))
    #expect(text.contains("Certificate Trust Settings"))
    #expect(!text.localizedCaseInsensitiveContains("anyway"))
  }

  @Test func unhealthyShowsServerMessage() throws {
    let bundle = try #require(ConnectionState.serverUnhealthy(reason: .bundle(kind: "future-kind",
                                                                              message: "bundle.json not found")).message)
    #expect(bundle.kind == .unhealthy && bundle.offersRetry)
    #expect(Self.english(bundle.title) == "Server unhealthy")
    #expect(Self.english(bundle.message) == "The estate bundle failed to load: bundle.json not found")

    let api = try #require(ConnectionState.serverUnhealthy(reason: .api(code: "X", message: "cycle failed")).message)
    #expect(Self.english(api.message) == "The server reported an error: cycle failed")
  }

  @Test func unhealthyWithBlankMessageUsesNoDetail() throws {
    let bundle = try #require(ConnectionState.serverUnhealthy(reason: .bundle(kind: "missing", message: " \n")).message)
    #expect(Self.english(bundle.message) == "The estate bundle failed to load.")
    let api = try #require(ConnectionState.serverUnhealthy(reason: .api(code: "X", message: "")).message)
    #expect(Self.english(api.message) == "The server reported an error.")
  }

  @Test func decodingAndNonPulseWording() throws {
    let decoding = try #require(ConnectionState.serverUnhealthy(reason: .decoding).message)
    #expect(Self.english(decoding.message).contains("Details are in Diagnostics"))
    let nonPulse = try #require(ConnectionState.serverUnhealthy(reason: .nonPulse).message)
    #expect(Self.english(nonPulse.message) == "The server responded with an authentication or non-Pulse page.")
  }

  @Test func incompatibleNamesTheSide() throws {
    let app = try #require(ConnectionState.incompatible(.updateApp).message)
    #expect(app.kind == .incompatible && app.offersRetry)
    #expect(Self.english(app.title) == "Incompatible version")
    #expect(Self.english(app.message).contains("Update the app"))
    let server = try #require(ConnectionState.incompatible(.updateServer).message)
    #expect(Self.english(server.message).contains("Update the server"))
  }

  @Test(arguments: rows) func messageToneMatchesPresentation(_ row: Row) {
    if let m = row.state.message { #expect(m.presentation == row.state.presentation) }
  }

  // MARK: PulseError → StateMessage

  @Test func pulseErrorMapping() throws {
    #expect(PulseError.cancelled.stateMessage == nil)
    #expect(PulseError.unreachable(.dns).stateMessage == ConnectionState.unreachable.message)
    #expect(PulseError.timeout.stateMessage == ConnectionState.unreachable.message)
    #expect(PulseError.certificateUntrusted.stateMessage == ConnectionState.certificateNotTrusted.message)
    #expect(PulseError.nonPulse(.unauthorized(status: 401)).stateMessage
            == ConnectionState.serverUnhealthy(reason: .nonPulse).message)
    #expect(PulseError.notReady.stateMessage == ConnectionState.loading(serverStarting: true).message)
    #expect(PulseError.decoding(DecodingDiagnostics(operation: .overview, codingPath: "a", kind: "typeMismatch"))
      .stateMessage == ConnectionState.serverUnhealthy(reason: .decoding).message)
    #expect(PulseError.incompatible(.clientTooOld).stateMessage == ConnectionState.incompatible(.updateApp).message)
    #expect(PulseError.incompatible(.serverTooOld).stateMessage == ConnectionState.incompatible(.updateServer).message)

    let server = try #require(PulseError.server(status: 500, code: .known(.cycleBuildFailed), message: "boom",
                                                retryAfter: nil).stateMessage)
    #expect(Self.english(server.message) == "The server reported an error: boom")
    let bundle = try #require(PulseError.bundle(kind: .unknown("future"), message: "").stateMessage)
    #expect(Self.english(bundle.message) == "The estate bundle failed to load.")
  }

  // MARK: Shared strings and last-updated age

  @Test func sharedStrings() {
    #expect(Self.english(ShellStrings.retry) == "Retry")
    #expect(Self.english(ShellStrings.retryHint) == "Checks the connection again now.")
    #expect(Self.english(ShellStrings.loading) == "Loading")
    #expect(Self.english(ShellStrings.emptyTitle) == "Nothing to show")
    #expect(Self.english(ShellStrings.emptyMessage) == "There's no data here yet.")
    #expect(Self.english(ShellStrings.errorTitle) == "Something went wrong")
    #expect(Self.english(ShellStrings.lastUpdated("20 seconds ago")) == "Last updated 20 seconds ago")
  }

  @Test func lastUpdatedAge() {
    let en = Locale(identifier: "en_US")
    let since = Self.heard
    #expect(LastUpdatedText.age(since: since, now: since.addingTimeInterval(20), locale: en) == "20 seconds ago")
    #expect(LastUpdatedText.age(since: since, now: since.addingTimeInterval(180), locale: en) == "3 minutes ago")
    #expect(LastUpdatedText.age(since: since.addingTimeInterval(60), now: since, locale: en) == "now")
    #expect(LastUpdatedText.age(since: since, now: since, locale: en) == "now")
    #expect(LastUpdatedText.age(since: since, now: since.addingTimeInterval(1), locale: en) == "1 second ago")
    #expect(LastUpdatedText.cadence == 1)
  }

  /// Every key the presentation layer uses is in the committed catalog with an English value.
  @Test func everyKeyIsInTheCatalog() throws {
    let text = try SourceTree.read("Packages/PulseApp/Sources/AppShell/Resources/Localizable.xcstrings")
    let json = try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    let strings = try #require(json["strings"] as? [String: Any])
    let keys = [
      "connection.loading", "connection.loading.starting", "connection.live", "connection.stale",
      "connection.unreachable", "connection.certificate", "connection.unhealthy", "connection.incompatible.updateApp",
      "connection.incompatible.updateServer", "banner.stale.title", "banner.stale.message",
      "banner.unreachable.title", "banner.unreachable.message", "banner.certificate.title",
      "banner.certificate.message", "banner.unhealthy.title", "banner.unhealthy.bundle",
      "banner.unhealthy.bundle.noDetail", "banner.unhealthy.api", "banner.unhealthy.api.noDetail",
      "banner.unhealthy.decoding", "banner.unhealthy.nonPulse", "banner.incompatible.title",
      "banner.incompatible.updateApp", "banner.incompatible.updateServer", "banner.starting.title",
      "banner.starting.message", "action.retry", "action.retry.hint", "lastUpdated %@", "state.loading",
      "state.empty.title", "state.empty.message", "state.error.title",
    ]
    for key in keys { #expect(strings[key] != nil, "missing \(key)") }
  }
}
