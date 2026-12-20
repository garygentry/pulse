import Foundation
import PulseTestSupport
import Testing

/// The notification service extension is a pass-through: it reloads the widget timelines first, then hands the
/// system the original content exactly once, and never reaches the network, the app group or the Keychain.
@Suite("Notification service extension (source scan)")
struct NotificationServiceSourceTests {
  static let path = "PulseNotificationService/NotificationService.swift"

  /// The file's code with whole-line and trailing `//` comments removed.
  private func code() throws -> String {
    try SourceTree.read(Self.path)
      .split(separator: "\n", omittingEmptySubsequences: false)
      .map { line -> Substring in
        guard let range = line.range(of: "//") else { return line }
        return line[..<range.lowerBound]
      }
      .joined(separator: "\n")
  }

  private func offset(of needle: String, in text: String) throws -> String.Index {
    try #require(text.range(of: needle), "\(needle) not found in \(Self.path)").lowerBound
  }

  /// The body of `name` from its declaration to the next top-level-member closing brace.
  private func body(of name: String, in text: String) throws -> Substring {
    let start = try offset(of: name, in: text)
    let rest = text[start...]
    let end = rest.range(of: "\n  }\n")?.upperBound ?? rest.endIndex
    return rest[..<end]
  }

  @Test("The handler receives request.content itself, never a copy or new content")
  func passesOriginalContentUnchanged() throws {
    let text = try code()
    #expect(text.contains("pending = (contentHandler, request.content)"))
    #expect(text.contains("next.handler(next.content)"))
    for banned in ["mutableCopy", "UNMutableNotificationContent", "UNNotificationContent("] {
      #expect(!text.contains(banned), "\(banned) found in \(Self.path)")
    }
    // The only handler calls go through deliver().
    #expect(!text.contains("contentHandler("))
  }

  @Test("The widget timelines are reloaded before the handler is called")
  func reloadsBeforeHandler() throws {
    let text = try code()
    let didReceive = try body(of: "override func didReceive(", in: text)
    let reload = try #require(didReceive.range(of: "WidgetCenter.shared.reloadAllTimelines()"))
    let deliver = try #require(didReceive.range(of: "deliver()"))
    #expect(reload.lowerBound < deliver.lowerBound)
  }

  @Test("Both overrides reach deliver()")
  func bothOverridesDeliver() throws {
    let text = try code()
    #expect(try body(of: "override func didReceive(", in: text).contains("deliver()"))
    #expect(try body(of: "override func serviceExtensionTimeWillExpire()", in: text).contains("deliver()"))
    let deliverBody = try body(of: "private func deliver()", in: text)
    #expect(deliverBody.contains("pending = nil"), "deliver() must clear the pending pair so it runs once")
  }

  @Test("No network, app-group or Keychain access")
  func noNetworkGroupOrKeychainAccess() throws {
    let text = try code()
    for banned in ["URLSession", "PulseClient", "UserDefaults", "FileManager", "SecItem", "containerURL",
                   "Data(contentsOf:"] {
      #expect(!text.contains(banned), "\(banned) found in \(Self.path)")
    }
  }

  @Test("Imports only Foundation, OSLog, PulseKit, UserNotifications and WidgetKit")
  func importsOnlyAllowedModules() throws {
    let text = try code()
    let imports = Set(text.split(separator: "\n").compactMap { line -> String? in
      let words = line.split(separator: " ").filter { !$0.hasPrefix("@") }
      guard words.first == "import", words.count >= 2 else { return nil }
      return String(words[1])
    })
    #expect(imports == ["Foundation", "OSLog", "PulseKit", "UserNotifications", "WidgetKit"])
  }
}
