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

        // Never drag our own window; the user needs it for controls.
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        guard pid != ProcessInfo.processInfo.processIdentifier else { return nil }

        guard let origin = pointAttribute(element, kAXPositionAttribute),
              let size = sizeAttribute(element, kAXSizeAttribute) else {
            return nil
        }

        // Bring the grabbed window to the front.
        AXUIElementPerformAction(element, kAXRaiseAction as CFString)
        AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)

        let appName = NSRunningApplication(processIdentifier: pid)?.localizedName ?? "Unknown app"
        let title = stringAttribute(element, kAXTitleAttribute) ?? ""

        return DragSession(
            window: element,
            initialWindowOrigin: origin,
            initialPointer: point,
            windowSize: size,
            title: title,
            appName: appName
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
}
