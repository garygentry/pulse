import Foundation
import GlanceCore
import Testing
import PulseTestSupport

/// The detail write views carry every accessibility identifier the UI tests and audits query, spelled exactly.
@Suite("Write control accessibility identifiers (source scan)")
struct WriteControlsIdentifierTests {
  static let directory = "Packages/PulseApp/Sources/Glance/Detail"

  /// Fixed identifiers, each written as a string literal in the views.
  static let fixed = [
    "glance.write.controls", "glance.write.ack", "glance.write.ack.noteToggle", "glance.write.ack.note",
    "glance.write.ack.noteCount", "glance.write.removeAck", "glance.write.removeAck.confirm", "glance.write.silence",
    "glance.write.unavailable", "glance.write.pendingRetry", "glance.write.pendingRetry.retry",
    "glance.expire.reason", "glance.expire.confirm", "glance.expire.cancel",
    "glance.silenceForm.root", "glance.silenceForm.preset.1h", "glance.silenceForm.preset.4h",
    "glance.silenceForm.preset.24h", "glance.silenceForm.preset.custom", "glance.silenceForm.customEnd",
    "glance.silenceForm.endsAt", "glance.silenceForm.addMatcher", "glance.silenceForm.rationale",
    "glance.silenceForm.rationaleCount", "glance.silenceForm.submit", "glance.silenceForm.cancel",
    "glance.follow.slot",
  ]

  /// Templated identifiers, as their interpolated source form.
  static let templated = [
    #"glance.write.\(kind.rawValue).status"#, #"glance.write.\(kind.rawValue).retry"#,
    #"glance.write.\(kind.rawValue).dismiss"#, #"glance.write.expire.\(index)"#,
    #"glance.silenceForm.chip.\(name)"#, #"glance.silenceForm.chip.\(name).remove"#,
    #"glance.silenceForm.validation.\(rule)"#,
  ]

  static func source() throws -> String {
    try SourceTree.swiftFiles(under: directory).map(\.text).joined(separator: "\n")
  }

  @Test("Every fixed identifier is present", arguments: fixed)
  func fixedIdentifier(_ id: String) throws {
    #expect(try Self.source().contains("\"\(id)\""), "missing identifier \(id)")
  }

  @Test("Every templated identifier is present", arguments: templated)
  func templatedIdentifier(_ id: String) throws {
    #expect(try Self.source().contains("\"\(id)\""), "missing identifier \(id)")
  }

  @Test func kindRawValuesMatchTheIdentifierGrammar() {
    #expect([AlertWriteKind.ack, .removeAck, .silence, .expireSilence].map(\.rawValue)
      == ["ack", "removeAck", "silence", "expireSilence"])
  }

  @Test func viewsExist() throws {
    let text = try Self.source()
    for view in ["struct AlertWriteControls: View", "struct ExpireSilenceButton: View",
                 "struct ExpireSilenceSheet: View", "struct SilenceForm: View"] {
      #expect(text.contains(view), "missing \(view)")
    }
  }

  /// A sheet or dialog attached to one of detail's lazy rows closes when the row is unloaded, so only the views placed
  /// in the sheet host may present one.
  @Test func onlyTheSheetHostPresents() throws {
    let presents = try Regex(#"\.(sheet|alert|confirmationDialog|popover|fullScreenCover)\s*\("#)
    var presenters: Set<String> = []
    for file in try SourceTree.swiftFiles(under: Self.directory) {
      var type = "none"
      for line in file.text.split(separator: "\n") where !line.drop(while: { $0 == " " }).hasPrefix("//") {
        if let match = line.firstMatch(of: /^(?:public |private |final )*(?:struct|class|enum|extension) (\w+)/) {
          type = String(match.1)
        }
        if line.contains(presents) { presenters.insert(type) }
      }
    }
    #expect(presenters == ["WriteSheetHost", "StopFollowingPicker"])
  }

  @Test func viewsImportNoUIKit() throws {
    for file in try SourceTree.swiftFiles(under: Self.directory) {
      #expect(!file.text.contains("import UIKit"), "\(file.path) imports UIKit")
    }
  }
}
