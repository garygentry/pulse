@preconcurrency import ActivityKit
import Foundation
import GlanceWidgetsUI
import PulseKit

/// The lifecycle of one activity, mirroring `ActivityState`. `pending` and unknown future states read as active, or
/// stale once the content's stale date has passed.
public enum FollowedActivityPhase: Sendable, Equatable {
  case active, stale, ended, dismissed
}

/// One running Live Activity. Wraps `Activity<AlertActivityAttributes>`; fakes implement it in tests.
@MainActor public protocol FollowedActivity: AnyObject {
  /// ActivityKit's activity id.
  var id: String { get }
  /// The followed alert.
  var attributes: AlertActivityAttributes { get }
  /// The current lifecycle phase.
  var phase: FollowedActivityPhase { get }
  /// The current content.
  var content: ActivityContent<AlertActivityState> { get }
  /// The current push token, if ActivityKit has one.
  var pushToken: Data? { get }
  /// Every token, including rotations. Finishes when the activity ends.
  func pushTokenUpdates() -> AsyncStream<Data>
  /// Every content change (push or local).
  func contentUpdates() -> AsyncStream<ActivityContent<AlertActivityState>>
  /// Every phase change.
  func phaseUpdates() -> AsyncStream<FollowedActivityPhase>
  /// Replaces the content locally.
  func update(_ content: ActivityContent<AlertActivityState>) async
  /// Ends the activity with optional final content.
  func end(_ content: ActivityContent<AlertActivityState>?, dismissalPolicy: ActivityUIDismissalPolicy) async
}

/// The ActivityKit entry points the controller uses.
@MainActor public protocol ActivityProviding: AnyObject {
  /// `ActivityAuthorizationInfo().areActivitiesEnabled`.
  var areActivitiesEnabled: Bool { get }
  /// `ActivityAuthorizationInfo().activityEnablementUpdates`.
  func enablementUpdates() -> AsyncStream<Bool>
  /// `Activity<AlertActivityAttributes>.activities`.
  func current() -> [any FollowedActivity]
  /// `Activity.request(attributes:content:pushType: .token)`. Rethrows ActivityKit's error unchanged.
  func request(attributes: AlertActivityAttributes,
               content: ActivityContent<AlertActivityState>) throws -> any FollowedActivity
}

/// The production adapter over ActivityKit. Each stream is bridged with `AsyncStream.makeStream` and a main-actor task
/// that is cancelled when the stream terminates.
@MainActor public final class SystemActivityProvider: ActivityProviding {
  private let configuration: LiveActivityConfiguration

  /// An adapter. `configuration.debugSyntheticTokenAfter` is honoured in DEBUG builds only.
  public init(configuration: LiveActivityConfiguration = .standard) {
    self.configuration = configuration
  }

  public var areActivitiesEnabled: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

  public func enablementUpdates() -> AsyncStream<Bool> {
    let (stream, continuation) = AsyncStream.makeStream(of: Bool.self)
    let task = Task { @MainActor in
      for await enabled in ActivityAuthorizationInfo().activityEnablementUpdates { continuation.yield(enabled) }
      continuation.finish()
    }
    continuation.onTermination = { _ in task.cancel() }
    return stream
  }

  public func current() -> [any FollowedActivity] {
    Activity<AlertActivityAttributes>.activities.map { wrap($0) }
  }

  public func request(attributes: AlertActivityAttributes,
                      content: ActivityContent<AlertActivityState>) throws -> any FollowedActivity {
    wrap(try Activity.request(attributes: attributes, content: content, pushType: pushType))
  }

  /// `.token` in production. With a DEBUG synthetic token the activity is local (no push type): unsigned simulator
  /// builds carry no APS environment, and the system refuses a push-type request without one.
  private var pushType: PushType? {
    #if DEBUG
    if configuration.debugSyntheticTokenAfter != nil { return nil }
    #endif
    return .token
  }

  private func wrap(_ activity: Activity<AlertActivityAttributes>) -> any FollowedActivity {
    #if DEBUG
    SystemFollowedActivity(activity, syntheticTokenAfter: configuration.debugSyntheticTokenAfter)
    #else
    SystemFollowedActivity(activity, syntheticTokenAfter: nil)
    #endif
  }

  /// Maps `ActivityState`. `pending` and unknown states read as active, or stale once `staleDate` has passed.
  nonisolated static func phase(_ state: ActivityState, staleDate: Date?, now: Date) -> FollowedActivityPhase {
    let pendingLike: FollowedActivityPhase = if let staleDate, staleDate <= now { .stale } else { .active }
    switch state {
    case .active: return .active
    case .stale: return .stale
    case .ended: return .ended
    case .dismissed: return .dismissed
    case .pending: return pendingLike
    @unknown default: return pendingLike
    }
  }
}

/// One ActivityKit activity behind `FollowedActivity`.
@MainActor final class SystemFollowedActivity: FollowedActivity {
  private let activity: Activity<AlertActivityAttributes>
  private let syntheticTokenAfter: Duration?

  init(_ activity: Activity<AlertActivityAttributes>, syntheticTokenAfter: Duration?) {
    self.activity = activity
    self.syntheticTokenAfter = syntheticTokenAfter
  }

  var id: String { activity.id }
  var attributes: AlertActivityAttributes { activity.attributes }
  var content: ActivityContent<AlertActivityState> { activity.content }
  var pushToken: Data? { activity.pushToken }
  var phase: FollowedActivityPhase {
    SystemActivityProvider.phase(activity.activityState, staleDate: activity.content.staleDate, now: Date())
  }

  func pushTokenUpdates() -> AsyncStream<Data> {
    let (stream, continuation) = AsyncStream.makeStream(of: Data.self)
    let activity = self.activity
    let task = Task { @MainActor in
      for await token in activity.pushTokenUpdates { continuation.yield(token) }
      continuation.finish()
    }
    var synthetic: Task<Void, Never>?
    #if DEBUG
    if let after = syntheticTokenAfter {
      synthetic = Task { @MainActor in
        try? await Task.sleep(for: after)
        if !Task.isCancelled, activity.pushToken == nil { continuation.yield(Data(count: 32)) }
      }
    }
    #endif
    let syntheticTask = synthetic
    continuation.onTermination = { _ in
      task.cancel()
      syntheticTask?.cancel()
    }
    return stream
  }

  func contentUpdates() -> AsyncStream<ActivityContent<AlertActivityState>> {
    let (stream, continuation) = AsyncStream.makeStream(of: ActivityContent<AlertActivityState>.self)
    let activity = self.activity
    let task = Task { @MainActor in
      for await content in activity.contentUpdates { continuation.yield(content) }
      continuation.finish()
    }
    continuation.onTermination = { _ in task.cancel() }
    return stream
  }

  func phaseUpdates() -> AsyncStream<FollowedActivityPhase> {
    let (stream, continuation) = AsyncStream.makeStream(of: FollowedActivityPhase.self)
    let activity = self.activity
    let task = Task { @MainActor in
      for await state in activity.activityStateUpdates {
        continuation.yield(SystemActivityProvider.phase(state, staleDate: activity.content.staleDate, now: Date()))
      }
      continuation.finish()
    }
    continuation.onTermination = { _ in task.cancel() }
    return stream
  }

  func update(_ content: ActivityContent<AlertActivityState>) async {
    await activity.update(content)
  }

  func end(_ content: ActivityContent<AlertActivityState>?, dismissalPolicy: ActivityUIDismissalPolicy) async {
    await activity.end(content, dismissalPolicy: dismissalPolicy)
  }
}
