import Foundation
import MonitoringCore
import Testing
@testable import GlanceCore

@Suite struct GlanceRouteTests {
  static let server = GlanceServerKey(UUID(uuidString: "00000000-0000-4000-8000-000000000001")!)
  static let fp = "0123456789abcdef"

  @Test func exactURLs() {
    let key = Self.server.description
    #expect(GlanceRoute.alert(fingerprint: Self.fp, server: Self.server).url?.absoluteString
      == "pulse://open/alert?fp=\(Self.fp)&server=\(key)&via=glance")
    #expect(GlanceRoute.firing(server: Self.server).url?.absoluteString
      == "pulse://open/alerts?tab=firing&server=\(key)&via=glance")
    #expect(GlanceRoute.home(server: Self.server).url?.absoluteString
      == "pulse://open/home?server=\(key)&via=glance")
    #expect(GlanceRoute.settings.url?.absoluteString == "pulse://open/settings")
    #expect(GlanceRoute.onboarding.url?.absoluteString == "pulse://open/onboarding")
  }

  @Test func viaIsLastOnServerRoutes() throws {
    for route in [GlanceRoute.alert(fingerprint: Self.fp, server: Self.server), .firing(server: Self.server),
                  .home(server: Self.server)] {
      let url = try #require(route.url)
      let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
      #expect(items.last == URLQueryItem(name: GlanceRoute.viaParameter, value: GlanceRoute.viaValue))
      #expect(items.dropLast().last == URLQueryItem(name: "server", value: Self.server.description))
    }
  }

  @Test(arguments: ["", "0123456789ABCDEF", "0123456789abcde", "0123456789abcdef0", "0123456789abcdeg",
                    "012345678 abcdef", "0123456789abcdé"])
  func nonFingerprintGivesNil(_ fp: String) {
    #expect(GlanceRoute.alert(fingerprint: fp, server: Self.server).url == nil)
  }

  @Test func overLengthGivesNil() {
    let limit = MonitoringRouteGrammar.Limits.maxURLBytes
    let prefix = "pulse://open/home?x="
    let fits = prefix + String(repeating: "a", count: limit - prefix.utf8.count)
    #expect(GlanceRoute.bounded(fits) != nil)
    #expect(GlanceRoute.bounded(fits + "a") == nil)
  }

  @Test func monitoringURLsParseWithoutServerAndVia() throws {
    let cases: [(GlanceRoute, MonitoringRoute)] = [
      (.alert(fingerprint: Self.fp, server: Self.server), .alert(fingerprint: Self.fp)),
      (.firing(server: Self.server), .alerts(tab: .firing, filters: .none)),
    ]
    for (route, expected) in cases {
      let url = try #require(route.url)
      let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
      #expect(url.host == "open")
      let path = String(url.path.dropFirst())
      var params: [String: String] = [:]
      for item in components.queryItems ?? [] where item.name != "server" && item.name != GlanceRoute.viaParameter {
        params[item.name] = item.value
      }
      #expect(MonitoringRouteGrammar.parse(path: path, params: params) == .success(expected))
    }
  }
}
