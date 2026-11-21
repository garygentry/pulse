import Testing
import ConnectionStore

@Suite struct ModuleScaffoldTests {
  @Test("ConnectionStore links into its test target")
  func connectionStoreLinks() {
    #expect(String(describing: ConnectionStore.self) == "ConnectionStore")
  }
}
