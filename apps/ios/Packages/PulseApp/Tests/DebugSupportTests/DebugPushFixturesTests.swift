import Foundation
import Testing
import PulseKit
@testable import DebugSupport

@Suite struct DebugPushFixturesTests {
  private func fixtures() throws -> DebugPushFixtures {
    try #require(DebugPushFixtures(environment: ContractDirectory.environment()))
  }

  private func userInfo(_ spec: DebugNotificationSpec) throws -> NSDictionary {
    try #require(try JSONSerialization.jsonObject(with: spec.userInfoJSON) as? NSDictionary)
  }

  @Test("payloadScenarios keys are the index's push-payload scenarios plus the synthesized ones")
  func scenariosMatchIndex() throws {
    let fixtures = try fixtures()
    let entries = try ContractDirectory.pushPayloadEntries(root: fixtures.root)
    #expect(!entries.isEmpty)
    let scenarios = try fixtures.payloadScenarios()
    #expect(Set(scenarios.keys) == Set(entries.map(\.scenario)).union(DebugPushFixtures.synthesizedScenarios))
    for entry in entries { #expect(scenarios[entry.scenario] == entry.path) }
    let source = try #require(entries.first { $0.scenario == "firing-critical" }?.path)
    for synthesized in DebugPushFixtures.synthesizedScenarios { #expect(scenarios[synthesized] == source) }
    #expect(DebugPushFixtures.synthesizedScenarios == ["debug-undecodable", "debug-invalid-fingerprint"])
  }

  @Test("Every index payload resolves, and its userInfo deep-equals the fixture object")
  func everyPayloadResolves() throws {
    let fixtures = try fixtures()
    let entries = try ContractDirectory.pushPayloadEntries(root: fixtures.root)
    #expect(!entries.isEmpty)
    for entry in entries {
      let spec = try fixtures.notification(for: entry.scenario)
      #expect(try userInfo(spec) == ContractDirectory.object(root: fixtures.root, path: entry.path), "\(entry.scenario)")
    }
  }

  @Test("firing-critical maps every field")
  func firingCritical() throws {
    let spec = try fixtures().notification(for: "firing-critical")
    #expect(spec.identifier == "a-0000000000000001")
    #expect(spec.interruptionLevel == .timeSensitive)
    #expect(spec.badge == 3)
    #expect(spec.categoryIdentifier == "PULSE_ALERT_FIRING")
    #expect(spec.playsSound)
    #expect(spec.title == "ExampleHostDown")
    #expect(!spec.body.isEmpty)
  }

  @Test("test (null collapse id) gets a UUID identifier and the active level")
  func testScenario() throws {
    let fixtures = try fixtures()
    let spec = try fixtures.notification(for: "test")
    #expect(UUID(uuidString: spec.identifier) != nil)
    #expect(spec.interruptionLevel == .active)
    #expect(try fixtures.notification(for: "test").identifier != spec.identifier)
  }

  @Test("no-badge leaves the badge nil")
  func noBadge() throws {
    #expect(try fixtures().notification(for: "no-badge").badge == nil)
  }

  @Test("Unknown enums: level falls back to active, category is kept verbatim")
  func unknownEnums() throws {
    let fixtures = try fixtures()
    #expect(try fixtures.notification(for: "unknown-enum-push-interruption-level").interruptionLevel == .active)
    let category = try fixtures.notification(for: "unknown-enum-push-category")
    let object = try ContractDirectory.object(
      root: fixtures.root, path: try #require(try fixtures.payloadScenarios()["unknown-enum-push-category"]))
    let raw = try #require((object["aps"] as? NSDictionary)?["category"] as? String)
    #expect(category.categoryIdentifier == raw)
    #expect(!NotificationCategoryRaw.known.contains(raw))
  }

  @Test("debug-undecodable drops pulse and keeps aps.alert")
  func undecodable() throws {
    let fixtures = try fixtures()
    let source = try fixtures.notification(for: "firing-critical")
    let spec = try fixtures.notification(for: "debug-undecodable")
    let info = try userInfo(spec)
    #expect(info["pulse"] == nil)
    #expect((info["aps"] as? NSDictionary)?["alert"] != nil)
    #expect(spec.title == source.title)
    #expect(spec.body == source.body)
    #expect(UUID(uuidString: spec.identifier) != nil)
  }

  @Test("debug-invalid-fingerprint changes only pulse.target.fingerprint")
  func invalidFingerprint() throws {
    let fixtures = try fixtures()
    let sourceInfo = try userInfo(fixtures.notification(for: "firing-critical"))
    let info = try userInfo(fixtures.notification(for: "debug-invalid-fingerprint"))
    let pulse = try #require(info["pulse"] as? NSDictionary)
    let target = try #require(pulse["target"] as? NSDictionary)
    #expect(target["fingerprint"] as? String == "XYZ")
    // Restore the one change: everything else equals firing-critical.
    let restored = try #require(info.mutableCopy() as? NSMutableDictionary)
    let restoredPulse = try #require(pulse.mutableCopy() as? NSMutableDictionary)
    let restoredTarget = try #require(target.mutableCopy() as? NSMutableDictionary)
    restoredTarget["fingerprint"] = ((sourceInfo["pulse"] as? NSDictionary)?["target"] as? NSDictionary)?["fingerprint"]
    restoredPulse["target"] = restoredTarget
    restored["pulse"] = restoredPulse
    #expect(restored == sourceInfo)
  }

  @Test("An unknown scenario throws unknownScenario; descriptions are value-free")
  func unknownScenario() throws {
    #expect(throws: DebugPushFixtureError.unknownScenario("no-such-scenario")) {
      try fixtures().notification(for: "no-such-scenario")
    }
    #expect(DebugPushFixtureError.unknownScenario("secret").description == "unknownScenario")
    #expect(DebugPushFixtureError.fixtureUnreadable(path: "x").description == "fixtureUnreadable")
    #expect(DebugPushFixtureError.indexUnreadable(reason: "x").description == "indexUnreadable")
    #expect(DebugPushFixtureError.environmentMissing.description == "environmentMissing")
  }

  @Test("The initialiser needs PULSE_CONTRACT_DIR pointing at a directory with index.json; no walk-up")
  func environment() {
    #expect(DebugPushFixtures(environment: [:]) == nil)
    #expect(DebugPushFixtures(environment: ["PULSE_CONTRACT_DIR": ""]) == nil)
    #expect(DebugPushFixtures(environment: ["PULSE_CONTRACT_DIR": FileManager.default.temporaryDirectory.path]) == nil)
  }

  @Test("badge accepts only non-negative JSON integers")
  func badgeValues() throws {
    func badge(_ json: String) throws -> Int? {
      let object = try JSONSerialization.jsonObject(with: Data("{\"b\":\(json)}".utf8)) as? [String: Any]
      return DebugPushFixtures.badge(object?["b"])
    }
    #expect(try badge("0") == 0)
    #expect(try badge("7") == 7)
    #expect(try badge("-1") == nil)
    #expect(try badge("1.5") == nil)
    #expect(try badge("true") == nil)
    #expect(try badge("\"3\"") == nil)
    #expect(try badge("null") == nil)
  }
}

/// The category identifiers the app registers, spelled out so the unknown-category fixture is checked to be unknown.
private enum NotificationCategoryRaw {
  static let known: Set<String> = Set(PushCategory.allCases.map(\.rawValue))
}

/// The Live Activity payload lookup.
@Suite struct DebugLiveActivityFixturesTests {
  private func fixtures() throws -> DebugPushFixtures {
    try #require(DebugPushFixtures(environment: ContractDirectory.environment()))
  }

  @Test("liveActivityScenarios keys are exactly the index's push-live-activity payload scenarios")
  func scenariosMatchIndex() throws {
    let fixtures = try fixtures()
    let entries = try ContractDirectory.payloadEntries(root: fixtures.root, operation: "push-live-activity")
    #expect(!entries.isEmpty)
    let scenarios = try fixtures.liveActivityScenarios()
    #expect(Set(scenarios.keys) == Set(entries.map(\.scenario)))
    for entry in entries { #expect(scenarios[entry.scenario] == entry.path) }
    // The push-payload lookup is unchanged: no Live Activity fixture file leaks into it (scenario names may repeat
    // across operations, paths never do).
    #expect(Set(try fixtures.payloadScenarios().values).isDisjoint(with: scenarios.values))
  }

  @Test("Every index Live Activity payload resolves to the fixture's bytes")
  func everyPayloadResolves() throws {
    let fixtures = try fixtures()
    for entry in try ContractDirectory.payloadEntries(root: fixtures.root, operation: "push-live-activity") {
      let data = try fixtures.liveActivityPayload(for: entry.scenario)
      #expect(data == (try Data(contentsOf: fixtures.root.appending(path: entry.path))), "\(entry.scenario)")
    }
  }

  @Test("An unknown or push-payload scenario is unknownScenario")
  func unknown() throws {
    let fixtures = try fixtures()
    #expect(throws: DebugPushFixtureError.unknownScenario("nope")) { try fixtures.liveActivityPayload(for: "nope") }
    #expect(throws: DebugPushFixtureError.unknownScenario("firing-critical")) {
      try fixtures.liveActivityPayload(for: "firing-critical")
    }
  }
}
