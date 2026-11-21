import Foundation
import Testing
@testable import PulseKit
import PulseTestSupport

@Suite("No push models in this feature", .tags(.sourceScan))
struct NoPushModelsTests {
  @Test("PulseKit declares no push model types or routes")
  func noPushTypesOrRoutes() throws {
    let files = try SourceTree.swiftFiles(under: "Packages/PulseKit/Sources/PulseKit")
    #expect(!files.isEmpty)
    for file in files {
      for (i, line) in file.text.split(separator: "\n", omittingEmptySubsequences: false).enumerated()
      where line.contains(/\b(PairingRedeem|DeviceRegistration|PushPayload|PushDevice)\w*/) || line.contains("/api/push") {
        Issue.record("\(file.path):\(i + 1): push model or route; push belongs to the later notifications feature")
      }
    }
    let pushDir = try SourceTree.root().appending(path: "Packages/PulseKit/Sources/PulseKit/Push").path
    #expect(!FileManager.default.fileExists(atPath: pushDir))
    #expect(!ContractOperation.allCases.contains { $0.rawValue.contains("push") })
  }
}
