import Foundation

/// A cache entry captured before a request is sent, so a 304 can be answered even if another call changed the cache
/// while this one was suspended (actor reentrancy).
struct CacheSnapshot<Value: Sendable>: Sendable {
  /// The ETag sent as `If-None-Match`.
  let etag: String
  /// The value that ETag identifies.
  let value: Value
}

/// In-memory ETag cache for the four current views. Owned by one `PulseClient` and isolated to it;
/// it dies with the client, so nothing outlives the process or a server switch. Never persisted.
///
/// Keyed by `ViewKind`. Each view maps to exactly one payload type, so a type mismatch on read cannot happen in
/// practice; if it did, the entry is treated as absent.
///
/// The ETag is stored verbatim (including quotes and any `W/` prefix) and sent back verbatim.
struct ConditionalCache: Sendable {
  private struct Entry: Sendable {
    let etag: String
    let value: any Sendable
  }
  private var entries: [ViewKind: Entry] = [:]

  /// The stored entry for `view`, typed, or `nil`.
  func snapshot<Value: Sendable>(for view: ViewKind, as _: Value.Type) -> CacheSnapshot<Value>? {
    guard let entry = entries[view], let value = entry.value as? Value else { return nil }
    return CacheSnapshot(etag: entry.etag, value: value)
  }

  /// Applies a decoded 200: stores `(etag, value)` when an ETag is present and non-empty, otherwise **removes** the
  /// entry so the next request is unconditional (overview before the server's first cycle).
  mutating func record<Value: Sendable>(_ value: Value, etag: String?, for view: ViewKind) {
    if let etag, !etag.isEmpty {
      entries[view] = Entry(etag: etag, value: value)
    } else {
      entries[view] = nil
    }
  }

  /// Removes the entry for `view`.
  mutating func clear(_ view: ViewKind) { entries[view] = nil }

  /// The number of stored entries (tests).
  var count: Int { entries.count }
}
