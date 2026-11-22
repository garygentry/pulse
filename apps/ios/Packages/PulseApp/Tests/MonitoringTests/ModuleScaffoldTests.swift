import Foundation
import Testing

@Suite("Monitoring test bundle")
struct ModuleScaffoldTests {
  @Test("The web copy parity file is bundled with the tests")
  func copyResourceIsBundled() {
    let url = Bundle.module.url(forResource: "web-monitoring-copy", withExtension: "json")
    #expect(url != nil, "web-monitoring-copy.json missing from MonitoringTests bundle")
  }
}
