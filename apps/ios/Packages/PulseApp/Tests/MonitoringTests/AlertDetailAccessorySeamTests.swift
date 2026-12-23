import ConnectionStore
import Foundation
import MonitoringCore
import PulseKit
import PulseTestSupport
import SwiftUI
import Testing
@testable import Monitoring

/// The alert detail accessory seam: Monitoring renders a provider's views without knowing what they do.
///
/// There is no view-inspection library, so sections are rendered with `ImageRenderer` (which evaluates every `body`)
/// and the fake provider records each call in order.
@MainActor
@Suite("Alert detail accessory seam")
struct AlertDetailAccessorySeamTests {
  let reader = StubReader(baseURL: Fixtures.a.baseURL)
  let context = FakeStoreContext(active: Fixtures.a)

  /// A provider that records every call; its accessory view records when its body is evaluated.
  @MainActor
  final class RecordingProvider: AlertDetailAccessoryProvider {
    var log: [String] = []
    var note: LocalizedStringResource?

    init(note: LocalizedStringResource? = nil) { self.note = note }

    func accessory(for alert: ActiveAlert, server: ServerID) -> AnyView {
      log.append("accessory:\(alert.fingerprint)")
      return AnyView(RecordingView(label: "accessoryBody", provider: self))
    }

    func footnote(for alert: ActiveAlert, server: ServerID) -> LocalizedStringResource? {
      log.append("footnote:\(alert.fingerprint)")
      return note
    }

    func silenceAccessory(for silence: ActiveSilence, alert: ActiveAlert, server: ServerID) -> AnyView {
      log.append("silence:\(silence.id)")
      return AnyView(EmptyView())
    }
  }

  struct RecordingView: View {
    let label: String
    let provider: RecordingProvider
    var body: some View {
      let _ = provider.log.append(label)
      Text(verbatim: label)
    }
  }

  /// A provider that keeps the protocol's default `silenceAccessory`.
  @MainActor
  final class DefaultsProvider: AlertDetailAccessoryProvider {
    func accessory(for alert: ActiveAlert, server: ServerID) -> AnyView { AnyView(EmptyView()) }
    func footnote(for alert: ActiveAlert, server: ServerID) -> LocalizedStringResource? { nil }
  }

  private func makeSession() async throws -> MonitoringSession {
    await reader.script("overview", [.success(try TestPayloads.overview())])
    let reader = self.reader
    return MonitoringSession(server: Fixtures.a, context: context, readerResolver: { reader }, clock: TestClock(),
                             wallClock: { Date(timeIntervalSince1970: 1_795_132_800) })
  }

  private func sections(_ fingerprint: String) throws -> (ActiveAlert, AlertDetailModel, [AlertDetailSection]) {
    let model = AlertDetailScreenTests.model(fingerprint, alerts: try TestPayloads.alerts())
    guard case .sections(let alert, _, let sections) = AlertDetailScreen.layout(model) else {
      throw SeamError.noSections
    }
    return (alert, model, sections)
  }

  enum SeamError: Error { case noSections }

  @discardableResult
  private func render(_ view: AlertDetailSections) -> CGImage? {
    let renderer = ImageRenderer(content: VStack(alignment: .leading) { view }.frame(width: 390))
    renderer.scale = 1
    return renderer.cgImage
  }

  private static func pixels(_ image: CGImage?) -> Data? {
    guard let image, let data = image.dataProvider?.data else { return nil }
    return data as Data
  }

  @Test("with no provider the coordinator holds nil and the rendered sections are unchanged")
  func noProviderLeavesLayoutUnchanged() async throws {
    let session = try await makeSession()
    defer { session.cancel() }
    let coordinator = MonitoringCoordinator(context: context, readerResolver: { nil })
    #expect(coordinator.alertDetailAccessory == nil)
    #expect(AlertDetailScreen.accessory(isActive: true, provider: coordinator.alertDetailAccessory) == nil)

    let (alert, model, sections) = try sections(AlertDetailScreenTests.silenced)
    let unchanged = [AlertDetailSection.acknowledgement, .labels, .silences].filter(sections.contains)
    let plain = AlertDetailSections(alert: alert, model: model, sections: unchanged, session: session)
    #expect(plain.accessory == nil)
    let explicitNil = AlertDetailSections(alert: alert, model: model, sections: unchanged, session: session,
                                          accessory: nil)
    let first = Self.pixels(render(plain))
    #expect(first != nil)
    #expect(first == Self.pixels(render(explicitNil)))
  }

