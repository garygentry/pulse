import Foundation
import Testing
@testable import PulseKit

@Suite("IdempotencyKey")
struct IdempotencyKeyTests {
  @Test("make() yields 32 characters matching the key grammar")
  func make() {
    let key = IdempotencyKey.make()
    #expect(key.rawValue.count == 32)
    #expect(MutationLimits.isIdempotencyKey(key.rawValue))
  }

  @Test("10 000 keys are distinct")
  func distinct() {
    var seen = Set<String>()
    for _ in 0..<10_000 { seen.insert(IdempotencyKey.make().rawValue) }
    #expect(seen.count == 10_000)
  }

  @Test("Seeded make(using:) is deterministic and base64url")
  func seeded() {
    var a = SeededRandomSource(seed: 42), b = SeededRandomSource(seed: 42), c = SeededRandomSource(seed: 43)
    let first = IdempotencyKey.make(using: &a)
    #expect(first == IdempotencyKey.make(using: &b))
    #expect(first != IdempotencyKey.make(using: &c))
    #expect(first != IdempotencyKey.make(using: &a))
    #expect(first.rawValue.count == 32)
    #expect(!first.rawValue.contains("+") && !first.rawValue.contains("/") && !first.rawValue.contains("="))
  }

  @Test("Every seeded key matches the grammar")
  func seededGrammar() {
    var generator = SeededRandomSource(seed: 7)
    for _ in 0..<1_000 {
      #expect(MutationLimits.isIdempotencyKey(IdempotencyKey.make(using: &generator).rawValue))
    }
  }

  @Test("init(validating:) accepts 8…128 base64url characters only")
  func validating() {
    #expect(IdempotencyKey(validating: String(repeating: "a", count: 8))?.rawValue == String(repeating: "a", count: 8))
    #expect(IdempotencyKey(validating: String(repeating: "a", count: 128)) != nil)
    #expect(IdempotencyKey(validating: String(repeating: "a", count: 7)) == nil)
    #expect(IdempotencyKey(validating: String(repeating: "a", count: 129)) == nil)
    #expect(IdempotencyKey(validating: "abcd+efgh") == nil)
    #expect(IdempotencyKey(validating: "abcd/efgh") == nil)
    #expect(IdempotencyKey(validating: "abcd_efg-") != nil)
  }

  @Test("description hides the value")
  func description() {
    let key = IdempotencyKey.make()
    #expect(key.description == "<idempotency-key>")
    #expect("\(key)" == "<idempotency-key>")
    #expect(!"\(key)".contains(key.rawValue))
  }

  @Test("Codable round-trips as a single string")
  func codable() throws {
    let key = IdempotencyKey.make()
    let data = try JSONEncoder().encode([key])
    #expect(String(decoding: data, as: UTF8.self) == "[\"\(key.rawValue)\"]")
    #expect(try JSONDecoder().decode([IdempotencyKey].self, from: data) == [key])
  }

  @Test("Decoding a bad string throws dataCorrupted")
  func badDecode() {
    let data = Data("[\"short\"]".utf8)
    do {
      _ = try JSONDecoder().decode([IdempotencyKey].self, from: data)
      Issue.record("decoded a bad key")
    } catch DecodingError.dataCorrupted {
    } catch {
      Issue.record("unexpected error \(error)")
    }
  }
}
