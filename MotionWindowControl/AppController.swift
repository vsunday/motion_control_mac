import AppKit
import Combine
import CoreGraphics
import Foundation

/// Gesture state machine: turns the stream of `HandData` into
/// arm/disarm, pinch start/end, and window dragging.
final class AppController: ObservableObject {
    let camera = CameraManager()

    @Published private(set) var isArmed = false
    @Published private(set) var isPinching = false
    @Published private(set) var handVisible = false
    @Published private(set) var pinchRatio: Double?
    @Published private(set) var accessibilityTrusted = WindowController.isTrusted
    @Published private(set) var statusMessage = "Press Start Camera, then hold an open palm for 1 second to arm."

    private let overlay = PointerOverlayController()
    private var dragSession: WindowController.DragSession?
    private var smoothedPointer: CGPoint?
    private var palmHoldStart: Date?
    private var palmToggleCooldownUntil = Date.distantPast
    /// Set when a palm hold toggles arm/disarm; cleared only when the
    /// palm has looked closed for `palmReleaseSeconds`. Without this
    /// latch, one continuous hold would toggle again as soon as the
    /// cooldown expired — and a single flickery "not open palm" frame
    /// must not clear it either.
    private var palmLatched = false
    private var palmClosedSince: Date?
    private var lastHandSeen = Date.distantPast

    init() {
        camera.onHandData = { [weak self] data in
            self?.process(data)
        }
    }

    // MARK: - Controls from the UI

    func startCamera() {
        refreshAccessibility()
        camera.start()
        statusMessage = "Looking for your hand. Hold an open palm for 1 second to arm."
    }

    func stopCamera() {
        endDrag()
        isArmed = false
        isPinching = false
        handVisible = false
        pinchRatio = nil
        palmHoldStart = nil
        palmLatched = false
        palmClosedSince = nil
        overlay.hide()
        camera.stop()
        statusMessage = "Camera stopped."
    }

    func toggleArmedManually() {
        setArmed(!isArmed)
    }

    func requestAccessibility() {
        WindowController.requestTrust()
        // The user grants permission in System Settings, outside the app,
        // so re-check shortly after and whenever the app becomes active.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.refreshAccessibility()
        }
    }

    func refreshAccessibility() {
        accessibilityTrusted = WindowController.isTrusted
    }

    // MARK: - Gesture processing

    private func process(_ data: HandData?) {
        let now = Date()

        guard let data else {
            handVisible = false
            pinchRatio = nil
            palmHoldStart = nil
            // Keep the latch through a brief hand loss so the same
            // still-open palm cannot re-toggle when it reappears;
            // clear it only once the hand has been gone a while.
            if now.timeIntervalSince(lastHandSeen) > 2.0 {
                palmLatched = false
                palmClosedSince = nil
            }
            if isPinching, now.timeIntervalSince(lastHandSeen) > GestureConfig.handLostDropSeconds {
                endDrag()
                isPinching = false
                statusMessage = "Hand lost, window dropped."
            }
            if !isPinching {
                overlay.hide()
            }
            return
        }

        handVisible = true
        lastHandSeen = now
        pinchRatio = data.pinchRatio

        // Smooth the pointer; snap instead if the hand jumped
        // (e.g. it re-entered the frame somewhere else).
        if let previous = smoothedPointer,
           hypot(data.pointer.x - previous.x, data.pointer.y - previous.y) < 0.35 {
            let alpha = GestureConfig.pointerSmoothing
            smoothedPointer = CGPoint(
                x: previous.x + (data.pointer.x - previous.x) * alpha,
                y: previous.y + (data.pointer.y - previous.y) * alpha
            )
        } else {
            smoothedPointer = data.pointer
        }
        guard let pointer = smoothedPointer else { return }

        updatePalmToggle(data: data, now: now)
        updatePinch(data: data, pointer: pointer)

        let state: PointerState = isPinching ? .pinching : (isArmed ? .armed : .disarmed)
        overlay.show(point: pointer, state: state)
    }

    private func updatePalmToggle(data: HandData, now: Date) {
        guard data.isOpenPalm, !isPinching else {
            palmHoldStart = nil
            if palmLatched {
                if palmClosedSince == nil {
                    palmClosedSince = now
                } else if let closedSince = palmClosedSince,
                          now.timeIntervalSince(closedSince) >= GestureConfig.palmReleaseSeconds {
                    palmLatched = false
                    palmClosedSince = nil
                }
            }
            return
        }
        palmClosedSince = nil
        guard !palmLatched else { return }
        // A hold must not accumulate during the cooldown, or it would
        // fire the instant the cooldown expires.
        guard now >= palmToggleCooldownUntil else {
            palmHoldStart = nil
            return
        }
        if palmHoldStart == nil {
            palmHoldStart = now
            return
        }
        guard let start = palmHoldStart,
              now.timeIntervalSince(start) >= GestureConfig.palmHoldSeconds else {
            return
        }
        palmHoldStart = nil
        palmLatched = true
        palmClosedSince = nil
        palmToggleCooldownUntil = now.addingTimeInterval(GestureConfig.palmToggleCooldown)
        setArmed(!isArmed)
    }

    private func updatePinch(data: HandData, pointer: CGPoint) {
        if !isPinching, data.pinchRatio < GestureConfig.pinchStartRatio {
            isPinching = true
            beginDragIfPossible(at: pointer)
        } else if isPinching, data.pinchRatio > GestureConfig.pinchReleaseRatio {
            isPinching = false
            if dragSession != nil {
                statusMessage = "Window dropped. Pinch again to grab another."
            }
            endDrag()
        } else if isPinching, let session = dragSession {
            WindowController.drag(session, to: accessibilityPoint(pointer), screenSize: primaryScreenSize)
        }
    }

    private func beginDragIfPossible(at pointer: CGPoint) {
        guard isArmed else {
            statusMessage = "Pinch seen, but motion control is disarmed. Hold an open palm for 1 second to arm."
            return
        }
        refreshAccessibility()
        guard accessibilityTrusted else {
            statusMessage = "Accessibility permission is needed to move windows. Press Grant Accessibility."
            return
        }
        // Hide the pointer overlay for the hit test so the topmost
        // transparent panel can never shadow the window underneath.
        // `process` re-shows it later in this same frame.
        overlay.hide()
        if let session = WindowController.beginDrag(at: accessibilityPoint(pointer)) {
            dragSession = session
            let label = session.title.isEmpty ? session.appName : "\(session.appName) — \(session.title)"
            statusMessage = "Dragging: \(label). Release the pinch to drop."
        } else {
            statusMessage = "No draggable window under the pointer. Point at another app's window and pinch."
        }
    }

    private func endDrag() {
        dragSession = nil
    }

    private func setArmed(_ armed: Bool) {
        isArmed = armed
        if !armed {
            endDrag()
            isPinching = false
        }
        statusMessage = armed
            ? "Armed. Point at a window and pinch to grab it."
            : "Disarmed. Hold an open palm for 1 second to arm."
    }

    // MARK: - Coordinate conversion

    private var primaryScreenSize: CGSize {
        NSScreen.screens.first?.frame.size ?? CGSize(width: 1440, height: 900)
    }

    /// Normalized pointer (0...1, y down) to Accessibility points
    /// on the primary display. MVP scope: primary display only.
    private func accessibilityPoint(_ normalized: CGPoint) -> CGPoint {
        let size = primaryScreenSize
        return CGPoint(x: normalized.x * size.width, y: normalized.y * size.height)
    }
}
