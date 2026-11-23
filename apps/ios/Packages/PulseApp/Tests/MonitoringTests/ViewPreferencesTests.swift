import ConnectionStore
import Foundation
import MonitoringCore
import Testing
@testable import Monitoring

@MainActor
@Suite("ViewPreferences")
struct ViewPreferencesTests {
  @Test("Keys are the documented strings")
  func keys() {
    #expect(ViewPreferences.overviewKey == "monitoring.overview.v1")
    #expect(ViewPreferences.collapsedKey(Fixtures.aID) == "monitoring.overview.collapsed.v1." + Fixtures.aID.description)
    #expect(ViewPreferences.collapsedKey(Fixtures.bID)
      == "monitoring.overview.collapsed.v1.66666666-7777-8888-9999-AAAAAAAAAAAA")
    #expect(ViewPreferences.maxCollapsedIDs == 256)
    #expect(ViewPreferences.maxIDLength == 512)
  }

  @Test("Missing values read as the defaults")
  func defaults() {
    TestDefaults.with { store in
      let preferences = ViewPreferences(defaults: store.defaults)
      #expect(preferences.overview == ViewPreferences.Overview(formatVersion: 1, groupBy: .class, sortBy: .status))
      #expect(preferences.collapsed(for: Fixtures.aID).isEmpty)
    }
  }

  @Test("Overview and collapsed groups round-trip, across instances")
  func roundTrip() {
    TestDefaults.with { store in
      let preferences = ViewPreferences(defaults: store.defaults)
      preferences.overview = .init(formatVersion: 1, groupBy: .name, sortBy: .class)
      preferences.setCollapsed(["status:critical", "class:managed-linux"], for: Fixtures.aID)
      let reread = ViewPreferences(defaults: store.defaults)
      #expect(reread.overview == .init(formatVersion: 1, groupBy: .name, sortBy: .class))
      #expect(reread.collapsed(for: Fixtures.aID) == ["status:critical", "class:managed-linux"])
      #expect(reread.collapsed(for: Fixtures.bID).isEmpty)
    }
  }

  @Test("Writing the overview forces formatVersion 1")
  func formatVersionForced() {
    TestDefaults.with { store in
      let preferences = ViewPreferences(defaults: store.defaults)
      preferences.overview = .init(formatVersion: 9, groupBy: .status, sortBy: .name)
      #expect(preferences.overview == .init(formatVersion: 1, groupBy: .status, sortBy: .name))
    }
  }

  @Test("Corrupt overview data reads as defaults and removes the key")
  func corruptOverview() {
    TestDefaults.with { store in
      store.defaults.set(Data("not json".utf8), forKey: ViewPreferences.overviewKey)
      let preferences = ViewPreferences(defaults: store.defaults)
      #expect(preferences.overview == .defaults)
      #expect(store.defaults.object(forKey: ViewPreferences.overviewKey) == nil)
    }
  }

  @Test("A non-Data overview value reads as defaults and removes the key")
  func wrongTypeOverview() {
    TestDefaults.with { store in
      store.defaults.set("class", forKey: ViewPreferences.overviewKey)
      let preferences = ViewPreferences(defaults: store.defaults)
      #expect(preferences.overview == .defaults)
      #expect(store.defaults.object(forKey: ViewPreferences.overviewKey) == nil)
    }
  }

  @Test("formatVersion 2 reads as defaults and removes the key")
  func futureFormatVersion() {
    TestDefaults.with { store in
      store.defaults.set(Data(#"{"formatVersion":2,"groupBy":"name","sortBy":"name"}"#.utf8),
                         forKey: ViewPreferences.overviewKey)
      let preferences = ViewPreferences(defaults: store.defaults)
      #expect(preferences.overview == .defaults)
      #expect(store.defaults.object(forKey: ViewPreferences.overviewKey) == nil)
    }
  }

  @Test("An unknown groupBy value reads as defaults and removes the key")
  func unknownMode() {
    TestDefaults.with { store in
      store.defaults.set(Data(#"{"formatVersion":1,"groupBy":"zone","sortBy":"name"}"#.utf8),
                         forKey: ViewPreferences.overviewKey)
      let preferences = ViewPreferences(defaults: store.defaults)
      #expect(preferences.overview == .defaults)
      #expect(store.defaults.object(forKey: ViewPreferences.overviewKey) == nil)
    }
  }

  @Test("Corrupt collapsed data reads as empty and removes the key")
  func corruptCollapsed() {
    TestDefaults.with { store in
      let key = ViewPreferences.collapsedKey(Fixtures.aID)
      store.defaults.set(Data(#"{"a":1}"#.utf8), forKey: key)
      let preferences = ViewPreferences(defaults: store.defaults)
      #expect(preferences.collapsed(for: Fixtures.aID).isEmpty)
      #expect(store.defaults.object(forKey: key) == nil)
    }
  }

  @Test("257 stored ids are rejected whole: key removed, empty set")
  func tooManyIDs() throws {
    try TestDefaults.with { store in
      let key = ViewPreferences.collapsedKey(Fixtures.aID)
      let ids = (0..<257).map { "status:\($0)" }
      store.defaults.set(try JSONEncoder().encode(ids), forKey: key)
      let preferences = ViewPreferences(defaults: store.defaults)
      #expect(preferences.collapsed(for: Fixtures.aID).isEmpty)
      #expect(store.defaults.object(forKey: key) == nil)
    }
  }

  @Test("256 stored ids are accepted")
  func exactlyMaxIDs() throws {
    try TestDefaults.with { store in
      let ids = (0..<256).map { "status:\($0)" }
      store.defaults.set(try JSONEncoder().encode(ids), forKey: ViewPreferences.collapsedKey(Fixtures.aID))
      let preferences = ViewPreferences(defaults: store.defaults)
      #expect(preferences.collapsed(for: Fixtures.aID).count == 256)
    }
  }

  @Test("One 513-UTF-16-unit id rejects the whole list: key removed, empty set")
  func overlongID() throws {
    try TestDefaults.with { store in
      let key = ViewPreferences.collapsedKey(Fixtures.aID)
      // "é" is one UTF-16 unit but two UTF-8 bytes: 513 units, 1026 bytes.
      let long = String(repeating: "é", count: 513)
      #expect(long.utf16.count == 513)
      store.defaults.set(try JSONEncoder().encode(["status:ok", long]), forKey: key)
      let preferences = ViewPreferences(defaults: store.defaults)
      #expect(preferences.collapsed(for: Fixtures.aID).isEmpty)
      #expect(store.defaults.object(forKey: key) == nil)
    }
  }

  @Test("A 512-UTF-16-unit id is accepted even when longer than 512 UTF-8 bytes")
  func maxLengthCountsUTF16() throws {
    try TestDefaults.with { store in
      let long = String(repeating: "é", count: 512)
      store.defaults.set(try JSONEncoder().encode([long]), forKey: ViewPreferences.collapsedKey(Fixtures.aID))
      let preferences = ViewPreferences(defaults: store.defaults)
      #expect(preferences.collapsed(for: Fixtures.aID) == [long])
    }
  }

  @Test("setCollapsed with a rejected set leaves the stored value")
  func rejectedSetNoWrite() {
    TestDefaults.with { store in
      let preferences = ViewPreferences(defaults: store.defaults)
      preferences.setCollapsed(["status:ok"], for: Fixtures.aID)
      let before = store.defaults.data(forKey: ViewPreferences.collapsedKey(Fixtures.aID))
      preferences.setCollapsed(Set((0..<257).map { "status:\($0)" }), for: Fixtures.aID)
      preferences.setCollapsed(["status:ok", ""], for: Fixtures.aID)
      preferences.setCollapsed([String(repeating: "x", count: 513)], for: Fixtures.aID)
      #expect(store.defaults.data(forKey: ViewPreferences.collapsedKey(Fixtures.aID)) == before)
      #expect(preferences.collapsed(for: Fixtures.aID) == ["status:ok"])
    }
  }

  @Test("setCollapsed with an empty set removes the key")
  func emptySetRemoves() {
    TestDefaults.with { store in
      let preferences = ViewPreferences(defaults: store.defaults)
      preferences.setCollapsed(["status:ok"], for: Fixtures.aID)
      preferences.setCollapsed([], for: Fixtures.aID)
      #expect(store.defaults.object(forKey: ViewPreferences.collapsedKey(Fixtures.aID)) == nil)
    }
  }

  @Test("reconcile keeps stored ∩ existing and writes only on change")
  func reconcile() throws {
    try TestDefaults.with { store in
      let key = ViewPreferences.collapsedKey(Fixtures.aID)
      let preferences = ViewPreferences(defaults: store.defaults)
      preferences.setCollapsed(["class:managed-linux", "status:critical", "name:gone"], for: Fixtures.aID)
      preferences.reconcile(server: Fixtures.aID, existing: ["class:managed-linux", "status:critical", "status:ok"])
      #expect(preferences.collapsed(for: Fixtures.aID) == ["class:managed-linux", "status:critical"])

      // Nothing dropped: no write. A marker value that decodes to the same set proves the bytes were untouched.
      let marker = try JSONEncoder().encode(["status:critical", "class:managed-linux"])
      store.defaults.set(marker, forKey: key)
      preferences.reconcile(server: Fixtures.aID, existing: ["class:managed-linux", "status:critical"])
      #expect(store.defaults.data(forKey: key) == marker)

      preferences.reconcile(server: Fixtures.aID, existing: [])
      #expect(store.defaults.object(forKey: key) == nil)
    }
  }

  @Test("The removal participant removes only that server's collapsed key")
  func participantRemovesOnlyItsKey() async {
    let store = TestDefaults()
    defer { store.defaults.removePersistentDomain(forName: store.suiteName) }
    let preferences = ViewPreferences(defaults: store.defaults)
    preferences.overview = .init(formatVersion: 1, groupBy: .name, sortBy: .name)
    preferences.setCollapsed(["status:ok"], for: Fixtures.aID)
    preferences.setCollapsed(["status:critical"], for: Fixtures.bID)

    let suiteName = store.suiteName
    let participant = PreferencesRemovalParticipant(defaults: { UserDefaults(suiteName: suiteName) ?? .init() })
    await participant.prepareForRemoval(of: Fixtures.aID)

    #expect(store.defaults.object(forKey: ViewPreferences.collapsedKey(Fixtures.aID)) == nil)
    #expect(store.defaults.object(forKey: ViewPreferences.overviewKey) != nil)
    #expect(preferences.overview == .init(formatVersion: 1, groupBy: .name, sortBy: .name))
    #expect(preferences.collapsed(for: Fixtures.bID) == ["status:critical"])
  }
}
