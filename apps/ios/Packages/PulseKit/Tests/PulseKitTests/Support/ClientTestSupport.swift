import Foundation
@testable import PulseKit

/// Small builders shared by the client-internals suites.
enum ClientTestSupport {
  static let base = URL(string: "https://pulse.example.com")!

  /// An `HTTPURLResponse` for `status` with the given header fields.
  static func response(_ status: Int, _ headers: [String: String] = [:],
                       url: URL = URL(string: "https://pulse.example.com/api/overview")!) -> HTTPURLResponse {
    HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
  }

  static let json = ["Content-Type": "application/json; charset=utf-8"]

  static func data(_ string: String) -> Data { Data(string.utf8) }

  /// A JSON object from a committed fixture, for mutation.
  static func object(_ relativePath: String) throws -> [String: Any] {
    let data = try ContractFixtures.data(relativePath)
    return try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
  }

  static func serialise(_ object: Any) throws -> Data {
    try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
  }
}
