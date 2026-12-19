import OSLog
import Testing
import PulseKit

@Suite struct LoggingTests {
  @Test("Log categories are the fixed set, named by their raw values")
  func categories() {
    #expect(LogCategory.allCases.map(\.rawValue) == [
      "connection", "handshake", "stream", "client", "store", "onboarding", "routing", "monitoring",
      "notifications", "glance",
    ])
    #expect(LogCategory.allCases.last == .glance)
  }

  @Test("A logger is available for every category")
  func loggerPerCategory() {
    for category in LogCategory.allCases {
      Logger.pulse(category).debug("logging.selftest category=\(category.rawValue, privacy: .public)")
    }
  }
}
