import Foundation
import Testing
@testable import MonitoringCore

@Suite("EstateClock")
struct EstateClockTests {
  static func at(_ text: String) throws -> Date { try #require(text.date) }

  @Test("America/Chicago on both sides of DST") func chicagoDST() throws {
    let clock = EstateClock(timezone: "America/Chicago", fallback: false)
    #expect(clock.format(try Self.at("2026-03-08T07:59:59Z")) == "2026-03-08 01:59:59 CST")
    #expect(clock.format(try Self.at("2026-03-08T08:00:00Z")) == "2026-03-08 03:00:00 CDT")
    #expect(clock.format(try Self.at("2026-11-01T06:59:59Z")) == "2026-11-01 01:59:59 CDT")
    #expect(clock.format(try Self.at("2026-11-01T07:00:00Z")) == "2026-11-01 01:00:00 CST")
    #expect(!clock.showsFallbackMarker)
    #expect(clock.zoneIdentifier == "America/Chicago")
  }

  @Test("The documented example: 19:03:22Z in Chicago") func example() {
    let clock = EstateClock(timezone: "America/Chicago", fallback: false)
    #expect(clock.format(Date(timeIntervalSince1970: 1_787_425_402)) == "2026-08-22 14:03:22 CDT")
  }

  @Test("Midnight renders hour 00") func midnight() throws {
    let clock = EstateClock(timezone: "UTC", fallback: false)
    #expect(clock.format(try Self.at("2026-01-01T00:00:00Z")) == "2026-01-01 00:00:00 UTC")
  }

  @Test("UTC renders UTC") func utc() throws {
    let clock = EstateClock(timezone: "UTC", fallback: false)
    #expect(clock.format(try Self.at("2026-06-01T12:00:00Z")) == "2026-06-01 12:00:00 UTC")
    #expect(clock.zoneIdentifier == "UTC")
    #expect(!clock.showsFallbackMarker)
  }

  @Test("A half-hour offset zone") func kolkata() throws {
    let clock = EstateClock(timezone: "Asia/Kolkata", fallback: false)
    #expect(clock.format(try Self.at("2026-03-08T07:00:00Z")) == "2026-03-08 12:30:00 GMT+5:30")
  }

  @Test("An invalid or empty zone falls back to UTC with the marker", arguments: ["Not/AZone", ""])
  func invalid(_ zone: String) throws {
    let clock = EstateClock(timezone: zone, fallback: false)
    #expect(clock.showsFallbackMarker)
    #expect(clock.zoneIdentifier == "UTC")
    #expect(clock.format(try Self.at("2026-06-01T12:00:00Z")) == "2026-06-01 12:00:00 UTC")
  }

  @Test("The pre-data clock shows the marker") func utcStatic() {
    #expect(EstateClock.utc.showsFallbackMarker)
    #expect(EstateClock.utc.zoneIdentifier == "UTC")
    #expect(EstateClock.fallbackMarker == "TZ not configured — showing UTC")
    #expect(EstateClock.unparseable == "—")
  }

  @Test("Relative wording") func relative() {
    let clock = EstateClock.utc
    let now = Date(timeIntervalSince1970: 1_000_000)
    func ago(_ seconds: Double) -> String { clock.relative(now.addingTimeInterval(-seconds), now: now) }
    #expect(ago(-1) == "just now")
    #expect(ago(0) == "0s ago")
    #expect(ago(59) == "59s ago")
    #expect(ago(59.9) == "59s ago")
    #expect(ago(60) == "1m ago")
    #expect(ago(3599) == "59m ago")
    #expect(ago(23 * 3600 + 3599) == "23h ago")
    #expect(ago(24 * 3600) == "1d ago")
    #expect(clock.relative(.init(timeIntervalSince1970: 0), now: .init(timeIntervalSince1970: 185)) == "3m ago")
  }

  @Test("Abbreviation normalisation") func abbreviations() {
    #expect(EstateClock.normalisedAbbreviation("GMT+05:30", zoneIdentifier: "Asia/Kolkata") == "GMT+5:30")
    #expect(EstateClock.normalisedAbbreviation("GMT+01:00", zoneIdentifier: "Europe/Paris") == "GMT+1")
    #expect(EstateClock.normalisedAbbreviation("GMT", zoneIdentifier: "Europe/London") == "GMT+0")
    #expect(EstateClock.normalisedAbbreviation("GMT", zoneIdentifier: "Etc/UTC") == "UTC")
    #expect(EstateClock.normalisedAbbreviation("CDT", zoneIdentifier: "America/Chicago") == "CDT")
  }
}
