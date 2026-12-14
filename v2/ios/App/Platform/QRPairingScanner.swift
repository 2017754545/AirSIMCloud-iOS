import SwiftUI
@preconcurrency import AVFoundation
import UIKit

/// Camera frames stay on this device; only a bounded Voxora QR string is
/// returned to the local pairing coordinator. Never open scanned URLs.
struct QRPairingScanner: UIViewControllerRepresentable {
    let onScan: @MainActor (String) -> Void
    let onFailure: @MainActor (String) -> Void
    func makeUIViewController(context: Context) -> QRPairingCameraController {
        QRPairingCameraController(onScan: onScan, onFailure: onFailure)
    }
    func updateUIViewController(_ controller: QRPairingCameraController, context: Context) {}
    static func dismantleUIViewController(_ controller: QRPairingCameraController, coordinator: ()) { controller.stop() }
}

private final class QRPairingCameraWorker: @unchecked Sendable {
    // AVCaptureSession configuration/start/stop are serialized on this queue.
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "com.voxora.qr.camera", qos: .userInitiated)
    private var configured = false
    func start(delegate: any AVCaptureMetadataOutputObjectsDelegate, failed: @escaping @Sendable () -> Void) {
        // The delegate is a main-actor controller; metadata callbacks are
        // explicitly delivered on DispatchQueue.main below.
        let box = QRPairingCameraDelegate(delegate)
        queue.async { [self, box] in
            do {
                if !configured {
                    session.beginConfiguration(); defer { session.commitConfiguration() }
                    session.sessionPreset = .high
                    guard let camera = AVCaptureDevice.default(for: .video) else { failed(); return }
                    let input = try AVCaptureDeviceInput(device: camera)
                    guard session.canAddInput(input) else { failed(); return }
                    session.addInput(input)
                    let output = AVCaptureMetadataOutput()
                    guard session.canAddOutput(output) else { session.removeInput(input); failed(); return }
                    session.addOutput(output)
                    output.setMetadataObjectsDelegate(box.value, queue: .main)
                    guard output.availableMetadataObjectTypes.contains(.qr) else { failed(); return }
                    output.metadataObjectTypes = [.qr]; configured = true
                }
                if !session.isRunning { session.startRunning() }
            } catch { failed() }
        }
    }
    func stop() { queue.async { [self] in
        if session.isRunning { session.stopRunning() }
        for output in session.outputs {
            (output as? AVCaptureMetadataOutput)?.setMetadataObjectsDelegate(nil, queue: nil)
        }
    } }
}

private final class QRPairingCameraDelegate: @unchecked Sendable {
    let value: any AVCaptureMetadataOutputObjectsDelegate
    init(_ value: any AVCaptureMetadataOutputObjectsDelegate) { self.value = value }
}

@MainActor final class QRPairingCameraController: UIViewController, @preconcurrency AVCaptureMetadataOutputObjectsDelegate {
    private let worker = QRPairingCameraWorker()
    private let onScan: @MainActor (String) -> Void
    private let onFailure: @MainActor (String) -> Void
    private var preview: AVCaptureVideoPreviewLayer?
    private var finished = false
    private var permissionTask: Task<Void, Never>?
    init(onScan: @escaping @MainActor (String) -> Void, onFailure: @escaping @MainActor (String) -> Void) {
        self.onScan = onScan; self.onFailure = onFailure
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { nil }
    override func viewDidLoad() {
        super.viewDidLoad(); view.backgroundColor = .black
        let layer = AVCaptureVideoPreviewLayer(session: worker.session)
        layer.videoGravity = .resizeAspectFill; view.layer.addSublayer(layer); preview = layer
        view.accessibilityLabel = "扫描安卓网关配对二维码"; view.accessibilityIdentifier = "pairing.camera"
    }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        permissionTask = Task { [weak self] in
            let allowed: Bool
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: allowed = true
            case .notDetermined: allowed = await AVCaptureDevice.requestAccess(for: .video)
            default: allowed = false
            }
            guard !Task.isCancelled, let self, !self.finished else { return }
            guard allowed else { self.fail("请在系统设置中允许 Voxora 使用摄像头，以扫描配对二维码。"); return }
            self.worker.start(delegate: self) { [weak self] in
                Task { @MainActor in self?.fail("摄像头暂不可用，请关闭扫描页后重试。") }
            }
        }
    }
    override func viewDidLayoutSubviews() { super.viewDidLayoutSubviews(); preview?.frame = view.bounds }
    override func viewWillDisappear(_ animated: Bool) { stop(); super.viewWillDisappear(animated) }
    func stop() { finished = true; permissionTask?.cancel(); permissionTask = nil; worker.stop() }
    private func fail(_ message: String) { guard !finished else { return }; stop(); onFailure(message) }
    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard !finished else { return }
        guard let string = metadataObjects.compactMap({ ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue })
            .first(where: { $0.hasPrefix("voxora-pair:v1:") && $0.utf8.count <= 5600 }) else { return }
        stop(); onScan(string)
    }
}
