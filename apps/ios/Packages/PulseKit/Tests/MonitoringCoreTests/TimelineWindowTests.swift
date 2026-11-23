import Foundation
import PulseKit
import Testing
@testable import MonitoringCore

@Suite("TimelineWindow resolves live and paused windows and the out-of-history rule")
struct TimelineWindowTests {
  static let now = Date(timeIntervalSince1970: 1_772_366_400)

  @Test("Live: [now − range, now]")
  func liveInterval() {
    let window = TimelineWindow(range: .h1, end: nil)
    let interval = window.interval(now: Self.now)
    #expect(interval.end == Self.now)
    #expect(interval.start == Self.now.addingTimeInterval(-3_600))
    #expect(interval.duration == 3_600)
  }

  @Test("Paused: [end − range, end], independent of now")
  func pausedInterval() {
    let end = Self.now.addingTimeInterval(-600)
    let window = TimelineWindow(range: .d7, end: end)
    let interval = window.interval(now: Self.now)
    #expect(interval.end == end)
    #expect(interval.start == end.addingTimeInterval(-604_800))
    let later = window.interval(now: Self.now.addingTimeInterval(10_000))
    #expect(later == interval)
  }

  @Test("outsideHistory: false when live, false at the boundary, true one second past it", arguments: RangeID.allCases)
  func outsideHistory(_ range: RangeID) {
    let seconds = TimeInterval(TimelineWindow.duration(of: range).components.seconds)
    let live = TimelineWindow(range: range, end: nil).outsideHistory(now: Self.now)
    #expect(!live)
    let boundary = TimelineWindow(range: range, end: Self.now.addingTimeInterval(-seconds)).outsideHistory(now: Self.now)
    #expect(!boundary)
    let past = TimelineWindow(range: range, end: Self.now.addingTimeInterval(-seconds - 1)).outsideHistory(now: Self.now)
    #expect(past)
    let recent = TimelineWindow(range: range, end: Self.now.addingTimeInterval(-1)).outsideHistory(now: Self.now)
    #expect(!recent)
  }

  @Test("outsideHistory compares whole seconds (fractions floored)")
  func floored() {
    let end = Self.now.addingTimeInterval(-3_600 - 0.5)
    let window = TimelineWindow(range: .h1, end: end)
    // floor(end) = now − 3601 < now − 3600.
    #expect(window.outsideHistory(now: Self.now))
    // floor(now + 0.9) = now, so the result is unchanged.
    #expect(window.outsideHistory(now: Self.now.addingTimeInterval(0.9)))
    let inside = TimelineWindow(range: .h1, end: Self.now.addingTimeInterval(-3_600 + 0.5))
    #expect(!inside.outsideHistory(now: Self.now.addingTimeInterval(0.9)))
  }

  @Test("duration(of:) for all four ranges")
  func durations() {
    #expect(TimelineWindow.duration(of: .h1) == .seconds(3_600))
    #expect(TimelineWindow.duration(of: .h6) == .seconds(21_600))
    #expect(TimelineWindow.duration(of: .h24) == .seconds(86_400))
    #expect(TimelineWindow.duration(of: .d7) == .seconds(604_800))
  }
}
