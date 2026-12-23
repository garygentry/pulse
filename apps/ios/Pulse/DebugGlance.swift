#if DEBUG
import Foundation
import OSLog
import DebugSupport
import Notifications
import PulseKit
import SwiftUI
import GlanceWidgetsUI
import Glance

/// The debug widget gallery as the window root (launched with the widget-gallery flag): the gallery in a navigation
/// stack titled "Widget gallery".
struct WidgetGalleryScreen: View {
  var body: some View {
    NavigationStack {
      WidgetGalleryView()
        .navigationTitle(Text(verbatim: "Widget gallery"))
        .navigationBarTitleDisplayMode(.inline)
    }
  }
}

/// Debug-only bridge from the glance launch arguments to the mock and the Glance module. Covered by the UI suites only.
@MainActor
enum DebugGlanceWiring {
  /// How long the control request may take before it counts as `timeout`.
  static let controlTimeout: TimeInterval = 2

  /// Tells the mock at `mock` which write availability and latency to report, through its `POST /__mock/writes`
  /// control route. Runs before the mock is added, so the first handshake already carries the requested `device`
  /// block. Never throws: a failure is logged (`status=404` means the mock runs without control routes) and the launch
  /// continues.
  static func configureWrites(_ mode: DebugWritesMode, mock: URL, session: URLSession = .shared) async {
    let logger = Logger.pulse(.glance)
    let body = ControlBody(mode)
    let availability = body.availability ?? "unchanged"
    let latency = body.latencyMs.map(String.init) ?? "unchanged"

    var request = URLRequest(url: mock.appending(path: "__mock/writes"), timeoutInterval: controlTimeout)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    do {
      request.httpBody = try JSONEncoder().encode(body)
    } catch {
      logger.error("debug.writes.failed mock=\(mock.absoluteString, privacy: .private) status=\("encode", privacy: .public)")
      return
    }

    let status: String
    do {
      let (_, response) = try await session.data(for: request)
      let code = (response as? HTTPURLResponse)?.statusCode ?? 0
      if code == 204 {
        logger.notice("""
          debug.writes.applied mock=\(mock.absoluteString, privacy: .private) \
          availability=\(availability, privacy: .public) latencyMs=\(latency, privacy: .public)
          """)
        return
      }
      status = String(code)
    } catch let error as URLError where error.code == .timedOut {
      status = "timeout"
    } catch {
      status = "transport"
    }
    logger.error("debug.writes.failed mock=\(mock.absoluteString, privacy: .private) status=\(status, privacy: .public)")
  }

  /// Delivers `injection.action` on the push-payload fixture through the real notification-response path: posts the
  /// fixture as a local notification first (so a delivered notification exists), then hands the action to the
  /// delegate's capture path and waits for its completion. Never throws: a failure is one `debug.action.ignored` line.
  /// The reply text is never logged.
  ///
  /// A launch with reset state has no stored write hint yet: the launch one-shot handshake that records it runs
  /// unawaited. `hintReady` reports whether the push server's hint exists; the injection waits for it for at most
  /// `hintWait`, so the action is judged on the server's answer rather than racing the handshake.
  static func injectAction(_ injection: DebugActionInjection, injector: DebugNotificationInjector,
                           fixtures: DebugPushFixtures? = DebugPushFixtures(),
                           hintReady: @MainActor () -> Bool = { true },
                           hintWait: Duration = .seconds(5)) async {
    let logger = Logger.pulse(.glance)
    let waitClock = ContinuousClock()
    let waitUntil = waitClock.now + hintWait
    while !hintReady(), waitClock.now < waitUntil {
      try? await Task.sleep(for: .milliseconds(50))
    }
    func ignored(_ reason: String) {
      logger.notice("""
        debug.action.ignored reason=\(reason, privacy: .public) fixture=\(injection.fixture, privacy: .public)
        """)
    }
    guard let fixtures else { return ignored("environmentMissing") }
    let spec: DebugNotificationSpec
    do {
      spec = try fixtures.notification(for: injection.fixture)
    } catch {
      return ignored(error.description)
    }
    // A failed post is logged by the injector; the action path does not need the delivered notification.
    await injector.inject(scenario: injection.fixture)
    guard let userInfo = (try? JSONSerialization.jsonObject(with: spec.userInfoJSON)) as? [String: Any] else {
      return ignored("fixtureUnreadable")
    }

    let receivedAt = Date.now
    let clock = ContinuousClock()
    let started = clock.now
    await NotificationsEntryPoint.shared.debugDeliverAction(
      userInfo: userInfo, requestIdentifier: spec.identifier, deliveredAt: receivedAt,
      actionIdentifier: injection.actionIdentifier, userText: injection.text)
    let elapsed = (clock.now - started).components
    let elapsedMs = Int(elapsed.seconds) * 1000 + Int(elapsed.attoseconds / 1_000_000_000_000_000)
    let stamp = receivedAt.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    logger.notice("""
      debug.action.injected fixture=\(injection.fixture, privacy: .public) \
      action=\(injection.actionIdentifier, privacy: .public) hasText=\(injection.text != nil, privacy: .public) \
      receivedAt=\(stamp, privacy: .public) elapsedMs=\(elapsedMs, privacy: .public)
      """)
  }

