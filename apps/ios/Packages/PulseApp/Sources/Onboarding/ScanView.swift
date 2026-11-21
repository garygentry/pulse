import AppShell
import OSLog
import PulseKit
import SwiftUI
import UIKit

/// The scan screen's state. Concurrency domain: `@MainActor`.
@MainActor @Observable
final class ScanModel {
  private(set) var permission: CameraPermission
  /// The last rejection, shown inline until a different code is read or the screen leaves `.choosing`.
  private(set) var rejection: RejectionMessage?
  private(set) var interrupted = false
  private(set) var failed = false
  @ObservationIgnored private var debouncer = ScanDebouncer()
  @ObservationIgnored let scanner: any CodeScanner
  @ObservationIgnored private let onAccepted: @MainActor (ConnectLink) -> Void
  @ObservationIgnored private let now: () -> ContinuousClock.Instant
  @ObservationIgnored private let log = Logger.pulse(.onboarding)

  init(scanner: any CodeScanner, now: @escaping () -> ContinuousClock.Instant = { .now },
       onAccepted: @escaping @MainActor (ConnectLink) -> Void) {
    self.scanner = scanner
    self.now = now
    self.onAccepted = onAccepted
    self.permission = scanner.permission
  }

  /// Starts when authorised; refreshes `permission` first. Errors become `failed = true`.
  func resume() async {
    refreshPermission()
    guard permission.canScan else { return }
    failed = false
    do {
      try await scanner.start { [weak self] event in self?.handle(event) }
    } catch {
      switch error {
      case .notAuthorized(let current): update(current)
      case .configurationFailed: failed = true
      }
    }
  }

  /// Stops the scanner.
  func pause() {
    scanner.stop()
    interrupted = false
  }

  /// Prompts (notDetermined only), then `resume()`.
  func requestAccess() async {
    update(await scanner.requestPermission())
    await resume()
  }

  /// Re-reads the scanner's permission (for example on return from Settings).
  func refreshPermission() { update(scanner.permission) }

  /// Handles one event from the scanner.
  func handle(_ event: ScanEvent) {
    switch event {
    case .payload(let payload):
      guard debouncer.admit(payload, now: now()) else { return }
      switch ConnectLink.parse(payload) {
      case .success(let link):
        rejection = nil
        pause()
        onAccepted(link)
      case .failure(let reason):
        let message = RejectionMessages.message(for: reason, context: .scan)
        log.info("link.rejected origin=scan rejection=\(reason.fixtureName, privacy: .public)")
        if rejection != message {
          rejection = message
          message.announce()
        }
      }
    case .interrupted: interrupted = true
    case .resumed: interrupted = false
    case .failed: failed = true
    }
  }

  private func update(_ next: CameraPermission) {
    guard next != permission else { return }
    permission = next
    log.info("scan.permission status=\(next.rawValue, privacy: .public)")
  }
}

extension RejectionMessage {
  /// The cause and fix as one sentence pair, for VoiceOver.
  var spoken: String { String(localized: cause) + " " + String(localized: fix) }

  /// Posts a VoiceOver announcement of the message.
  @MainActor func announce() {
    AccessibilityNotification.Announcement(spoken).post()
  }
}

/// A cause-and-fix message in the danger tone, with identifier `rejection.<id>`.
struct InlineMessageView: View {
  let message: RejectionMessage

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      Image(systemName: "exclamationmark.triangle")
        .foregroundStyle(Tone.danger.foreground)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 4) {
        Text(message.cause).font(.body.weight(.semibold))
        Text(message.fix).font(.callout)
      }
      .foregroundStyle(Tone.danger.foreground)
      .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
    }
    .padding(12)
    .background(Tone.danger.background, in: RoundedRectangle(cornerRadius: 10))
    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Tone.danger.border))
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("rejection.\(message.id)")
  }
}

/// The viewfinder or permission card, with any inline rejection under it. Runs the scanner only while it is on
/// screen, the flow is choosing, and the scene is active.
struct ScanView: View {
  let flow: AddFlowModel
  let makeScanner: @MainActor () -> any CodeScanner

