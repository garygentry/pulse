import AppShell
import ConnectionStore
import Observation
import OSLog
import PulseKit
import SwiftUI

// MARK: - Coordinator

/// The app-wide owner of onboarding: the pipeline, the broker, the scanner factory, and the presentation of
/// externally delivered connect links.
///
/// Concurrency domain: `@MainActor`. One instance per app, built by the composition root and injected
/// with `.environment(_:)` so `OnboardingRoot` and `AddServerFlow` can read it.
@MainActor @Observable
public final class OnboardingCoordinator {
  /// The add pipeline. Also used directly by the app target for the debug mock path.
  public let pipeline: AddServerPipeline
  /// The claimed-parameter broker. Later features call `broker.claim(_:handler:)` at app start.
  public let broker: LinkParameterBroker

  /// The coordinator's own flow for an external link that arrived while no flow was on screen.
  private(set) var externalFlow: AddFlowModel?
  /// The flow of the on-screen `OnboardingRoot` or `AddServerFlow`, if any.
  @ObservationIgnored weak var activeFlow: AddFlowModel?
  /// The latest external link that arrived while a flow was checking.
  @ObservationIgnored private(set) var queued: ConnectLink?
  @ObservationIgnored let makeScanner: @MainActor () -> any CodeScanner

  /// - Parameters:
  ///   - store: the app's `ConnectionStore`, used for the saved list in the confirm sheet.
  ///   - pipeline: the add pipeline bound to the same store.
  ///   - broker: the app's single broker.
  ///   - makeScanner: builds a scanner for each visible scan screen.
  public init(
    store: ConnectionStore,
    pipeline: AddServerPipeline,
    broker: LinkParameterBroker,
    makeScanner: @escaping @MainActor () -> any CodeScanner
  ) {
    self.pipeline = pipeline
    self.broker = broker
    self.makeScanner = makeScanner
  }

  /// Test seam: no store is needed beyond the pipeline's.
  init(pipeline: AddServerPipeline, broker: LinkParameterBroker,
       makeScanner: @escaping @MainActor () -> any CodeScanner) {
    self.pipeline = pipeline
    self.broker = broker
    self.makeScanner = makeScanner
  }

  /// Entry point for `Router.connectLinkHandler`. Presents the confirm sheet for `link`; nothing is saved or
  /// switched until the operator taps Add, Switch or Continue. Every `RouteOrigin` maps to `AddOrigin.external`.
  public func presentConnectLink(_ link: ConnectLink, origin: RouteOrigin) {
    let source = AddSource.link(link, origin: .external)
    let target = [activeFlow, externalFlow].compactMap { $0 }.first { !$0.phase.isFinished }
    switch target?.phase {
    case .choosing?, .confirming?, .deciding?:
      target?.receive(source)                       // replaces an unconfirmed link (its hold is discarded)
    case .checking?:
      queued = link                                 // latest wins; delivered when that flow finishes
    case .finished?, nil:
      let flow = makeFlow(mode: .external) { [weak self] _ in self?.externalFlow = nil }
      externalFlow = flow
      flow.receive(source)
    }
  }

  /// `true` while a confirm or save-anyway sheet is up. The app target forwards it to `Router.isAppModalPresented`.
  public var isPresentingConfirmation: Bool {
    externalFlow != nil || activeFlow?.isSheetVisible == true
  }

  /// Builds a flow whose finish also delivers a queued external link.
  func makeFlow(mode: AddFlowModel.Mode, onFinish: @escaping @MainActor (AddResult) -> Void) -> AddFlowModel {
    AddFlowModel(mode: mode, pipeline: pipeline, broker: broker) { [weak self] result in
      onFinish(result)
      self?.deliverQueued()
    }
  }

  /// Binding target for the external sheet: the operator swiped it away.
  func externalSheetDismissed() {
    externalFlow?.dismissed()
  }

  private func deliverQueued() {
    guard let link = queued else { return }
    queued = nil
    presentConnectLink(link, origin: .external)
  }
}

extension View {
  /// Attaches the presenter for external connect links that arrive while no onboarding flow is on screen.
  /// Apply once, to the app's root content (around `RootView`), together with `.environment(coordinator)`.
  public func connectLinkConfirmation(_ coordinator: OnboardingCoordinator) -> some View {
    modifier(ConnectLinkConfirmation(coordinator: coordinator))
  }
}

private struct ConnectLinkConfirmation: ViewModifier {
  let coordinator: OnboardingCoordinator

