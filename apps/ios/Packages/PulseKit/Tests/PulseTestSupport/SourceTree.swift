import Foundation

/// Locates the apps/ios source directories for source-scan tests. Placeholder.
public enum SourceTree {
  /// The apps/ios directory, derived from this file's location.
  public static func appRoot(filePath: String = #filePath) -> URL {
    URL(fileURLWithPath: filePath)
      .deletingLastPathComponent()  // PulseTestSupport
      .deletingLastPathComponent()  // Tests
      .deletingLastPathComponent()  // PulseKit
      .deletingLastPathComponent()  // Packages
      .deletingLastPathComponent()  // apps/ios
  }
}
