import Foundation
import PulseMock

/// Short-hand reads of the committed `contract/` directory for model decode tests, over `FixtureCatalog`.
enum ContractFixtures {
  static func entries() throws -> [FixtureEntry] { try FixtureCatalog.locate().entries() }

  static func data(_ relativePath: String) throws -> Data { try FixtureCatalog.locate().data(at: relativePath) }

  static func decode<T: Decodable>(_ type: T.Type, _ relativePath: String) throws -> T {
    try JSONDecoder().decode(type, from: data(relativePath))
  }
}
