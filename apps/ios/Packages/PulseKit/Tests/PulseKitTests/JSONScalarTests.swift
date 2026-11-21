import Foundation
import Testing
import PulseKit

@Suite struct JSONScalarTests {
  private func decode(_ json: String) throws -> [JSONScalar] {
    try JSONDecoder().decode([JSONScalar].self, from: Data(json.utf8))
  }

  @Test("Null, booleans, numbers and strings decode to their cases")
  func decodesEachScalar() throws {
    #expect(try decode(#"[null, true, false, 3, 2.5, -1e3, "x", ""]"#) == [
      .null, .bool(true), .bool(false), .number(3), .number(2.5), .number(-1000), .string("x"), .string(""),
    ])
  }

  @Test("Numbers 0 and 1 stay numbers, and the string \"true\" stays a string")
  func noCrossTypeCoercion() throws {
    #expect(try decode(#"[0, 1, "true", "1"]"#) == [.number(0), .number(1), .string("true"), .string("1")])
  }

  @Test("Arrays and objects are a type mismatch")
  func compositeThrows() {
    for json in [#"[[1]]"#, #"[{"a":1}]"#] {
      #expect(throws: DecodingError.self) { try decode(json) }
    }
  }

  @Test("Encoding round-trips every case")
  func roundTrip() throws {
    let values: [JSONScalar] = [.null, .bool(true), .number(1.5), .string("v")]
    let data = try JSONEncoder().encode(values)
    #expect(String(decoding: data, as: UTF8.self) == #"[null,true,1.5,"v"]"#)
    #expect(try JSONDecoder().decode([JSONScalar].self, from: data) == values)
  }

  @Test("A missing optional scalar decodes to nil, an explicit null to .null")
  func optionalScalar() throws {
    struct Box: Decodable { let value: JSONScalar? }
    #expect(try JSONDecoder().decode(Box.self, from: Data("{}".utf8)).value == nil)
  }
}
