import AppShell
import SwiftUI

/// Series colours for history charts. The one place in Monitoring that reads tones directly: a series colour is not a
/// status, so it cannot come from `StatusTables`. Series are also told apart by symbol and legend label, so colour is
/// never the only cue.
enum ChartPalette {
  /// Tone foregrounds, cycled across series in order.
  static var series: [Color] {
    [Tone.info.foreground, Tone.pending.foreground, Tone.neutral.foreground, Tone.ok.foreground]
  }
}
