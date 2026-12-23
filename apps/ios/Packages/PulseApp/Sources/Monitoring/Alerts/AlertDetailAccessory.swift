import ConnectionStore
import PulseKit
import SwiftUI

/// Adds controls to alert detail without Monitoring knowing what they do. The app's composition sets one provider on
/// `MonitoringCoordinator.alertDetailAccessory`; with none, alert detail is read-only.
///
/// The provider is consulted only for an alert in current data, never for last-seen content shown under the
/// no-longer-active banner.
@MainActor
public protocol AlertDetailAccessoryProvider: AnyObject {
  /// Views placed directly after the acknowledgement section. Called only for an alert in current data.
  func accessory(for alert: ActiveAlert, server: ServerID) -> AnyView
  /// A footnote shown under the accessory views, or nil for none.
  func footnote(for alert: ActiveAlert, server: ServerID) -> LocalizedStringResource?
  /// Views placed under one listed silence row, inside its border. The default adds nothing.
  func silenceAccessory(for silence: ActiveSilence, alert: ActiveAlert, server: ServerID) -> AnyView
  /// An invisible view that presents the accessory's sheets. Detail keeps it outside its lazy content, so a sheet
  /// stays open (with what was typed in it) when the accessory's own row is unloaded, for example by a text size
  /// change. The default presents nothing.
  func sheetHost(for alert: ActiveAlert, server: ServerID) -> AnyView
}

extension AlertDetailAccessoryProvider {
  /// Adds nothing under a silence row.
  public func silenceAccessory(for silence: ActiveSilence, alert: ActiveAlert, server: ServerID) -> AnyView {
    AnyView(EmptyView())
  }

  /// Presents nothing.
  public func sheetHost(for alert: ActiveAlert, server: ServerID) -> AnyView { AnyView(EmptyView()) }
}
