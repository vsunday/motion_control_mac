import AppKit
import AVFoundation
import SwiftUI

struct ContentView: View {
    @ObservedObject var controller: AppController
    @ObservedObject var camera: CameraManager

    init(controller: AppController) {
        _controller = ObservedObject(wrappedValue: controller)
        _camera = ObservedObject(wrappedValue: controller.camera)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Motion Window Control")
                    .font(.title2.bold())
                Spacer()
                Text(controller.isArmed ? "ARMED" : "DISARMED")
                    .font(.headline)
                    .foregroundStyle(controller.isArmed ? Color.green : Color.secondary)
            }

            CameraPreview(session: camera.session)
                .frame(minHeight: 300)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(Color.secondary.opacity(0.35))
                )

            if let error = camera.errorMessage {
                Text(error)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text(controller.statusMessage)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                if camera.isRunning {
                    Button("Stop Camera") { controller.stopCamera() }
                } else {
                    Button("Start Camera") { controller.startCamera() }
                        .keyboardShortcut(.defaultAction)
                }

                Button(controller.isArmed ? "Disarm" : "Arm") {
                    controller.toggleArmedManually()
                }
                .disabled(!camera.isRunning)

                if !controller.accessibilityTrusted {
                    Button("Grant Accessibility") {
                        controller.requestAccessibility()
                    }
                    Button("Open Accessibility Settings") {
                        openSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
                    }
                }
            }

            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 6) {
                GridRow {
                    indicator("Camera", ok: camera.isRunning)
                    indicator("Accessibility", ok: controller.accessibilityTrusted)
                    indicator("Hand visible", ok: controller.handVisible)
                    indicator("Pinching", ok: controller.isPinching)
                }
            }

            HStack(spacing: 10) {
                Text("Pinch ratio")
                    .foregroundStyle(.secondary)
                ProgressView(value: min(controller.pinchRatio ?? 1.0, 1.0))
                    .frame(width: 220)
                Text(controller.pinchRatio.map { String(format: "%.2f", $0) } ?? "—")
                    .monospacedDigit()
                Text("(pinch < 0.38, release > 0.55)")
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                Text("Gesture")
                    .foregroundStyle(.secondary)
                Text(controller.gestureDescription)
                    .fontWeight(.medium)
            }

            Divider()

            VStack(alignment: .leading, spacing: 4) {
                Text("How to use").font(.headline)
                Text("1. Start the camera and grant Accessibility permission.")
                Text("2. Hold a fist toward the camera for 1 second to arm (green pointer).")
                Text("3. Point the green ring at another app's window. Your thumb–index midpoint is the pointer.")
                Text("4. Pinch thumb and index finger together to grab the window, move your hand to drag, release to drop.")
                Text("5. Fully open your palm (all fingers spread) and hold still briefly to maximize the window under the pointer. Repeat to restore it.")
                Text("6. Swipe an open palm left or right to change desktop.")
                Text("7. Hold a fist again for 1 second to disarm.")
                Text("Tip: move this window aside first — it refuses to drag itself. Primary display only in this MVP.")
                    .foregroundStyle(.secondary)
            }
            .font(.callout)

            Spacer(minLength: 0)
        }
        .padding(18)
        .onAppear { controller.refreshAccessibility() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            controller.refreshAccessibility()
        }
    }

    private func indicator(_ label: String, ok: Bool) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(ok ? Color.green : Color.secondary.opacity(0.4))
                .frame(width: 9, height: 9)
            Text(label)
        }
    }

    private func openSettings(_ urlString: String) {
        if let url = URL(string: urlString) {
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: - Camera preview

private struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> CameraPreviewView {
        let view = CameraPreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        applyMirroring(to: view)
        return view
    }

    func updateNSView(_ nsView: CameraPreviewView, context: Context) {
        if nsView.previewLayer.session !== session {
            nsView.previewLayer.session = session
        }
        // The connection may only exist once the session is running.
        applyMirroring(to: nsView)
    }

    /// Mirror the preview so it behaves like a mirror,
    /// matching the pointer mapping.
    private func applyMirroring(to view: CameraPreviewView) {
        guard let connection = view.previewLayer.connection else { return }
        connection.automaticallyAdjustsVideoMirroring = false
        if connection.isVideoMirroringSupported, !connection.isVideoMirrored {
            connection.isVideoMirrored = true
        }
    }
}

private final class CameraPreviewView: NSView {
    let previewLayer = AVCaptureVideoPreviewLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.addSublayer(previewLayer)
        layer?.backgroundColor = NSColor.black.cgColor
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        previewLayer.frame = bounds
    }
}
