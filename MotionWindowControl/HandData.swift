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

    /// How many of the five fingers look extended (0...5).
    let extendedFingerCount: Int

    /// True when at least four fingers look extended and the hand is not pinched.
    /// Used for swipe detection.
    let isOpenPalm: Bool

    /// True only when all five fingers are clearly extended and spread.
    /// Used for maximize, so a casual half-open hand does not trigger it.
    let isFullyOpenPalm: Bool

    /// True when the fingers look curled into a fist.
    /// Used to arm/disarm, now that open palm means maximize/swipe.
    let isFist: Bool

    let timestamp: Date
}

enum GestureConfig {
    /// Pinch starts below this ratio and ends above `pinchReleaseRatio`.
    /// The gap (hysteresis) stops flicker when the fingers hover near one threshold.
    static let pinchStartRatio = 0.38
    static let pinchReleaseRatio = 0.55

    /// How long a fist must be held to arm/disarm.
    static let armHoldSeconds: TimeInterval = 1.0

    /// After toggling, ignore fist holds for this long so the same
    /// still-closed hand does not immediately toggle back.
    static let armToggleCooldown: TimeInterval = 2.0

    /// After a toggle (or a maximize), the hand must leave that pose
    /// for at least this long before it can trigger again. A single
    /// flickery frame from Vision must not count as "pose released",
    /// or one continuous hold could trigger again once a cooldown expires.
    static let poseReleaseSeconds: TimeInterval = 0.35

    /// A fully open palm must be held roughly still for this long
    /// to maximize. Moving during the hold cancels it, which is how
    /// a swipe (also an open palm) avoids maximizing on the way.
    static let maximizeHoldSeconds: TimeInterval = 0.35

    /// How far the pointer may drift during the maximize hold,
    /// in normalized screen coordinates, before the hold restarts.
    static let maximizeStillRadius: CGFloat = 0.08

    /// Open-palm swipe: the pointer must travel at least this far
    /// horizontally (normalized screen coordinates) within
    /// `swipeMaxSeconds`, mostly horizontally, to switch desktop.
    static let swipeMinDistance: CGFloat = 0.24
    static let swipeMaxSeconds: TimeInterval = 0.5

    /// Swipe history must be one continuous open-palm movement. If
    /// the palm was closed for longer than this, earlier points are
    /// discarded, so closing, moving, and reopening cannot count
    /// as a swipe. The gap tolerates a flickery Vision frame.
    static let swipeGapSeconds: TimeInterval = 0.15
    static let swipeHorizontalDominance: CGFloat = 2.0

    /// After a desktop switch, ignore swipes for this long so the
    /// tail of the same swipe does not switch again.
    static let swipeCooldown: TimeInterval = 0.9

    /// If the hand disappears mid-drag for longer than this, drop the window.
    static let handLostDropSeconds: TimeInterval = 0.6

    /// The central portion of the camera image maps to the full screen,
    /// so you do not have to reach the edges of the camera's view.
    static let activeAreaMin: CGFloat = 0.18
    static let activeAreaMax: CGFloat = 0.82

    /// Exponential smoothing factor for the pointer (0 = frozen, 1 = raw).
    static let pointerSmoothing: CGFloat = 0.45
}
