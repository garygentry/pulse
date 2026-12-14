import Foundation
import PulseKit
import Testing
@testable import GlanceCore

/// Small synthetic values for the snapshot suites.
enum SnapshotBuilders {
  static let key = GlanceServerKey(UUID(uuidString: "00000000-0000-0000-0000-000000000001")!)
  static let otherKey = GlanceServerKey(UUID(uuidString: "00000000-0000-0000-0000-000000000002")!)
  static let t0 = Date(timeIntervalSince1970: 1_800_000_000)

  static func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

  static func overview(_ version: String) -> OverviewSnapshotV2 {
    let availability = DataAvailability(lastGoodAt: nil, message: nil, source: .known(.renderedEstate),
                                        state: OpenEnum(rawValue: "current"))
    let source = SourceHealthCompat(error: nil, lastSuccess: "2026-01-01T00:00:00Z", ok: true)
    return OverviewSnapshotV2(
      alertCounts: AlertCounts(firing: 0, inhibited: 0, silenced: 0), alerts: [], appVersion: version,
      coverage: AvailabilitySection(availability: availability, value: nil),
      engine: AvailabilitySection(availability: availability, value: nil),
      estate: OverviewEstate(name: "Example", timezone: "UTC", tzFallback: false),
      generatedAt: "2026-01-01T00:00:00Z", hosts: [], recentChecks: [], signals: [],
      sources: OverviewSources(alerts: source, checks: source, metrics: source))
  }

  static func snap(fetched: TimeInterval?, attempt: TimeInterval, overview: String?, error: GlanceFetchError?,
                   writer: GlanceSnapshot.Writer, server: GlanceServerKey = key) -> GlanceSnapshot {
    GlanceSnapshot(server: server, fetchedAt: fetched.map(at), lastAttemptAt: at(attempt),
                   overview: overview.map(Self.overview), lastError: error, writer: writer)
  }
}

@Suite struct GlanceSnapshotMergeTests {
  typealias B = SnapshotBuilders

  @Test func nilInputs() {
    let s = B.snap(fetched: 0, attempt: 0, overview: "a", error: nil, writer: .widget)
    #expect(GlanceSnapshot.merged(nil, nil) == nil)
    #expect(GlanceSnapshot.merged(s, nil) == s)
    #expect(GlanceSnapshot.merged(nil, s) == s)
  }

  @Test func differentServersReturnTheNewerAttempt() {
    let a = B.snap(fetched: 0, attempt: 10, overview: "a", error: nil, writer: .app)
    let b = B.snap(fetched: 0, attempt: 20, overview: "b", error: .timeout, writer: .widget, server: B.otherKey)
    #expect(GlanceSnapshot.merged(a, b) == b)
    #expect(GlanceSnapshot.merged(b, a) == b)
  }

  struct Row: Sendable, CustomTestStringConvertible {
    let name: String
    let a: GlanceSnapshot
    let b: GlanceSnapshot
    let expected: GlanceSnapshot
    var testDescription: String { name }
  }

  static let rows: [Row] = [
    Row(name: "newer success wins both roles",
        a: B.snap(fetched: 0, attempt: 0, overview: "old", error: nil, writer: .app),
        b: B.snap(fetched: 30, attempt: 30, overview: "new", error: nil, writer: .widget),
        expected: B.snap(fetched: 30, attempt: 30, overview: "new", error: nil, writer: .widget)),
    Row(name: "newer failure keeps older values",
        a: B.snap(fetched: 0, attempt: 0, overview: "good", error: nil, writer: .app),
        b: B.snap(fetched: nil, attempt: 30, overview: nil, error: .unreachable, writer: .widget),
        expected: B.snap(fetched: 0, attempt: 30, overview: "good", error: .unreachable, writer: .widget)),
    Row(name: "older failure is superseded by newer success",
        a: B.snap(fetched: nil, attempt: 0, overview: nil, error: .timeout, writer: .widget),
        b: B.snap(fetched: 30, attempt: 30, overview: "good", error: nil, writer: .app),
        expected: B.snap(fetched: 30, attempt: 30, overview: "good", error: nil, writer: .app)),
    Row(name: "carried-forward failure: values from older fetch, error from newer attempt",
        a: B.snap(fetched: 10, attempt: 10, overview: "app", error: nil, writer: .app),
        b: B.snap(fetched: 5, attempt: 40, overview: "widget", error: .server, writer: .widget),
        expected: B.snap(fetched: 10, attempt: 40, overview: "app", error: .server, writer: .widget)),
    Row(name: "both never fetched",
        a: B.snap(fetched: nil, attempt: 10, overview: nil, error: .certificate, writer: .app),
        b: B.snap(fetched: nil, attempt: 20, overview: nil, error: .nonPulse, writer: .widget),
        expected: B.snap(fetched: nil, attempt: 20, overview: nil, error: .nonPulse, writer: .widget)),
  ]

  @Test(arguments: rows)
  func mergeTable(_ row: Row) {
    #expect(GlanceSnapshot.merged(row.a, row.b) == row.expected)
    #expect(GlanceSnapshot.merged(row.b, row.a) == row.expected)
  }

  @Test func valueTieGoesToApp() {
    let app = B.snap(fetched: 10, attempt: 10, overview: "app", error: nil, writer: .app)
    let widget = B.snap(fetched: 10, attempt: 20, overview: "widget", error: .timeout, writer: .widget)
    let expected = B.snap(fetched: 10, attempt: 20, overview: "app", error: .timeout, writer: .widget)
    #expect(GlanceSnapshot.merged(app, widget) == expected)
    #expect(GlanceSnapshot.merged(widget, app) == expected)
  }

