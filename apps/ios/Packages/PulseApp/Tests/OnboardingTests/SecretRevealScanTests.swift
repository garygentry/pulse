import Foundation
import PulseTestSupport
import Testing

@Suite("Secret reveal and extras logging scan", .tags(.sourceScan))
struct SecretRevealScanTests {
  static let roots = ["Packages/PulseKit/Sources", "Packages/PulseApp/Sources", "Pulse"]

  @Test func revealIsOnlyDeclaredNeverCalled() throws {
    var seen = 0
    for root in Self.roots {
      for file in try SourceTree.swiftFiles(under: root) {
        seen += 1
        for (i, line) in file.text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
          let l = String(line)
          if l.contains("revealForRedemption("), !l.contains("func revealForRedemption(") {
            Issue.record("\(file.path):\(i + 1): revealForRedemption() is called; no foundation code may read a secret")
          }
          if l.contains(".extras"), l.contains(/(\blogger\.|Logger\.|os_log|\bprint\(|debugPrint\(|NSLog)/) {
            Issue.record("\(file.path):\(i + 1): ConnectLink.extras on a logging line")
          }
        }
      }
    }
    #expect(seen > 0)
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