  func body(content: Content) -> some View {
    content.sheet(item: Binding(
      get: { coordinator.externalFlow },
      set: { if $0 == nil { coordinator.externalSheetDismissed() } }
    )) { flow in
      AddFlowSheet(flow: flow)
    }
  }
}

// MARK: - Flow model

/// One add attempt, from entry to a terminal result. Owns the broker hold for the link it is confirming.
///
/// Concurrency domain: `@MainActor`. Its pipeline work runs in an unstructured `Task` the model owns, not in a
/// view's `.task`, so a view disappearing does not cancel a confirmed add.
@MainActor @Observable
final class AddFlowModel: Identifiable {
  enum Mode: Sendable, Equatable {
    /// `OnboardingRoot`: cancelling returns to `.choosing`.
    case firstRun
    /// `AddServerFlow`: a terminal result calls `onFinish`.
    case addFromSettings
    /// The coordinator's own sheet for an external link: a terminal result dismisses it.
    case external
  }

  /// What the confirm sheet shows.
  struct ConfirmContext: Sendable, Equatable {
    /// The normalised address, shown verbatim.
    let baseURL: URL
    let origin: AddOrigin?
    let match: Match
  }

  enum Match: Sendable, Equatable {
    case new
    case saved(ServerID, nickname: String, isActive: Bool)
  }

  enum Phase: Sendable, Equatable {
    /// Scan / manual entry visible; scanning may run.
    case choosing
    /// Confirm sheet visible; operator choice pending. Broker holding, no timer.
    case confirming(ConfirmContext)
    /// Handshake or save in flight. Interactive dismissal disabled.
    case checking(ConfirmContext)
    /// Save-anyway sheet visible; operator choice pending. Broker holding, no timer.
    case deciding(ConfirmContext, AddFailure)
    /// Terminal.
    case finished(AddResult)

    var isChecking: Bool { if case .checking = self { true } else { false } }
    var isFinished: Bool { if case .finished = self { true } else { false } }
  }

  let id = UUID()
  let mode: Mode
  private(set) var phase: Phase = .choosing
  /// A message shown in the current sheet (save failed) or on the entry screen (refused).
  private(set) var inlineError: RejectionMessage?

  /// `true` for `.confirming`, `.checking` and `.deciding`.
  var isSheetVisible: Bool {
    switch phase {
    case .confirming, .checking, .deciding: true
    case .choosing, .finished: false
    }
  }

  @ObservationIgnored private var source: AddSource?
  @ObservationIgnored private(set) var hold: LinkParameterBroker.HoldID?
  @ObservationIgnored private var work: Task<Void, Never>?
  /// Bumped for every pipeline call, so a late result of an abandoned attempt is ignored.
  @ObservationIgnored private var attempt: UInt64 = 0
  @ObservationIgnored private let pipeline: AddServerPipeline
  @ObservationIgnored private let broker: LinkParameterBroker
  @ObservationIgnored private let onFinish: @MainActor (AddResult) -> Void
  @ObservationIgnored private let log = Logger.pulse(.onboarding)

  init(mode: Mode, pipeline: AddServerPipeline, broker: LinkParameterBroker,
       onFinish: @escaping @MainActor (AddResult) -> Void) {
    self.mode = mode
    self.pipeline = pipeline
    self.broker = broker
    self.onFinish = onFinish
  }

  /// A validated source from scan, manual entry or the coordinator. Replaces any unconfirmed source (its hold is
  /// discarded first). Ignored while `.checking`.
  func receive(_ source: AddSource) {
    switch phase {
    case .checking: return
    case .finished: guard mode == .firstRun else { return }
    case .choosing, .confirming, .deciding: break
    }
    broker.discard(hold)
    hold = nil
    inlineError = nil
    let baseURL: URL
    let origin: AddOrigin?
    switch source {
    case .link(let link, let linkOrigin):
      let retained = broker.retainedNames
      for name in link.extras.keys.sorted() where !retained.contains(name) {
        let value = link.extras[name] ?? ""
        log.debug("link.unclaimed-parameter name=\(name, privacy: .public) value=\(value, privacy: .private)")
      }
      hold = broker.hold(link.extras)
      baseURL = link.baseURL
      origin = linkOrigin
    case .base(let url):
      baseURL = url
      origin = .manualEntry
    #if DEBUG
    case .debugMock(let url):
      baseURL = url
      origin = nil
    #endif
    }
    self.source = source
    phase = .confirming(ConfirmContext(baseURL: baseURL, origin: origin, match: match(for: baseURL)))
  }

