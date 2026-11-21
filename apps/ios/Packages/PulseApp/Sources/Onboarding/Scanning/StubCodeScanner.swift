#if DEBUG
import AppShell
import SwiftUI

/// A scripted scanner for UI tests. Selected by the app target when DebugSupport reports one or more
/// `-PulseStubScanner <payload>` launch arguments. Compiled only under `#if DEBUG`.
///
/// Launch arguments are parsed by DebugSupport, never by Onboarding:
/// - `-PulseStubScanner <payload>`: repeatable; each occurrence is one payload, emitted in argument order.
/// - `-PulseStubCameraPermission <rawValue>`: a `CameraPermission` raw value; the app target maps it with
///   `CameraPermission(rawValue:)`, falling back to `.authorized`.
///
/// Concurrency domain: `@MainActor`.
@MainActor
public final class StubCodeScanner: CodeScanner {
  private let payloads: [String]
  private var simulated: CameraPermission
  private let interval: Duration
  private let clock: any Clock<Duration>
  private var nextIndex = 0
  private var onEvent: (@MainActor (ScanEvent) -> Void)?
  private var emitter: Task<Void, Never>?

  /// - Parameters:
  ///   - payloads: emitted one per `interval` after `start`, in order. A `stop`/`start` pair resumes at the next
  ///     unemitted payload; nothing repeats after the last one.
  ///   - permission: the simulated permission. `requestPermission()` turns `.notDetermined` into `.authorized`.
  ///   - interval: the gap before each payload.
  ///   - clock: drives `interval`.
  public init(
    payloads: [String],
    permission: CameraPermission = .authorized,
    interval: Duration = .seconds(1),
    clock: any Clock<Duration> = ContinuousClock()
  ) {
    self.payloads = payloads
    self.simulated = permission
    self.interval = interval
    self.clock = clock
  }

  public var permission: CameraPermission { simulated }

  public func requestPermission() async -> CameraPermission {
    if simulated == .notDetermined { simulated = .authorized }
    return simulated
  }

  public func start(onEvent: @escaping @MainActor (ScanEvent) -> Void) async throws(ScannerError) {
    guard simulated.canScan else { throw .notAuthorized(simulated) }
    self.onEvent = onEvent
    guard emitter == nil else { return }
    emitter = Task { [weak self, clock, interval] in
      while true {
        do { try await clock.sleep(for: interval) } catch { return }
        guard let self, !Task.isCancelled else { return }
        guard self.nextIndex < self.payloads.count else { self.emitter = nil; return }
        let payload = self.payloads[self.nextIndex]
        self.nextIndex += 1
        self.onEvent?(.payload(payload))
      }
    }
  }

  public func stop() {
    emitter?.cancel()
    emitter = nil
    onEvent = nil
  }

  /// A neutral rectangle with the label "Simulated camera" and identifier `scan.viewfinder`.
  public func makePreview() -> AnyView {
    AnyView(
      ZStack {
        Rectangle().fill(Tone.neutral.background)
        Text(LocalizedStringResource("scan.simulated", defaultValue: "Simulated camera",
                                     bundle: OnboardingResources.strings))
          .foregroundStyle(Tone.neutral.foreground)
      }
      .accessibilityElement(children: .combine)
      .accessibilityAddTraits(.isImage)
      .accessibilityIdentifier("scan.viewfinder")
    )
  }
}
#endif
