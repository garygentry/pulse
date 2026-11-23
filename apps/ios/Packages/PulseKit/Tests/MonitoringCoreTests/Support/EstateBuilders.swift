import Foundation
import PulseKit
import PulseMock
import Testing

/// Estate fixtures and edited estate bodies for the Estate unit suites.
enum EstateBuilders {
  /// The estate response fixture for `scenario`, decoded.
  static func fixture(_ scenario: String) throws -> EstatePayload {
    try JSONDecoder().decode(EstatePayload.self, from: fixtureData(scenario))
  }

  /// The estate response fixture for `scenario`, edited as a JSON object, then decoded.
  static func edited(_ scenario: String = "typical", _ edit: (inout [String: Any]) -> Void) throws -> EstatePayload {
    var object = try #require(JSONSerialization.jsonObject(with: fixtureData(scenario)) as? [String: Any])
    edit(&object)
    let data = try JSONSerialization.data(withJSONObject: object)
    return try JSONDecoder().decode(EstatePayload.self, from: data)
  }

  /// Applies `edit` to the `index`th element of the array at `estate.<collection>`.
  static func editEstate(_ object: inout [String: Any], _ collection: String, at index: Int,
                         _ edit: (inout [String: Any]) -> Void) {
    guard var estate = object["estate"] as? [String: Any], var items = estate[collection] as? [[String: Any]],
          items.indices.contains(index) else { return }
    edit(&items[index])
    estate[collection] = items
    object["estate"] = estate
  }

  /// Replaces the coverage section (`value == nil` writes JSON null).
  static func setCoverage(_ object: inout [String: Any], state: String = "current",
                          covered: [(String, String)] = [], gaps: [(String, String)] = [],
                          suppressed: [(String, String)] = [], present: Bool = true) {
    func entries(_ list: [(String, String)]) -> [[String: Any]] {
      list.map { ["artifacts": [String](), "collectionClass": "managed-linux", "kind": $0.0, "name": $0.1,
                  "suppressed": NSNull()] }
    }
    let availability: [String: Any] = ["lastGoodAt": "2026-01-01T00:00:00.000Z", "message": NSNull(),
                                       "source": "rendered-estate", "state": state]
    let value: Any = present
      ? ["bundleId": "sha256:0", "formatVersion": 2, "covered": entries(covered), "gaps": entries(gaps),
         "suppressed": entries(suppressed)] as [String: Any]
      : NSNull()
    object["coverage"] = ["availability": availability, "value": value]
  }

  private static func fixtureData(_ scenario: String) throws -> Data {
    let catalog = try FixtureCatalog.locate()
    let entry = try catalog.entry(operation: ContractOperation.estate.rawValue, kind: .response, scenario: scenario)
    return try catalog.data(for: entry)
  }
}
