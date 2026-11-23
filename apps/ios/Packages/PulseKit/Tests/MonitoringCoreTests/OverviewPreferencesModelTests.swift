import Foundation
import PulseKit
import Testing
@testable import MonitoringCore

@Suite("OverviewPreferencesModel")
struct OverviewPreferencesModelTests {
  typealias B = OverviewBuilders

  @Test("256 ids are accepted and 257 are rejected whole")
  func countCap() {
    let ids = (0..<257).map { "class:c\($0)" }
    #expect(OverviewPreferencesModel.validCollapsedIDs(Array(ids.prefix(256)))?.count == 256)
    #expect(OverviewPreferencesModel.validCollapsedIDs(ids) == nil)
  }

  @Test("Length is counted in UTF-16 code units: 512 accepted, 513 rejected")
  func lengthCap() {
    let emoji = "😀"  // two UTF-16 code units
    let at512 = String(repeating: emoji, count: 256)
    let at513 = at512 + "a"
    #expect(at513.utf16.count == 513)
    #expect(at513.count < 513)
    #expect(OverviewPreferencesModel.validCollapsedIDs([at512]) == [at512])
    #expect(OverviewPreferencesModel.validCollapsedIDs(["status:ok", at513]) == nil)
    #expect(OverviewPreferencesModel.validCollapsedIDs([String(repeating: "x", count: 513)]) == nil)
  }

  @Test("An empty id rejects the whole list")
  func emptyID() {
    #expect(OverviewPreferencesModel.validCollapsedIDs(["status:ok", ""]) == nil)
    #expect(OverviewPreferencesModel.validCollapsedIDs([]) == [])
  }

  @Test("Duplicates collapse")
  func duplicates() {
    let ids = ["status:ok", "status:ok", "class:excluded"]
    #expect(OverviewPreferencesModel.validCollapsedIDs(ids) == ["status:ok", "class:excluded"])
    let dupes = Array(repeating: "status:ok", count: 256)
    #expect(OverviewPreferencesModel.validCollapsedIDs(dupes) == ["status:ok"])
  }

  @Test("reconcile drops absent ids, keeps an equal set when nothing drops, and empties for no groups")
  func reconcile() {
    let snapshot = B.snapshot(hosts: [B.host("a", status: "ok"), B.host("b", status: "critical")])
    let groups = OverviewGrid.groups(snapshot, groupBy: .status, sortBy: .name)
    let kept: Set<String> = ["status:ok", "status:critical"]
    #expect(OverviewPreferencesModel.reconcile(collapsed: kept, groups: groups) == kept)
    #expect(OverviewPreferencesModel.reconcile(collapsed: ["status:ok", "status:warning", "class:excluded"],
                                               groups: groups) == ["status:ok"])
    #expect(OverviewPreferencesModel.reconcile(collapsed: kept, groups: []) == [])
  }
}
