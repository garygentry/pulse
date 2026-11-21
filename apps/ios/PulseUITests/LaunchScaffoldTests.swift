import XCTest
import PulseMock

final class LaunchScaffoldTests: XCTestCase {
  func testUITestBundleLinksPulseMock() {
    XCTAssertEqual(FixtureCatalog.environmentKey, "PULSE_CONTRACT_DIR")
  }
}
