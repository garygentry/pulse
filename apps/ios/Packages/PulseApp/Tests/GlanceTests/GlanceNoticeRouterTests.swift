import AppShell
import ConnectionStore
import Foundation
import GlanceCore
import MonitoringCore
import PulseKit
import Testing
@testable import Glance
@testable import Notifications

/// A failure-notice tap opens that alert's detail with the retry key handed over first; anything invalid or for a
/// server no longer saved lands on home, and nothing is ever sent.
@MainActor
@Suite struct GlanceNoticeRouterTests {
  /// One recorded call, in order, across the opener and the handoff.
  enum Call: Equatable {
    case retry(PendingRetry, server: ServerID, fingerprint: String)
    case open(path: String, server: ServerID?, params: [String: String], origin: RouteOrigin)
  }

  final class Recorder {
    var calls: [Call] = []
  }

  final class FakeOpener: GlanceRouteOpening {
    let recorder: Recorder
    init(_ recorder: Recorder) { self.recorder = recorder }
    func open(path: String, server: ServerID?, params: [String: String], origin: RouteOrigin) {
      recorder.calls.append(.open(path: path, server: server, params: params, origin: origin))
    }
  }

  final class FakeHandoff: RetryHandoff {
    let recorder: Recorder
    init(_ recorder: Recorder) { self.recorder = recorder }
    func setPendingRetry(_ retry: PendingRetry, server: ServerID, fingerprint: String) {
      recorder.calls.append(.retry(retry, server: server, fingerprint: fingerprint))
    }
  }

  static let fingerprint = "0000000000000001"
  static let now = Date(timeIntervalSince1970: 1_767_225_600)

  let recorder = Recorder()
  let server = ServerID.make()

  func router(saved: Set<ServerID>?) -> GlanceNoticeRouter {
    GlanceNoticeRouter(router: FakeOpener(recorder), retries: FakeHandoff(recorder),
                       savedServers: { saved }, now: { Self.now })
  }

  func info(action: AlertWriteKind = .ack) -> GlanceNoticeInfo {
    GlanceNoticeInfo(server: GlanceServerKey(server), fingerprint: Self.fingerprint,
                     retryKey: IdempotencyKey.make(), action: action)
  }

  var home: Call {
    .open(path: GlanceNoticeRouter.homePath, server: nil, params: [:], origin: .inApp(operatorInitiated: true))
  }

  @Test func claimsOnlyWithPulseGlanceKey() {
    let r = router(saved: nil)
    #expect(r.claims(info().userInfo))
    #expect(!r.claims([:]))
    #expect(!r.claims(["pulse": ["alert": [:]]]))
    #expect(!r.claims(["aps": ["alert": "x"]]))
  }

  @Test func claimsInvalidValueToo() {
    let r = router(saved: nil)
    #expect(r.claims([GlanceNoticeKey.root: "not a dictionary"]))
    #expect(r.claims([GlanceNoticeKey.root: ["v": 2]]))
  }

  enum Invalid: CaseIterable, Sendable {
    case notDictionary, wrongVersion, badValues

    var userInfo: [AnyHashable: Any] {
      switch self {
      case .notDictionary: [GlanceNoticeKey.root: "not a dictionary"]
      case .wrongVersion: [GlanceNoticeKey.root: ["v": 2]]
      case .badValues:
        [GlanceNoticeKey.root: ["v": 1, "server": "not-a-uuid", "fingerprint": "0000000000000001",
                                "retryKey": "short", "action": "ack"] as [String: Any]]
      }
    }
  }

  @Test(arguments: Invalid.allCases)
  func invalidRoutesHome(_ invalid: Invalid) {
    router(saved: [server]).route(invalid.userInfo)
    #expect(recorder.calls == [home])
  }

  @Test func invalidNeverSetsRetryOrOpensAlert() {
    var root = info().userInfo[GlanceNoticeKey.root] as? [String: Any] ?? [:]
    root["fingerprint"] = "000000000000000G"
    router(saved: nil).route([GlanceNoticeKey.root: root])
    #expect(recorder.calls == [home])
    #expect(!recorder.calls.contains { if case .retry = $0 { true } else { false } })
  }

  @Test func notSavedRoutesHome() {
    router(saved: [ServerID.make()]).route(info().userInfo)
    #expect(recorder.calls == [home])
  }

  @Test func unloadedListRoutesToAlert() {
    let notice = info()
    router(saved: nil).route(notice.userInfo)
    #expect(recorder.calls.count == 2)
    #expect(recorder.calls.last == .open(path: GlanceNoticeRouter.alertPath, server: server,
                                         params: [GlanceNoticeRouter.fingerprintKey: Self.fingerprint],
                                         origin: .inApp(operatorInitiated: true)))
  }

  @Test(arguments: [AlertWriteKind.ack, .silence])
  func validSetsPendingRetryBeforeOpeningAlert(_ action: AlertWriteKind) {
    let notice = info(action: action)
    router(saved: [server]).route(notice.userInfo)
    #expect(recorder.calls == [
      .retry(PendingRetry(key: notice.retryKey, action: action, at: Self.now), server: server,
             fingerprint: Self.fingerprint),
      .open(path: "alert", server: server, params: ["fp": Self.fingerprint],
            origin: .inApp(operatorInitiated: true)),
    ])
  }

  @Test func openUsesInAppOperatorInitiated() {
    router(saved: [server]).route(info().userInfo)
    router(saved: []).route(info().userInfo)
    router(saved: nil).route([GlanceNoticeKey.root: 1])
    let origins = recorder.calls.compactMap { call -> RouteOrigin? in
      if case .open(_, _, _, let origin) = call { origin } else { nil }
    }
    #expect(origins.count == 3)
    #expect(origins.allSatisfy { $0 == .inApp(operatorInitiated: true) })
  }

  /// The literals match the monitoring grammar and the ones the notification tap planner uses.
  @Test func literalParity() throws {
    #expect(GlanceNoticeRouter.alertPath == MonitoringRouteGrammar.Path.alert)
    #expect(GlanceNoticeRouter.fingerprintKey == MonitoringRouteGrammar.Key.fp)
    #expect(GlanceNoticeRouter.alertPath == TapPlanner.alertPath)
    #expect(GlanceNoticeRouter.homePath == TapPlanner.homePath)
    #expect(GlanceNoticeRouter.fingerprintKey == TapPlanner.fingerprintKey)
    #expect(RouteRegistry.builtInPaths.contains(GlanceNoticeRouter.homePath))
    _ = try MonitoringRouteGrammar.parse(path: GlanceNoticeRouter.alertPath,
                                         params: [GlanceNoticeRouter.fingerprintKey: Self.fingerprint]).get()
  }
}
