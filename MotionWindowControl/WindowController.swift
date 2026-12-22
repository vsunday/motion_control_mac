import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// Moves other apps' windows through the macOS Accessibility API.
/// All points here are in Accessibility coordinates: origin at the
/// top-left of the primary display, y growing downward, in points.
enum WindowController {

    struct DragSession {
        let window: AXUIElement
        let initialWindowOrigin: CGPoint
        let initialPointer: CGPoint
        let windowSize: CGSize
        let title: String
        let appName: String
    }

    /// A window we maximized, with the frame to restore it to.
    struct MaximizedWindow {
        let window: AXUIElement
        let originalFrame: CGRect
        let maximizedFrame: CGRect
        let title: String
        let appName: String

        var label: String {
            title.isEmpty ? appName : "\(appName) — \(title)"
        }
    }

    enum MaximizeResult {
        case maximized(MaximizedWindow)
        case restored(label: String)
        case noWindow
    }

    private struct WindowHit {
        let window: AXUIElement
        let frame: CGRect
        let title: String
        let appName: String

        var label: String {
            title.isEmpty ? appName : "\(appName) — \(title)"
        }
    }

    static var isTrusted: Bool {
        AXIsProcessTrusted()
    }

    /// Asks macOS to show the Accessibility permission prompt if needed.
    static func requestTrust() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    /// Finds the window under `point` and prepares to drag it.
    /// Returns nil if there is no draggable window there
    /// (desktop, menu bar, or this app's own window).
    static func beginDrag(at point: CGPoint) -> DragSession? {
        guard let hit = windowAt(point) else { return nil }
        raise(hit.window)
        return DragSession(
            window: hit.window,
            initialWindowOrigin: hit.frame.origin,
            initialPointer: point,
            windowSize: hit.frame.size,
            title: hit.title,
            appName: hit.appName
        )
    }

    /// Moves the dragged window so it follows the pointer's movement
    /// since the pinch started. Clamped so the window cannot be
    /// dropped completely off the primary display.
    static func drag(_ session: DragSession, to point: CGPoint, screenSize: CGSize) {
        var origin = CGPoint(
            x: session.initialWindowOrigin.x + (point.x - session.initialPointer.x),
            y: session.initialWindowOrigin.y + (point.y - session.initialPointer.y)
        )
        origin.x = min(max(origin.x, -session.windowSize.width + 80), screenSize.width - 80)
        // Keep the title bar below the menu bar so it stays reachable.
        origin.y = min(max(origin.y, 28), screenSize.height - 40)
        setPointAttribute(session.window, kAXPositionAttribute, origin)
    }

    /// Maximizes the window under `point` to `visibleFrame`
    /// (the screen area excluding menu bar and Dock, in Accessibility
    /// coordinates). If that window is the one we maximized last and
    /// it is still at the maximized frame, restores its original frame
    /// instead, so the gesture toggles.
    static func toggleMaximize(
        at point: CGPoint,
        visibleFrame: CGRect,
        previous: MaximizedWindow?
    ) -> MaximizeResult {
        guard let hit = windowAt(point) else { return .noWindow }
        raise(hit.window)

        if let previous,
           CFEqual(hit.window, previous.window),
           framesApproximatelyEqual(hit.frame, previous.maximizedFrame) {
            setFrame(previous.window, previous.originalFrame)
            return .restored(label: hit.label)
        }

        setFrame(hit.window, visibleFrame)
        return .maximized(MaximizedWindow(
            window: hit.window,
            originalFrame: hit.frame,
            maximizedFrame: visibleFrame,
            title: hit.title,
            appName: hit.appName
        ))
    }

    /// Switches desktop (Space) by synthesizing the standard
    /// Mission Control shortcut: Control+Right for the next desktop,
    /// Control+Left for the previous one. There is no public API to
    /// switch Spaces directly; this works as long as those shortcuts
    /// are enabled in System Settings > Keyboard > Keyboard Shortcuts
    /// > Mission Control (they are by default). Requires the same
    /// Accessibility permission as window dragging.
    static func switchDesktop(next: Bool) {
        let keyCode: CGKeyCode = next ? 124 : 123 // Right / Left arrow
        let source = CGEventSource(stateID: .hidSystemState)
        for keyDown in [true, false] {
            guard let event = CGEvent(
                keyboardEventSource: source,
                virtualKey: keyCode,
                keyDown: keyDown
            ) else { continue }
            event.flags = .maskControl
            event.post(tap: .cghidEventTap)
        }
    }

