import Foundation
import Testing
@testable import DebugSupport

@Suite struct DebugNotifyLinkTests {
  private func url(_ s: String) -> URL { URL(string: s)! }

  @Test("A well-formed notify link yields its scenario; the scheme is case-insensitive")
  func valid() {
    #expect(DebugNotifyLink.scenario(in: url("pulse://debug/notify?scenario=resolved")) == "resolved")
    #expect(DebugNotifyLink.scenario(in: url("PULSE://debug/notify?scenario=resolved")) == "resolved")
    #expect(DebugNotifyLink.scenario(in: url("pulse://debug/notify?scenario=firing-critical")) == "firing-critical")
  }

  @Test("Every other shape is nil", arguments: [
    "pulse://debug/notify",
    "pulse://debug/notify?",
    "pulse://debug/notify?scenario=",
    "pulse://debug/notify?scenario=a&scenario=b",
    "pulse://debug/notify?scenario=a&extra=1",
    "pulse://debug/notify?name=resolved",
    "pulse://debug/notify?scenario=Firing_Critical",
    "pulse://debug/other?scenario=resolved",
    "pulse://debug/notify/x?scenario=resolved",
    "pulse://open/notify?scenario=resolved",
    "pulse://connect?v=1",
    "https://debug/notify?scenario=resolved",
  ])
  func invalid(raw: String) {
    #expect(DebugNotifyLink.scenario(in: url(raw)) == nil)
  }

  @Test("isDebugLink is true for any pulse://debug link, valid or not")
  func isDebugLink() {
    #expect(DebugNotifyLink.isDebugLink(url("pulse://debug/anything")))
    #expect(DebugNotifyLink.isDebugLink(url("pulse://debug/notify?scenario=Bad_Name")))
    #expect(DebugNotifyLink.isDebugLink(url("PULSE://debug/notify?scenario=resolved")))
    #expect(!DebugNotifyLink.isDebugLink(url("pulse://open/alerts")))
    #expect(!DebugNotifyLink.isDebugLink(url("pulse://connect?v=1")))
    #expect(!DebugNotifyLink.isDebugLink(url("https://debug/notify")))
  }
}
