import XCTest
import PulseMock

final class ReleaseScaffoldTests: XCTestCase {
  func testReleaseUITestBundleLinksPulseMock() {
    XCTAssertEqual(FixtureCatalog.environmentKey, "PULSE_CONTRACT_DIR")
  }
}
