import GlanceWidgetsUI
import SwiftUI
import WidgetKit

/// Home Screen widget: small, medium, large.
struct HomeWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: GlanceWidgetKind.home.rawValue, intent: SelectServerIntent.self,
                               provider: GlanceTimelineProvider(kind: .home)) { entry in
            HomeWidgetView(entry: entry)
        }
        .configurationDisplayName(GlanceWidgetsStrings.homeDisplayName)
        .description(GlanceWidgetsStrings.homeDescription)
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}
