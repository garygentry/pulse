import AppShell
import NotificationsCore
import PulseKit
import SwiftUI

/// The one sheet this feature presents. The identity is constant per kind, so a step change or a replaced payload
/// updates the open sheet in place instead of dismissing and re-presenting it.
enum NotificationsSheet: Identifiable, Equatable {
  case pairing(PairingSheetStep)
  case payload(PayloadSheetContent)

  var id: String {
    switch self {
    case .pairing: "pairing"
    case .payload: "payload"
    }
  }
}

/// What the pairing flow shows. Each step replaces the previous one in the same sheet.
enum PairingSheetStep: Equatable {
  /// Enable, move or re-pair confirmation with the display-name field.
  case confirm(PairingConfirmation)
  /// Permission prompt and redemption in progress. Not dismissible.
  case working(serverName: String)
  /// Permission denied or previously denied. The token is already discarded.
  case permissionGuidance
  /// How the flow ended: a redemption outcome, success, or an end before redemption (`serverRemoved`, `notReady`).
  case result(PairingResult)
}

extension PairingSheetStep {
  /// The working step cannot be swiped away: the outcome must be shown.
  var isWorking: Bool { if case .working = self { true } else { false } }
}

struct PairingConfirmation: Equatable {
  enum Kind: Equatable {
    /// No push server yet (`PairingMode.fresh`).
    case enable(server: String)
    /// `PairingMode.move(from:)`: from the current push server to the link's server.
    case move(from: String, to: String)
    /// `PairingMode.repair`.
    case repair(server: String)
  }
  let kind: Kind
  /// `DisplayName.sanitise(deviceModel:)` of the device model.
  let suggestedDisplayName: String
}

/// How the pairing flow ended.
enum PairingResultKind: Equatable {
  /// One redemption attempt finished; `registration` is the first PUT's outcome when redemption succeeded.
  case redeem(RedeemOutcome, registration: RegistrationOutcome?)
  /// The server was removed while the flow ran.
  case serverRemoved
  /// The app was not ready in time; nothing was sent.
  case notReady
}

struct PairingResult: Equatable {
  let kind: PairingResultKind
  /// The link's server nickname.
  let serverName: String
  /// The display name that was sent, for the timed-out orphan hint.
  let displayName: String
  /// For a failed move or re-pair: the server released before redemption failed.
  let releasedServerName: String?
  /// The old server's nickname when unregistering from it failed; shown inside the result sheet, because the sheet
  /// covers the notice banner.
  let oldServerWarning: String?
}

extension PairingResult {
  /// Redeemed, whatever the first registration did.
  var isRedeemed: Bool { if case .redeem(.redeemed, _) = kind { true } else { false } }
  /// Redeemed, but the first PUT did not return `.ok` (including no registration outcome at all).
  var isRedeemedNotRegistered: Bool {
    if case .redeem(.redeemed, let registration) = kind { registration != .ok } else { false }
  }
}

/// The flow's operator actions. The pairing flow conforms. Each call is idempotent for the current step.
@MainActor
protocol PairingSheetActions: AnyObject {
  /// Confirm with the display name as typed. The flow trims and validates again before redeeming, so a race cannot
  /// send an invalid name.
  func confirm(displayName: String)
  /// Decline: the token is discarded and nothing changes.
  func decline()
  /// Close the guidance or result step.
  func finish()
}

/// Attached once by the composition root as `.modifier(NotificationsPresentations(notifications:))`. Presents
/// `coordinator.presentedSheet`. Public because the call site is in the app target.
public struct NotificationsPresentations: ViewModifier {
  let coordinator: NotificationsCoordinator

  public init(notifications: NotificationsCoordinator) { self.coordinator = notifications }

  public func body(content: Content) -> some View {
    content.sheet(
      item: Binding(
        get: { coordinator.presentedSheet },
        set: { if $0 == nil { coordinator.sheetDismissed() } }),
      // Runs continuations waiting behind a pairing sheet as soon as it is gone, instead of after the fallback.
      onDismiss: { coordinator.pairingSheetDidDismiss() }
    ) { _ in
      NotificationsSheetContent(coordinator: coordinator)
        .holdsAppRoutesWhileOnScreen()
    }
  }
}

/// Reads the coordinator live, so a step change re-renders the open sheet.
private struct NotificationsSheetContent: View {
  let coordinator: NotificationsCoordinator

  var body: some View {
    switch coordinator.presentedSheet {
    case .pairing(let step)?:
      PairingSheet(step: step, actions: coordinator.pairingActions, liveStatus: coordinator.status,
                   settingsURL: coordinator.notificationSettingsURL)
    case .payload(let content)?:
      PayloadOnlySheet(content: content, onDone: { coordinator.sheetDismissed() })
    case nil:
      EmptyView()
    }
  }
}

