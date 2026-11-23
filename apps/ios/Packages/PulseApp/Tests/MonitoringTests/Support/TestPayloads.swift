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
