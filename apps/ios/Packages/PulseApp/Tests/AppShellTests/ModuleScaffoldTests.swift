import Testing
import AppShell

@Suite struct ModuleScaffoldTests {
  @Test("AppShell links into its test target")
  func appShellLinks() {
    #expect(String(describing: RootView.self) == "RootView")
  }
}
