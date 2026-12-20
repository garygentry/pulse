import ActivityKit
import GlanceWidgetsUI
import SwiftUI
import WidgetKit

/// The followed-alert Live Activity: Lock Screen banner and Dynamic Island. A tap opens the alert's detail on its
/// server (`via=glance`). The Acknowledge button follows the push server's write hint in the app-group mirror,
/// re-read at every render.
struct AlertLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AlertActivityAttributes.self) { context in
            AlertActivityLockScreenView(context: context, ackOffered: ackOffered(context))
                .widgetURL(context.attributes.detailURL)
        } dynamicIsland: { context in
            AlertActivityIsland.make(context: context, ackOffered: ackOffered(context))
                .widgetURL(context.attributes.detailURL)
        }
    }

    /// `LiveActivityAckGate.isOffered` against a synchronous read of the app-group mirror.
    private func ackOffered(_ context: ActivityViewContext<AlertActivityAttributes>) -> Bool {
        LiveActivityAckGate.isOffered(state: context.state, isStale: context.isStale,
                                      attributes: context.attributes,
                                      mirror: GlanceGroupFiles.live()?.readMirror())
    }
}
