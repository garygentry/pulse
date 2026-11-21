import Testing
import PulseKit

@Suite struct ModuleScaffoldTests {
  @Test("PulseKit links into its test target")
  func pulseKitLinks() {
    #expect(String(describing: Timing.self) == "Timing")
  }
}
