import Foundation
import PulseKit

/// Whether a list at its cap may have been trimmed by the server.
public enum ListCompleteness {
  /// `cap > 0 && count >= cap`. A list at exactly the cap is marked, because trimmed and exactly-full lists cannot
  /// be told apart. A non-positive cap never marks.
  public static func mayBeIncomplete(count: Int, cap: Int) -> Bool { cap > 0 && count >= cap }
}
