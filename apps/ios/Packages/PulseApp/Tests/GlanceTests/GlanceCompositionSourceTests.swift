import Foundation
import PulseTestSupport
import Testing

/// The app composition installs Glance in the right place: after the notifications entry point is filled (so the
/// identity provider exists), before the Settings section is registered, and starts it after Notifications.
@Suite("Glance app composition (source scan)")
struct GlanceCompositionSourceTests {
  static let path = "Pulse/AppComposition.swift"

  private func offset(of needle: String, in text: String) throws -> String.Index {
    try #require(text.range(of: needle), "\(needle) not found in \(Self.path)").lowerBound
  }

  @Test("GlanceModule.install sits between the entry-point fill and the Settings registration")
  func installOrder() throws {
    let text = try SourceTree.read(Self.path)
    let fill = try offset(of: "NotificationsEntryPoint.shared.fill(", in: text)
    let install = try offset(of: "GlanceModule.install(", in: text)
    let settings = try offset(of: "sections.register(.settings", in: text)
    #expect(fill < install)
    #expect(install < settings)
  }

  @Test("await glance.start() follows await notifications.start()")
  func startOrder() throws {
    let text = try SourceTree.read(Self.path)
    let notifications = try offset(of: "await notifications.start()", in: text)
    let glance = try offset(of: "await glance.start()", in: text)
    #expect(notifications < glance)
  }

  @Test("startOnce is single-flight and the scene task, launch categories and early actions all go through it")
  func startOnceWiring() throws {
    let text = try SourceTree.read(Self.path)
    let start = try offset(of: "func startOnce() -> Task<Void, Never> {", in: text)
    let body = text[start...].prefix(260)
    // Repeated calls return the stored task; only the first creates one.
    #expect(body.contains("if let startTask { return startTask }"))
    #expect(body.contains("startTask = task"))
    #expect(text.contains("requestAppStart = { [weak env] in _ = env?.startOnce() }"))
    #expect(text.contains("launchContributors = { [glance] in [glance.actionContributor] }"))
    // Live Activity buttons go through it too.
    #expect(text.contains("glanceDeps.startApp = { [envRef] in _ = envRef.value?.startOnce() }"))
    let app = try SourceTree.read("Pulse/PulseApp.swift")
    #expect(app.contains(".task { await env.startOnce().value }"))
    #expect(!app.contains("await env.start()"))
  }
}