  @Test("the provider is never consulted for a no-longer-active presence")
  func providerNotCalledForNoLongerActive() async throws {
    let provider = RecordingProvider()
    #expect(AlertDetailScreen.accessory(isActive: false, provider: provider) == nil)
    #expect(AlertDetailScreen.accessory(isActive: true, provider: provider) === provider)

    let session = try await makeSession()
    defer { session.cancel() }
    let (alert, model, sections) = try sections(AlertDetailScreenTests.silenced)
    render(AlertDetailSections(alert: alert, model: model, sections: sections.filter { $0 != .history },
                               session: session,
                               accessory: AlertDetailScreen.accessory(isActive: false, provider: provider)))
    #expect(provider.log.isEmpty)
  }

  @Test("the accessory renders in the acknowledgement case, which follows identity and precedes labels")
  func accessoryRenderedAfterAcknowledgement() async throws {
    #expect(Array(AlertDetailSection.allCases.prefix(3)) == [.identity, .acknowledgement, .labels])
    let session = try await makeSession()
    defer { session.cancel() }
    let (alert, model, _) = try sections(AlertDetailScreenTests.hostDown)

    let without = RecordingProvider()
    render(AlertDetailSections(alert: alert, model: model, sections: [.labels], session: session,
                               accessory: without))
    #expect(without.log.isEmpty)

    let with = RecordingProvider()
    render(AlertDetailSections(alert: alert, model: model, sections: [.acknowledgement, .labels], session: session,
                               accessory: with))
    let id = AlertDetailScreenTests.hostDown
    let calls = with.log.filter { $0.hasPrefix("accessory:") }
    #expect(!calls.isEmpty)
    #expect(calls.allSatisfy { $0 == "accessory:\(id)" })
    #expect(with.log.contains("footnote:\(id)"))
    #expect(with.log.contains("accessoryBody"))
  }

  @Test("silenceAccessory is called once per listed silence, and defaults to nothing")
  func silenceAccessoryCalledOncePerListedSilence() async throws {
    let session = try await makeSession()
    defer { session.cancel() }
    let (alert, model, sections) = try sections(AlertDetailScreenTests.silenced)
    #expect(sections.contains(.silences))
    #expect(!model.silences.isEmpty)
    let provider = RecordingProvider()
    render(AlertDetailSections(alert: alert, model: model, sections: [.silences], session: session,
                               accessory: provider))
    // SwiftUI may evaluate the section body more than once per render; every pass lists each silence exactly once,
    // in order.
    let pass = model.silences.map { "silence:\($0.id)" }
    #expect(!provider.log.isEmpty)
    #expect(provider.log.count.isMultiple(of: pass.count))
    let passes = provider.log.count / pass.count
    #expect(provider.log == Array([[String]](repeating: pass, count: passes).joined()))

    let defaults = DefaultsProvider()
    let silence = try #require(model.silences.first)
    let view = defaults.silenceAccessory(for: silence, alert: alert, server: session.server.id)
    #expect(String(describing: view).contains("EmptyView"))
    let host = defaults.sheetHost(for: alert, server: session.server.id)
    #expect(String(describing: host).contains("EmptyView"))
  }

  @Test("a non-nil footnote is rendered under the accessory")
  func footnoteRenderedWhenNonNil() async throws {
    let session = try await makeSession()
    defer { session.cancel() }
    let (alert, model, _) = try sections(AlertDetailScreenTests.hostDown)
    let silent = RecordingProvider(note: nil)
    let noted = RecordingProvider(note: LocalizedStringResource(stringLiteral: "Example footnote"))
    let withoutNote = Self.pixels(render(AlertDetailSections(alert: alert, model: model, sections: [.acknowledgement],
                                                             session: session, accessory: silent)))
    let withNote = Self.pixels(render(AlertDetailSections(alert: alert, model: model, sections: [.acknowledgement],
                                                          session: session, accessory: noted)))
    #expect(noted.log.contains("footnote:\(AlertDetailScreenTests.hostDown)"))
    #expect(withoutNote != nil && withNote != nil)
    #expect(withoutNote != withNote)
  }
}
