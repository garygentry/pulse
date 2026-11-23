import Foundation
import PulseKit
import Testing
@testable import MonitoringCore

@Suite("RuleFamilyIndex")
struct RuleFamilyIndexTests {
  typealias B = AlertsBuilders

  @Test("The first rule with a name wins")
  func firstWins() {
    let index = RuleFamilyIndex([B.rule("HostDown", family: "hosts"), B.rule("HostDown", family: "other")])
    #expect(index.family(of: "HostDown") == "hosts")
  }

  @Test("An unknown name is ungrouped")
  func unknownName() {
    let index = RuleFamilyIndex([B.rule("HostDown", family: "hosts")])
    #expect(index.family(of: "Nope") == RuleFamilyIndex.ungrouped)
    #expect(RuleFamilyIndex.ungrouped == "ungrouped")
  }

  @Test("Empty rules give ungrouped for every name")
  func emptyRules() {
    #expect(RuleFamilyIndex([]).family(of: "HostDown") == "ungrouped")
  }

  @Test("An empty family string maps to empty")
  func emptyFamily() {
    #expect(RuleFamilyIndex([B.rule("HostDown", family: "")]).family(of: "HostDown") == "")
  }
}
