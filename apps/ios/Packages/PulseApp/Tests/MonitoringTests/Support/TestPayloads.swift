import Foundation
import PulseKit
import PulseMock
import Testing

/// Contract response fixtures decoded for scripting a `StubReader`. Looked up by operation and scenario, never by
/// file name.
enum TestPayloads {
  /// The raw fixture bytes, for tests that edit a body before decoding it.
  static func data(_ operation: ContractOperation, _ scenario: String = "typical") throws -> Data {
    let catalog = try FixtureCatalog.locate()
    return try catalog.data(for: catalog.entry(operation: operation.rawValue, kind: .response, scenario: scenario))
  }

  static func payload<T: Decodable>(_ operation: ContractOperation, _ scenario: String = "typical",
                                    as type: T.Type) throws -> T {
    let catalog = try FixtureCatalog.locate()
    let entry = try catalog.entry(operation: operation.rawValue, kind: .response, scenario: scenario)
    return try JSONDecoder().decode(type, from: catalog.data(for: entry))
  }

  static func timeline(_ scenario: String = "typical") throws -> TimelinePayload {
    try payload(.timeline, scenario, as: TimelinePayload.self)
  }
}

extension TestPayloads {
  static func overview(_ scenario: String = "typical") throws -> OverviewSnapshotV2 {
    try payload(.overview, scenario, as: OverviewSnapshotV2.self)
  }

  static func alerts(_ scenario: String = "typical") throws -> AlertsPayload {
    try payload(.alerts, scenario, as: AlertsPayload.self)
  }

  static func estate(_ scenario: String = "typical") throws -> EstatePayload {
    try payload(.estate, scenario, as: EstatePayload.self)
  }

  /// The `operation` fixture with its JSON object edited by `edit`, decoded as `T`.
  static func edited<T: Decodable>(_ operation: ContractOperation, _ scenario: String = "typical", as type: T.Type,
                                   _ edit: (inout [String: Any]) throws -> Void) throws -> T {
    var object = try #require(try JSONSerialization.jsonObject(with: data(operation, scenario)) as? [String: Any])
    try edit(&object)
    return try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: object))
  }
}
