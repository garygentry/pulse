import Foundation
import Testing
@testable import PulseKit
import PulseMock

/// The `ContractOperation` set, its per-operation body limits, and its agreement with `contract/index.json`.
@Suite("Contract operations")
struct ContractOperationTests {
  static let mutations: [ContractOperation] = [.acknowledge, .removeAcknowledgement, .createSilence, .expireSilence]
  static let added: [ContractOperation] = mutations + [.follow, .unfollow]

  @Test("There are 22 operations")
  func count() { #expect(ContractOperation.allCases.count == 22) }

  @Test("The six contract 1.2 operations have their wire keys, including the :fingerprint follow keys")
  func rawValues() {
    #expect(ContractOperation.acknowledge.rawValue == "POST /api/mutations/acks")
    #expect(ContractOperation.removeAcknowledgement.rawValue == "POST /api/mutations/acks/remove")
    #expect(ContractOperation.createSilence.rawValue == "POST /api/mutations/silences")
    #expect(ContractOperation.expireSilence.rawValue == "POST /api/mutations/silences/expire")
    #expect(ContractOperation.follow.rawValue == "PUT /api/push/device/follows/:fingerprint")
    #expect(ContractOperation.unfollow.rawValue == "DELETE /api/push/device/follows/:fingerprint")
  }

  @Test("Every raw value of a fixtured operation is an index operation key", .tags(.fixtures),
        arguments: ContractOperation.allCases.filter { !FixtureIndexVersionTests.unfixturedOperations.contains($0) })
  func rawValueIsIndexed(_ op: ContractOperation) throws {
    let keys = Set(try FixtureCatalog.entries().map(\.operation))
    #expect(keys.contains(op.rawValue), "\(op.rawValue) is not an operation in contract/index.json")
  }

  @Test("Every contract 1.2 operation has fixtures", .tags(.fixtures), arguments: added)
  func addedAreIndexed(_ op: ContractOperation) throws {
    #expect(try FixtureCatalog.entries().contains { $0.contractOperation == op })
  }

  @Test("The four mutations bound their body at MutationLimits.bodyBytes", arguments: mutations)
  func mutationLimit(_ op: ContractOperation) {
    #expect(op.isMutation)
    #expect(op.requestBodyLimit == MutationLimits.bodyBytes)
    #expect(op.requestBodyLimit == 16_384)
  }

  @Test("Every other operation bounds its body at PushLimits.requestBodyBytes",
        arguments: ContractOperation.allCases.filter { !mutations.contains($0) })
  func otherLimit(_ op: ContractOperation) {
    #expect(!op.isMutation)
    #expect(op.requestBodyLimit == PushLimits.requestBodyBytes)
    #expect(op.requestBodyLimit == 4096)
  }
}
