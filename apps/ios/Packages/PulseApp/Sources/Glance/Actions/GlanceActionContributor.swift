import ConnectionStore
import Foundation
import GlanceCore
import Notifications
import NotificationsCore
import Synchronization
@preconcurrency import UserNotifications

/// Contributes the four Glance actions to `PULSE_ALERT_FIRING` only, each only while the push server's write hint has
/// that write available.
///
/// Lock rule: Acknowledge has no options, so it runs on a locked device. Each Silence action has
/// `.authenticationRequired` only (never `.foreground` or `.destructive`), so the system asks for Face ID, Touch ID
/// or the passcode and the app is not brought forward.
///
/// Concurrency: `Sendable`; the offer is in a `Mutex`, because `actions(for:)` is called synchronously by the registrar.
public final class GlanceActionContributor: NotificationCategoryContributor, Sendable {
  /// Which writes the actions offer.
  public struct Offer: Sendable, Equatable {
    /// Acknowledge is offered.
    public var ack: Bool
    /// The three Silence actions are offered.
    public var silence: Bool
    /// Nothing offered.
    public static let none = Offer(ack: false, silence: false)

    /// Memberwise.
    public init(ack: Bool, silence: Bool) {
      self.ack = ack
      self.silence = silence
    }
  }

  private let offer: Mutex<Offer>

  /// Starts with `offer`.
  public init(offer: Offer) {
    self.offer = Mutex(offer)
  }

  /// The current offer.
  public var current: Offer { offer.withLock { $0 } }

  /// Replaces the offer. Returns true when it changed (the caller then calls `reapplyCategories()`).
  @discardableResult public func update(_ new: Offer) -> Bool {
    offer.withLock { stored in
      guard stored != new else { return false }
      stored = new
      return true
    }
  }

  /// Firing category only; `[]` for every other category and for `.none`.
  public func actions(for category: NotificationCategoryID) -> [UNNotificationAction] {
    switch category {
    case .alertFiring: Self.makeActions(current)
    case .alertResolved, .alertSummary, .test: []
    }
  }

  /// Pure: the offer for `WriteHintStore.pushServerHint()`. Nil → `.none`. The hint already folds in the `writes`
  /// capability and the server's device block, so no further rule is applied here.
  public static func offer(_ pushServerHint: (server: ServerID, hint: DeviceWriteHint)?) -> Offer {
    guard let hint = pushServerHint?.hint else { return .none }
    return Offer(ack: hint.ack, silence: hint.silence)
  }

  /// Pure: the actions for an offer, in the order Ack, Silence 1 h, 4 h, 24 h.
  static func makeActions(_ offer: Offer) -> [UNNotificationAction] {
    var actions: [UNNotificationAction] = []
    if offer.ack {
      actions.append(UNNotificationAction(identifier: GlanceActionID.ack.rawValue,
                                          title: String(localized: GlanceStrings.actionAcknowledge),
                                          options: [],
                                          icon: UNNotificationActionIcon(systemImageName: "checkmark.circle")))
    }
    if offer.silence {
      for id in [GlanceActionID.silence1h, .silence4h, .silence24h] {
        actions.append(UNTextInputNotificationAction(
          identifier: id.rawValue,
          title: String(localized: GlanceStrings.actionSilence(id)),
          options: [.authenticationRequired],
          icon: UNNotificationActionIcon(systemImageName: "bell.slash"),
          textInputButtonTitle: String(localized: GlanceStrings.actionSilenceButton),
          textInputPlaceholder: String(localized: GlanceStrings.rationalePlaceholder)))
      }
    }
    return actions
  }
}

/// Remembers the last settled offer across launches. The system keeps the categories of the previous run, so
/// registering an empty offer while the push identity is still loading would take actions away from notifications that
/// arrive meanwhile, or for good when the launch never finishes starting.
///
/// Concurrency: `@MainActor`.
@MainActor
struct GlanceActionOfferStore {
  /// The defaults key. The value is a list of the offered writes' names.
  static let key = "glance.actionOffer.v1"
  private static let ackName = "ack"
  private static let silenceName = "silence"

  let defaults: UserDefaults

  /// The remembered offer; `.none` when nothing readable is stored.
  func load() -> GlanceActionContributor.Offer {
    let names = defaults.stringArray(forKey: Self.key) ?? []
    return .init(ack: names.contains(Self.ackName), silence: names.contains(Self.silenceName))
  }

  /// Remembers `offer`.
  func save(_ offer: GlanceActionContributor.Offer) {
    guard offer != load() || defaults.object(forKey: Self.key) == nil else { return }
    defaults.set((offer.ack ? [Self.ackName] : []) + (offer.silence ? [Self.silenceName] : []), forKey: Self.key)
  }
}
