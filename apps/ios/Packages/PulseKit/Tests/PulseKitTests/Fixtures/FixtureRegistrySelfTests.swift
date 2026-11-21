import Foundation
import Testing
@testable import PulseKit
import PulseMock

@Suite("Fixture registry self-tests")
struct FixtureRegistrySelfTests {
  static func entry(_ json: String) throws -> FixtureEntry { try JSONDecoder().decode(FixtureEntry.self, from: Data(json.utf8)) }

  @Test("An unmodelled operation fails rather than passing silently")
  func unmodelledFails() throws {
    let e = try Self.entry(#"{"path":"fixtures/x/y.json","group":"x","operation":"GET /api/brand-new","scenario":"typical","kind":"response","status":200,"expect":"accept","webValidator":null}"#)
    #expect(throws: FixtureCheckFailure.unmodelledOperation(operation: "GET /api/brand-new", kind: "response")) {
      try FixtureDecoderRegistry.check(e, in: try FixtureCatalog.locate())
    }
  }

  @Test("An unknown kind fails")
  func unknownKindFails() throws {
    let e = try Self.entry(#"{"path":"fixtures/x/y.json","group":"x","operation":"GET /api/overview","scenario":"typical","kind":"hologram","status":null,"expect":"accept","webValidator":null}"#)
    #expect(throws: FixtureCheckFailure.unknownKind("hologram")) { try FixtureDecoderRegistry.check(e, in: try FixtureCatalog.locate()) }
  }

  @Test("The deferral set is exactly the three push operations")
  func deferralSetIsExact() {
    #expect(FixtureDecoderRegistry.deferredOperations ==
            ["POST /api/push/pairings/redeem", "PUT /api/push/device", "push-payload"])
  }

  @Test("The stream oracle ignores an unterminated final block")
  func oracleUnterminated() {
    let o = TranscriptCheck.oracle(": a\n\nevent: tick\ndata: {}\n\nevent: tick\ndata: {}")
    #expect(o.ticks.count == 1 && o.comments == 1)
  }

  @Test("A request or payload entry outside the deferral set fails as unmodelled", arguments: ["request", "payload"])
  func unmodelledKindsFail(_ kind: String) throws {
    let e = try Self.entry(#"{"path":"fixtures/x/y.json","group":"x","operation":"GET /api/overview","scenario":"typical","kind":"\#(kind)","status":null,"expect":"accept","webValidator":null}"#)
    #expect(throws: FixtureCheckFailure.unmodelledOperation(operation: "GET /api/overview", kind: kind)) {
      try FixtureDecoderRegistry.check(e, in: try FixtureCatalog.locate())
    }
  }

  @Test("Every kind of a push operation is deferred before its file is read")
  func pushOperationsDeferAllKinds() throws {
    for op in FixtureDecoderRegistry.deferredOperations {
      for kind in FixtureKind.allCases {
        let e = try Self.entry(#"{"path":"fixtures/missing/none.json","group":"x","operation":"\#(op)","scenario":"typical","kind":"\#(kind.rawValue)","status":null,"expect":"accept","webValidator":null}"#)
        #expect(try FixtureDecoderRegistry.check(e, in: try FixtureCatalog.locate()) == .deferred)
      }
    }
  }

  @Test("An unknown-enum scenario for an unmapped group fails")
  func unmappedEnumGroupFails() throws {
    let e = try Self.entry(#"{"path":"fixtures/overview/typical.json","group":"overview","operation":"GET /api/overview","scenario":"unknown-enum-brand-new","kind":"response","status":200,"expect":"accept","webValidator":null}"#)
    #expect(throws: FixtureCheckFailure.unknownEnumGroupUnmapped(entry: e.description, group: "brand-new")) {
      try FixtureDecoderRegistry.check(e, in: try FixtureCatalog.locate())
    }
  }

  @Test("An unknown-enum scenario whose fixture holds only known values fails")
  func unobservedUnknownFails() throws {
    let e = try Self.entry(#"{"path":"fixtures/overview/typical.json","group":"overview","operation":"GET /api/overview","scenario":"unknown-enum-target-status","kind":"response","status":200,"expect":"accept","webValidator":null}"#)
    #expect(throws: FixtureCheckFailure.unknownEnumNotObserved(entry: e.description, group: "target-status")) {
      try FixtureDecoderRegistry.check(e, in: try FixtureCatalog.locate())
    }
  }

  @Test("A reject entry that decodes fails")
  func rejectThatDecodesFails() throws {
    let e = try Self.entry(#"{"path":"fixtures/overview/typical.json","group":"overview","operation":"GET /api/overview","scenario":"typical","kind":"response","status":200,"expect":"reject","webValidator":null}"#)
    #expect(throws: FixtureCheckFailure.acceptedButShouldReject(entry: e.description)) {
      try FixtureDecoderRegistry.check(e, in: try FixtureCatalog.locate())
    }
  }
}
