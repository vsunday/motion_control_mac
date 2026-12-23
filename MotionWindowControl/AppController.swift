import AppKit
import Combine
import CoreGraphics
import Foundation

/// Gesture state machine: turns the stream of `HandData` into
/// arm/disarm (held fist), pinch-drag, fully-open-palm maximize,
/// and open-palm swipe desktop switching.
final class AppController: ObservableObject {
    let camera = CameraManager()

    @Published private(set) var isArmed = false
    @Published private(set) var isPinching = false
    @Published private(set) var handVisible = false
    @Published private(set) var pinchRatio: Double?
    @Published private(set) var gestureDescription = "—"
    @Published private(set) var accessibilityTrusted = WindowController.isTrusted
    @Published private(set) var statusMessage = "Press Start Camera, then hold a fist for 1 second to arm."

    private let overlay = PointerOverlayController()
    private var dragSession: WindowController.DragSession?
    private var lastMaximized: WindowController.MaximizedWindow?
    private var smoothedPointer: CGPoint?
    private var lastHandSeen = Date.distantPast

    // Arm/disarm (held fist) state. The latch is set when a fist hold
    // toggles, and cleared only when the hand has left the fist pose
    // for `poseReleaseSeconds`, so one continuous hold — or one
    // flickery frame — cannot toggle again.
    private var fistHoldStart: Date?
    private var armToggleCooldownUntil = Date.distantPast
    private var fistLatched = false
    private var fistReleasedSince: Date?

    // Maximize (fully open palm, held still) state, with the same
    // latch idea: one opening maximizes once.
    private var fullyOpenSince: Date?
    private var fullyOpenStartPointer: CGPoint?
    private var maximizeLatched = false
    private var fullyOpenReleasedSince: Date?

    // Swipe (open palm moving horizontally) state.
    private var swipeHistory: [(time: Date, point: CGPoint)] = []
    private var lastOpenPalmAt: Date?
    private var swipeCooldownUntil = Date.distantPast

    init() {
        camera.onHandData = { [weak self] data in
            self?.process(data)
        }
    }

    // MARK: - Controls from the UI

    func startCamera() {
        refreshAccessibility()
        camera.start()
        statusMessage = "Looking for your hand. Hold a fist for 1 second to arm."
    }

