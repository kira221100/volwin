# VolWin

A lightweight, native macOS floating per-app volume mixer — built with **Swift**, **AppKit**, **SwiftUI**, **CoreAudio Process Taps** (no virtual audio driver needed), and native **macOS 26+ Liquid Glass**.

> Sibling app to [ClipWin](https://github.com/kira221100/clipwin) (floating clipboard manager & emoji picker for macOS).

## Download & Install

### Option 1: Homebrew (Recommended)
```bash
brew install --cask --no-quarantine kira221100/tap/volwin
```

### Option 2: Direct Download (`.dmg`)
1. Download the latest **`VolWin-...dmg`** from [GitHub Releases](https://github.com/kira221100/volwin/releases/latest).
2. Open the `.dmg` and drag **VolWin.app** into **Applications**.
3. Since this free open-source build is ad-hoc signed (not notarized with a paid Apple Developer ID), clear macOS's quarantine flag once before opening:
   ```bash
   xattr -cr /Applications/VolWin.app
   ```
   *(Or right-click **VolWin.app** → **Open**, or allow it in **System Settings → Privacy & Security**.)*

> **Requires:** macOS 14.2 (Sonoma) or later (Apple Silicon & Intel). Native Liquid Glass renders on macOS 26+, with a clean translucent fallback on macOS 14.2–15.

---

## Enable Per-App Volume Control (Permission)

macOS requires **Screen & System Audio Recording** permission so VolWin can adjust volume levels for individual apps using CoreAudio Process Taps:

1. Open **VolWin** (`⌘⇧A` or click the speaker icon in the menu bar).
2. When prompted (or by clicking **Open** on the in-app banner), enable **VolWin** in **System Settings → Privacy & Security → Screen & System Audio Recording**.

All audio processing runs locally on your Mac. Audio is never recorded or sent anywhere.

---

## Features

- **No Virtual Audio Drivers**: Uses macOS 14.2+ CoreAudio Process Taps (`CATapDescription` with `.mutedWhenTapped`) and a private Aggregate Device — zero BlackHole or kernel extensions.
- **Vertical Studio Fader Console**: Side-by-side vertical faders with carved track depth, machined fader caps, micro-etched ticks + Master scale labels (`100` / `50` / `0`), focus-dimming while scrubbing, and trackpad haptic ticks at `100%` and `0%`.
- **Native Liquid Glass**: Uses `NSGlassEffectView` as the borderless non-activating panel shell and `GlassEffectContainer` + `.glassEffect` on floating interactive controls (Output Device pill, `DIM`, Pin, Controls).
- **App-Icon Ambient Hues & Live Meters**: Calm, desaturated liquid fills sampled from each app's icon plus 10-segment LED peak meters on Master and every active app.
- **1-Click `Solo` (`S`)**: Hover any app channel (or right-click it) and hit **`S`** to solo it while remembering prior mute states; click again or tap the header **`SOLO ×`** pill to restore.
- **1-Click Studio `DIM`**: Drops master volume to `22%` for quick conversations and snaps back on a second click.
- **Optional 200% Boost**: Amplify quiet apps past `100%` with smooth `tanhf` soft-clipping and a magnetic `100%` detent.
- **Output Device Switcher**: Quickly switch between AirPods, Bluetooth headphones, built-in speakers, and external audio interfaces.
- **Control Center Tile Settings**: 2×2 glass module tiles (*200% Boost*, *Idle Apps*, *Launch at Login*, *Save Levels*) and sculpted keycap shortcut buttons (`⌘⇧A`, `⌥A`, `⌃⇧A`, `⌘⌥A`).
- **Built for Battery Life**: `0.0%` idle CPU (all animations and metering pause when hidden), lazy tap lifecycle (untouched apps stay at zero overhead), direct HAL IO thread audio callback, and downsampled icon caching.

---

## Controls & Shortcuts

| Action | Shortcut / Interaction |
| --- | --- |
| Toggle floating console | `⌘⇧A` *(customizable: `⌥A`, `⌃⇧A`, `⌘⌥A`)* |
| Adjust volume | Drag vertically on any fader, or scroll vertically over it |
| Scroll between apps | Swipe horizontally across the fader strip *(axis-locked so it won't nudge volumes)* |
| Reset to `100%` | Double-click any fader (or right-click → **Reset to 100%**) |
| Mute / unmute | Click the app icon or Master speaker icon beneath a fader |
| Solo an app | Hover an app channel and click **`S`** (or right-click → **Solo**) |
| Dim master volume | Click **`DIM`** in the header |
| Move panel | Drag anywhere along the top header bar or grip pill |
| Close panel | `Esc`, hotkey, or click outside (unless pinned) |

---

## Build from Source

```bash
git clone https://github.com/kira221100/volwin.git
cd volwin
swift test
bash scripts/build_app.sh
open build/VolWin.app
```

To build a universal `.dmg` and `.zip` release package:

```bash
VERSION=1.0.0 UNIVERSAL=1 bash scripts/release.sh
```

## License

[MIT](LICENSE)
