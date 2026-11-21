import ConnectionStore
import Foundation
import PulseKit
import Testing
@testable import AppShell

/// Counts calls made by the refetch closures.
@MainActor
final class RefetchProbe {
  var fetches = 0
  var reports: [PulseError] = []
  var current = true
}

@MainActor
@Suite("Placeholder home: refetch model and rows")
struct HomePlaceholderModelTests {
  static let server = ServerID("11111111-2222-3333-4444-555555555555")!
  static let other = ServerID("66666666-7777-8888-9999-AAAAAAAAAAAA")!
  static let t0 = Date(timeIntervalSince1970: 1_795_132_800)

  func model(now: Date = t0) -> HomePlaceholderModel {
    let model = HomePlaceholderModel(now: { now })
    model.reset(for: Self.server)
    return model
  }

  @Test func successSetsLastRefreshedAtToNow() async {
    let model = model()
    let probe = RefetchProbe()
    await model.refetch(server: Self.server, isIncompatible: false,
                        fetch: { () async throws(PulseError) -> Void in probe.fetches += 1 },
                        isCurrent: { probe.current },
                        reportFailure: { probe.reports.append($0) })
    #expect(model.lastRefreshedAt == Self.t0)
    #expect(model.server == Self.server)
    #expect(probe.fetches == 1)
    #expect(probe.reports.isEmpty)
  }

  @Test func incompatibleCallsNeitherFetchNorReport() async {
    let model = model()
    let probe = RefetchProbe()
    await model.refetch(server: Self.server, isIncompatible: true,
                        fetch: { () async throws(PulseError) -> Void in
                          probe.fetches += 1
                          throw .timeout
                        },
                        isCurrent: { probe.current },
                        reportFailure: { probe.reports.append($0) })
    #expect(probe.fetches == 0)
    #expect(probe.reports.isEmpty)
    #expect(model.lastRefreshedAt == nil)
  }

  @Test func notCurrentAfterTheAwaitLeavesTheTimeUnchanged() async {
    let model = model()
    let probe = RefetchProbe()
    await model.refetch(server: Self.server, isIncompatible: false,
                        fetch: { () async throws(PulseError) -> Void in probe.current = false },
                        isCurrent: { probe.current },
                        reportFailure: { probe.reports.append($0) })
    #expect(model.lastRefreshedAt == nil)
    #expect(probe.reports.isEmpty)
  }

  @Test func failureWhenNoLongerCurrentIsNotReported() async {
    let model = model()
    let probe = RefetchProbe()
    await model.refetch(server: Self.server, isIncompatible: false,
                        fetch: { () async throws(PulseError) -> Void in
                          probe.current = false
                          throw .timeout
                        },
                        isCurrent: { probe.current },
                        reportFailure: { probe.reports.append($0) })
    #expect(probe.reports.isEmpty)
  }

  @Test func resetClearsTheTime() async {
    let model = model()
    await model.refetch(server: Self.server, isIncompatible: false,
                        fetch: { () async throws(PulseError) -> Void in },
                        isCurrent: { true }, reportFailure: { _ in })
    #expect(model.lastRefreshedAt == Self.t0)
    model.reset(for: Self.other)
    #expect(model.lastRefreshedAt == nil)
    #expect(model.server == Self.other)
    model.reset(for: nil)
    #expect(model.server == nil)
  }

  @Test func aRefetchForAnotherServerIsIgnored() async {
    let model = model()
    let probe = RefetchProbe()
    await model.refetch(server: Self.other, isIncompatible: false,
                        fetch: { () async throws(PulseError) -> Void in probe.fetches += 1 },
                        isCurrent: { true }, reportFailure: { probe.reports.append($0) })
    #expect(probe.fetches == 0)
    #expect(model.lastRefreshedAt == nil)
  }

