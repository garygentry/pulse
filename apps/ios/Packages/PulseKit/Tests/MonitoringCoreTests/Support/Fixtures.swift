import Foundation
import PulseKit
import PulseMock

/// Resolves parity inputs through PulseMock's `FixtureCatalog`, the same catalog the fixture tests use.
enum ParityInputs {
  /// Why an input cannot be resolved the way a test asked.
  enum InputError: Error, CustomStringConvertible {
    case wrongShape(String)
    case missingPart(String)
    var description: String {
      switch self {
      case .wrongShape(let message), .missingPart(let message): message
      }
    }
  }

  /// Located with `FixtureCatalog.locate()` (`PULSE_CONTRACT_DIR`, else the repository's `contract/`).
  static func catalog() throws -> FixtureCatalog { try FixtureCatalog.locate() }

  /// Decodes a single-payload input as `T` with the plain wire decoder. `.fixture` reads `catalog.data(at:)`;
  /// `.inline` re-encodes `value`. Throws for `.none`/`.fixtures`, a missing fixture and a decode failure.
  static func payload<T: Decodable>(_ input: ParityInput, as type: T.Type) throws -> T {
    switch input {
    case .fixture(let ref): return try decode(ref, as: type)
    case .inline(_, let value): return try value.decode(type)
    case .none: throw InputError.wrongShape("input kind none has no payload")
    case .fixtures: throw InputError.wrongShape("input kind fixtures needs part(_:_:as:)")
    }
  }

  /// One part of a `.fixtures` input; `nil` when the part is JSON `null` (an absent payload).
  static func part<T: Decodable>(_ input: ParityInput, _ name: String, as type: T.Type) throws -> T? {
    guard case .fixtures(let parts) = input else { throw InputError.wrongShape("input is not kind fixtures") }
    guard let entry = parts[name] else { throw InputError.missingPart("no part named \(name)") }
    guard let ref = entry else { return nil }
    return try decode(ref, as: type)
  }

  /// Replaces `field` of `expected` (an object) with the app value of every difference for `area`/`code`.
  static func applyingDifferences(_ expected: ParityJSON, area: String, code: String) -> ParityJSON {
    guard case .success(let file) = ParityCorpus.loaded, case .object(var members) = expected else { return expected }
    for difference in file.differences where difference.area == area && difference.code == code {
      members[difference.field] = difference.app
    }
    return .object(members)
  }

  private static func decode<T: Decodable>(_ ref: ParityFixtureRef, as type: T.Type) throws -> T {
    try JSONDecoder().decode(type, from: catalog().data(at: ref.path))
  }
}
