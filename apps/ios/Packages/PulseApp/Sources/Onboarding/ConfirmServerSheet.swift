import AppShell
import SwiftUI

/// Asks the operator to confirm a server before anything is sent or saved. Shown in `.confirming` and, with a
/// progress indicator in place of the primary action, in `.checking`. A link's extra parameters are never shown.
struct ConfirmServerSheet: View {
  let flow: AddFlowModel
  let context: AddFlowModel.ConfirmContext
  let isChecking: Bool

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        Text(title)
          .font(.title2.weight(.semibold))
          .accessibilityAddTraits(.isHeader)
          .fixedSize(horizontal: false, vertical: true)
        if context.origin == .external {
          Text("confirm.body.external", bundle: .module)
            .fixedSize(horizontal: false, vertical: true)
        }
        ServerAddressView(baseURL: context.baseURL)
        Text(status)
          .foregroundStyle(Tone.supportingText)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("confirm.status")
        if let error = flow.inlineError {
          InlineMessageView(message: error)
        }
        AdaptiveStack(horizontalAlignment: .leading, verticalAlignment: .center, spacing: 12) {
          primary
          Button(role: .cancel) { flow.cancel() } label: {
            Text("common.cancel", bundle: .module).frame(maxWidth: .infinity)
          }
          .buttonStyle(.bordered)
          .accessibilityIdentifier("confirm.cancel")
        }
      }
      .padding()
    }
    .accessibilityIdentifier("confirm.sheet")
  }

  @ViewBuilder
  private var primary: some View {
    if isChecking {
      HStack(spacing: 8) {
        ProgressView().accessibilityHidden(true)
        Text("confirm.checking", bundle: .module)
      }
      .frame(maxWidth: .infinity)
      .accessibilityElement(children: .combine)
      .accessibilityAddTraits(.updatesFrequently)
      .accessibilityIdentifier("confirm.checking")
    } else {
      Button { flow.confirm() } label: {
        Text(primaryLabel).frame(maxWidth: .infinity)
      }
      .buttonStyle(.borderedProminent)
      .accessibilityIdentifier(primaryIdentifier)
    }
  }

  private var title: LocalizedStringResource {
    context.origin == .external
      ? LocalizedStringResource("confirm.title.external", bundle: OnboardingResources.strings)
      : LocalizedStringResource("confirm.title.add", bundle: OnboardingResources.strings)
  }

  private var status: LocalizedStringResource {
    switch context.match {
    case .new: LocalizedStringResource("confirm.status.new", bundle: OnboardingResources.strings)
    case .saved(_, let nickname, isActive: false):
      LocalizedStringResource("confirm.status.saved \(nickname)", bundle: OnboardingResources.strings)
    case .saved(_, _, isActive: true):
      LocalizedStringResource("confirm.status.active", bundle: OnboardingResources.strings)
    }
  }

  private var primaryLabel: LocalizedStringResource {
    switch context.match {
    case .new: LocalizedStringResource("confirm.action.add", bundle: OnboardingResources.strings)
    case .saved(_, _, isActive: false):
      LocalizedStringResource("confirm.action.switch", bundle: OnboardingResources.strings)
    case .saved(_, _, isActive: true):
      LocalizedStringResource("confirm.action.continue", bundle: OnboardingResources.strings)
    }
  }

  private var primaryIdentifier: String {
    switch context.match {
    case .new: "confirm.add"
    case .saved(_, _, isActive: false): "confirm.switch"
    case .saved(_, _, isActive: true): "confirm.continue"
    }
  }
}

/// The normalised address, labelled, monospaced, selectable and wrapping at any width.
struct ServerAddressView: View {
  let baseURL: URL

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Text("confirm.address.label", bundle: .module)
        .font(.subheadline.weight(.semibold))
      Text(verbatim: baseURL.absoluteString)
        .font(.body.monospaced())
        .lineLimit(nil)
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
    }
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("confirm.address")
  }
}
