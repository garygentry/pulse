import Foundation
import Testing
@testable import GlanceCore

@Suite struct GlanceServerKeyTests {
  static let upper = "6F1C2B4A-0D3E-4F5A-8B9C-112233445566"

  @Test func descriptionIsTheUppercaseUUID() throws {
    let raw = try #require(UUID(uuidString: Self.upper.lowercased()))
    let key = GlanceServerKey(raw)
    #expect(key.description == Self.upper)
    #expect("\(key)" == Self.upper)
  }

  @Test(arguments: [upper, upper.lowercased()])
  func validatingAcceptsEitherCase(_ string: String) throws {
    let key = try #require(GlanceServerKey(validating: string))
    #expect(key.description == Self.upper)
  }

  @Test(arguments: ["", "not-a-uuid", "6F1C2B4A-0D3E-4F5A-8B9C-11223344556", "6F1C2B4A0D3E4F5A8B9C112233445566",
                    " \(upper)", "\(upper).json", "../\(upper)"])
  func validatingRejectsNonUUIDs(_ string: String) {
    #expect(GlanceServerKey(validating: string) == nil)
  }

  @Test func codesAsASingleUppercaseString() throws {
    let key = try #require(GlanceServerKey(validating: Self.upper.lowercased()))
    let data = try JSONEncoder().encode(key)
    #expect(String(decoding: data, as: UTF8.self) == "\"\(Self.upper)\"")
    #expect(try JSONDecoder().decode(GlanceServerKey.self, from: data) == key)
    let lower = Data("\"\(Self.upper.lowercased())\"".utf8)
    #expect(try JSONDecoder().decode(GlanceServerKey.self, from: lower) == key)
  }

  @Test(arguments: ["\"not-a-uuid\"", "\"\"", "42", "null", "{}"])
  func decodingANonUUIDThrows(_ json: String) {
    #expect(throws: DecodingError.self) {
      try JSONDecoder().decode(GlanceServerKey.self, from: Data(json.utf8))
    }
  }

  @Test func decodingANonUUIDStringIsDataCorrupted() {
    do {
      _ = try JSONDecoder().decode(GlanceServerKey.self, from: Data("\"not-a-uuid\"".utf8))
      Issue.record("decoded a non-UUID")
    } catch DecodingError.dataCorrupted {
    } catch {
      Issue.record("unexpected error \(error)")
    }
  }
}
