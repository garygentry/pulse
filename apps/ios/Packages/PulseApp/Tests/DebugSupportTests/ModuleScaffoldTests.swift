import Testing
import DebugSupport

@Suite struct ModuleScaffoldTests {
  @Test("Debug builds expose every launch flag")
  func debugFlagsPresent() {
    #expect(DebugSupport.isAvailable)
    #expect(DebugLaunchArguments.allFlags.count == 5)
  }
}
