import GlanceWidgetsUI
import WidgetKit

/// Thin adapter over `GlanceTimelineEngine`. Never throws.
struct GlanceTimelineProvider: AppIntentTimelineProvider {
    let kind: GlanceWidgetKind

    /// Synchronous and I/O-free: a fixed placeholder entry.
    func placeholder(in context: Context) -> GlanceEntry {
        .placeholder(at: .now)
    }

    /// Cache only; never touches the network, writes or records.
    func snapshot(for configuration: SelectServerIntent, in context: Context) async -> GlanceEntry {
        await GlanceTimelineEngine.live(kind: kind).snapshot(selection: configuration.selection, now: .now)
    }

    /// The full refresh, including at most one fetch and one refresh record.
    func timeline(for configuration: SelectServerIntent, in context: Context) async -> Timeline<GlanceEntry> {
        await GlanceTimelineEngine.live(kind: kind).timeline(selection: configuration.selection, now: .now)
    }
}
