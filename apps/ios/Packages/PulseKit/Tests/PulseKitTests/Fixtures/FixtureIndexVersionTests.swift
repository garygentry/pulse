import Foundation
import Testing
@testable import PulseKit
import PulseMock

@Suite("Fixture index version", .tags(.fixtures))
struct FixtureIndexVersionTests {
  @Test("formatVersion is 1 and the contract major matches the client requirement")
  func versions() throws {
    let index = try FixtureCatalog.locate().index()
    #expect(index.formatVersion == 1)
    #expect(index.contract.major == ContractRequirement.current.major)
  }

  @Test("Every deferred operation still appears in the index")
  func deferralsAreLive() throws {
    let operations = Set(try FixtureCatalog.entries().map(\.operation))
    #expect(FixtureDecoderRegistry.deferredOperations.isSubset(of: operations))
  }

  @Test("Every modelled operation has at least one fixture")
  func everyModelledOperationIsExercised() throws {
    let operations = Set(try FixtureCatalog.entries().compactMap(\.contractOperation))
    #expect(Set(ContractOperation.allCases) == operations)
  }

  @Test("Under xcodebuild the plan sets PULSE_CONTRACT_DIR, and the catalog uses it")
  func planSetsContractDirectory() throws {
    let env = ProcessInfo.processInfo.environment
    guard env["XCTestConfigurationFilePath"] != nil else { return }   // swift test: walk-up is expected
    #expect(env[FixtureCatalog.environmentKey] != nil, "the .xctestplan lacks the PULSE_CONTRACT_DIR entry")
    #expect(try FixtureCatalog.locate().source == .environment)
  }
}
