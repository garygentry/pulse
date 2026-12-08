import Foundation
import PulseTestSupport
import Testing

@Suite("Secret reveal and extras logging scan", .tags(.sourceScan))
struct SecretRevealScanTests {
  static let roots = ["Packages/PulseKit/Sources", "Packages/PulseApp/Sources", "Pulse"]
  /// The one file allowed to read a secret: the pairing flow, exactly once, when the broker hands it a value.
  static let allowlist: Set<String> = ["Packages/PulseApp/Sources/Notifications/Pairing/PairingFlow.swift"]

  @Test func revealIsOnlyDeclaredNeverCalled() throws {
    var seen = 0
    var allowedCalls: [String: Int] = [:]
    for root in Self.roots {
      for file in try SourceTree.swiftFiles(under: root) {
        seen += 1
        for (i, line) in file.text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
          let l = String(line)
          if l.contains("revealForRedemption("), !l.contains("func revealForRedemption(") {
            if Self.allowlist.contains(file.path) {
              allowedCalls[file.path, default: 0] += 1
            } else {
              Issue.record("\(file.path):\(i + 1): revealForRedemption() is called outside the pairing flow")
            }
          }
          if l.contains(".extras"), l.contains(/(\blogger\.|Logger\.|os_log|\bprint\(|debugPrint\(|NSLog)/) {
            Issue.record("\(file.path):\(i + 1): ConnectLink.extras on a logging line")
          }
        }
      }
    }
    #expect(seen > 0)
    for path in Self.allowlist {
      #expect(allowedCalls[path] == 1, "\(path) must read the secret exactly once")
    }
  }

  /// The broker and the secret type hold values; neither may log, print or persist anything.
  @Test func brokerAndSecretFilesHaveNoLoggerOrPersistence() throws {
    let banned = ["Logger", "os_log", "print(", "debugPrint(", "NSLog", "SecItem", "UserDefaults", "FileManager"]
    for name in ["LinkParameterBroker.swift", "SecretParameter.swift"] {
      let text = try SourceTree.read("Packages/PulseApp/Sources/Onboarding/\(name)")
      #expect(!text.isEmpty)
      for word in banned { #expect(!text.contains(word), "\(name) contains \(word)") }
    }
  }
}