  @Test func nilFetchedAtTieGoesToApp() {
    let app = B.snap(fetched: nil, attempt: 10, overview: nil, error: .timeout, writer: .app)
    let widget = B.snap(fetched: nil, attempt: 20, overview: nil, error: .server, writer: .widget)
    #expect(GlanceSnapshot.merged(app, widget)?.overview == nil)
    #expect(GlanceSnapshot.merged(widget, app)?.lastError == .server)
  }

  @Test func errorTiePrefersNoError() {
    let failed = B.snap(fetched: 0, attempt: 20, overview: "old", error: .timeout, writer: .app)
    let succeeded = B.snap(fetched: 20, attempt: 20, overview: "new", error: nil, writer: .widget)
    for merged in [GlanceSnapshot.merged(failed, succeeded), GlanceSnapshot.merged(succeeded, failed)] {
      #expect(merged?.lastError == nil)
      #expect(merged?.writer == .widget)
      #expect(merged?.overview == B.overview("new"))
    }
  }

  @Test func errorTieWithBothFailedPrefersApp() {
    let app = B.snap(fetched: 0, attempt: 20, overview: "x", error: .timeout, writer: .app)
    let widget = B.snap(fetched: 0, attempt: 20, overview: "x", error: .server, writer: .widget)
    #expect(GlanceSnapshot.merged(app, widget)?.lastError == .timeout)
    #expect(GlanceSnapshot.merged(widget, app)?.lastError == .timeout)
  }

  @Test func commutativeForDistinctTimestamps() {
    let fetched: [TimeInterval?] = [nil, 0, 10, 25]
    let attempts: [TimeInterval] = [1, 11, 26, 40]
    var candidates: [GlanceSnapshot] = []
    for (i, f) in fetched.enumerated() {
      for writer in [GlanceSnapshot.Writer.app, .widget] {
        let attempt = attempts[i] + (writer == .app ? 0 : 0.5)
        let error: GlanceFetchError? = f == nil || i % 2 == 1 ? .unreachable : nil
        candidates.append(B.snap(fetched: f.map { $0 + (writer == .app ? 0 : 0.25) }, attempt: attempt,
                                 overview: f == nil ? nil : "v\(i)\(writer)", error: error, writer: writer))
      }
    }
    for a in candidates {
      for b in candidates where a != b {
        #expect(GlanceSnapshot.merged(a, b) == GlanceSnapshot.merged(b, a))
      }
    }
  }

  @Test func newerFailureNeverHidesOlderValues() {
    let good = GlanceSnapshot.afterSuccess(server: B.key, overview: B.overview("good"), at: B.at(0), writer: .app)
    let failed = GlanceSnapshot.afterFailure(server: B.key, previous: nil, error: .unreachable, at: B.at(60),
                                             writer: .widget)
    let merged = GlanceSnapshot.merged(good, failed)
    #expect(merged?.overview == B.overview("good"))
    #expect(merged?.fetchedAt == B.at(0))
    #expect(merged?.lastError == .unreachable)
    #expect(merged?.lastAttemptAt == B.at(60))
  }

  @Test func afterSuccessSetsBothTimes() {
    let s = GlanceSnapshot.afterSuccess(server: B.key, overview: B.overview("a"), at: B.at(5), writer: .widget)
    #expect(s == B.snap(fetched: 5, attempt: 5, overview: "a", error: nil, writer: .widget))
    #expect(s.formatVersion == GlanceSnapshot.formatVersion)
  }

  @Test func afterFailureCarriesValuesForward() {
    let previous = B.snap(fetched: 5, attempt: 5, overview: "a", error: nil, writer: .app)
    let s = GlanceSnapshot.afterFailure(server: B.key, previous: previous, error: .timeout, at: B.at(90),
                                        writer: .widget)
    #expect(s == B.snap(fetched: 5, attempt: 90, overview: "a", error: .timeout, writer: .widget))
    let fresh = GlanceSnapshot.afterFailure(server: B.key, previous: nil, error: .server, at: B.at(1), writer: .app)
    #expect(fresh == B.snap(fetched: nil, attempt: 1, overview: nil, error: .server, writer: .app))
  }

  @Test func isFetchDueAtThrottleBoundary() {
    let s = B.snap(fetched: 0, attempt: 0, overview: "a", error: nil, writer: .widget)
    #expect(GlanceSnapshot.isFetchDue(nil, now: B.at(0)))
    #expect(!GlanceSnapshot.isFetchDue(s, now: B.at(0)))
    #expect(!GlanceSnapshot.isFetchDue(s, now: B.at(59)))
    #expect(!GlanceSnapshot.isFetchDue(s, now: B.at(59.999)))
    #expect(GlanceSnapshot.isFetchDue(s, now: B.at(60)))
    #expect(GlanceSnapshot.isFetchDue(s, now: B.at(3600)))
  }

  @Test func failuresCountTowardTheThrottle() {
    let failed = B.snap(fetched: nil, attempt: 0, overview: nil, error: .timeout, writer: .widget)
    #expect(!GlanceSnapshot.isFetchDue(failed, now: B.at(30)))
  }

  @Test func futureAttemptIsDue() {
    let s = B.snap(fetched: 100, attempt: 100, overview: "a", error: nil, writer: .widget)
    #expect(GlanceSnapshot.isFetchDue(s, now: B.at(99)))
  }

  @Test func codableRoundTrip() throws {
    let samples = [
      B.snap(fetched: 5, attempt: 90, overview: "a", error: .timeout, writer: .widget),
      B.snap(fetched: nil, attempt: 1, overview: nil, error: nil, writer: .app),
    ]
    for s in samples {
      let data = try JSONEncoder().encode(s)
      #expect(try JSONDecoder().decode(GlanceSnapshot.self, from: data) == s)
    }
  }
}
