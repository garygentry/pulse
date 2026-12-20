#if DEBUG
import Testing
import DebugSupport
@testable import Glance

/// The action identifiers `-PulseDebugInjectAction` accepts are a literal copy (DebugSupport cannot import Glance);
/// this pins them to the real notification action identifiers, in order.
@Suite("Glance debug parity")
struct GlanceDebugParityTests {
  @Test func injectableActionsMatchGlanceActionIDs() {
    #expect(DebugActionInjection.knownActions == GlanceActionID.allCases.map(\.rawValue))
  }
}
#endif
