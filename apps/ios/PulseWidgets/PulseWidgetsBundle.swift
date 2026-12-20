import SwiftUI
import WidgetKit

/// The widget extension's entry point: the Home Screen and Lock Screen widgets and the
/// Control Center firing control, and the followed-alert Live Activity.
@main
struct PulseWidgetsBundle: WidgetBundle {
    var body: some Widget {
        HomeWidget()
        LockWidget()
        FiringControl()
        AlertLiveActivity()
    }
}
