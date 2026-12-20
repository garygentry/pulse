import Foundation

/// Locates the app-group container shared by the app, the widget extension and the notification service extension.
/// Foundation only, so every process resolves the container the same way.
///
/// On unsigned Debug simulator builds the simulated entitlements carry the group, so the app and the widget extension
/// resolve `.entitlement` (both get the same directory). The two DEBUG fallbacks exist for a process whose entitlement
/// lookup returns nil there; Release builds only ever produce `.entitlement`.
public enum GroupContainer {
  /// Info.plist key holding `$(PULSE_APP_GROUP)` in all three targets.
  public static let infoPlistKey = "PulseAppGroup"

  #if DEBUG
  /// DEBUG fallback: an absolute directory path set in the process environment.
  public static let simulatorPathEnvironmentKey = "PULSE_SIM_GROUP_PATH"
  /// Set by the simulator runtime for every process of a simulated device, including extensions.
  public static let simulatorSharedResourcesKey = "SIMULATOR_SHARED_RESOURCES_DIRECTORY"
  #endif

  /// How the container was found. Logged `.public` by kind; the URL is never logged.
  public enum Resolution: Sendable, Equatable {
    /// `FileManager.containerURL(forSecurityApplicationGroupIdentifier:)`. The only kind in Release.
    case entitlement(URL)
    /// DEBUG only: the environment path fallback. Declared in Release but never produced there.
    case debugEnvironment(URL)
    /// DEBUG only: the simulator's shared resources directory fallback. Declared in Release but never produced there.
    case debugSimulatorShared(URL)

    /// The container directory.
    public var url: URL {
      switch self {
      case .entitlement(let url), .debugEnvironment(let url), .debugSimulatorShared(let url): url
      }
    }

    /// `"entitlement"`, `"debugEnvironment"` or `"debugSimulatorShared"`.
    public var kind: String {
      switch self {
      case .entitlement: "entitlement"
      case .debugEnvironment: "debugEnvironment"
      case .debugSimulatorShared: "debugSimulatorShared"
      }
    }
  }

  /// The group id from `bundle`'s Info.plist. Nil when absent, empty, or still the unexpanded `$(PULSE_APP_GROUP)`.
  public static func groupIdentifier(bundle: Bundle = .main) -> String? {
    groupIdentifier(infoValue: bundle.object(forInfoDictionaryKey: infoPlistKey))
  }

  /// The group id from a raw Info.plist value (the testable half of `groupIdentifier(bundle:)`).
  static func groupIdentifier(infoValue: Any?) -> String? {
    guard let value = infoValue as? String else { return nil }
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    // `$(` means the build setting (e.g. `$(PULSE_APP_GROUP)`) was never expanded.
    guard !trimmed.isEmpty, !trimmed.contains("$(") else { return nil }
    return trimmed
  }

  /// Resolves the container. Nil when no rule applies.
  /// - Parameters:
  ///   - groupIdentifier: from `groupIdentifier(bundle:)`.
  ///   - containerURL: `FileManager.default.containerURL(forSecurityApplicationGroupIdentifier:)` in production;
  ///     injected in tests.
  ///   - environment: `ProcessInfo.processInfo.environment` in production.
  public static func resolve(
    groupIdentifier: String?,
    containerURL: (String) -> URL? = { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) },
    environment: [String: String] = ProcessInfo.processInfo.environment
  ) -> Resolution? {
    guard let groupIdentifier else { return nil }
    if let url = containerURL(groupIdentifier) { return .entitlement(url) }
    #if DEBUG
    if let path = environment[simulatorPathEnvironmentKey], isSafeAbsolutePath(path) {
      return .debugEnvironment(URL(filePath: path, directoryHint: .isDirectory))
    }
    if let path = environment[simulatorSharedResourcesKey], isSafeAbsolutePath(path) {
      let base = URL(filePath: path, directoryHint: .isDirectory)
      return .debugSimulatorShared(
        base.appending(path: "PulseAppGroup", directoryHint: .isDirectory)
          .appending(path: groupIdentifier, directoryHint: .isDirectory))
    }
    #endif
    return nil
  }

  /// An absolute path (starts with `/`) with no `..` component.
  static func isSafeAbsolutePath(_ path: String) -> Bool {
    path.hasPrefix("/") && !path.split(separator: "/").contains("..")
  }
}

