import SwiftUI

extension View {
  /// The primary-action button: `.borderedProminent` with its label drawn in the system background colour. The accent
  /// fill is dark in light appearance and light in dark appearance, so a background-coloured label keeps readable
  /// contrast in both, where the default white label does not on the light dark-appearance fill.
  public func prominentActionStyle() -> some View {
    buttonStyle(.borderedProminent).foregroundStyle(.background)
  }
}
