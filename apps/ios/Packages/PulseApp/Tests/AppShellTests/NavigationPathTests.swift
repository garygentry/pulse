import Foundation
import SwiftUI
import Testing
@testable import AppShell

@MainActor
@Suite("Navigation path building")
struct NavigationPathTests {
  @Test func elementKeepsItsConcreteType() throws {
    let path = Router.makePath([AnyRouteElement(AlertRoute(alertID: "a1"))])
    #expect(path.count == 1)
    // A `Codable` representation exists only when every element was appended with its concrete Codable type;
    // decoding it back as `AlertRoute` proves the element is not an `AnyHashable`.
    let codable = try #require(path.codable)
    let restored = NavigationPath(try JSONDecoder().decode(NavigationPath.CodableRepresentation.self,
                                                           from: JSONEncoder().encode(codable)))
    #expect(restored.count == 1)
    #expect(RouterHarness.decode(path, as: AlertRoute.self) == [AlertRoute(alertID: "a1")])
  }

  @Test func elementsKeepTheirOrder() {
    let path = Router.makePath([AnyRouteElement(AlertRoute(alertID: "first")),
                                AnyRouteElement(AlertRoute(alertID: "second"))])
    #expect(path.count == 2)
    #expect(RouterHarness.decode(path, as: AlertRoute.self).map(\.alertID) == ["first", "second"])
  }

  @Test func emptyDestinationGivesEmptyPath() {
    #expect(Router.makePath([]).isEmpty)
  }

  @Test func sectionPathsSubscriptIsWritable() {
    var paths = SectionPaths()
    for section in AppSection.allCases {
      paths[section].append(section.rawValue)
    }
    for section in AppSection.allCases { #expect(paths[section].count == 1) }
    paths[.estate] = NavigationPath()
    #expect(paths[.estate].isEmpty)
    #expect(paths[.alerts].count == 1)
  }
}
