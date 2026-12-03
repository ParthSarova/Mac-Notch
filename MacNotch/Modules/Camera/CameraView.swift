// CameraView.swift
// Camera mirror. Uses AVFoundation (public). Requires camera permission.

import SwiftUI
import AVFoundation

struct CameraView: View {
    @StateObject private var vm = CameraViewModel()

    var body: some View {
        Group {
            switch vm.permissionStatus {
            case .authorized:
                ZStack {
                    if let preview = vm.previewLayer {
                        CameraPreviewView(layer: preview)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    } else {
                        ProgressView("Starting camera…")
                            .foregroundStyle(.white.opacity(notchTextOpacity(0.6)))
                    }
                    // Device picker
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            Picker("Camera", selection: $vm.selectedDeviceID) {
                                ForEach(vm.devices, id: \.uniqueID) { dev in
                                    Text(dev.localizedName).tag(dev.uniqueID)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 160)
                            .padding(6)
                            .background(
                                RoundedRectangle(cornerRadius: 8).fill(.ultraThinMaterial)
                            )
                            .padding(10)
                        }
                    }
                }
            case .notDetermined:
                PermissionPromptView(
                    icon: "camera",
                    title: "Camera Access",
                    message: "Mac Notch needs camera access to show the mirror view.",
                    action: { Task { await vm.requestPermission() } }
                )
            default:
                PermissionDeniedView(pane: .camera)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { vm.setup() }
        .onDisappear { vm.stop() }
    }
}

// MARK: - CameraViewModel

@MainActor
final class CameraViewModel: ObservableObject {
    @Published var permissionStatus: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
    @Published var devices: [AVCaptureDevice] = []
    @Published var selectedDeviceID: String = "" {
        didSet {
            if oldValue != selectedDeviceID && !isSettingUp { switchCamera() }
        }
    }
    @Published var previewLayer: AVCaptureVideoPreviewLayer?

    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "MacNotch.cameraSession", qos: .userInitiated)
    private var isSettingUp = false

    func setup() {
        permissionStatus = AVCaptureDevice.authorizationStatus(for: .video)
        guard permissionStatus == .authorized else { return }
        devices = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .externalUnknown],
            mediaType: .video, position: .unspecified
        ).devices
        isSettingUp = true
        selectedDeviceID = devices.first?.uniqueID ?? ""
        isSettingUp = false
        startSession()
    }

    func requestPermission() async {
        _ = await PermissionManager.shared.requestCamera()
        permissionStatus = AVCaptureDevice.authorizationStatus(for: .video)
        setup()
    }

    private func startSession() {
        guard let device = devices.first(where: { $0.uniqueID == selectedDeviceID }) else { return }
        let captureSession = session
        sessionQueue.async { [weak self] in
            captureSession.beginConfiguration()
            captureSession.inputs.forEach { captureSession.removeInput($0) }
            if let input = try? AVCaptureDeviceInput(device: device), captureSession.canAddInput(input) {
                captureSession.addInput(input)
            }
            captureSession.commitConfiguration()

            if !captureSession.isRunning { captureSession.startRunning() }
            let layer = AVCaptureVideoPreviewLayer(session: captureSession)
            layer.videoGravity = .resizeAspectFill
            DispatchQueue.main.async { [weak self] in self?.previewLayer = layer }
        }
    }

    private func switchCamera() {
        guard permissionStatus == .authorized else { return }
        startSession()
    }

    func stop() {
        let captureSession = session
        sessionQueue.async {
            if captureSession.isRunning { captureSession.stopRunning() }
        }
    }
}

// MARK: - CameraPreviewView (NSViewRepresentable)

struct CameraPreviewView: NSViewRepresentable {
    let layer: AVCaptureVideoPreviewLayer

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        layer.frame = view.bounds
        layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        view.layer?.addSublayer(layer)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        layer.frame = nsView.bounds
    }
}
