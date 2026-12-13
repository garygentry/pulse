import SwiftUI
import WidgetKit

/// The widget extension's entry point. It holds one placeholder widget until the real widgets land, because a
/// `WidgetBundle` needs a non-empty body.
@main
struct PulseWidgetsBundle: WidgetBundle {
    var body: some Widget {
        PlaceholderWidget()
    }
}

/// An empty widget with no user-visible text. It shows nothing and exists only to give the bundle a body.
struct PlaceholderWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PulsePlaceholderWidget", provider: PlaceholderProvider()) { _ in
            EmptyView()
        }
        .supportedFamilies([])
    }
}

struct PlaceholderEntry: TimelineEntry {
    let date: Date
}

struct PlaceholderProvider: TimelineProvider {
    func placeholder(in context: Context) -> PlaceholderEntry {
        PlaceholderEntry(date: .now)
    }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (PlaceholderEntry) -> Void) {
        completion(PlaceholderEntry(date: .now))
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<PlaceholderEntry>) -> Void) {
        completion(Timeline(entries: [PlaceholderEntry(date: .now)], policy: .never))
    }
}
