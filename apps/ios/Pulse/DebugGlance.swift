#if DEBUG
import Foundation
import OSLog
import DebugSupport
import PulseKit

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