  @State private var model: ScanModel?
  @State private var visible = false
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.openURL) private var openURL
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  private var shouldRun: Bool { visible && flow.phase == .choosing && scenePhase == .active }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      if let model {
        region(model)
        if let rejection = model.rejection, model.permission.canScan {
          InlineMessageView(message: rejection)
        }
      }
    }
    .onAppear {
      if model == nil {
        let flow = self.flow
        model = ScanModel(scanner: makeScanner()) { link in flow.receive(.link(link, origin: .scan)) }
      }
      visible = true
    }
    .onDisappear {
      visible = false
      model?.pause()
    }
    .task(id: shouldRun) {
      guard let model else { return }
      if shouldRun { await model.resume() } else { model.pause() }
    }
    .onChange(of: scenePhase) { _, phase in
      if phase == .active { model?.refreshPermission() }
    }
  }

  @ViewBuilder
  private func region(_ model: ScanModel) -> some View {
    switch model.permission {
    case .authorized:
      if model.failed {
        failedCard(model)
      } else {
        viewfinder(model)
      }
    case .notDetermined:
      PermissionCard(permission: .notDetermined) {
        Button {
          Task { await model.requestAccess() }
        } label: {
          Text("camera.notDetermined.action", bundle: .module).frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .accessibilityIdentifier("camera.allow")
      }
    case .denied, .restricted, .unavailable:
      PermissionCard(permission: model.permission) {
        Button {
          if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        } label: {
          Text("camera.openSettings", bundle: .module).frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .accessibilityHint(Text("camera.openSettings.hint", bundle: .module))
        .accessibilityIdentifier("camera.openSettings")
      }
    }
  }

  private func viewfinder(_ model: ScanModel) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      model.scanner.makePreview()
        .frame(maxWidth: .infinity)
        .frame(minHeight: dynamicTypeSize.isAccessibilitySize ? 160 : 240)
        .aspectRatio(dynamicTypeSize.isAccessibilitySize ? nil : 1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(alignment: .bottom) {
          if model.interrupted {
            Text("camera.interrupted", bundle: .module)
              .font(.callout)
              .padding(10)
              .frame(maxWidth: .infinity)
              .background(.regularMaterial)
              .accessibilityIdentifier("camera.interrupted")
          }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("scan.viewfinder.label", bundle: .module))
        .accessibilityAddTraits(.isImage)
        .accessibilityIdentifier("scan.viewfinder")
      Text("scan.hint", bundle: .module)
        .font(.callout)
        .foregroundStyle(Tone.supportingText)
    }
  }

  private func failedCard(_ model: ScanModel) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("camera.failed.body", bundle: .module)
        .fixedSize(horizontal: false, vertical: true)
      Button {
        Task { await model.resume() }
      } label: {
        Text("camera.failed.action", bundle: .module).frame(maxWidth: .infinity)
      }
      .buttonStyle(.bordered)
      .accessibilityIdentifier("camera.retry")
    }
    .padding()
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("camera.failed")
  }
}

/// The explanation shown in place of the viewfinder when scanning cannot run.
private struct PermissionCard<Actions: View>: View {
  let permission: CameraPermission
  @ViewBuilder let actions: () -> Actions

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(title).font(.headline).accessibilityAddTraits(.isHeader)
      Text(bodyText).fixedSize(horizontal: false, vertical: true)
      actions()
    }
    .padding()
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("camera.permission.\(permission.rawValue)")
  }

  private var title: LocalizedStringResource {
    switch permission {
    case .notDetermined, .authorized: resource("camera.notDetermined.title")
    case .denied: resource("camera.denied.title")
    case .restricted: resource("camera.restricted.title")
    case .unavailable: resource("camera.unavailable.title")
    }
  }

  private var bodyText: LocalizedStringResource {
    switch permission {
    case .notDetermined, .authorized: resource("camera.notDetermined.body")
    case .denied: resource("camera.denied.body")
    case .restricted: resource("camera.restricted.body")
    case .unavailable: resource("camera.unavailable.body")
    }
  }

  private func resource(_ key: String.LocalizationValue) -> LocalizedStringResource {
    LocalizedStringResource(key, bundle: OnboardingResources.strings)
  }
}
