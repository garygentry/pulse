import Foundation
import Testing
@testable import PulseKit

@Suite("Decoding diagnostics carry paths, never values", .tags(.fixtures))
struct DecodingDiagnosticsTests {
  typealias S = ClientTestSupport

  static func diagnostics<T: Decodable>(_ type: T.Type, _ body: Data, _ op: ContractOperation) -> DecodingDiagnostics? {
    do throws(PulseError) {
      _ = try Classifier.decode(type, from: body, operation: op, decoder: JSONDecoder())
      return nil
    } catch {
      if case .decoding(let d) = error { return d }
      return nil
    }
  }

  @Test("A type mismatch deep in an overview names the indexed path")
  func deepPath() throws {
    var root = try S.object("fixtures/overview/typical.json")
    var hosts = try #require(root["hosts"] as? [[String: Any]])
    var services = try #require(hosts[0]["services"] as? [[String: Any]])
    services[0]["status"] = 5
    hosts[0]["services"] = services
    root["hosts"] = hosts
    let d = try #require(Self.diagnostics(OverviewSnapshotV2.self, try S.serialise(root), .overview))
    #expect(d.codingPath == "hosts[0].services[0].status")
    #expect(d.kind == "typeMismatch(String)")
    #expect(d.description == "GET /api/overview: typeMismatch(String) at hosts[0].services[0].status")
  }

  @Test("A failure under a map-valued property renders the key as a placeholder")
  func mapKeyHidden() throws {
    var root = try S.object("fixtures/alerts/typical.json")
    var alerts = try #require(root["alerts"] as? [[String: Any]])
    var labels = try #require(alerts[0]["labels"] as? [String: Any])
    labels["secret-label-name"] = 7
    alerts[0]["labels"] = labels
    root["alerts"] = alerts
    let d = try #require(Self.diagnostics(AlertsPayload.self, try S.serialise(root), .alerts))
    #expect(d.codingPath == "alerts[0].labels.{key}")
    #expect(!d.description.contains("secret-label-name"))
  }

  @Test("No input value reaches the description")
  func noValues() throws {
    let body = #"{"authMode":"none","capabilities":{"ack":"https://pulse.example.com","proposeEstateEdit":false,"silence":false},"contract":null,"identity":null}"#
    let d = try #require(Self.diagnostics(SessionPayload.self, S.data(body), .session))
    #expect(d.codingPath == "capabilities.ack")
    #expect(!d.description.contains("pulse.example.com"))
    let invalid = try #require(Self.diagnostics(SessionPayload.self, S.data("{\"authMode\": pulse.example.com"), .session))
    #expect(invalid == DecodingDiagnostics(operation: .session, codingPath: "", kind: "dataCorrupted"))
    #expect(!invalid.description.contains("pulse.example.com"))
    #expect(invalid.description == "GET /api/session: dataCorrupted at <root>")
  }

  @Test("A missing key appends the key to the path")
  func missingKey() throws {
    let d = try #require(Self.diagnostics(SessionPayload.self, S.data(#"{"authMode":"none"}"#), .session))
    #expect(d.codingPath == "capabilities")
    #expect(d.kind == "keyNotFound")
  }

  @Test("valueNotFound carries the expected type name and the path")
  func valueNotFound() {
    typealias K = Classifier.AnyCodingKey
    let error = DecodingError.valueNotFound(Bool.self, .init(codingPath: [K("capabilities"), K("ack")],
                                                             debugDescription: "pulse.example.com"))
    let d = Classifier.diagnostics(for: error, operation: .session)
    #expect(d.kind == "valueNotFound(Bool)")
    #expect(d.codingPath == "capabilities.ack")
    #expect(!d.description.contains("pulse.example.com"))
  }

  @Test("Diagnostics from a non-decoding error are dataCorrupted at the root")
  func nonDecodingError() {
    struct Other: Error {}
    #expect(DecodingDiagnostics(operation: .events, error: Other())
            == DecodingDiagnostics(operation: .events, codingPath: "", kind: "dataCorrupted"))
    let mismatch = DecodingError.typeMismatch(Int.self, .init(codingPath: [], debugDescription: "x"))
    #expect(DecodingDiagnostics(operation: .events, error: mismatch).kind == "typeMismatch(Int)")
  }

  @Test("Path rendering hides every key directly under a map-valued property")
  func renderPath() {
    typealias K = Classifier.AnyCodingKey
    struct I: CodingKey {
      var intValue: Int?; var stringValue: String
      init(_ i: Int) { intValue = i; stringValue = "Index \(i)" }
      init?(intValue: Int) { self.init(intValue) }
      init?(stringValue: String) { nil }
    }
    #expect(Classifier.renderPath([K("details"), K("host.example.com"), K("x")]) == "details.{key}.x")
    #expect(Classifier.renderPath([K("a"), I(2), K("identities"), K("engine")]) == "a[2].identities.{key}")
    #expect(Classifier.renderPath([]) == "")
  }
}
