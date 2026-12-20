import Foundation

/// The last refresh of each configuration of one widget kind. Non-secret. Single writer: the widget extension.
public struct WidgetRefreshRecord: Codable, Sendable, Equatable {
  /// Bump on an incompatible change; an unknown value reads as "no data".
  public static let formatVersion = 1
  /// Most configurations kept per kind; the oldest `lastRefreshAt` is dropped first.
  public static let maxEntries = 8

  /// `^[A-Za-z0-9._-]{1,64}$`, excluding `.` and `..`: the WidgetKit `kind` string, also the file-name stem.
  public static func isValidKind(_ kind: String) -> Bool {
    guard kind != ".", kind != "..", (1...64).contains(kind.utf8.count) else { return false }
    return kind.utf8.allSatisfy { byte in
      switch byte {
      case UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "a")...UInt8(ascii: "z"),
           UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "."), UInt8(ascii: "_"), UInt8(ascii: "-"):
        true
      default:
        false
      }
    }
  }

  /// A closed summary of the `WidgetState` shown, with no payload.
  public enum StateSummary: String, Codable, Sendable, CaseIterable {
    case notSetUp, serverRemoved, loading, incompatible, unreachable, alertDataNotCurrent, stale, current

    /// The summary of `state`.
    public init(_ state: WidgetState) {
      switch state {
      case .notSetUp: self = .notSetUp
      case .serverRemoved: self = .serverRemoved
      case .loading: self = .loading
      case .incompatible: self = .incompatible
      case .unreachable: self = .unreachable
      case .alertDataNotCurrent: self = .alertDataNotCurrent
      case .stale: self = .stale
      case .current: self = .current
      }
    }
  }

  /// One configuration's last refresh.
  public struct Entry: Codable, Sendable, Equatable {
    /// What the configuration asks for.
    public var selection: WidgetServerSelection
    /// The server it resolved to at refresh time; nil for `notSetUp`, or `serverRemoved` with no key.
    public var server: GlanceServerKey?
    /// When the timeline provider last produced an entry for this configuration.
    public var lastRefreshAt: Date
    /// What it showed.
    public var lastState: StateSummary
    /// Time of the snapshot's last successful fetch, if any (lets diagnostics show data age separately).
    public var dataFetchedAt: Date?

    /// Memberwise.
    public init(selection: WidgetServerSelection, server: GlanceServerKey?, lastRefreshAt: Date,
                lastState: StateSummary, dataFetchedAt: Date?) {
      self.selection = selection
      self.server = server
      self.lastRefreshAt = lastRefreshAt
      self.lastState = lastState
      self.dataFetchedAt = dataFetchedAt
    }
  }

  /// Always `WidgetRefreshRecord.formatVersion` when written by this build.
  public var formatVersion: Int
  /// The widget kind.
  public var kind: String
  /// At most `maxEntries`, newest first.
  public var entries: [Entry]

  /// Memberwise; `formatVersion` defaults to this build's version.
  public init(formatVersion: Int = WidgetRefreshRecord.formatVersion, kind: String, entries: [Entry] = []) {
    self.formatVersion = formatVersion
    self.kind = kind
    self.entries = entries
  }

  /// `self` with `entry` inserted or replacing the entry for the same `selection`, sorted newest first, trimmed to
  /// `maxEntries`.
  public func recording(_ entry: Entry) -> WidgetRefreshRecord {
    var next = self
    var kept = entries.filter { $0.selection != entry.selection }
    kept.append(entry)
    kept.sort { $0.lastRefreshAt > $1.lastRefreshAt }
    next.entries = Array(kept.prefix(Self.maxEntries))
    return next
  }
}

extension WidgetRefreshRecord: GroupVersionedFile {}
