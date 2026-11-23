import Foundation
import PulseKit
import Testing
@testable import MonitoringCore

@Suite("AlertsSourceSummary")
struct AlertsSourceSummaryTests {
  static func availability(_ state: String, lastGoodAt: String? = nil, message: String? = nil) -> DataAvailability {
    DataAvailability(lastGoodAt: lastGoodAt, message: message, source: OpenEnum(rawValue: "alertmanager-alerts"),
                     state: OpenEnum(rawValue: state))
  }

  static func payload(alertmanager: DataAvailability, vmalert: DataAvailability) -> AlertsPayload {
    AlertsPayload(alertmanager: alertmanager, alerts: [], generatedAt: "2026-01-01T00:00:00.000Z", rules: [],
                  silences: [], vmalert: vmalert)
  }

  static let chicago = EstateClock(timezone: "America/Chicago", fallback: false)
  static let when = "2026-08-22T19:03:22Z"

  @Test("A current source has no headline")
  func currentIsNil() {
    let p = Self.payload(alertmanager: Self.availability("current"), vmalert: Self.availability("current"))
    #expect(AlertsSourceSummary.firing(p) == nil)
    #expect(AlertsSourceSummary.silences(p) == nil)
    #expect(AlertsSourceSummary.catalog(p) == nil)
  }

  @Test("Firing and Silences follow Alertmanager; Catalog follows vmalert")
  func sourcesRouted() throws {
    let p = Self.payload(alertmanager: Self.availability("stale", lastGoodAt: Self.when, message: "slow"),
                         vmalert: Self.availability("current"))
    let firing = try #require(AlertsSourceSummary.firing(p))
    #expect(firing.source == .alertmanager)
    #expect(firing.lastGoodAtRaw == Self.when)
    #expect(firing.message == "slow")
    #expect(AlertsSourceSummary.silences(p) == firing)
    #expect(AlertsSourceSummary.catalog(p) == nil)
    let q = Self.payload(alertmanager: Self.availability("current"), vmalert: Self.availability("not-configured"))
    #expect(AlertsSourceSummary.catalog(q)?.source == .vmalert)
  }

  @Test("Stale, unavailable and not-configured headline text")
  func headlineText() throws {
    let stale = try #require(AlertsSourceSummary.firing(Self.payload(
      alertmanager: Self.availability("stale", lastGoodAt: Self.when), vmalert: Self.availability("current"))))
    #expect(AlertsSourceSummary.text(stale, clock: Self.chicago)
      == "Alertmanager data is stale — last updated 2026-08-22 14:03:22 CDT")
    let down = try #require(AlertsSourceSummary.catalog(Self.payload(
      alertmanager: Self.availability("current"), vmalert: Self.availability("unavailable", lastGoodAt: Self.when))))
    #expect(AlertsSourceSummary.text(down, clock: Self.chicago)
      == "vmalert unreachable — showing data as of 2026-08-22 14:03:22 CDT")
    let off = try #require(AlertsSourceSummary.catalog(Self.payload(
      alertmanager: Self.availability("current"), vmalert: Self.availability("not-configured"))))
    #expect(AlertsSourceSummary.text(off, clock: Self.chicago) == "vmalert is not configured")
  }

  @Test("An unknown availability state reads as unavailable")
  func unknownStateUnavailable() throws {
    let h = try #require(AlertsSourceSummary.firing(Self.payload(
      alertmanager: Self.availability("degraded"), vmalert: Self.availability("current"))))
    #expect(h.part == .unavailable(lastGoodAt: nil, message: nil))
    #expect(AlertsSourceSummary.text(h, clock: Self.chicago)
      == "Alertmanager unreachable — showing data as of time unknown")
  }

  @Test("A nil or unparseable lastGoodAt reads time unknown")
  func timeUnknown() throws {
    for raw in [nil, "not-a-time"] as [String?] {
      let h = try #require(AlertsSourceSummary.firing(Self.payload(
        alertmanager: Self.availability("stale", lastGoodAt: raw), vmalert: Self.availability("current"))))
      #expect(AlertsSourceSummary.text(h, clock: Self.chicago)
        == "Alertmanager data is stale — last updated time unknown")
    }
  }

  @Test("The fallback marker is appended when the clock shows it")
  func fallbackMarker() throws {
    let h = try #require(AlertsSourceSummary.firing(Self.payload(
      alertmanager: Self.availability("stale", lastGoodAt: Self.when), vmalert: Self.availability("current"))))
    let text = AlertsSourceSummary.text(h, clock: .utc)
    #expect(text == "Alertmanager data is stale — last updated 2026-08-22 19:03:22 UTC (\(EstateClock.fallbackMarker))")
  }
}
