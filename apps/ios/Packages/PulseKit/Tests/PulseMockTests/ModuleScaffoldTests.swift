import Testing
import PulseMock
import PulseTestSupport

@Suite struct ModuleScaffoldTests {
  @Test("PulseMock links into its test target")
  func pulseMockLinks() throws {
    #expect(FixtureCatalog.environmentKey == "PULSE_CONTRACT_DIR")
    #expect(try SourceTree.root().lastPathComponent == "ios")
  }
}