    func stopCamera() {
        endDrag()
        isArmed = false
        isPinching = false
        handVisible = false
        pinchRatio = nil
        gestureDescription = "—"
        resetGestureState()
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
            gestureDescription = "—"
            fistHoldStart = nil
            fullyOpenSince = nil
            swipeHistory.removeAll()
            lastOpenPalmAt = nil
            // Keep the latches through a brief hand loss so the same
            // pose cannot re-trigger when it reappears; clear them
            // only once the hand has been gone a while.
            if now.timeIntervalSince(lastHandSeen) > 2.0 {
                fistLatched = false
                fistReleasedSince = nil
                maximizeLatched = false
                fullyOpenReleasedSince = nil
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
        gestureDescription = describe(data)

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

        updateArmToggle(data: data, now: now)
        updatePinch(data: data, pointer: pointer)
        if isArmed, !isPinching {
            updateOpenPalmGestures(data: data, pointer: pointer, now: now)
        } else {
            fullyOpenSince = nil
            swipeHistory.removeAll()
            lastOpenPalmAt = nil
            // The maximize latch must also release while pinching:
            // closing into a pinch is a close-and-reopen, so the
            // next fully open palm should be able to maximize.
            updateMaximizeLatchRelease(data: data, now: now)
        }

        let state: PointerState = isPinching ? .pinching : (isArmed ? .armed : .disarmed)
        overlay.show(point: pointer, state: state)
    }

    private func describe(_ data: HandData) -> String {
        if data.isFist { return "Fist" }
        if data.isFullyOpenPalm { return "Fully open palm" }
        if data.isOpenPalm { return "Open palm" }
        if data.pinchRatio < GestureConfig.pinchStartRatio { return "Pinch" }
        return "Hand (\(data.extendedFingerCount) fingers extended)"
    }

    // MARK: Arm/disarm — held fist

    private func updateArmToggle(data: HandData, now: Date) {
        guard data.isFist, !isPinching else {
            fistHoldStart = nil
            if fistLatched {
                if fistReleasedSince == nil {
                    fistReleasedSince = now
                } else if let releasedSince = fistReleasedSince,
                          now.timeIntervalSince(releasedSince) >= GestureConfig.poseReleaseSeconds {
                    fistLatched = false
                    fistReleasedSince = nil
                }
            }
            return
        }
        fistReleasedSince = nil
        guard !fistLatched else { return }
        // A hold must not accumulate during the cooldown, or it would
        // fire the instant the cooldown expires.
        guard now >= armToggleCooldownUntil else {
            fistHoldStart = nil
            return
        }
        if fistHoldStart == nil {
            fistHoldStart = now
            return
        }
        guard let start = fistHoldStart,
              now.timeIntervalSince(start) >= GestureConfig.armHoldSeconds else {
            return
        }
        fistHoldStart = nil
        fistLatched = true
        fistReleasedSince = nil
        armToggleCooldownUntil = now.addingTimeInterval(GestureConfig.armToggleCooldown)
        setArmed(!isArmed)
    }

    // MARK: Pinch-drag

    private func updatePinch(data: HandData, pointer: CGPoint) {
        // A fist is the arm/disarm pose, and its thumb-to-curled-index
        // distance can read as a pinch. The fist must win: never start
        // a pinch from it, and end any pinch that curls into one, or
        // the pinch would block the arm/disarm hold (which requires
        // !isPinching) and could drag a window while disarming.
        if data.isFist {
            if isPinching {
                isPinching = false
                if dragSession != nil {
                    // Same guard as a normal pinch release: opening
                    // the hand afterwards must not maximize.
                    maximizeLatched = true
                    fullyOpenReleasedSince = nil
                }
                endDrag()
            }
            return
        }
        if !isPinching, data.pinchRatio < GestureConfig.pinchStartRatio {
            isPinching = true
            beginDragIfPossible(at: pointer)
        } else if isPinching, data.pinchRatio > GestureConfig.pinchReleaseRatio {
            isPinching = false
            if dragSession != nil {
                statusMessage = "Window dropped. Pinch again to grab another."
                // Releasing a pinch often ends in a fully open palm;
                // that must not immediately maximize the dropped
                // window. Require a close-and-reopen first.
                maximizeLatched = true
                fullyOpenReleasedSince = nil
            }
            endDrag()
        } else if isPinching, let session = dragSession {
            WindowController.drag(session, to: accessibilityPoint(pointer), screenSize: primaryScreenSize)
        }
    }

    private func beginDragIfPossible(at pointer: CGPoint) {
        guard isArmed else {
            statusMessage = "Pinch seen, but motion control is disarmed. Hold a fist for 1 second to arm."
            return
        }
        guard requireAccessibility() else { return }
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

    // MARK: Open palm — swipe to switch desktop, fully open to maximize

    private func updateOpenPalmGestures(data: HandData, pointer: CGPoint, now: Date) {
        // Swipe first: a fast horizontal open-palm movement switches
        // desktop and suppresses maximize for the rest of this opening.
        if data.isOpenPalm {
            // A swipe is one continuous open-palm movement. If the
            // palm was closed for a while, discard the old points so
            // a closed-hand move cannot count as a swipe on reopen.
            if let lastOpenPalmAt,
               now.timeIntervalSince(lastOpenPalmAt) > GestureConfig.swipeGapSeconds {
                swipeHistory.removeAll()
            }
            lastOpenPalmAt = now
            swipeHistory.append((time: now, point: pointer))
            swipeHistory.removeAll { now.timeIntervalSince($0.time) > GestureConfig.swipeMaxSeconds }
            if now >= swipeCooldownUntil, let oldest = swipeHistory.first {
                let dx = pointer.x - oldest.point.x
                let dy = pointer.y - oldest.point.y
                if abs(dx) >= GestureConfig.swipeMinDistance,
                   abs(dx) >= abs(dy) * GestureConfig.swipeHorizontalDominance {
                    // Swipe left throws the current desktop away to the
                    // left, revealing the next one; swipe right goes back.
                    let next = dx < 0
                    swipeCooldownUntil = now.addingTimeInterval(GestureConfig.swipeCooldown)
                    swipeHistory.removeAll()
                    fullyOpenSince = nil
                    maximizeLatched = true
                    fullyOpenReleasedSince = nil
                    if requireAccessibility() {
                        WindowController.switchDesktop(next: next)
                        statusMessage = next
                            ? "Swiped to the next desktop."
                            : "Swiped to the previous desktop."
                    }
                    return
                }
            }
        }

        // Maximize: fully open palm, held roughly still.
        if data.isFullyOpenPalm {
            fullyOpenReleasedSince = nil
            guard !maximizeLatched else { return }
            if let since = fullyOpenSince, let startPointer = fullyOpenStartPointer {
                if hypot(pointer.x - startPointer.x, pointer.y - startPointer.y)
                    > GestureConfig.maximizeStillRadius {
                    // Moving — this is probably the start of a swipe.
                    // Restart the hold from here.
                    fullyOpenSince = now
                    fullyOpenStartPointer = pointer
                } else if now.timeIntervalSince(since) >= GestureConfig.maximizeHoldSeconds {
                    fullyOpenSince = nil
                    fullyOpenStartPointer = nil
                    maximizeLatched = true
                    toggleMaximize(at: pointer)
                }
            } else {
                fullyOpenSince = now
                fullyOpenStartPointer = pointer
            }
        } else {
            fullyOpenSince = nil
            fullyOpenStartPointer = nil
            updateMaximizeLatchRelease(data: data, now: now)
        }
    }

    /// Clears the maximize latch once the hand has been seen not
    /// fully open for `poseReleaseSeconds`. Runs in every state
    /// (including while pinching), so any close-and-reopen counts.
    /// Dropping a dragged window re-sets the latch at release, so
    /// opening right after a drop still cannot maximize.
    private func updateMaximizeLatchRelease(data: HandData, now: Date) {
        guard !data.isFullyOpenPalm else {
            fullyOpenReleasedSince = nil
            return
        }
        guard maximizeLatched else { return }
        if fullyOpenReleasedSince == nil {
            fullyOpenReleasedSince = now
        } else if let releasedSince = fullyOpenReleasedSince,
                  now.timeIntervalSince(releasedSince) >= GestureConfig.poseReleaseSeconds {
            maximizeLatched = false
            fullyOpenReleasedSince = nil
        }
    }

    private func toggleMaximize(at pointer: CGPoint) {
        guard requireAccessibility() else { return }
        overlay.hide()
        switch WindowController.toggleMaximize(
            at: accessibilityPoint(pointer),
            visibleFrame: primaryVisibleFrameAX,
            previous: lastMaximized
        ) {
        case .maximized(let maximized):
            lastMaximized = maximized
            statusMessage = "Maximized: \(maximized.label). Fully open your palm again to restore."
        case .restored(let label):
            lastMaximized = nil
            statusMessage = "Restored: \(label)."
        case .noWindow:
            statusMessage = "No window under the pointer to maximize. Point at another app's window and fully open your palm."
        }
    }

    // MARK: Helpers

    private func requireAccessibility() -> Bool {
        refreshAccessibility()
        guard accessibilityTrusted else {
            statusMessage = "Accessibility permission is needed to control windows and desktops. Press Grant Accessibility."
            return false
        }
        return true
    }

    private func resetGestureState() {
        fistHoldStart = nil
        fistLatched = false
        fistReleasedSince = nil
        fullyOpenSince = nil
        fullyOpenStartPointer = nil
        maximizeLatched = false
        fullyOpenReleasedSince = nil
        swipeHistory.removeAll()
        lastOpenPalmAt = nil
    }

    private func setArmed(_ armed: Bool) {
        isArmed = armed
        if armed {
            // Opening the fist after arming must not count as a
            // maximize gesture; require a close-and-reopen first.
            maximizeLatched = true
            fullyOpenReleasedSince = nil
        }
        if !armed {
            endDrag()
            isPinching = false
            fullyOpenSince = nil
            swipeHistory.removeAll()
            lastOpenPalmAt = nil
        }
        statusMessage = armed
            ? "Armed. Pinch to drag, fully open palm to maximize, swipe to change desktop."
            : "Disarmed. Hold a fist for 1 second to arm."
    }

    // MARK: - Coordinate conversion

    private var primaryScreenSize: CGSize {
        NSScreen.screens.first?.frame.size ?? CGSize(width: 1440, height: 900)
    }

    /// The primary display's visible frame (excluding menu bar and
    /// Dock) in Accessibility coordinates (top-left origin).
    private var primaryVisibleFrameAX: CGRect {
        guard let screen = NSScreen.screens.first else {
            return CGRect(x: 0, y: 28, width: 1440, height: 872)
        }
        let visible = screen.visibleFrame
        return CGRect(
            x: visible.minX,
            y: screen.frame.height - visible.maxY,
            width: visible.width,
            height: visible.height
        )
    }

    /// Normalized pointer (0...1, y down) to Accessibility points
    /// on the primary display. MVP scope: primary display only.
    private func accessibilityPoint(_ normalized: CGPoint) -> CGPoint {
        let size = primaryScreenSize
        return CGPoint(x: normalized.x * size.width, y: normalized.y * size.height)
    }
}
