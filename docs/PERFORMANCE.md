# Performance and device support

## What was actually wrong with the blank screen

Two independent faults, both confirmed from rendered frames:

1. **`renderer/rendering_method="mobile"`** — this is Godot's Vulkan backend.
   A phone with no Vulkan driver opens the window and never presents a frame.
   That is what a blank screen looks like, and it is silent: no crash, no
   error dialog.
2. **Menu labels with no width.** `title_lbl` and `sub_lbl` used an anchor
   preset but never set a size or alignment, so the Label clipped its own
   text to a zero-width rectangle. Even with a working renderer the boot
   screen was empty apart from the small HUD labels.

Both are fixed and both now have a regression check (see Testing).

## Renderer choice

`gl_compatibility` (OpenGL ES 3.0) rather than `mobile` (Vulkan).

* Every Android handset from roughly 2014 onward supports ES 3.0.
* On weak mobile GPUs the Compatibility renderer is also the *fastest* path,
  not just the most compatible one.
* Cost: no SSAO, no screen-space reflections, no volumetric fog. None of
  those were shipping anyway.

## Quality tiers

Four tiers, chosen at boot from CPU count and GPU name, then corrected at
runtime from measured frame time (2 s windows, with hysteresis so it does not
oscillate).

| Tier | Render scale | Crowd | City blocks | Skid quads | Shadow map |
|------|--------------|-------|-------------|------------|------------|
| POTATO | 0.55 | none | half | none | off |
| LOW | 0.68 | 40 | half | 64 | 512 |
| MEDIUM | 0.82 | 90 | all | 180 | 1024 |
| HIGH | 1.00 | 140 | all | 288 | 2048 |

Render scale is the lever that matters: a Mali-400 class GPU runs out of fill
rate long before it runs out of triangles.

Players override it with **Q** in the garage (`AUTO`/`POTATO`/`LOW`/`MEDIUM`/
`HIGH`), and the choice persists in the career save.

## Boot

The whole world used to be built inside `_ready()`: circuit, 89 car models,
city dressing, presence pass. On a slow device that is seconds of a frozen
window, and on a slow enough one Android kills the app for not responding
before the first frame arrives.

The build is now sliced across frames (`tick_boot()`), with the title and a
loading line on screen from the first hundred milliseconds. Measured boot: 11
frames to a playable menu.

## Size

| Artifact | Size |
|---|---|
| APK, arm64 only | 43.5 MB |
| APK, armv7 only | 45.6 MB |
| APK, universal | 67.5 MB |
| Web (wasm + pck) | 23.4 MB |

Music was re-encoded from 44.1 kHz/16-bit to 22 kHz/8-bit: 8.8 MB → 2.3 MB.
The PCK dropped from 23.6 MB to 16.8 MB. Test scaffolding is excluded from all
release builds.

## Testing

`tools/android_test.tscn` — 22 assertions, run in CI before any APK is
published. **If it fails, nothing ships.** It covers staged boot, menu label
geometry, car and circuit construction, five chapters rebuilt and raced with
stuck-detection, ghost telemetry, garage and save/load stress, frame-time
distribution and node-count bounds.

`tools/feel_test.tscn` — handling regression (top speed, lap time, wall hits,
finish rank).

## Honest limits

* No Android emulator was available in the build environment (no KVM), so the
  APK was **not** run on an emulated device. It is verified as: valid zip,
  correct native libraries per split, correct manifest/dex/resources, CI soak
  test green, and playthrough-verified in the browser build on the same
  renderer.
* Frame times measured in CI are on a software rasteriser and are not
  predictive of phone performance. They only catch pathological regressions.
* A `user://perf_report.txt` is written at runtime with the real device's
  adapter, CPU count, tier and worst frame. That is the file to read if a
  specific phone misbehaves.
