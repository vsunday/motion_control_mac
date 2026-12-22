# Motion Window Control — pinch-to-drag MVP

A native macOS app that tracks your hand with the camera and lets you
drag other apps' windows by pinching, maximize them by fully opening
your palm, and change desktop with an open-palm swipe.

- Camera + hand tracking: AVFoundation + Apple Vision (on-device only,
  nothing is recorded or uploaded)
- Window moving: macOS Accessibility API
- Requires macOS 13 or later

## Run it (Xcode, recommended)

1. Open `MotionWindowControl.xcodeproj` in Xcode.
2. Select the **MotionWindowControl** target → **Signing & Capabilities**
   → choose your Personal Team. (No paid developer account needed.)
3. Press **Run** (⌘R).
4. In the app, press **Start Camera** and allow camera access.
5. Press **Grant Accessibility**, then in System Settings >
   Privacy & Security > Accessibility, enable **MotionWindowControl**.
   If it does not appear in the list, use the **+** button and add the
   built app, or press Grant Accessibility again after the first run.

## Run it (no Xcode project, fallback)

With Xcode Command Line Tools installed:

```sh
sh build.sh
open build/MotionWindowControl.app
```

This ad-hoc signs the app, so macOS may ask for Camera and
Accessibility permission again after every rebuild. The Xcode route
keeps a stable signature and is better for iterating.

## Gestures

| Gesture | Action |
|---|---|
| Hold a fist ~1 second | Arm / disarm (pointer ring turns green when armed) |
| Move hand | Move the pointer ring (thumb–index midpoint is the pointer) |
| Pinch thumb + index together | Grab the window under the pointer |
| Move hand while pinched | Drag the window |
| Release pinch | Drop the window |
| Fully open palm, hold still briefly | Maximize the window under the pointer; repeat to restore it |
| Swipe open palm left | Next desktop |
| Swipe open palm right | Previous desktop |

The app refuses to control its own window, so move it aside and point
at another app's window. This MVP maps your hand to the **primary
display only**.

Desktop switching synthesizes the standard Mission Control shortcuts
(Control+Right / Control+Left), since macOS has no public API to switch
Spaces directly. If swipes do nothing, check that "Move left/right a
space" is enabled in System Settings > Keyboard > Keyboard Shortcuts >
Mission Control.

## Tuning

All thresholds live in `MotionWindowControl/HandData.swift`
(`GestureConfig`). The app window shows the live **pinch ratio** and detected **gesture**,
so you can watch your own numbers and adjust:

- `pinchStartRatio` (0.38): pinch begins below this. Raise it if you
  have to pinch very hard; lower it if pinches trigger accidentally.
- `pinchReleaseRatio` (0.55): pinch ends above this.
- `maximizeHoldSeconds` (0.35): how long a fully open palm must be
  held still to maximize. Raise it if maximize triggers while you are
  starting a swipe.
- `swipeMinDistance` (0.24): how far an open palm must travel to
  switch desktop. Lower it if swipes feel like hard work; raise it if
  ordinary hand movement switches desktops.
- `pointerSmoothing` (0.45): lower = steadier but laggier pointer.
- `activeAreaMin/Max` (0.18–0.82): the part of the camera view that
  maps to the full screen. Widen the range if the pointer feels too
  sensitive; narrow it if reaching screen edges is hard.

## Troubleshooting

- **Pointer moves but windows don't drag:** Accessibility permission is
  missing or was granted to a previous build. Check the Accessibility
  indicator in the app window, and re-enable the app in System Settings.
  If you rebuilt with `build.sh`, remove the old entry and add the new
  app again.
- **"No draggable window under the pointer":** you are pointing at the
  desktop, the menu bar, or this app's own window. Point at another
  app's window.
- **Hand not detected:** improve lighting, keep your whole hand in
  frame, palm facing the camera, roughly 40–80 cm away.
- **Pinch triggers while just pointing:** lower `pinchStartRatio`.
- **Swipe does nothing:** the Mission Control "Move left/right a
  space" shortcuts (Control+arrow) are disabled or remapped; see the
  Gestures section. Also make sure the app is armed (green ring) —
  swipes only count while armed.
- **Maximize does nothing:** all five fingers must be clearly
  extended and spread, held still briefly, with the pointer over
  another app's window. Watch the Gesture readout in the app window:
  it should say "Fully open palm".
- **Window drops mid-drag:** the hand left the frame or the pinch
  opened past `pinchReleaseRatio`. Raise `pinchReleaseRatio` if your
  natural pinch is loose.

## Known MVP limits

- Primary display only; no multi-monitor mapping yet.
- One hand only; no resize, snap, or minimize gestures yet.
- Some apps with custom window handling may ignore Accessibility moves.
- Full-screen windows cannot be dragged (macOS restriction).

## Next steps we could add

- Two-hand pinch to resize
- Swipe up/down to minimize / Mission Control
- Snap windows to halves
- Multi-display support and per-gesture calibration screen
