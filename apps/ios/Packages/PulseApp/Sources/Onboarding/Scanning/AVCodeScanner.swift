@preconcurrency import AVFoundation
import SwiftUI
import UIKit

/// The production scanner: `AVCaptureSession` + `AVCaptureMetadataOutput` restricted to `.qr`.
///
/// Concurrency domain: `@MainActor` facade. The capture session is confined to a private serial queue inside
/// `CaptureController`; metadata callbacks arrive on the main queue.
@MainActor
public final class AVCodeScanner: CodeScanner {
  private let capture = CaptureController()
  private var observers: [any NSObjectProtocol] = []
  private var onEvent: (@MainActor (ScanEvent) -> Void)?
  private var restartedAfterReset = false

  public init() {}

  public var permission: CameraPermission {
    guard CaptureController.device() != nil else { return .unavailable }
    switch AVCaptureDevice.authorizationStatus(for: .video) {
    case .notDetermined: return .notDetermined
    case .authorized: return .authorized
    case .denied: return .denied
    case .restricted: return .restricted
    @unknown default: return .denied
    }
  }

  public func requestPermission() async -> CameraPermission {
    if permission == .notDetermined {
      _ = await AVCaptureDevice.requestAccess(for: .video)
    }
    return permission
  }

  public func start(onEvent: @escaping @MainActor (ScanEvent) -> Void) async throws(ScannerError) {
    let current = permission
    guard current.canScan else { throw .notAuthorized(current) }
    let configured = await capture.configure()
    try configured.get()
    self.onEvent = onEvent
    capture.onPayloads = { [weak self] payloads in
      for payload in payloads { self?.onEvent?(.payload(payload)) }
    }
    if observers.isEmpty { registerObservers() }
    capture.startRunning()
  }

  public func stop() {
    for observer in observers { NotificationCenter.default.removeObserver(observer) }
    observers = []
    capture.onPayloads = nil
    onEvent = nil
    capture.stopRunning()
  }

  public func makePreview() -> AnyView {
    AnyView(CameraPreview(session: capture.session))
  }

  private func registerObservers() {
    let center = NotificationCenter.default
    let session = capture.session
    observers.append(center.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session,
                                        queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.onEvent?(.interrupted) }
    })
    observers.append(center.addObserver(forName: AVCaptureSession.interruptionEndedNotification, object: session,
                                        queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.onEvent?(.resumed) }
    })
    observers.append(center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session,
                                        queue: .main) { [weak self] note in
      let code = (note.userInfo?[AVCaptureSessionErrorKey] as? AVError)?.code
      MainActor.assumeIsolated { self?.runtimeError(code) }
    })
  }

  private func runtimeError(_ code: AVError.Code?) {
    if code == .mediaServicesWereReset, !restartedAfterReset {
      restartedAfterReset = true
      capture.startRunning()
    } else {
      onEvent?(.failed)
    }
  }
}

/// Owns the capture session. Every session access happens on `queue`; metadata arrives on `.main`.
/// `@unchecked Sendable`: sound because `session` and `configured` are touched only on `queue` (the preview layer
/// only holds a reference), and `onPayloads` only on the main actor.
final class CaptureController: NSObject, AVCaptureMetadataOutputObjectsDelegate, @unchecked Sendable {
  let session = AVCaptureSession()
  private let queue = DispatchQueue(label: "pulse.onboarding.capture")
  private var configured = false
  @MainActor var onPayloads: (([String]) -> Void)?

  /// The back wide-angle camera, else any video device.
  nonisolated static func device() -> AVCaptureDevice? {
    AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
      ?? AVCaptureDevice.default(for: .video)
  }

  /// Adds the camera input and a QR-only metadata output, once. Runs on `queue`.
  func configure() async -> Result<Void, ScannerError> {
    await withCheckedContinuation { continuation in
      queue.async {
        continuation.resume(returning: self.configureOnQueue())
      }
    }
  }

  private func configureOnQueue() -> Result<Void, ScannerError> {
    if configured { return .success(()) }
    guard let device = Self.device(), let input = try? AVCaptureDeviceInput(device: device) else {
      return .failure(.configurationFailed)
    }
    session.beginConfiguration()
    defer { session.commitConfiguration() }
    guard session.canAddInput(input) else { return .failure(.configurationFailed) }
    session.addInput(input)
    let output = AVCaptureMetadataOutput()
    guard session.canAddOutput(output) else {
      session.removeInput(input)
      return .failure(.configurationFailed)
    }
    session.addOutput(output)
    output.setMetadataObjectsDelegate(self, queue: .main)
    guard output.availableMetadataObjectTypes.contains(.qr) else {
      session.removeOutput(output)
      session.removeInput(input)
      return .failure(.configurationFailed)
    }
    output.metadataObjectTypes = [.qr]
    configured = true
    return .success(())
  }

  func startRunning() {
    queue.async { if !self.session.isRunning { self.session.startRunning() } }
  }

  func stopRunning() {
    queue.async { if self.session.isRunning { self.session.stopRunning() } }
  }

  nonisolated func metadataOutput(_ output: AVCaptureMetadataOutput,
                                  didOutput metadataObjects: [AVMetadataObject],
                                  from connection: AVCaptureConnection) {
    let payloads = metadataObjects.compactMap { ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }
    guard !payloads.isEmpty else { return }
    MainActor.assumeIsolated { self.onPayloads?(payloads) }   // the delegate queue is .main
  }
}

/// The live camera preview. Rotation follows the interface through `AVCaptureDevice.RotationCoordinator`.
struct CameraPreview: UIViewRepresentable {
  let session: AVCaptureSession

  func makeUIView(context: Context) -> PreviewView {
    let view = PreviewView()
    view.previewLayer.session = session
    view.previewLayer.videoGravity = .resizeAspectFill
    view.isAccessibilityElement = false
    view.attachRotation(device: CaptureController.device())
    return view
  }

  func updateUIView(_ uiView: PreviewView, context: Context) {}

  static func dismantleUIView(_ uiView: PreviewView, coordinator: ()) {
    uiView.detachRotation()
  }

  final class PreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    // swiftlint:disable:next force_cast
    var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var observation: NSKeyValueObservation?

    func attachRotation(device: AVCaptureDevice?) {
      guard let device else { return }
      let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: previewLayer)
      rotation = coordinator
      apply(coordinator.videoRotationAngleForHorizonLevelPreview)
      observation = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.new]) {
        [weak self] _, change in
        guard let angle = change.newValue else { return }
        MainActor.assumeIsolated { self?.apply(angle) }
      }
    }

    func detachRotation() {
      observation?.invalidate()
      observation = nil
      rotation = nil
    }

    private func apply(_ angle: CGFloat) {
      guard let connection = previewLayer.connection, connection.isVideoRotationAngleSupported(angle) else { return }
      connection.videoRotationAngle = angle
    }
  }
}
