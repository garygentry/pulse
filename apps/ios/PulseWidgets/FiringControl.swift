import AppIntents
import GlanceWidgetsUI
import SwiftUI
import WidgetKit

/// Control Center control: the active server's firing count; a tap opens its Firing tab (or set-up).
struct FiringControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: GlanceWidgetKind.firingControl.rawValue,
                                   provider: FiringControlProvider()) { content in
            ControlWidgetButton(action: OpenURLIntent(content.url)) {
                FiringControlLabel(content: content)
            }
        }
        .displayName(GlanceWidgetsStrings.controlDisplayName)
        .description(GlanceWidgetsStrings.controlDescription)
    }
}

/// Builds the control's value from the widget cache only. Never throws and never fetches.
struct FiringControlProvider: ControlValueProvider {
    var previewValue: FiringControlContent { .preview }

    func currentValue() async throws -> FiringControlContent {
        await FiringControlContent.make(engine: .live(kind: .firingControl), now: .now)
    }
}
