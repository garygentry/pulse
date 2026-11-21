import Testing
import Diagnostics

@Suite struct ModuleScaffoldTests {
  @Test("Diagnostics links into its test target")
  func diagnosticsLinks() {
    #expect(String(describing: DiagnosticsModel.self) == "DiagnosticsModel")
  }
}
