import Foundation
import SwiftUI
#if DEBUG
import Synchronization
#endif

#if DEBUG
/// Debug-only, app-side timing of a notification tap: from the delegate's `didReceive` to the first destination
/// shown after it (the payload-only sheet's label, or alert detail's name). Both instants come from one
/// `ContinuousClock` in this process. Nothing here logs or holds payload data.
///
/// On the simulator the result is also written to `fileURL`, in the simulator's shared directory, so a UI test can
/// wait for it without querying the app: an accessibility query runs on the app's main thread and would delay the
/// very work being timed. A timing budget therefore measures the app's own span, without Springboard's launch or
/// XCUITest's query latency.
public enum DebugTapTiming {
  /// Alert detail posts this (Foundation, so Monitoring needs no import) when its name first appears.
  public static let alertDetailShown = Notification.Name("pulse.debug.alertDetailShown")

  /// Alert detail's kind in `summary`. The payload-only sheet records its label identifier
  /// (`payloadOnly.label.unreachable` or `payloadOnly.label.noLongerConnected`).
  public static let alertDetailKind = "alertDetail"

  struct State {
    var receivedAt: ContinuousClock.Instant?
    var destination: (kind: String, at: ContinuousClock.Instant)?
    /// Intermediate steps after the tap, first occurrence each, in order (diagnostics only).
    var marks: [(name: String, at: ContinuousClock.Instant)] = []
  }

  private static let state = Mutex(State())
  private static let clock = ContinuousClock()

  /// Installs the alert-detail observer once, on first use.
  private static let observer: Void = {
    _ = NotificationCenter.default.addObserver(forName: alertDetailShown, object: nil, queue: nil) { _ in
      DebugTapTiming.recordDestination(alertDetailKind)
    }
  }()

  /// A tap arrived: starts a new measurement and forgets any earlier destination.
  public static func recordDidReceive() {
    _ = observer
    let now = clock.now
    state.withLock { $0 = State(receivedAt: now, destination: nil) }
  }

  /// The simulator-only file `summary` is written to when a destination is recorded: `PulseDebugTapTiming.txt` in
  /// the `tmp` directory of `SIMULATOR_SHARED_RESOURCES_DIRECTORY`, which every process of one simulator shares.
  /// `nil` outside the simulator.
  public static var fileURL: URL? {
    guard let shared = ProcessInfo.processInfo.environment["SIMULATOR_SHARED_RESOURCES_DIRECTORY"] else { return nil }
    return URL(filePath: shared).appending(path: "tmp/PulseDebugTapTiming.txt")
  }

  /// A destination appeared. Only the first one after the latest `recordDidReceive()` counts.
  public static func recordDestination(_ kind: String) {
    let now = clock.now
    let recorded = state.withLock { value -> Bool in
      guard value.receivedAt != nil, value.destination == nil else { return false }
      value.destination = (kind, now)
      return true
    }
    guard recorded, let url = fileURL else { return }
    try? Data(summary.utf8).write(to: url, options: .atomic)
  }

  /// An intermediate step after the latest tap (for example the response reaching the main actor). Only the first
  /// mark of each name counts; marks after the destination are ignored.
  public static func mark(_ name: String) {
    let now = clock.now
    state.withLock { value in
      guard value.receivedAt != nil, value.destination == nil,
            !value.marks.contains(where: { $0.name == name }) else { return }
      value.marks.append((name, now))
    }
  }

  /// `"<kind> <milliseconds>"` once a destination followed a tap, else an empty string. Any marks follow as
  /// `name=<milliseconds>` fields, each measured from the tap.
  public static var summary: String {
    state.withLock { value in
      guard let start = value.receivedAt, let end = value.destination else { return "" }
      let marks = value.marks.map { " \($0.name)=\(milliseconds($0.at - start))" }.joined()
      return "\(end.kind) \(milliseconds(end.at - start))" + marks
    }
  }

  private static func milliseconds(_ span: Duration) -> Int64 {
    span.components.seconds * 1000 + span.components.attoseconds / 1_000_000_000_000_000
  }

  /// Clears the measurement (tests).
  static func reset() {
    state.withLock { $0 = State() }
  }
}
#endif

extension View {
  /// Records that a tap destination of `kind` appeared (Debug only; Release returns the view unchanged).
  func debugTapDestination(_ kind: String) -> some View {
    #if DEBUG
    onAppear { DebugTapTiming.recordDestination(kind) }
    #else
    self
    #endif
  }
}
