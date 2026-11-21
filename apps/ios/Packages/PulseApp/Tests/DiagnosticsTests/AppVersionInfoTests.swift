import Testing
@testable import Diagnostics

@Suite("App version info")
struct AppVersionInfoTests {
  @Test("Both keys read through")
  func readsKeys() {
    let info = AppVersionInfo(infoDictionary: ["CFBundleShortVersionString": "0.1.0", "CFBundleVersion": "7"])
    #expect(info == AppVersionInfo(version: "0.1.0", build: "7"))
    #expect(info.displayString == "0.1.0 (7)")
  }

  @Test("Missing keys read as a question mark")
  func missingKeys() {
    #expect(AppVersionInfo(infoDictionary: [:]) == AppVersionInfo(version: "?", build: "?"))
    #expect(AppVersionInfo(infoDictionary: nil) == AppVersionInfo(version: "?", build: "?"))
    #expect(AppVersionInfo(infoDictionary: ["CFBundleVersion": "3"]) == AppVersionInfo(version: "?", build: "3"))
  }

  @Test("Empty or non-string values read as a question mark")
  func badValues() {
    let info = AppVersionInfo(infoDictionary: ["CFBundleShortVersionString": "", "CFBundleVersion": 12])
    #expect(info == AppVersionInfo(version: "?", build: "?"))
  }

  @Test("The main bundle never crashes and never yields empty text")
  func mainBundle() {
    let info = AppVersionInfo.main
    #expect(!info.version.isEmpty)
    #expect(!info.build.isEmpty)
  }
}
