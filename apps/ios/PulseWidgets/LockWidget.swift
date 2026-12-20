import GlanceWidgetsUI
import SwiftUI
import WidgetKit

/// Lock Screen widget: circular, rectangular, inline. Also shown in StandBy, where the system picks accessory families.
struct LockWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: GlanceWidgetKind.lock.rawValue, intent: SelectServerIntent.self,
                               provider: GlanceTimelineProvider(kind: .lock)) { entry in
            LockWidgetView(entry: entry)
        }
        .configurationDisplayName(GlanceWidgetsStrings.lockDisplayName)
        .description(GlanceWidgetsStrings.lockDescription)
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}
