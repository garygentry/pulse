import SwiftUI
import WidgetKit

/// The widget extension's entry point: the Home Screen and Lock Screen widgets.
@main
struct PulseWidgetsBundle: WidgetBundle {
    var body: some Widget {
        HomeWidget()
        LockWidget()
    }
}
