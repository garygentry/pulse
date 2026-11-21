import Testing
import DebugSupport
import Onboarding

@Suite struct ModuleScaffoldTests {
  @Test("Release builds have no debug mechanism")
  func debugSupportUnavailable() {
    #expect(DebugSupport.isAvailable == false)
  }
}
