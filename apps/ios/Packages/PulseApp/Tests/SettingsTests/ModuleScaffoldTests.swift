import Testing
import Settings

@Suite struct ModuleScaffoldTests {
  @Test("Settings links into its test target")
  func settingsLinks() {
    #expect(String(describing: SettingsRoot.self) == "SettingsRoot")
  }
}