/// A versioned file in the container. An unknown `formatVersion` reads as "no data".
public protocol GroupVersionedFile: Codable, Sendable {
  /// The only version this build reads and writes.
  static var formatVersion: Int { get }
}

extension GroupMirror: GroupVersionedFile {}
extension FollowsMirror: GroupVersionedFile {}
extension GlanceSnapshot: GroupVersionedFile {}

/// The result of reading one file.
public enum GroupFileRead<Value: Sendable>: Sendable {
  /// The decoded value.
  case value(Value)
  /// No file.
  case missing
  /// The file's `formatVersion` is not this build's (nil when it could not be read as an integer).
  case unknownVersion(Int?)
  /// The bytes did not decode.
  case undecodable

  /// The value, or nil for every other case.
  public var value: Value? {
    if case .value(let value) = self { return value }
    return nil
  }
}

extension GroupFileRead: Equatable where Value: Equatable {}

/// A group file failure. Carries no path and no content.
public enum GroupFileError: Error, Sendable, Equatable {
  /// No container (resolution returned nil).
  case containerUnavailable
  /// Encoding failed (a programmer error).
  case encodeFailed
  /// `Data.write` or directory creation failed with this `NSError.code`.
  case writeFailed(code: Int)
  /// `FileManager.removeItem` failed with this code (`NSFileNoSuchFileError` is success).
  case deleteFailed(code: Int)
}

/// The single encoder, decoder and writer for every group file (app and extensions).
public enum GroupFiles {
  private struct Probe: Decodable {
    let formatVersion: Int
  }

  /// Present only to tell "version is not an integer" apart from "no version key".
  private struct LooseProbe: Decodable {
    let formatVersion: JSONValueProbe?
  }

  private enum JSONValueProbe: Decodable {
    case present
    init(from decoder: any Decoder) throws { self = .present }
  }

  /// Sorted keys, no escaped slashes, dates as seconds since 1970 (as `servers.v1`). This is the one date strategy
  /// for every group file.
  public static func encode<T: GroupVersionedFile>(_ value: T) throws(GroupFileError) -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    encoder.dateEncodingStrategy = .secondsSince1970
    do {
      return try encoder.encode(value)
    } catch {
      throw .encodeFailed
    }
  }

  /// Probes `formatVersion` first, then decodes.
  public static func decode<T: GroupVersionedFile>(_ type: T.Type, from data: Data) -> GroupFileRead<T> {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .secondsSince1970
    guard let probe = try? decoder.decode(Probe.self, from: data) else {
      if let loose = try? decoder.decode(LooseProbe.self, from: data), loose.formatVersion != nil {
        return .unknownVersion(nil)
      }
      return .undecodable
    }
    guard probe.formatVersion == T.formatVersion else { return .unknownVersion(probe.formatVersion) }
    guard let value = try? decoder.decode(T.self, from: data) else { return .undecodable }
    return .value(value)
  }

  /// Reads `url`; a missing file is `.missing`, and any other read error is `.undecodable`.
  public static func read<T: GroupVersionedFile>(_ type: T.Type, at url: URL) -> GroupFileRead<T> {
    let data: Data
    do {
      data = try Data(contentsOf: url)
    } catch {
      return isNoSuchFile(error) ? .missing : .undecodable
    }
    return decode(type, from: data)
  }

  /// Creates the parent directories (protection `completeUntilFirstUserAuthentication`), then writes with
  /// `[.atomic, .completeFileProtectionUntilFirstUserAuthentication]`.
  public static func write(_ data: Data, to url: URL) throws(GroupFileError) {
    do {
      try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
        attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
      try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    } catch {
      throw .writeFailed(code: (error as NSError).code)
    }
  }

  /// Removes `url`; a missing file is success.
  public static func delete(at url: URL) throws(GroupFileError) {
    do {
      try FileManager.default.removeItem(at: url)
    } catch {
      if isNoSuchFile(error) { return }
      throw .deleteFailed(code: (error as NSError).code)
    }
  }

  private static func isNoSuchFile(_ error: any Error) -> Bool {
    let ns = error as NSError
    if ns.domain == NSCocoaErrorDomain,
       ns.code == NSFileNoSuchFileError || ns.code == NSFileReadNoSuchFileError {
      return true
    }
    if ns.domain == NSPOSIXErrorDomain, ns.code == Int(ENOENT) { return true }
    if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError,
       underlying.domain == NSPOSIXErrorDomain, underlying.code == Int(ENOENT) {
      return true
    }
    return false
  }
}