/// Switches on the pairing step. Presented by the feature's sheet host; it owns no I/O and calls only the actions.
struct PairingSheet: View {
  let step: PairingSheetStep
  let actions: any PairingSheetActions
  let liveStatus: NotificationStatus
  let settingsURL: URL
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    ZStack {
      switch step {
      case .confirm(let confirmation):
        switch confirmation.kind {
        case .enable(let server):
          EnablePushSheet(server: server, suggestedDisplayName: confirmation.suggestedDisplayName, actions: actions)
        case .move(let from, let to):
          MoveConfirmation(from: from, to: to, suggestedDisplayName: confirmation.suggestedDisplayName,
                           actions: actions)
        case .repair(let server):
          RepairConfirmation(server: server, suggestedDisplayName: confirmation.suggestedDisplayName,
                             actions: actions)
        }
      case .working(let serverName):
        PairingWorkingView(serverName: serverName)
      case .permissionGuidance:
        PermissionGuidance(settingsURL: settingsURL, actions: actions)
      case .result(let result):
        PairingResultView(result: result, liveStatus: liveStatus, actions: actions)
      }
    }
    .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.medium, .large])
    .interactiveDismissDisabled(step.isWorking)
    // A containing element, so the sheet's identifier does not replace each step's root identifier.
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("pairing.sheet")
  }
}

/// The shared confirm layout. Confirm is never disabled: a tap with an invalid name shows the problem inline, focuses
/// the field and announces the problem, and nothing is sent.
struct PairingConfirmationLayout: View {
  let title: LocalizedStringResource
  let message: LocalizedStringResource
  let confirmLabel: LocalizedStringResource
  /// `pairing.enable`, `pairing.move` or `pairing.repair`.
  let identifier: String
  let actions: any PairingSheetActions
  @State private var name: String
  @State private var showsProblem = false
  @FocusState private var fieldFocused: Bool

  init(title: LocalizedStringResource, message: LocalizedStringResource, confirmLabel: LocalizedStringResource,
       identifier: String, suggestedDisplayName: String, actions: any PairingSheetActions) {
    self.title = title
    self.message = message
    self.confirmLabel = confirmLabel
    self.identifier = identifier
    self.actions = actions
    _name = State(initialValue: suggestedDisplayName)
  }

  private var problem: DisplayNameProblem? { DisplayName.validate(name) }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        Text(title)
          .font(.title2.weight(.semibold))
          .accessibilityAddTraits(.isHeader)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("pairing.title")
        Text(message)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("pairing.message")
        DisplayNameField(name: $name, focused: $fieldFocused,
                         problem: showsProblem ? problem : nil, onSubmit: submit)
        AdaptiveStack(horizontalAlignment: .leading, verticalAlignment: .center, spacing: 12) {
          Button { submit() } label: { Text(confirmLabel).frame(maxWidth: .infinity) }
            .prominentActionStyle()
            .accessibilityIdentifier("pairing.confirm")
          Button(role: .cancel) { actions.decline() } label: {
            Text(NotificationsStrings.pairingDecline).frame(maxWidth: .infinity)
          }
          .buttonStyle(.bordered)
          .accessibilityIdentifier("pairing.decline")
        }
      }
      .padding()
      // On the content, not the ScrollView: the sheet's own identifier would replace a ScrollView's.
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier(identifier)
    }
    .onChange(of: name) { showsProblem = true }
  }

  private func submit() {
    guard let problem = Self.submit(name: name, actions: actions) else { return }
    showsProblem = true
    fieldFocused = true
    AccessibilityNotification.Announcement(
      String(localized: NotificationsStrings.displayNameProblem(problem))).post()
  }

  /// The Confirm decision: a valid name is confirmed as typed; an invalid one sends nothing (neither confirm nor
  /// decline) and returns its problem for the view to show.
  static func submit(name: String, actions: any PairingSheetActions) -> DisplayNameProblem? {
    if let problem = DisplayName.validate(name) { return problem }
    actions.confirm(displayName: name)
    return nil
  }
}

/// The display-name field: a visible label, the field, the inline problem, and a footer with the rule.
struct DisplayNameField: View {
  @Binding var name: String
  var focused: FocusState<Bool>.Binding
  /// Shown only after the operator edits or submits (the sanitised default is always valid).
  let problem: DisplayNameProblem?
  let onSubmit: @MainActor () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(NotificationsStrings.displayNameLabel)
        .font(.subheadline.weight(.semibold))
        .accessibilityHidden(true)
      TextField(text: $name, prompt: Text(verbatim: "iPhone")) {
        Text(NotificationsStrings.displayNameLabel)
      }
      .textFieldStyle(.roundedBorder)
      .focused(focused)
      .textInputAutocapitalization(.words)
      .autocorrectionDisabled()
      .submitLabel(.done)
      .onSubmit { onSubmit() }
      .accessibilityIdentifier("pairing.displayName.field")
      if let problem {
        StatusLabel(StatusPresentation(tone: .warn, label: NotificationsStrings.displayNameProblem(problem),
                                       symbol: "exclamationmark.triangle", variant: .dot))
          .accessibilityIdentifier("pairing.displayName.problem")
      }
      Text(NotificationsStrings.displayNameFooter)
        .font(.footnote)
        .foregroundStyle(Tone.supportingText)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("pairing.displayName.footer")
    }
  }
}

/// Permission prompt and redemption in progress.
struct PairingWorkingView: View {
  let serverName: String

  var body: some View {
    VStack(spacing: 12) {
      ProgressView().accessibilityHidden(true)
      Text(NotificationsStrings.pairingWorking(server: serverName))
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
    }
    .padding()
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.updatesFrequently)
    .accessibilityIdentifier("pairing.working")
  }
}
