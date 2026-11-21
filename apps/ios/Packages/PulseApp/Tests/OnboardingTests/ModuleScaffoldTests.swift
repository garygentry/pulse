import Testing
import Onboarding

@Suite struct ModuleScaffoldTests {
  @Test("Onboarding links into its test target")
  func onboardingLinks() {
    #expect(String(describing: OnboardingRoot.self) == "OnboardingRoot")
  }
}
