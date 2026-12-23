import Foundation
import Testing
@testable import DebugSupport

@Suite struct DebugLiveActivityLinkTests {
  private func url(_ s: String) -> URL { URL(string: s)! }

  @Test("A well-formed Live Activity link yields its scenario; the scheme is case-insensitive")
  func valid() {
    #expect(DebugLiveActivityLink.request(in: url("pulse://debug/live-activity?scenario=update-firing"))
      == .init(scenario: "update-firing", isCurrent: false))
    #expect(DebugLiveActivityLink.request(in: url("PULSE://debug/live-activity?scenario=end-resolved"))
      == .init(scenario: "end-resolved", isCurrent: false))
    #expect(DebugLiveActivityLink.request(in: url("pulse://debug/live-activity?scenario=update-firing&current=1"))
      == .init(scenario: "update-firing", isCurrent: true))
  }

  @Test("Wrong host, path or scheme, or a bad query, is nil", arguments: [
    "pulse://debug/live-activity",
    "pulse://debug/live-activity?scenario=",
    "pulse://debug/live-activity?scenario=a&scenario=b",
    "pulse://debug/live-activity?scenario=a&extra=1",
    "pulse://debug/live-activity?scenario=a&current=0",
    "pulse://debug/live-activity?scenario=a&current=1&current=1",
    "pulse://debug/live-activity?current=1&scenario=a",
    "pulse://debug/live-activity?name=update-firing",
    "pulse://debug/live-activity/x?scenario=update-firing",
    "pulse://debug/notify?scenario=update-firing",
    "pulse://open/live-activity?scenario=update-firing",
    "https://debug/live-activity?scenario=update-firing",
  ])
  func invalid(raw: String) {
    #expect(DebugLiveActivityLink.request(in: url(raw)) == nil)
  }

  @Test("An invalid scenario name is nil", arguments: [
    "Update_Firing", "UPDATE", "a b", String(repeating: "a", count: 65),
  ])
  func invalidName(name: String) throws {
    var parts = URLComponents(string: "pulse://debug/live-activity")!
    parts.queryItems = [URLQueryItem(name: "scenario", value: name)]
    #expect(DebugLiveActivityLink.request(in: try #require(parts.url)) == nil)
  }

  @Test("isDebugLink is true only for pulse://debug/live-activity, valid or not")
  func isDebugLink() {
    #expect(DebugLiveActivityLink.isDebugLink(url("pulse://debug/live-activity?scenario=Bad_Name")))
    #expect(DebugLiveActivityLink.isDebugLink(url("pulse://debug/live-activity")))
    #expect(!DebugLiveActivityLink.isDebugLink(url("pulse://debug/notify?scenario=resolved")))
    #expect(!DebugLiveActivityLink.isDebugLink(url("pulse://open/live-activity")))
    #expect(!DebugLiveActivityLink.isDebugLink(url("https://debug/live-activity")))
  }
}
