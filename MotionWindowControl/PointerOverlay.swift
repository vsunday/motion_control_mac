import AppKit
import CoreGraphics
import Foundation

enum PointerState {
    case disarmed
    case armed
    case pinching
}

/// A transparent, click-through, always-on-top window covering the
/// primary display, used only to draw the hand pointer.
final class PointerOverlayController {
    private var window: NSWindow?
    private let pointerView = PointerView()

    /// `point` is normalized screen coordinates (x right, y down, 0...1)
    /// on the primary display.
    func show(point: CGPoint, state: PointerState) {
        guard let screen = NSScreen.screens.first else { return }

        if window == nil {
            let panel = NSPanel(
                contentRect: screen.frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.level = .statusBar
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            panel.contentView = pointerView
            window = panel
        }

        guard let window else { return }
        if window.frame != screen.frame {
            window.setFrame(screen.frame, display: false)
        }
        pointerView.normalizedPoint = point
        pointerView.state = state
        pointerView.needsDisplay = true
        if !window.isVisible {
            window.orderFrontRegardless()
        }
    }

    func hide() {
        window?.orderOut(nil)
    }
}

private final class PointerView: NSView {
    var normalizedPoint: CGPoint = CGPoint(x: 0.5, y: 0.5)
    var state: PointerState = .disarmed

    override var isFlipped: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        // Convert normalized top-left-origin point to this view's
        // bottom-left-origin coordinates.
        let center = CGPoint(
            x: normalizedPoint.x * bounds.width,
            y: (1 - normalizedPoint.y) * bounds.height
        )

        let color: NSColor
        switch state {
        case .disarmed: color = .systemGray
        case .armed: color = .systemGreen
        case .pinching: color = .systemOrange
        }

        let radius: CGFloat = state == .pinching ? 14 : 18
        let ringRect = NSRect(
            x: center.x - radius,
            y: center.y - radius,
            width: radius * 2,
            height: radius * 2
        )

        color.withAlphaComponent(0.25).setFill()
        NSBezierPath(ovalIn: ringRect).fill()

        color.setStroke()
        let ring = NSBezierPath(ovalIn: ringRect)
        ring.lineWidth = 3
        ring.stroke()

        let dotRadius: CGFloat = 3
        let dotRect = NSRect(
            x: center.x - dotRadius,
            y: center.y - dotRadius,
            width: dotRadius * 2,
            height: dotRadius * 2
        )
        color.setFill()
        NSBezierPath(ovalIn: dotRect).fill()
    }
}
