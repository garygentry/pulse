import PulseKit
import SwiftUI

/// What a running scanner reports.
public enum ScanEvent: Sendable, Equatable {
  /// A decoded QR payload. Untrusted input.
  case payload(String)
  /// The capture session was interrupted (another app took the camera, or multitasking).
  case interrupted
  /// The interruption ended and frames flow again.
  case resumed
  /// The session hit a runtime error it could not recover from.
  case failed
}

/// Why a scanner could not start.
public enum ScannerError: Error, Sendable, Equatable {
  /// Permission is not `.authorized`.
  case notAuthorized(CameraPermission)
  /// The camera input or the QR metadata output could not be added to the session.
  case configurationFailed
}

/// A QR code source. The scan screen owns one instance while it is visible.
///
/// Concurrency domain: `@MainActor`. Events are delivered on the main actor.
@MainActor
public protocol CodeScanner: AnyObject {
  /// The current permission, read fresh on every access (the operator may change it in Settings).
  var permission: CameraPermission { get }

  /// Shows the system prompt when `.notDetermined`; otherwise returns `permission` unchanged.
  func requestPermission() async -> CameraPermission

  /// Starts delivering events. Idempotent: a second call while running only replaces `onEvent`.
  /// - Throws: `ScannerError.notAuthorized` unless `permission == .authorized`; `.configurationFailed` when the
  ///   session cannot be built.
  func start(onEvent: @escaping @MainActor (ScanEvent) -> Void) async throws(ScannerError)

  /// Stops delivering events and stops the camera. Idempotent. Safe to call when never started.
  func stop()

  /// The viewfinder view: a live preview, or a labelled placeholder for the stub.
  func makePreview() -> AnyView
}

/// Ignores a repeat of the same payload within `Timing.scanDebounce`. Keys are `payload.hashValue`, never the
/// payload, so a rejected code that carried a secret is not retained.
struct ScanDebouncer: Sendable {
  private var seen: [Int: ContinuousClock.Instant] = [:]

  /// `true` when `payload` was not seen within `Timing.scanDebounce` before `now`; records it. Prunes old entries.
  mutating func admit(_ payload: String, now: ContinuousClock.Instant) -> Bool {
    seen = seen.filter { now - $0.value < Timing.scanDebounce }
    let key = payload.hashValue
    guard seen[key] == nil else { return false }
    seen[key] = now
    return true
  }
}
