#if DEBUG
import Foundation
import OSLog
import PulseKit
import Synchronization

/// Carries one launch's debug arguments to the next launch that has none (a Springboard cold launch from a
/// notification tap, which passes no launch arguments). Debug only.
///
/// The file is consumed by the first argument-less launch, and a launch with any debug flag ignores it, so stale
/// state lasts at most one launch.
public enum DebugStickyArguments {
  private static let location = Mutex<URL?>(nil)

  /// `Library/Caches/PulseDebugStickyArguments.plist` in the app container. Tests set a temporary URL.
  static var fileURL: URL {
    get {
      location.withLock { override in
        override ?? URL.cachesDirectory.appending(path: "PulseDebugStickyArguments.plist")
      }
    }
    set { location.withLock { $0 = newValue } }
  }

  /// The flags never carried: they are one-shot or destructive on a second launch.
  static let notCarried: Set<String> = [
    DebugLaunchArguments.resetStateFlag, DebugLaunchArguments.injectNotificationFlag,
    DebugLaunchArguments.backgroundRefreshNowFlag, DebugLaunchArguments.stickyArgumentsFlag,
    DebugLaunchArguments.injectActionFlag, DebugLaunchArguments.liveActivityUpdateFlag,
  ]

  /// The most values each valued `notCarried` flag takes; up to that many following tokens are dropped with it, each
  /// only while it does not start with `-`.
  static let notCarriedValueCount: [String: Int] = [
    DebugLaunchArguments.injectNotificationFlag: 1,
    DebugLaunchArguments.injectActionFlag: 3,
    DebugLaunchArguments.liveActivityUpdateFlag: 1,
  ]

  /// When `args.stickyArguments`, writes `arguments` (argv minus argv[0]) without the `notCarried` flags and their
  /// values. Otherwise does nothing. A write failure is logged and ignored.
  public static func save(_ arguments: [String], for args: DebugLaunchArguments) {
    guard args.stickyArguments else { return }
    let carried = carriedArguments(arguments)
    do {
      let data = try PropertyListSerialization.data(fromPropertyList: carried, format: .binary, options: 0)
      try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                              withIntermediateDirectories: true)
      try data.write(to: fileURL, options: .atomic)
    } catch {
      Logger.pulse(.store).error("debug.sticky.save-failed count=\(carried.count, privacy: .public)")
    }
  }

  /// The arguments to parse for this launch. When `processArguments` has no debug flag at all and the saved file
  /// exists, returns `[argv0] + saved` and deletes the file (one launch only). Otherwise returns `processArguments`.
  public static func resolve(_ processArguments: [String]) -> [String] {
    let flags = Set(DebugLaunchArguments.allFlags)
    guard !processArguments.dropFirst().contains(where: flags.contains) else { return processArguments }
    let url = fileURL
    guard let data = try? Data(contentsOf: url) else { return processArguments }
    try? FileManager.default.removeItem(at: url)
    guard let saved = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String] else {
      return processArguments
    }
    return Array(processArguments.prefix(1)) + saved
  }

  /// `arguments` without the `notCarried` flags; a valued one also drops its values (never another flag).
  static func carriedArguments(_ arguments: [String]) -> [String] {
    var result: [String] = []
    var i = arguments.startIndex
    while i < arguments.endIndex {
      let argument = arguments[i]
      if notCarried.contains(argument) {
        i = arguments.index(after: i)
        var remaining = notCarriedValueCount[argument] ?? 0
        while remaining > 0, i < arguments.endIndex, !arguments[i].hasPrefix("-") {
          i = arguments.index(after: i)
          remaining -= 1
        }
        continue
      }
      result.append(argument)
      i = arguments.index(after: i)
    }
    return result
  }
}
#endif
