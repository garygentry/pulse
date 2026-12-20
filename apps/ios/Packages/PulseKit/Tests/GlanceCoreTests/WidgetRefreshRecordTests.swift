import Foundation
import Testing
@testable import GlanceCore

@Suite struct WidgetRefreshRecordTests {
  typealias B = SnapshotBuilders

  static func entry(_ selection: WidgetServerSelection, at seconds: TimeInterval,
                    state: WidgetRefreshRecord.StateSummary = .current) -> WidgetRefreshRecord.Entry {
    WidgetRefreshRecord.Entry(selection: selection, server: B.key, lastRefreshAt: B.at(seconds), lastState: state,
                              dataFetchedAt: B.at(seconds - 30))
  }

  static func pinned(_ index: Int) -> WidgetServerSelection {
    .pinned(GlanceServerKey(UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", index))!))
  }

  @Test func roundTrip() throws {
    let record = WidgetRefreshRecord(kind: "PulseHomeWidget")
      .recording(Self.entry(.active, at: 0))
      .recording(Self.entry(Self.pinned(1), at: 60, state: .stale))
    let data = try GroupFiles.encode(record)
    #expect(GroupFiles.decode(WidgetRefreshRecord.self, from: data) == .value(record))
    #expect(record.formatVersion == 1)
  }

  @Test func unknownFormatVersionReadsAsNoData() throws {
    var record = WidgetRefreshRecord(kind: "PulseHomeWidget").recording(Self.entry(.active, at: 0))
    record.formatVersion = 2
    let data = try GroupFiles.encode(record)
    let read = GroupFiles.decode(WidgetRefreshRecord.self, from: data)
    #expect(read == .unknownVersion(2))
    #expect(read.value == nil)
  }

  @Test func trimmingToEightDropsTheOldest() {
    var record = WidgetRefreshRecord(kind: "PulseLockWidget")
    for index in 0..<10 {
      record = record.recording(Self.entry(Self.pinned(index), at: TimeInterval(index * 10)))
    }
    #expect(record.entries.count == WidgetRefreshRecord.maxEntries)
    #expect(WidgetRefreshRecord.maxEntries == 8)
    #expect(record.entries.map(\.selection) == (2..<10).reversed().map { Self.pinned($0) })
    #expect(record.entries.map(\.lastRefreshAt) == record.entries.map(\.lastRefreshAt).sorted(by: >))
  }

  @Test func sameSelectionReplaces() {
    let record = WidgetRefreshRecord(kind: "PulseHomeWidget")
      .recording(Self.entry(.active, at: 0, state: .loading))
      .recording(Self.entry(Self.pinned(1), at: 10))
      .recording(Self.entry(.active, at: 20, state: .current))
    #expect(record.entries.count == 2)
    #expect(record.entries.first == Self.entry(.active, at: 20, state: .current))
    #expect(record.entries.last?.selection == Self.pinned(1))
  }

  @Test func everyWidgetStateIsSummarised() {
    let summaries = PresentationBuilders.everyState.map { WidgetRefreshRecord.StateSummary($0.1) }
    #expect(Set(summaries) == Set(WidgetRefreshRecord.StateSummary.allCases))
    let snap = PresentationBuilders.snap(alerts: 1)
    #expect(WidgetRefreshRecord.StateSummary(.notSetUp) == .notSetUp)
    #expect(WidgetRefreshRecord.StateSummary(.serverRemoved) == .serverRemoved)
    #expect(WidgetRefreshRecord.StateSummary(.loading) == .loading)
    #expect(WidgetRefreshRecord.StateSummary(.incompatible) == .incompatible)
    #expect(WidgetRefreshRecord.StateSummary(.unreachable(last: nil)) == .unreachable)
    #expect(WidgetRefreshRecord.StateSummary(.alertDataNotCurrent(snap, lastGood: .never)) == .alertDataNotCurrent)
    #expect(WidgetRefreshRecord.StateSummary(.stale(snap)) == .stale)
    #expect(WidgetRefreshRecord.StateSummary(.current(snap)) == .current)
  }

  @Test(arguments: ["PulseHomeWidget", "PulseLockWidget", "PulseFiringControl", "a", "a.b_c-1", "...",
                    String(repeating: "x", count: 64)])
  func validKinds(_ kind: String) {
    #expect(WidgetRefreshRecord.isValidKind(kind))
    #expect(GroupPaths.widgetRefresh(kind: kind) == "glance/widget-refresh/\(kind).json")
  }

  @Test(arguments: ["", ".", "..", "a/b", String(repeating: "x", count: 65), "a b", "é", "a\\b", "../x"])
  func invalidKinds(_ kind: String) {
    #expect(!WidgetRefreshRecord.isValidKind(kind))
    #expect(GroupPaths.widgetRefresh(kind: kind) == nil)
  }

  @Test func refreshDirectory() {
    #expect(GroupPaths.widgetRefreshDirectory == "glance/widget-refresh")
  }
}