  /// Applies the Live Activity payload fixture `scenario` (index operation `push-live-activity`) to every running
  /// followed activity, as an APNs `liveactivity` push would. Never throws: a failure is one
  /// `debug.liveactivity.ignored` line (`undecodable`, `noActivity`, or the fixture error). `isCurrent` ignores the
  /// fixture's stale date, so the content is stale only after the usual interval from now.
  static func applyLiveActivityUpdate(_ scenario: String, isCurrent: Bool = false, controller: LiveActivityController,
                                      fixtures: DebugPushFixtures? = DebugPushFixtures()) async {
    let logger = Logger.pulse(.glance)
    func ignored(_ reason: String) {
      logger.notice("""
        debug.liveactivity.ignored reason=\(reason, privacy: .public) scenario=\(scenario, privacy: .public)
        """)
    }
    guard let fixtures else { return ignored("environmentMissing") }
    let data: Data
    do {
      data = try fixtures.liveActivityPayload(for: scenario)
    } catch {
      return ignored(error.description)
    }
    guard let decoded = try? JSONDecoder().decode(LiveActivityFixture.self, from: data) else {
      return ignored("undecodable")
    }
    let staleDate = isCurrent ? nil : decoded.aps.staleDate.map { Date(timeIntervalSince1970: $0) }
    let count = await controller.debugApply(state: decoded.aps.contentState, event: decoded.aps.event,
                                            staleDate: staleDate)
    guard count > 0 else { return ignored("noActivity") }
    logger.notice("""
      debug.liveactivity.applied scenario=\(scenario, privacy: .public) \
      event=\(decoded.aps.event.rawValue, privacy: .public) count=\(count, privacy: .public)
      """)
  }

  /// The parts of a Live Activity push body the debug apply reads.
  private struct LiveActivityFixture: Decodable {
    struct Aps: Decodable {
      let contentState: AlertActivityState
      let event: AlertActivityEvent
      let staleDate: TimeInterval?

      enum CodingKeys: String, CodingKey {
        case contentState = "content-state"
        case event
        case staleDate = "stale-date"
      }
    }
    let aps: Aps
  }

  /// The control body. A private mirror of the mock's own type: the app target does not link PulseMock.
  /// Nil members are omitted from the JSON, which the mock reads as "leave unchanged".
  private struct ControlBody: Encodable {
    let availability: String?
    let reason: String?
    let latencyMs: Int?

    init(_ mode: DebugWritesMode) {
      switch mode.availability {
      case nil:
        availability = nil
        reason = nil
      case .available:
        availability = "available"
        reason = nil
      case .denied(let code):
        availability = "denied"
        reason = code.rawValue
      case .deviceBlockOmitted:
        availability = "omit-device"
        reason = nil
      }
      latencyMs = mode.latency.map { duration in
        let parts = duration.components
        return Int(parts.seconds) * 1000 + Int(parts.attoseconds / 1_000_000_000_000_000)
      }
    }
  }
}
#endif
