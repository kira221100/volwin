# Changelog

## v1.0.0 (2026-12-23)

Initial public release of **VolWin** for macOS 14.2+.

### Highlights
- **Per-App Volume Without Virtual Drivers**: Built directly on macOS 14.2+ CoreAudio Process Taps (`CATapDescription` + private Aggregate Device) — no BlackHole or kernel extension required.
- **Studio Fader Console with Native Liquid Glass**: Uses macOS 26+ `NSGlassEffectView`, `GlassEffectContainer`, and `.glassEffect` (with a calm translucent fallback on macOS 14.2–15). Vertical recessed faders with carved track depth, machined fader caps, etched Master scale labels (`100` / `50` / `0`), focus-dimming while scrubbing, and trackpad haptic detents.
- **Live Meters & App-Icon Accent Hues**: 10-segment LED peak meters on every active app and Master, plus calm, desaturated liquid fills sampled from each app's icon.
- **1-Click `Solo` (`S`) & Studio `DIM`**: Solo any app to mute everything else (and restore previous mute states on click); click `DIM` to drop system volume to `22%` for quick conversations.
- **Optional 200% Boost**: Smooth `tanhf` soft-clipping prevents harsh digital clipping above `100%`.
- **Control Center Tile Settings**: 2×2 glass module tiles (*200% Boost*, *Idle Apps*, *Launch at Login*, *Save Levels*), sculpted keycap shortcut buttons (`⌘⇧A`, `⌥A`, `⌃⇧A`, `⌘⌥A`), and Reset Position / Reset Volumes pills.
- **Efficiency-First**: `0.0%` idle CPU and paused background animations/metering whenever the panel is hidden, lazy tap lifecycle, zero-thread-hop real-time audio path, and downsampled icon caching.
