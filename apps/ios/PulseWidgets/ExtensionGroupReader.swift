import GlanceWidgetsUI

extension GlanceTimelineEngine {
    /// The engine the extension runs: the live app-group files (nil when the container cannot be resolved), the
    /// `PulseClient`-backed fetcher, and the process-wide fetch gate and refresh recorder.
    static func live(kind: GlanceWidgetKind) -> GlanceTimelineEngine {
        GlanceTimelineEngine(kind: kind, files: GlanceGroupFiles.live(), fetcher: PulseWidgetFetcher(),
                             gate: WidgetFetchGate.shared, recorder: WidgetRefreshRecorder.shared)
    }
}
