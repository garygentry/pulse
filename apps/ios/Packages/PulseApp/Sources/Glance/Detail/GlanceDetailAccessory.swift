import ConnectionStore
import Foundation
import GlanceCore
import MonitoringCore
import Monitoring
import PulseKit
import SwiftUI

/// Alert detail's write controls, installed on `MonitoringCoordinator.alertDetailAccessory`.
///
/// Controls render only on the push server; any other server shows earlier write lines, the pending-retry banner
/// and the Follow slot, with a footnote naming why. One `AlertWriteControlsModel` per alert is kept while its
/// server is the one detail shows, or while it has a write in flight or an unread failure, so a failure is still there
/// after switching servers and back.
///
/// Concurrency: `@MainActor`.
@MainActor
public final class GlanceDetailAccessory: AlertDetailAccessoryProvider {
  private let coordinator: WriteCoordinator
  private let credentials: any WriteCredentialSource
  private let clock: @MainActor () -> EstateClock
  private let followContent: (@MainActor (ActiveAlert, ServerID) -> AnyView)?
  private let followDialog: (@MainActor (ActiveAlert, ServerID) -> AnyView)?
  /// Models per alert: those of the server detail last asked about, and others that still have something to report.
  private(set) var models: [AlertKey: AlertWriteControlsModel] = [:]

  /// An accessory writing through `coordinator`. `clock` formats times in the estate's zone; `followContent`
  /// fills the Follow slot (nil: no slot) and `followDialog` presents its dialog.
  public init(coordinator: WriteCoordinator, credentials: any WriteCredentialSource,
              clock: @escaping @MainActor () -> EstateClock,
              followContent: (@MainActor (ActiveAlert, ServerID) -> AnyView)? = nil,
              followDialog: (@MainActor (ActiveAlert, ServerID) -> AnyView)? = nil) {
    self.coordinator = coordinator
    self.credentials = credentials
    self.clock = clock
    self.followContent = followContent
    self.followDialog = followDialog
  }

  /// The write controls for `alert`, keyed by its fingerprint so a different alert gets fresh view state.
  public func accessory(for alert: ActiveAlert, server: ServerID) -> AnyView {
    let model = model(for: alert, server: server)
    return AnyView(
      AlertWriteControls(model: model, alert: alert, clock: clock(), follow: followContent?(alert, server),
                         showsControls: showsControls(on: server))
        .id(alert.fingerprint))
  }

  /// The not-push-server footnote exactly when `server` is not the push server (including while push is off).
  public func footnote(for alert: ActiveAlert, server: ServerID) -> LocalizedStringResource? {
    showsControls(on: server) ? nil : GlanceStrings.detailNotPushServerFootnote
  }

  /// The Expire button under a listed silence, only while silencing is available for the alert.
  public func silenceAccessory(for silence: ActiveSilence, alert: ActiveAlert, server: ServerID) -> AnyView {
    guard offersExpire(alert: alert, server: server) else { return AnyView(EmptyView()) }
    let model = model(for: alert, server: server)
    let index = alert.silencedBy.firstIndex(of: silence.id) ?? 0
    return AnyView(ExpireSilenceButton(model: model, silence: silence, index: index))
  }

  /// Presents the silence form, the expire sheet, the remove-acknowledgement confirmation and the stop-following dialog.
  public func sheetHost(for alert: ActiveAlert, server: ServerID) -> AnyView {
    AnyView(
      WriteSheetHost(model: model(for: alert, server: server), clock: clock())
        .background { followDialog?(alert, server) }
        .id(alert.fingerprint))
  }

  // MARK: Internal

  /// True when `server` is the push server, so write controls may render.
  func showsControls(on server: ServerID) -> Bool {
    credentials.pushServer == server
  }

  /// True when the Expire button is offered under the alert's silences: silencing is available.
  func offersExpire(alert: ActiveAlert, server: ServerID) -> Bool {
    coordinator.availability(for: AlertWriteTarget(alert: alert, server: server)).silence
  }

  /// The cached model for `alert`; asking about another server drops the other servers' models that are done.
  func model(for alert: ActiveAlert, server: ServerID) -> AlertWriteControlsModel {
    if models.contains(where: { $0.key.server != server && $0.value.isDiscardable }) {
      models = models.filter { $0.key.server == server || !$0.value.isDiscardable }
    }
    let key = AlertKey(server: server, fingerprint: alert.fingerprint)
    if let cached = models[key] { return cached }
    let model = AlertWriteControlsModel(target: AlertWriteTarget(alert: alert, server: server),
                                        coordinator: coordinator)
    models[key] = model
    return model
  }
}
