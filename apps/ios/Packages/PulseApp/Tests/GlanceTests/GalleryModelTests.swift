import Foundation
import GlanceCore
import PulseKit
import Testing
@testable import GlanceWidgetsUI

@Suite("Widget gallery model")
struct GalleryModelTests {
  @Test("Case counts are pinned")
  func counts() {
    #expect(GalleryFamily.allCases.count == 8)
    #expect(GalleryVariant.allCases.count == 4)
    #expect(GalleryState.allCases.count == 11)
  }

  @Test("Every WidgetState case is reachable from a gallery state")
  func coversEveryState() {
    let summaries = Set(GalleryState.allCases.map { WidgetRefreshRecord.StateSummary($0.widgetState()) })
    #expect(summaries == Set(WidgetRefreshRecord.StateSummary.allCases))
  }

  @Test("State, family and variant ids are unique")
  func uniqueIDs() {
    #expect(Set(GalleryState.allCases.map(\.id)).count == GalleryState.allCases.count)
    #expect(Set(GalleryFamily.allCases.map(\.id)).count == GalleryFamily.allCases.count)
    #expect(Set(GalleryVariant.allCases.map(\.id)).count == GalleryVariant.allCases.count)
  }

  @Test("Fixtures are deterministic", arguments: GalleryState.allCases)
  func deterministic(_ state: GalleryState) {
    #expect(state.widgetState() == state.widgetState())
    let a = state.entry(), b = state.entry()
    #expect(a.state == b.state && a.date == b.date && a.server == b.server && a.nickname == b.nickname)
    #expect(a.date == GalleryFixtures.now)
  }

  @Test("The fixed instant is 2026-01-01T12:00:00Z")
  func fixedInstant() throws {
    #expect(GalleryFixtures.now == (try Date("2026-01-01T12:00:00Z", strategy: .iso8601)))
    #expect(GalleryFixtures.serverName == "Example")
  }

  @Test("Family sizes")
  func sizes() {
    let expected: [GalleryFamily: (Double, Double)] = [
      .systemSmall: (158, 158), .systemMedium: (338, 158), .systemLarge: (338, 354), .accessoryCircular: (72, 72),
      .accessoryRectangular: (160, 72), .accessoryInline: (234, 26), .standBy: (316, 316), .controlLabel: (64, 64),
    ]
    for family in GalleryFamily.allCases {
      let size = family.size
      #expect(Double(size.width) == expected[family]?.0 && Double(size.height) == expected[family]?.1, "\(family)")
    }
  }

  @Test("currentOverflow lists more alerts than the large family shows")
  func overflow() throws {
    guard case .current(let snap) = GalleryState.currentOverflow.widgetState() else {
      Issue.record("currentOverflow is not current"); return
    }
    let overview = try #require(snap.overview)
    #expect(overview.alerts.count > WidgetListLimits.large)
    let list = WidgetAlertList.rows(overview, limit: WidgetAlertList.limit(for: .large, textSize: .large))
    #expect(list.moreCount > 0)
  }

  @Test("Stale and not-current states keep a non-zero last count")
  func lastCounts() {
    for state in [GalleryState.stale, .alertDataNotCurrent, .unreachableWithData] {
      let count = WidgetStatePresentation.lastCount(for: state.widgetState()) ?? 0
      #expect(count > 0, "\(state)")
    }
  }

  @Test("States match their names")
  func shapes() {
    if case .unreachable(let last) = GalleryState.unreachableNoData.widgetState() {
      #expect(last?.overview == nil)
    } else { Issue.record("unreachableNoData") }
    if case .unreachable(let last) = GalleryState.unreachableWithData.widgetState() {
      #expect(last?.overview != nil)
    } else { Issue.record("unreachableWithData") }
    let allClear = WidgetPresentation.make(GalleryState.currentAllClear.widgetState())
    #expect(allClear.showsAllClear)
    #expect(allClear.health == .ok)
    let firing = WidgetPresentation.make(GalleryState.currentFiring.widgetState())
    #expect(firing.firingCount == 3)
    #expect(!firing.showsAllClear)
  }

  @Test("No fixture string holds a URL outside example.com")
  func publicSafe() throws {
    var text = GalleryFixtures.serverName
    for state in GalleryState.allCases {
      let snap: GlanceSnapshot? = switch state.widgetState() {
      case .unreachable(let last): last
      case .alertDataNotCurrent(let s, _), .stale(let s), .current(let s): s
      default: nil
      }
      if let snap { text += String(decoding: try GroupFiles.encode(snap), as: UTF8.self) }
    }
    #expect(text.contains("example.com"))
    var rest = Substring(text)
    while let range = rest.range(of: "http") {
      let tail = rest[range.lowerBound...].prefix(200)
      let host = tail.split(separator: "/", maxSplits: 3).dropFirst(1).first.map(String.init) ?? ""
      #expect(host.hasSuffix("example.com"), "\(tail)")
      rest = rest[range.upperBound...]
    }
    for state in GalleryState.allCases {
      if case .current(let s) = state.widgetState() {
        for alert in s.overview?.alerts ?? [] { #expect(alert.target?.id.hasSuffix(".example.com") == true) }
      }
    }
  }
}