  /// Add (new), Switch (saved, not active) or Continue (saved, active). Ignored unless `.confirming`.
  func confirm() {
    guard case .confirming(let context) = phase, let source else { return }
    inlineError = nil
    switch context.match {
    case .new:
      phase = .checking(context)
      run(context) { pipeline in await pipeline.add(source) }
    case .saved(let id, _, isActive: false):
      handOff(to: id)
      phase = .checking(context)
      attempt &+= 1
      let token = attempt
      work = Task { [pipeline] in
        _ = await pipeline.switchToExisting(id)
        guard token == self.attempt, self.phase.isChecking else { return }
        self.finish(.duplicate(id))
      }
    case .saved(let id, _, isActive: true):
      handOff(to: id)
      finish(.duplicate(id))
    }
  }

  /// "Save anyway". Ignored unless `.deciding`.
  func saveAnyway() {
    guard case .deciding(let context, let failure) = phase, let source else { return }
    inlineError = nil
    phase = .checking(context)
    run(context, failure: failure) { pipeline in await pipeline.saveAnyway(source, failure: failure) }
  }

  /// An explicit Cancel button in any phase.
  func cancel() {
    guard !phase.isFinished else { return }
    work?.cancel()
    work = nil
    attempt &+= 1
    terminalCancel()
  }

  /// The sheet or the whole flow was dismissed without a button (swipe down, parent dismissed).
  func dismissed() {
    switch phase {
    case .confirming, .deciding:
      terminalCancel()
    case .checking, .finished:
      return                                        // a running add continues and its result is applied
    case .choosing:
      if mode != .firstRun { terminalCancel() }
    }
  }

  // MARK: Private

  private func match(for baseURL: URL) -> Match {
    guard let saved = pipeline.match(for: baseURL) else { return .new }
    return .saved(saved.id, nickname: saved.nickname, isActive: pipeline.activeServerID == saved.id)
  }

  private func run(_ context: ConfirmContext, failure: AddFailure? = nil,
                   _ operation: @escaping @MainActor (AddServerPipeline) async -> AddResult) {
    attempt &+= 1
    let token = attempt
    work = Task { [pipeline] in
      let result = await operation(pipeline)
      guard token == self.attempt else { return }
      self.apply(result, context: context, failure: failure)
    }
  }

  private func apply(_ result: AddResult, context: ConfirmContext, failure: AddFailure?) {
    guard phase.isChecking else { return }
    work = nil
    switch result {
    case .added(let id), .addedIncompatible(let id, _):
      handOff(to: id)
      finish(result)
    case .duplicate:
      phase = .confirming(ConfirmContext(baseURL: context.baseURL, origin: context.origin,
                                         match: match(for: context.baseURL)))
    case .needsDecision(let decision):
      phase = .deciding(context, decision)
    case .saveFailed:
      inlineError = RejectionMessages.saveFailed()
      if let failure {
        phase = .deciding(context, failure)         // the error shows in the sheet the operator acted in
      } else {
        phase = .confirming(context)
      }
    case .refused(let refusal):
      broker.discard(hold)
      hold = nil
      source = nil
      if mode == .firstRun {
        phase = .choosing
        inlineError = RejectionMessages.message(for: refusal)
      } else {
        inlineError = RejectionMessages.message(for: refusal)
        finish(result)
      }
    case .cancelled:
      terminalCancel()
    }
  }

  private func handOff(to id: ServerID) {
    let count = broker.handOff(hold, to: id)
    hold = nil
    if count > 0 {
      log.info("link.claimed-handoff server=\(id, privacy: .public) count=\(count, privacy: .public)")
    }
  }

  private func terminalCancel() {
    broker.discard(hold)
    hold = nil
    source = nil
    if mode == .firstRun {
      phase = .choosing
      inlineError = nil
    } else {
      finish(.cancelled)
    }
  }

  private func finish(_ result: AddResult) {
    broker.discard(hold)
    hold = nil
    source = nil
    work = nil
    phase = .finished(result)
    onFinish(result)
  }
}

// MARK: - Screens

/// Owns one `AddFlowModel` for an on-screen entry flow and registers it as the coordinator's active flow.
struct FlowHost<Content: View>: View {
  let coordinator: OnboardingCoordinator
  @State private var flow: AddFlowModel
  private let content: (AddFlowModel) -> Content

