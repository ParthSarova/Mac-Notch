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
                ZStack(alignment: .bottom) {
                    if let preview = vm.previewLayer {
                        CameraPreviewView(layer: preview)
                    } else {
                        ProgressView()
                            .controlSize(.small)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    HStack(spacing: 8) {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(NotchTab.calendar.accent)
                                .frame(width: 6, height: 6)
                            Text("Mirror")
                                .font(.notch(size: 11, weight: .bold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(Capsule().fill(.ultraThinMaterial))
                        .accessibilityHidden(true)
                        Spacer()
                        if vm.devices.count > 1 {
                            Picker("Camera", selection: $vm.selectedDeviceID) {
                                ForEach(vm.devices, id: \.uniqueID) { dev in
                                    Text(dev.localizedName).tag(dev.uniqueID)
                                }
                            }
                            .labelsHidden()
                            .fixedSize()
                            .padding(.horizontal, 6)
                            .frame(height: 26)
                            .background(Capsule().fill(.ultraThinMaterial))
                        }
                    }
                    .padding(10)
                }
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(Color.white.opacity(0.12), lineWidth: 0.8)
                )
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 4)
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
