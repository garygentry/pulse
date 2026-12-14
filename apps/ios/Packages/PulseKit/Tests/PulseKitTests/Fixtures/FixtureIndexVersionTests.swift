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

  /// Operations with no fixture. `DELETE /api/push/device` answers 204 with no body and the contract ships no fixture
  /// for it; `PushClientTests` covers it. (Unfollow also answers 204, but it has an error fixture.)
  static let unfixturedOperations: Set<ContractOperation> = [.deviceRemove]

  @Test("Every modelled operation has at least one fixture")
  func everyModelledOperationIsExercised() throws {
    let operations = Set(try FixtureCatalog.entries().compactMap(\.contractOperation))
    #expect(Set(ContractOperation.allCases).subtracting(Self.unfixturedOperations) == operations)
    #expect(Self.unfixturedOperations.isDisjoint(with: operations),
            "a fixture now exists: remove it from unfixturedOperations")
  }

  @Test("The push operations are modelled with the index's operation keys")
  func pushOperationKeys() throws {
    #expect(ContractOperation.allCases.count == 22)
    let keys = Set(try FixtureCatalog.entries().map(\.operation))
    for op in [ContractOperation.pairingRedeem, .deviceRegister] { #expect(keys.contains(op.rawValue), "\(op)") }
    #expect(ContractOperation.deviceRemove.rawValue == "DELETE /api/push/device")
  }

  @Test("Under xcodebuild the plan sets PULSE_CONTRACT_DIR, and the catalog uses it")
  func planSetsContractDirectory() throws {
    let env = ProcessInfo.processInfo.environment
    guard env["XCTestConfigurationFilePath"] != nil else { return }   // swift test: walk-up is expected
    #expect(env[FixtureCatalog.environmentKey] != nil, "the .xctestplan lacks the PULSE_CONTRACT_DIR entry")
    #expect(try FixtureCatalog.locate().source == .environment)
  }
}