  @Test func cancelledIsNeverReported() async {
    let model = model()
    let probe = RefetchProbe()
    await model.refetch(server: Self.server, isIncompatible: false,
                        fetch: { () async throws(PulseError) -> Void in throw .cancelled },
                        isCurrent: { probe.current },
                        reportFailure: { probe.reports.append($0) })
    #expect(probe.reports.isEmpty)
    #expect(model.lastRefreshedAt == nil)
  }

  @Test func otherErrorIsReportedOnceAndKeepsThePreviousTime() async {
    let first = model()
    await first.refetch(server: Self.server, isIncompatible: false,
                        fetch: { () async throws(PulseError) -> Void in },
                        isCurrent: { true }, reportFailure: { _ in })
    #expect(first.lastRefreshedAt == Self.t0)
    let probe = RefetchProbe()
    await first.refetch(server: Self.server, isIncompatible: false,
                        fetch: { () async throws(PulseError) -> Void in throw .unreachable(.refused) },
                        isCurrent: { probe.current },
                        reportFailure: { probe.reports.append($0) })
    #expect(probe.reports == [.unreachable(.refused)])
    #expect(first.lastRefreshedAt == Self.t0)
  }

  // MARK: - Rows

  static let enUS = Locale(identifier: "en_US_POSIX")

  static func savedServer(contract: ContractVersion?) -> SavedServer {
    SavedServer(id: server, baseURL: URL(string: "https://pulse.example.com:8443")!, nickname: "Lab",
                lastHandshake: HandshakeRecord(outcome: .known(.compatible), contract: contract,
                                               capabilities: [], at: t0))
  }

  @Test func rowsShowIdentityStateHandshakeAndTimes() {
    let lastEvent = Self.t0.addingTimeInterval(5)
    let rows = HomeRows(server: Self.savedServer(contract: ContractVersion(major: 1, minor: 1)),
                        state: .live(lastHeard: Self.t0), capabilities: ["push", "history"],
                        lastEventAt: lastEvent, lastRefreshedAt: Self.t0, locale: Self.enUS)
    #expect(rows.nickname == "Lab")
    #expect(rows.address == "https://pulse.example.com:8443")
    #expect(rows.state == ConnectionState.live(lastHeard: Self.t0).presentation)
    #expect(rows.contract == .text("1.1"))
    #expect(rows.capabilities == .text("push, history"))
    let eventText = ConnectionStatePresentationTests.english(rows.lastEvent)
    let refreshText = ConnectionStatePresentationTests.english(rows.refreshed)
    #expect(eventText == "Last event at \(HomeRows.time(lastEvent, locale: Self.enUS))")
    #expect(refreshText == "Overview refreshed at \(HomeRows.time(Self.t0, locale: Self.enUS))")
    #expect(eventText != "Last event at \(HomeRows.time(Self.t0, locale: Self.enUS))")  // seconds are shown
  }

  @Test func rowsWithoutDataShowPlaceholders() {
    let rows = HomeRows(server: Self.savedServer(contract: nil), state: nil, capabilities: [],
                        lastEventAt: nil, lastRefreshedAt: nil, locale: Self.enUS)
    #expect(rows.state == nil)
    #expect(rows.contract == .resource(ShellStrings.homeValueUnknown))
    #expect(rows.capabilities == .resource(ShellStrings.homeValueNone))
    #expect(ConnectionStatePresentationTests.english(rows.lastEvent) == "No live event yet")
    #expect(ConnectionStatePresentationTests.english(rows.refreshed) == "Overview not refreshed yet")
    #expect(ConnectionStatePresentationTests.english(ShellStrings.homeContract) == "Contract version")
    #expect(ConnectionStatePresentationTests.english(ShellStrings.homeCapabilities) == "Capabilities")
  }

  /// The home keeps no monitoring data: the model's only state is the refresh time and its server.
  @Test func modelHoldsNoMonitoringData() {
    let labels = Mirror(reflecting: HomePlaceholderModel()).children.compactMap(\.label)
    #expect(Set(labels).isSubset(of: ["_lastRefreshedAt", "_server", "now", "_$observationRegistrar"]))
  }
}
