import AVFoundation
import Combine
import CoreGraphics
import Foundation
import Vision

/// Owns the camera session and turns each frame into `HandData`
/// using Apple's Vision hand-pose detection. Everything runs on-device;
/// no frames are stored or sent anywhere.
final class CameraManager: NSObject, ObservableObject {
    let session = AVCaptureSession()

    @Published private(set) var isRunning = false
    @Published private(set) var cameraAuthorized = false
    @Published private(set) var errorMessage: String?

    /// Called on the main queue for every processed frame.
    /// `nil` means no hand was found in that frame.
    var onHandData: ((HandData?) -> Void)?

    private let sessionQueue = DispatchQueue(label: "MotionWindowControl.camera.session")
    private let frameQueue = DispatchQueue(label: "MotionWindowControl.camera.frames")
    private var isConfigured = false

    private let handPoseRequest: VNDetectHumanHandPoseRequest = {
        let request = VNDetectHumanHandPoseRequest()
        request.maximumHandCount = 1
        return request
    }()

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            cameraAuthorized = true
            configureAndRun()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    self?.cameraAuthorized = granted
                    if granted {
                        self?.configureAndRun()
                    } else {
                        self?.errorMessage = "Camera access was denied. Enable it in System Settings > Privacy & Security > Camera."
                    }
                }
            }
        default:
            cameraAuthorized = false
            errorMessage = "Camera access is off. Enable it in System Settings > Privacy & Security > Camera, then press Start Camera again."
        }
    }

    func stop() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning {
                self.session.stopRunning()
            }
            DispatchQueue.main.async {
                self.isRunning = false
                self.onHandData?(nil)
            }
        }
    }

    private func configureAndRun() {
        sessionQueue.async { [weak self] in
            guard let self else { return }

            if !self.isConfigured {
                self.session.beginConfiguration()
                self.session.sessionPreset = .vga640x480

                guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
                        ?? AVCaptureDevice.default(for: .video),
                      let input = try? AVCaptureDeviceInput(device: device),
                      self.session.canAddInput(input) else {
                    self.session.commitConfiguration()
                    DispatchQueue.main.async {
                        self.errorMessage = "No usable camera was found."
                    }
                    return
                }
                self.session.addInput(input)

                let output = AVCaptureVideoDataOutput()
                output.alwaysDiscardsLateVideoFrames = true
                output.videoSettings = [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
                ]
                output.setSampleBufferDelegate(self, queue: self.frameQueue)
                guard self.session.canAddOutput(output) else {
                    self.session.commitConfiguration()
                    DispatchQueue.main.async {
                        self.errorMessage = "Could not attach the camera output."
                    }
                    return
                }
                self.session.addOutput(output)
                self.session.commitConfiguration()
                self.isConfigured = true
            }

            if !self.session.isRunning {
                self.session.startRunning()
            }
            DispatchQueue.main.async {
                self.errorMessage = nil
                self.isRunning = true
            }
        }
    }
}

extension CameraManager: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])
        do {
            try handler.perform([handPoseRequest])
        } catch {
            DispatchQueue.main.async { [weak self] in self?.onHandData?(nil) }
            return
        }

        guard let observation = handPoseRequest.results?.first,
              let handData = makeHandData(from: observation) else {
            DispatchQueue.main.async { [weak self] in self?.onHandData?(nil) }
            return
        }

        DispatchQueue.main.async { [weak self] in
            self?.onHandData?(handData)
        }
    }

    private func makeHandData(from observation: VNHumanHandPoseObservation) -> HandData? {
        func point(_ joint: VNHumanHandPoseObservation.JointName) -> CGPoint? {
            guard let recognized = try? observation.recognizedPoint(joint),
                  recognized.confidence > 0.3 else {
                return nil
            }
            return recognized.location
        }

        guard let wrist = point(.wrist),
              let thumbTip = point(.thumbTip),
              let indexTip = point(.indexTip),
              let middleMCP = point(.middleMCP) else {
            return nil
        }

        // Normalize pinch distance by hand size so it works near or far.
        let handScale = distance(wrist, middleMCP)
        guard handScale > 0.01 else { return nil }
        let pinchRatio = Double(distance(thumbTip, indexTip) / handScale)

        // Open palm: most fingertips clearly farther from the wrist than
        // the joint below them, and not pinched.
        let fingerJoints: [(tip: VNHumanHandPoseObservation.JointName,
                            pip: VNHumanHandPoseObservation.JointName)] = [
            (.thumbTip, .thumbIP),
            (.indexTip, .indexPIP),
            (.middleTip, .middlePIP),
            (.ringTip, .ringPIP),
            (.littleTip, .littlePIP)
        ]
        var extendedCount = 0
        var curledCount = 0
        var weakestExtensionRatio: CGFloat = .greatestFiniteMagnitude
        for finger in fingerJoints {
            guard let tip = point(finger.tip), let pip = point(finger.pip) else { continue }
            let pipDistance = distance(pip, wrist)
            guard pipDistance > 0.001 else { continue }
            let ratio = distance(tip, wrist) / pipDistance
            weakestExtensionRatio = min(weakestExtensionRatio, ratio)
            if ratio > 1.12 {
                extendedCount += 1
            } else if ratio < 1.05 {
                curledCount += 1
            }
        }
        let isOpenPalm = extendedCount >= 4 && pinchRatio > GestureConfig.pinchReleaseRatio
        // Fully open: every finger clearly extended (even the weakest
        // one) and thumb spread away from the index finger.
        let isFullyOpenPalm = extendedCount == 5
            && weakestExtensionRatio > 1.22
            && pinchRatio > 0.75
        let isFist = curledCount >= 4 && extendedCount <= 1

        // Vision coordinates: origin bottom-left, unmirrored camera image.
        // Mirror x so moving your hand to your right moves the pointer right,
        // and flip y so the result is top-left origin like the screen.
        let midpoint = CGPoint(
            x: (thumbTip.x + indexTip.x) / 2,
            y: (thumbTip.y + indexTip.y) / 2
        )
        let mirrored = CGPoint(x: 1 - midpoint.x, y: 1 - midpoint.y)
        let pointer = CGPoint(
            x: mapActiveArea(mirrored.x),
            y: mapActiveArea(mirrored.y)
        )

        return HandData(
            pointer: pointer,
            pinchRatio: pinchRatio,
            extendedFingerCount: extendedCount,
            isOpenPalm: isOpenPalm,
            isFullyOpenPalm: isFullyOpenPalm,
            isFist: isFist,
            timestamp: Date()
        )
    }

    private func mapActiveArea(_ value: CGFloat) -> CGFloat {
        let span = GestureConfig.activeAreaMax - GestureConfig.activeAreaMin
        let mapped = (value - GestureConfig.activeAreaMin) / span
        return min(max(mapped, 0), 1)
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }
}