  init(coordinator: OnboardingCoordinator, mode: AddFlowModel.Mode,
       onFinish: @escaping @MainActor (AddResult) -> Void,
       @ViewBuilder content: @escaping (AddFlowModel) -> Content) {
    self.coordinator = coordinator
    self._flow = State(initialValue: coordinator.makeFlow(mode: mode, onFinish: onFinish))
    self.content = content
  }

  var body: some View {
    content(flow)
      .sheet(isPresented: Binding(get: { flow.isSheetVisible }, set: { if !$0 { flow.dismissed() } })) {
        AddFlowSheet(flow: flow)
      }
      .onAppear { coordinator.activeFlow = flow }
      .onDisappear {
        if coordinator.activeFlow === flow { coordinator.activeFlow = nil }
        flow.dismissed()
      }
  }
}

/// The scan screen with the manual-entry button, shared by first run and add mode.
struct EntryScreen: View {
  let flow: AddFlowModel
  let makeScanner: @MainActor () -> any CodeScanner

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        if flow.mode == .firstRun {
          VStack(alignment: .leading, spacing: 8) {
            Text("onboarding.title", bundle: .module)
              .font(.largeTitle.weight(.bold))
              .accessibilityAddTraits(.isHeader)
            Text("onboarding.subtitle", bundle: .module)
              .foregroundStyle(.secondary)
          }
          .fixedSize(horizontal: false, vertical: true)
        }
        if flow.phase == .choosing, let error = flow.inlineError {
          InlineMessageView(message: error)
        }
        ScanView(flow: flow, makeScanner: makeScanner)
        NavigationLink {
          ManualEntryView(flow: flow)
        } label: {
          Text("onboarding.action.enterAddress", bundle: .module).frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .accessibilityIdentifier("onboarding.enterAddress")
      }
      .padding()
    }
  }
}

/// The single sheet of a flow; its content follows the phase.
struct AddFlowSheet: View {
  let flow: AddFlowModel
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    NavigationStack {
      switch flow.phase {
      case .confirming(let context):
        ConfirmServerSheet(flow: flow, context: context, isChecking: false)
      case .checking(let context):
        ConfirmServerSheet(flow: flow, context: context, isChecking: true)
      case .deciding(let context, let failure):
        SaveAnywaySheet(flow: flow, context: context, failure: failure)
      case .choosing, .finished:
        EmptyView()
      }
    }
    .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.medium, .large])
    .interactiveDismissDisabled(flow.phase.isChecking)
  }
}

/// The add-server flow in add mode: the same scan, manual entry, confirmation and pipeline as `OnboardingRoot`,
/// inside its own `NavigationStack` with a Cancel button. The app target presents it as a sheet when AppShell's
/// `AddServerAction` runs. Reads `OnboardingCoordinator` from the environment.
public struct AddServerFlow: View {
  private let onFinish: @MainActor (AddResult) -> Void
  @Environment(OnboardingCoordinator.self) private var coordinator

  /// - Parameter onFinish: called once when the flow ends. The presenter dismisses the sheet. The value is
  ///   `.added`, `.addedIncompatible`, `.duplicate`, or `.cancelled`.
  public init(onFinish: @escaping @MainActor (AddResult) -> Void) {
    self.onFinish = onFinish
  }

  public var body: some View {
    FlowHost(coordinator: coordinator, mode: .addFromSettings, onFinish: onFinish) { flow in
      NavigationStack {
        EntryScreen(flow: flow, makeScanner: coordinator.makeScanner)
          .navigationTitle(Text("addServer.title", bundle: .module))
          .navigationBarTitleDisplayMode(.inline)
          .toolbar {
            ToolbarItem(placement: .cancellationAction) {
              Button { flow.cancel() } label: { Text("common.cancel", bundle: .module) }
                .accessibilityIdentifier("addServer.cancel")
            }
          }
      }
      .accessibilityIdentifier("addServer.root")
    }
  }
}

// MARK: - Logging

/// The production reporter for a misused `LinkParameterBroker.claim`: traps in Debug, then (in Release only) logs
/// `link.claim-misuse` at `.fault`. Lives outside the broker so the broker file stays logger-free.
/// `message` carries the parameter name and the reason, never a value.
@MainActor
func reportBrokerMisuse(_ message: String) {
  assertionFailure("LinkParameterBroker.claim misuse: \(message)")
  Logger.pulse(.onboarding).fault("link.claim-misuse \(message, privacy: .public)")
}
