import GlanceCore
import GlanceWidgetsUI
import OSLog
import PulseKit

/// The single writer of the widget refresh records. One actor per extension process serialises the
/// read-modify-write; a lost update between two extension processes is accepted.
actor WidgetRefreshRecorder: WidgetRefreshRecording {
    /// The process-wide recorder.
    static let shared = WidgetRefreshRecorder(files: { GlanceGroupFiles.live() })

    private static let log = Logger.pulse(.glance)
    private let files: @Sendable () -> GlanceGroupFiles?

    init(files: @escaping @Sendable () -> GlanceGroupFiles?) {
        self.files = files
    }

    /// Inserts or replaces `entry` (by selection) in `kind`'s record. A missing container is skipped (the engine
    /// already renders without one); every other failure is logged only.
    func record(kind: GlanceWidgetKind, entry: WidgetRefreshRecord.Entry) async {
        guard let files = files() else { return }
        let current = files.readRefreshRecord(kind: kind.rawValue) ?? WidgetRefreshRecord(kind: kind.rawValue)
        do {
            try files.writeRefreshRecord(current.recording(entry))
        } catch {
            let reason = error == .invalidKind ? "invalidKind" : "write"
            Self.log.error("glance.widget.record.writeFailed reason=\(reason, privacy: .public)")
        }
    }
}
