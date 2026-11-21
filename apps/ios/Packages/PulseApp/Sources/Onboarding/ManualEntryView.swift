import AppShell
import OSLog
import PulseKit
import SwiftUI

/// Typed entry of a server address or a `pulse://connect` link. Validation is `AddressNormaliser`'s; a refusal or
/// rejection shows under the field and keeps the text for correction.
struct ManualEntryView: View {
  let flow: AddFlowModel

  @State private var text = ""
  @State private var error: RejectionMessage?
  @FocusState private var focused: Bool

  private var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        VStack(alignment: .leading, spacing: 6) {
          Text("manualEntry.field.label", bundle: .module)
            .font(.subheadline.weight(.semibold))
            .accessibilityHidden(true)
          TextField(text: $text, prompt: Text("manualEntry.field.prompt", bundle: .module)) {
            Text("manualEntry.field.label", bundle: .module)
          }
          .keyboardType(.URL)
          .textContentType(.URL)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .submitLabel(.continue)
          .onSubmit(submit)
          .focused($focused)
          .textFieldStyle(.roundedBorder)
          .accessibilityIdentifier("manualEntry.field")
          Text("manualEntry.footer", bundle: .module)
            .font(.footnote)
            .foregroundStyle(Tone.supportingText)
            .fixedSize(horizontal: false, vertical: true)
        }
        if let error {
          InlineMessageView(message: error)
        }
        Button(action: submit) {
          Text("manualEntry.action.continue", bundle: .module).frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .disabled(isEmpty)
        .accessibilityIdentifier("manualEntry.continue")
      }
      .padding()
    }
    .navigationTitle(Text("manualEntry.title", bundle: .module))
    .onAppear { focused = true }
    .onChange(of: text) { error = nil }
  }

  private func submit() {
    guard !isEmpty else { return }
    switch ManualEntrySubmission.evaluate(text) {
    case .accepted(let source):
      error = nil
      flow.receive(source)
    case .rejected(let message):
      error = message
      message.announce()
    }
  }
}

/// The pure part of manual entry: what a submitted text becomes. Logs `link.rejected` for refusals, never the text.
enum ManualEntrySubmission {
  case accepted(AddSource)
  case rejected(RejectionMessage)

  static func evaluate(_ text: String) -> ManualEntrySubmission {
    let log = Logger.pulse(.onboarding)
    switch AddressNormaliser.normaliseManualEntry(text) {
    case .base(let url):
      return .accepted(.base(url))
    case .link(let link):
      return .accepted(.link(link, origin: .manualEntry))
    case .refused(let refusal):
      log.info("link.rejected origin=manualEntry rejection=\(refusal.rawValue, privacy: .public)")
      return .rejected(RejectionMessages.message(for: refusal))
    case .rejected(let rejection):
      log.info("link.rejected origin=manualEntry rejection=\(rejection.fixtureName, privacy: .public)")
      return .rejected(RejectionMessages.message(for: rejection, context: .manualEntry))
    }
  }
}