    // MARK: - Window lookup

    private static func windowAt(_ point: CGPoint) -> WindowHit? {
        guard isTrusted else { return nil }

        let systemWide = AXUIElementCreateSystemWide()
        var elementRef: AXUIElement?
        let result = AXUIElementCopyElementAtPosition(
            systemWide,
            Float(point.x),
            Float(point.y),
            &elementRef
        )
        guard result == .success, var element = elementRef else { return nil }

        // The hit element is usually a child (button, text field, ...).
        // Walk up to the enclosing window.
        for _ in 0..<15 {
            if stringAttribute(element, kAXRoleAttribute) == kAXWindowRole as String {
                break
            }
            guard let parent = elementAttribute(element, kAXParentAttribute) else {
                return nil
            }
            element = parent
        }
        guard stringAttribute(element, kAXRoleAttribute) == kAXWindowRole as String else {
            return nil
        }

        // Never control our own window; the user needs it for controls.
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        guard pid != ProcessInfo.processInfo.processIdentifier else { return nil }

        guard let origin = pointAttribute(element, kAXPositionAttribute),
              let size = sizeAttribute(element, kAXSizeAttribute) else {
            return nil
        }

        let appName = NSRunningApplication(processIdentifier: pid)?.localizedName ?? "Unknown app"
        let title = stringAttribute(element, kAXTitleAttribute) ?? ""

        return WindowHit(
            window: element,
            frame: CGRect(origin: origin, size: size),
            title: title,
            appName: appName
        )
    }

    private static func raise(_ window: AXUIElement) {
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
    }

    private static func setFrame(_ window: AXUIElement, _ frame: CGRect) {
        // Position, then size, then position again: some apps clamp
        // the size to the current position, or move the window when
        // it grows past a screen edge.
        setPointAttribute(window, kAXPositionAttribute, frame.origin)
        setSizeAttribute(window, kAXSizeAttribute, frame.size)
        setPointAttribute(window, kAXPositionAttribute, frame.origin)
    }

    private static func framesApproximatelyEqual(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.origin.x - b.origin.x) <= 8
            && abs(a.origin.y - b.origin.y) <= 8
            && abs(a.size.width - b.size.width) <= 8
            && abs(a.size.height - b.size.height) <= 8
    }

    // MARK: - AX attribute helpers

    private static func stringAttribute(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
            return nil
        }
        return value as? String
    }

    private static func elementAttribute(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let value else {
            return nil
        }
        // AXUIElement is a CF type; a conditional cast from CFTypeRef
        // is not available, so check the type ID instead.
        guard CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func pointAttribute(_ element: AXUIElement, _ attribute: String) -> CGPoint? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let value,
              CFGetTypeID(value) == AXValueGetTypeID() else {
            return nil
        }
        var point = CGPoint.zero
        guard AXValueGetValue(value as! AXValue, .cgPoint, &point) else { return nil }
        return point
    }

    private static func sizeAttribute(_ element: AXUIElement, _ attribute: String) -> CGSize? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let value,
              CFGetTypeID(value) == AXValueGetTypeID() else {
            return nil
        }
        var size = CGSize.zero
        guard AXValueGetValue(value as! AXValue, .cgSize, &size) else { return nil }
        return size
    }

    private static func setPointAttribute(_ element: AXUIElement, _ attribute: String, _ point: CGPoint) {
        var point = point
        guard let value = AXValueCreate(.cgPoint, &point) else { return }
        AXUIElementSetAttributeValue(element, attribute as CFString, value)
    }

    private static func setSizeAttribute(_ element: AXUIElement, _ attribute: String, _ size: CGSize) {
        var size = size
        guard let value = AXValueCreate(.cgSize, &size) else { return }
        AXUIElementSetAttributeValue(element, attribute as CFString, value)
    }
}
