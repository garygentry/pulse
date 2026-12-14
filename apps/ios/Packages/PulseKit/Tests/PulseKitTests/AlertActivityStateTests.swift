import Foundation
import Testing
@testable import PulseKit
import PulseMock

/// `AlertActivityState` as ActivityKit decodes it: from `aps["content-state"]` of the Live Activity fixtures.
@Suite("Alert activity state")
struct AlertActivityStateTests {
  static func entries() throws -> [FixtureEntry] { try FixtureCatalog.entries().filter { $0.group == "push-live-activity" } }

  static func state(_ entry: FixtureEntry) throws -> AlertActivityState {
    let data = try FixtureCatalog.locate().data(for: entry)
    let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    let aps = try #require(object["aps"] as? [String: Any])
    let content = try #require(aps["content-state"])
    return try JSONDecoder().decode(AlertActivityState.self, from: JSONSerialization.data(withJSONObject: content))
  }

  @Test("Every Live Activity fixture's content-state decodes", .tags(.fixtures), arguments: try entries())
  func decodes(_ entry: FixtureEntry) throws {
    let state = try Self.state(entry)
    #expect(!state.name.isEmpty)
    #expect(state.startsAt.date != nil)
  }

  @Test("update-acknowledged carries the ack; update-silenced carries silencedUntil", .tags(.fixtures))
  func scenarioFields() throws {
    let all = try Self.entries()
    let ack = try Self.state(try #require(all.first { $0.scenario == "update-acknowledged" }))
    #expect(ack.status == .known(.acknowledged))
    #expect(ack.ackBy != nil && ack.ackAt != nil)
    let silenced = try Self.state(try #require(all.first { $0.scenario == "update-silenced" }))
    #expect(silenced.status == .known(.silenced))
    #expect(silenced.silencedUntil != nil)
    let resolved = try Self.state(try #require(all.first { $0.scenario == "end-resolved" }))
    #expect(resolved.status == .known(.resolved))
    #expect(resolved.resolvedAt != nil)
  }

  @Test("An unknown status decodes as unknown and resolves to firing", .tags(.fixtures))
  func unknownStatus() throws {
    let entry = try #require(try Self.entries().first { $0.scenario == "unknown-enum-alert-activity-status" })
    let state = try Self.state(entry)
    #expect(state.status.known == nil)
    #expect(state.status.resolved == .firing)
  }

  static let sample = AlertActivityState(
    status: .known(.firing), name: "ExampleHostDown", severity: "critical",
    target: TargetRef(id: "host-001.example.net", kind: .known(.host)), startsAt: "2025-12-31T23:50:00.000Z",
    ackBy: nil, ackAt: nil, silencedUntil: nil, resolvedAt: nil)

  @Test("Equal states hash equal; a changed field changes equality")
  func hashable() {
    let copy = Self.sample
    #expect(copy == Self.sample)
    #expect(copy.hashValue == Self.sample.hashValue)
    #expect(Set([copy, Self.sample]).count == 1)
    var acked = Self.sample
    acked.status = .known(.acknowledged)
    acked.ackBy = "Example Operator"
    #expect(acked != Self.sample)
  }

  @Test("The state round-trips through Codable, and null members decode as nil")
  func roundTrip() throws {
    #expect(try JSONDecoder().decode(AlertActivityState.self, from: JSONEncoder().encode(Self.sample)) == Self.sample)
    let json = #"{"status":"firing","name":"ExampleHostDown","severity":"critical","target":null,"startsAt":"2025-12-31T23:50:00.000Z","ackBy":null,"ackAt":null,"silencedUntil":null,"resolvedAt":null}"#
    let state = try JSONDecoder().decode(AlertActivityState.self, from: Data(json.utf8))
    #expect(state.target == nil)
  }

  @Test("LiveActivityLimits carries the contract bounds")
  func limits() {
    #expect(LiveActivityLimits.payloadBytes == 4096)
    #expect(LiveActivityLimits.maxFollowsPerDevice == 3)
    #expect(LiveActivityLimits.maxLifetime == .seconds(28_800))
    #expect(LiveActivityLimits.tokenMinChars == 64 && LiveActivityLimits.tokenMaxChars == 200)
  }
}
