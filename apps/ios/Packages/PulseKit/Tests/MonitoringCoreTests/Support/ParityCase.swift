import Foundation
import PulseKit
import PulseMock
import Testing

/// A JSON value from a parity file. `number` keeps `Double`; integers in the files are below 2^53.
enum ParityJSON: Codable, Sendable, Equatable {
  case null, bool(Bool), number(Double), string(String), array([ParityJSON]), object([String: ParityJSON])

  init(from decoder: any Decoder) throws {
    let container = try decoder.singleValueContainer()
    if container.decodeNil() { self = .null }
    else if let value = try? container.decode(Bool.self) { self = .bool(value) }
    else if let value = try? container.decode(Double.self) { self = .number(value) }
    else if let value = try? container.decode(String.self) { self = .string(value) }
    else if let value = try? container.decode([ParityJSON].self) { self = .array(value) }
    else if let value = try? container.decode([String: ParityJSON].self) { self = .object(value) }
    else {
      throw DecodingError.dataCorruptedError(in: container, debugDescription: "not a JSON value")
    }
  }

  func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    switch self {
    case .null: try container.encodeNil()
    case .bool(let value): try container.encode(value)
    case .number(let value): try container.encode(value)
    case .string(let value): try container.encode(value)
    case .array(let value): try container.encode(value)
    case .object(let value): try container.encode(value)
    }
  }

  /// Re-encodes and decodes as `T`. Throws `DecodingError` naming the mismatch.
  func decode<T: Decodable>(_: T.Type) throws -> T {
    try JSONDecoder().decode(T.self, from: JSONEncoder().encode(self))
  }

  /// The member `key` of an object, else `nil`.
  subscript(key: String) -> ParityJSON? {
    if case .object(let members) = self { members[key] } else { nil }
  }
}

/// A parity file (core or copy; same schema).
struct ParityFile: Decodable, Sendable {
  struct ContractVersion: Decodable, Sendable, Equatable { let major: Int; let minor: Int }
  struct Difference: Decodable, Sendable, Equatable {
    let area: String; let code: String; let field: String; let app: ParityJSON; let reason: String
  }
  let formatVersion: Int
  let contract: ContractVersion
  let differences: [Difference]
  let cases: [String: [ParityCase]]
}

/// One fixture reference (a `contract/index.json` entry).
struct ParityFixtureRef: Decodable, Sendable, Hashable { let operation: String; let scenario: String; let path: String }

/// Where a case's payloads come from.
enum ParityInput: Decodable, Sendable, Equatable {
  case none
  case fixture(ParityFixtureRef)
  case fixtures([String: ParityFixtureRef?])
  case inline(operation: String?, value: ParityJSON)

  private enum CodingKeys: String, CodingKey { case kind, parts, operation, value }

  /// Decodes on `kind`; an unknown `kind` throws `DecodingError.dataCorrupted` ("unknown input kind <k>").
  init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let kind = try container.decode(String.self, forKey: .kind)
    switch kind {
    case "none": self = .none
    case "fixture": self = .fixture(try ParityFixtureRef(from: decoder))
    case "fixtures": self = .fixtures(try container.decode([String: ParityFixtureRef?].self, forKey: .parts))
    case "inline":
      self = .inline(operation: try container.decodeIfPresent(String.self, forKey: .operation),
                     value: try container.decode(ParityJSON.self, forKey: .value))
    default:
      throw DecodingError.dataCorrupted(.init(codingPath: container.codingPath + [CodingKeys.kind],
                                              debugDescription: "unknown input kind \(kind)"))
    }
  }
}

/// One case. `testDescription` is the area and id, so failures name the case.
struct ParityCase: Decodable, Sendable, CustomTestStringConvertible {
  let id: String
  let input: ParityInput
  let args: ParityJSON
  let expected: ParityJSON
  /// Filled by `ParityCorpus` after decoding.
  var area: String = ""
  var testDescription: String { "\(area)/\(id)" }

  private enum CodingKeys: String, CodingKey { case id, input, args, expected }
}

/// Loads `web-monitoring-parity.json` once. `nonisolated` statics so `@Test(arguments:)` can read them.
enum ParityCorpus {
  /// The resource name in the test bundle.
  static let resourceName = "web-monitoring-parity"

  /// The decoded file, or the load error. Never traps.
  nonisolated static let loaded: Result<ParityFile, any Error> = Result {
    guard let url = Bundle.module.url(forResource: resourceName, withExtension: "json") else {
      throw ParityLoadError.missingResource("\(resourceName).json missing from MonitoringCoreTests bundle")
    }
    return try JSONDecoder().decode(ParityFile.self, from: Data(contentsOf: url))
  }

  /// The cases of `area`, with `area` set; `[]` when the file failed to load. `formatAndAreas` then fails with the
  /// load error, so a missing file is never a silent pass.
  nonisolated static func cases(_ area: String) -> [ParityCase] {
    guard case .success(let file) = loaded else { return [] }
    return (file.cases[area] ?? []).map { item in
      var named = item
      named.area = area
      return named
    }
  }

  /// Every core parity area the generator writes.
  nonisolated static let knownAreas: Set<String> = [
    "routingTaxonomy", "firingRows", "facets", "related", "alertLanes", "silences", "alertRows",
    "alertRoutes", "safeLinks", "overviewModel", "overviewEffectiveStatus", "estateSearch", "inventory",
    "coverage", "estateEffectiveStatus", "findings", "laneTree", "problemHosts", "severityRows", "swimHref",
    "timelineRoutes", "clock", "collator", "historyErrors", "chartValue", "indirections", "wire",
  ]

  /// Areas whose `@Test` in `WebParityTests` is not written yet. Remove a name when its @Test lands.
  nonisolated static let pendingAreas: Set<String> = [
    "routingTaxonomy", "firingRows", "facets", "related", "alertLanes", "silences", "alertRows",
    "alertRoutes", "safeLinks", "overviewModel", "estateSearch", "inventory",
    "coverage", "findings", "laneTree", "problemHosts", "severityRows", "swimHref",
    "timelineRoutes", "historyErrors", "chartValue", "indirections",
  ]
}

/// Why the parity file could not be loaded.
enum ParityLoadError: Error, CustomStringConvertible {
  case missingResource(String)
  var description: String {
    switch self { case .missingResource(let message): message }
  }
}
