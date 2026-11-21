import Foundation
import Testing
import PulseKit

/// One `ContractFallback` conformance, type-erased so a parameterised test can name it.
struct FallbackCase: CustomStringConvertible, Sendable {
  let description: String
  let unknownResolvesToFallback: @Sendable () throws -> Bool
  let knownSurvives: @Sendable () throws -> Bool

  init<F: ContractFallback>(_ type: F.Type) {
    description = String(describing: type)
    unknownResolvesToFallback = {
      let json = Data(#""x-unknown-future-value""#.utf8)
      let decoded = try JSONDecoder().decode(OpenEnum<F>.self, from: json)
      return decoded == .unknown("x-unknown-future-value") && decoded.resolved == F.contractFallback
    }
    knownSurvives = {
      F.allCases.allSatisfy { value in
        let open = OpenEnum<F>(rawValue: value.rawValue)
        return open == .known(value) && open.resolved == value
      }
    }
  }
}

@Suite struct OpenEnumTests {
  static let fallbackCases: [FallbackCase] = [
    FallbackCase(TargetStatus.self), FallbackCase(AvailabilityState.self), FallbackCase(AlertState.self),
    FallbackCase(RuleHealth.self), FallbackCase(SilenceState.self), FallbackCase(DeclaredScrapeHealth.self),
    FallbackCase(DeclaredScrapeState.self), FallbackCase(FindingSeverity.self), FallbackCase(HealthState.self),
    FallbackCase(Attribution.self), FallbackCase(IntervalState.self), FallbackCase(HistorySeverity.self),
  ]

  @Test("A known raw value decodes to the known case")
  func knownValueDecodes() throws {
    let decoded = try JSONDecoder().decode(OpenEnum<AvailabilityState>.self, from: Data(#""not-configured""#.utf8))
    #expect(decoded == .known(.notConfigured))
    #expect(decoded.known == .notConfigured)
    #expect(decoded.rawValue == "not-configured")
  }

  @Test("An unknown raw value decodes to the declared fallback", arguments: fallbackCases)
  func unknownValueResolvesToFallback(_ c: FallbackCase) throws {
    #expect(try c.unknownResolvesToFallback())
    #expect(try c.knownSurvives())
  }

  @Test("Declared fallbacks match the contract's treat-as values")
  func fallbackValues() {
    #expect(TargetStatus.contractFallback == .unknown)
    #expect(AvailabilityState.contractFallback == .unavailable)
    #expect(AlertState.contractFallback == .firing)
    #expect(RuleHealth.contractFallback == .unknown)
    #expect(SilenceState.contractFallback == .expired)
    #expect(DeclaredScrapeHealth.contractFallback == .unknown)
    #expect(DeclaredScrapeState.contractFallback == .unknown)
    #expect(FindingSeverity.contractFallback == .info)
    #expect(HealthState.contractFallback == .unknown)
    #expect(Attribution.contractFallback == .unmatched)
    #expect(IntervalState.contractFallback == .failed)
    #expect(HistorySeverity.contractFallback == .unknown)
  }

  @Test("An unknown value keeps its raw string and resolves to a caller-supplied fallback")
  func unknownKeepsRawValue() throws {
    let decoded = try JSONDecoder().decode(OpenEnum<TargetKind>.self, from: Data(#""estate""#.utf8))
    #expect(decoded == .unknown("estate"))
    #expect(decoded.known == nil)
    #expect(decoded.rawValue == "estate")
    #expect(decoded.resolved(fallback: .host) == .host)
  }

  @Test("Encoding writes the raw value back, known or unknown")
  func roundTripIsLossless() throws {
    let values: [OpenEnum<AlertState>] = [.known(.silenced), .unknown("snoozed")]
    let data = try JSONEncoder().encode(values)
    #expect(String(decoding: data, as: UTF8.self) == #"["silenced","snoozed"]"#)
    #expect(try JSONDecoder().decode([OpenEnum<AlertState>].self, from: data) == values)
  }

  @Test("A non-string JSON value is a decoding error")
  func nonStringThrows() {
    #expect(throws: DecodingError.self) {
      try JSONDecoder().decode(OpenEnum<AlertState>.self, from: Data("3".utf8))
    }
  }

  @Test("An unknown field inside a model does not fail decoding")
  func unknownInsideContainer() throws {
    struct Row: Decodable { let state: OpenEnum<SilenceState> }
    let rows = try JSONDecoder().decode([Row].self, from: Data(#"[{"state":"active"},{"state":"archived"}]"#.utf8))
    #expect(rows.map(\.state.resolved) == [.active, .expired])
  }

  @Test("Enum sets carry the contract's raw strings")
  func rawStrings() {
    #expect(AuthMode.proxyHeader.rawValue == "proxy-header")
    #expect(RangeID.allCases.map(\.rawValue) == ["1h", "6h", "24h", "7d"])
    #expect(FindingCode.allCases.count == 48)
    #expect(APIErrorCode.allCases.count == 28)
    #expect(QueryID.allCases.count == 14)
    #expect(SourceID.allCases.count == 11)
    #expect(APIErrorCode.allCases.filter { $0.rawValue.hasPrefix(bundleErrorCodePrefix) }.count == 6)
  }
}
