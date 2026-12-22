import CoreGraphics
import Foundation

/// One processed camera frame, already converted into screen-friendly terms.
struct HandData {
    /// Pointer location in normalized screen coordinates:
    /// x grows to the right, y grows downward, both in 0...1.
    /// This is the midpoint between the thumb tip and index fingertip,
    /// which stays steadier during a pinch than either fingertip alone.
    let pointer: CGPoint

    /// Thumb-tip to index-tip distance divided by hand size.
    /// Small means pinched. Typical values: pinched < 0.38, open > 0.55.
    let pinchRatio: Double

    /// True when at least four fingers look extended and the hand is not pinched.
    let isOpenPalm: Bool

    let timestamp: Date
}

enum GestureConfig {
    /// Pinch starts below this ratio and ends above `pinchReleaseRatio`.
    /// The gap (hysteresis) stops flicker when the fingers hover near one threshold.
    static let pinchStartRatio = 0.38
    static let pinchReleaseRatio = 0.55

    /// How long an open palm must be held to arm/disarm.
    static let palmHoldSeconds: TimeInterval = 1.0

    /// After toggling, ignore palm holds for this long so the same
    /// still-open hand does not immediately toggle back.
    static let palmToggleCooldown: TimeInterval = 2.0

    /// After a toggle, the palm must look closed for at least this
    /// long before the next hold can toggle. A single flickery frame
    /// from Vision must not count as "palm closed", or one continuous
    /// hold could toggle again once the cooldown expires.
    static let palmReleaseSeconds: TimeInterval = 0.35

    /// If the hand disappears mid-drag for longer than this, drop the window.
    static let handLostDropSeconds: TimeInterval = 0.6

    /// The central portion of the camera image maps to the full screen,
    /// so you do not have to reach the edges of the camera's view.
    static let activeAreaMin: CGFloat = 0.18
    static let activeAreaMax: CGFloat = 0.82

    /// Exponential smoothing factor for the pointer (0 = frozen, 1 = raw).
    static let pointerSmoothing: CGFloat = 0.45
}
