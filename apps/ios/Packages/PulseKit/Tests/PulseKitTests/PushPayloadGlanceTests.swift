import Foundation
import Testing
@testable import PulseKit
import PulseMock

/// `PushAlertInfo.name` and `.scope` (contract 1.2): decoded from the payload fixtures, and tolerant of malformed
/// values so a bad member never loses a notification.
@Suite("Push payload name and scope")
struct PushPayloadGlanceTests {
  static func payloadEntries() throws -> [FixtureEntry] { try FixtureCatalog.entries().filter { $0.group == "push-payload" } }

  static func decode(_ entry: FixtureEntry) throws -> PushPayload {
    try JSONDecoder().decode(PushPayload.self, from: try FixtureCatalog.locate().data(for: entry))
  }

  @Test("firing-scope-* fixtures carry a name; host and all-labels carry a scope with alertname", .tags(.fixtures),
        arguments: try payloadEntries().filter { $0.scenario.hasPrefix("firing-scope-") })
  func scopeFixtures(_ entry: FixtureEntry) throws {
    let alert = try #require(try Self.decode(entry).pulse?.alert)
    let name = try #require(alert.name)
    #expect(!name.isEmpty)
    if entry.scenario == "firing-scope-omitted-bounds" {
      #expect(alert.scope == nil)
    } else {
      let scope = try #require(alert.scope)
      #expect(scope.first == SilenceMatcherInput(name: "alertname", value: name))
    }
  }

  @Test("Every payload fixture still decodes", .tags(.fixtures), arguments: try payloadEntries())
  func allDecode(_ entry: FixtureEntry) throws {
    _ = try Self.decode(entry)
  }

  static func alert(_ extra: String) -> String {
    #"{"fingerprint":"0000000000000001","status":"firing","severity":"critical"\#(extra)}"#
  }

  static func payload(alert: String) -> Data {
    Data(#"{"aps":{"alert":{"title":"ExampleHostDown","body":"Firing"}},"pulse":{"v":1,"kind":"alert","collapseId":"a-0000000000000001","target":{"screen":"alert","fingerprint":"0000000000000001"},"alert":\#(alert)}}"#.utf8)
  }

  @Test("A malformed name or scope gives nil while the payload still decodes", arguments: [
    #","name":42"#,
    #","scope":"alertname""#,
    #","scope":{"name":"alertname","value":"x"}"#,
    #","scope":[{"name":"alertname"}]"#,
    #","scope":[{"name":"alertname","value":7}]"#,
  ])
  func tolerant(_ extra: String) throws {
    let payload = try JSONDecoder().decode(PushPayload.self, from: Self.payload(alert: Self.alert(extra)))
    let alert = try #require(payload.pulse?.alert)
    #expect(alert.fingerprint == "0000000000000001")
    if extra.contains("\"name\":42") { #expect(alert.name == nil) }
    #expect(alert.scope == nil)
  }

  @Test("A numeric name does not clear a valid scope, and a bad scope does not clear a valid name")
  func independent() throws {
    let a = try #require(try JSONDecoder().decode(PushPayload.self, from: Self.payload(alert: Self.alert(
      #","name":42,"scope":[{"name":"alertname","value":"ExampleHostDown"}]"#))).pulse?.alert)
    #expect(a.name == nil)
    #expect(a.scope == [SilenceMatcherInput(name: "alertname", value: "ExampleHostDown")])
    let b = try #require(try JSONDecoder().decode(PushPayload.self, from: Self.payload(alert: Self.alert(
      #","name":"ExampleHostDown","scope":[{"value":"x"}]"#))).pulse?.alert)
    #expect(b.name == "ExampleHostDown")
    #expect(b.scope == nil)
  }

  @Test("Absent name and scope decode as nil")
  func absent() throws {
    let alert = try #require(try JSONDecoder().decode(PushPayload.self, from: Self.payload(alert: Self.alert(""))).pulse?.alert)
    #expect(alert.name == nil && alert.scope == nil)
  }

  @Test("A wrong-typed required member still fails the alert decode")
  func requiredStillStrict() {
    let bad = #"{"fingerprint":1,"status":"firing","severity":"critical"}"#
    #expect(throws: DecodingError.self) { try JSONDecoder().decode(PushPayload.self, from: Self.payload(alert: bad)) }
  }
}
