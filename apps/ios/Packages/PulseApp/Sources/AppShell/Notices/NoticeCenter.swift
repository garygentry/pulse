import Observation
import SwiftUI

/// A dismissible, app-wide banner message.
public struct Notice: Identifiable, Sendable, Equatable {
  /// Stable for the message's meaning, so a re-post replaces the notice rather than duplicating it. Contains no user
  /// data and no secret, e.g. `"<feature>.<reason>"`.
  public let id: String
  /// Always shown with its symbol and the title text.
  public let tone: Tone
  /// A short line that VoiceOver reads first.
  public let title: LocalizedStringResource
  /// What happened and what to do next.
  public let message: LocalizedStringResource
  /// `true` removes the notice `NoticeCenter.autoDismissDelay` after it is shown. Always `false` for `.warn` and
  /// `.danger`.
  public let autoDismiss: Bool
  /// Called once, on the main actor, when the operator or the auto-dismiss timer dismisses the notice. Not called when
  /// the notice is replaced by a re-post or evicted at capacity.
  public let onDismiss: (@MainActor @Sendable () -> Void)?

  public init(id: String, tone: Tone, title: LocalizedStringResource, message: LocalizedStringResource,
              autoDismiss: Bool, onDismiss: (@MainActor @Sendable () -> Void)? = nil) {
    self.id = id
    self.tone = tone
    self.title = title
    self.message = message
    self.autoDismiss = autoDismiss && !Notice.persistentTones.contains(tone)
    self.onDismiss = onDismiss
  }

  /// Tones that never auto-dismiss.
  static let persistentTones: Set<Tone> = [.warn, .danger]

  /// Compares every field except `onDismiss`.
  public static func == (lhs: Notice, rhs: Notice) -> Bool {
    lhs.id == rhs.id && lhs.tone == rhs.tone && lhs.title == rhs.title && lhs.message == rhs.message
      && lhs.autoDismiss == rhs.autoDismiss
  }
}

/// The app-wide queue of notices. One instance, owned by the composition root, injected with `.environment` and hosted
/// by `RootView`.
///
/// Concurrency: `@MainActor @Observable`. Every misuse is a defined no-op.
@MainActor @Observable
public final class NoticeCenter {
  /// Notices in the order they were posted. The first one is shown.
  public private(set) var notices: [Notice] = []
  /// The queue limit. It bounds memory if a caller has a bug.
  public static let capacity = 8
  /// How long an auto-dismiss notice stays once shown.
  public static let autoDismissDelay: Duration = .seconds(6)

  public init() {}

  /// The notice to show: the oldest one queued.
  public var current: Notice? { notices.first }

  /// Appends `notice`. A queued notice with the same id is replaced in place: same position, new content and new
  /// `onDismiss`, and the old `onDismiss` is not called. Over `capacity`, one older notice is evicted without calling
  /// its `onDismiss`: the oldest auto-dismiss notice, else the oldest notice. The notice just posted is never evicted.
  /// Posting before any UI exists is fine.
  public func post(_ notice: Notice) {
    if let index = notices.firstIndex(where: { $0.id == notice.id }) {
      notices[index] = notice
      return
    }
    notices.append(notice)
    guard notices.count > Self.capacity else { return }
    let older = notices.indices.dropLast()
    if let victim = older.first(where: { notices[$0].autoDismiss }) ?? older.first {
      notices.remove(at: victim)
    }
  }

  /// Removes the notice with `id`, then calls its `onDismiss` once. An unknown id is a no-op, so calling twice is
  /// harmless. `onDismiss` may post.
  public func dismiss(id: String) {
    guard let index = notices.firstIndex(where: { $0.id == id }) else { return }
    let removed = notices.remove(at: index)
    removed.onDismiss?()
  }

  /// The delay before `notice` dismisses itself, or `nil` if it must stay. It stays when `autoDismiss` is false, or
  /// while VoiceOver or Switch Control is running. Pure.
  public static func autoDismissDelay(for notice: Notice, assistiveTechnologyRunning: Bool) -> Duration? {
    guard notice.autoDismiss, !assistiveTechnologyRunning else { return nil }
    return autoDismissDelay
  }
}
