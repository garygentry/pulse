import Foundation
import Testing
@testable import GlanceCore

@Suite struct GroupPathsTests {
  @Test func fixedPaths() {
    #expect(GroupPaths.root == "glance")
    #expect(GroupPaths.mirror == "glance/mirror.json")
    #expect(GroupPaths.follows == "glance/follows.json")
  }

  @Test func cacheDirectories() {
    #expect(GroupPaths.cacheDirectory(.app) == "glance/cache/app")
    #expect(GroupPaths.cacheDirectory(.widget) == "glance/cache/widget")
  }

  @Test func cacheFilesUseTheUppercaseKey() throws {
    let key = try #require(GlanceServerKey(validating: "6f1c2b4a-0d3e-4f5a-8b9c-112233445566"))
    #expect(GroupPaths.cache(.app, server: key) == "glance/cache/app/6F1C2B4A-0D3E-4F5A-8B9C-112233445566.json")
    #expect(GroupPaths.cache(.widget, server: key) == "glance/cache/widget/6F1C2B4A-0D3E-4F5A-8B9C-112233445566.json")
  }
}
