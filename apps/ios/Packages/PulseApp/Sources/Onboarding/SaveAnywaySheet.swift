import AppShell
import SwiftUI

/// Offers "Save anyway" after the add handshake failed. The server's own message, when present, is untrusted text:
/// it is displayed here and never logged.
struct SaveAnywaySheet: View {
  let flow: AddFlowModel
  let context: AddFlowModel.ConfirmContext
  let failure: AddFailure

  private var message: RejectionMessage { RejectionMessages.message(for: failure) }

  private var serverMessage: String? {
    switch failure {
    case .serverUnhealthy(.api(_, let text)), .serverUnhealthy(.bundle(_, let text)):
      text.isEmpty ? nil : text
    default:
      nil
    }
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        Text("saveAnyway.title", bundle: .module)
          .font(.title2.weight(.semibold))
          .accessibilityAddTraits(.isHeader)
          .fixedSize(horizontal: false, vertical: true)
        VStack(alignment: .leading, spacing: 6) {
          Text(message.cause).font(.body.weight(.semibold))
          Text(message.fix)
          if let serverMessage {
            Text(verbatim: serverMessage)
              .font(.callout)
              .foregroundStyle(Tone.supportingText)
          }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("saveAnyway.reason.\(message.id)")
        ServerAddressView(baseURL: context.baseURL)
        if let error = flow.inlineError {
          InlineMessageView(message: error)
        }
        AdaptiveStack(horizontalAlignment: .leading, verticalAlignment: .center, spacing: 12) {
          Button { flow.saveAnyway() } label: {
            Text("saveAnyway.action.save", bundle: .module).frame(maxWidth: .infinity)
          }
          .buttonStyle(.borderedProminent)
          .accessibilityIdentifier("saveAnyway.save")
          Button(role: .cancel) { flow.cancel() } label: {
            Text("common.cancel", bundle: .module).frame(maxWidth: .infinity)
          }
          .buttonStyle(.bordered)
          .accessibilityIdentifier("saveAnyway.cancel")
        }
      }
      .padding()
    }
    .accessibilityIdentifier("saveAnyway.sheet")
  }
}
