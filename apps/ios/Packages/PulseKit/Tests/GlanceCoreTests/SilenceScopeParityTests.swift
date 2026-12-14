import Foundation
import PulseKit
import PulseMock
import Testing
@testable import GlanceCore

@Suite struct SilenceScopeParityTests {
  struct Case: Decodable {
    let name: String
    let labels: [String: String]
    let expected: [SilenceMatcherInput]?
  }

  struct Fixture: Decodable {
    let cases: [Case]
  }

  static func loadCases() throws -> [Case] {
    let catalog = try FixtureCatalog.locate()
    let entry = try catalog.entry(operation: "default-silence-scope", kind: .parity, scenario: "default-scope")
    return try JSONDecoder().decode(Fixture.self, from: catalog.data(for: entry)).cases
  }

  @Test func everyFixtureCaseMatches() throws {
    let cases = try Self.loadCases()
    #expect(!cases.isEmpty)
    for testCase in cases {
      #expect(SilenceScope.default(labels: testCase.labels) == testCase.expected, "case \(testCase.name)")
    }
  }

  @Test func fixtureCoversTheRules() throws {
    let names = Set(try Self.loadCases().map(\.name))
    for required in ["host-only", "host-and-service", "empty-host-falls-back", "all-labels-ordering",
                     "no-alertname", "empty-alertname", "cap-at-24"] {
      #expect(names.contains(required), "missing \(required)")
    }
  }

  @Test func capsAtMatchersMax() {
    var labels = ["alertname": "ExampleAlert"]
    for index in 0..<40 { labels["label_\(index)"] = "value" }
    #expect(SilenceScope.default(labels: labels)?.count == MutationLimits.matchersMax)
  }
}
