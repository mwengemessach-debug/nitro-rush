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

### Anti-aliasing

`project.godot` shipped with **every** anti-aliasing setting off, so the frame
had none at all and every thin edge (rails, wires, leaves, the crowd) crawled
and sparkled as soon as the car moved. At 200 km/h that reads as cheap.

Measured on 4.7.2, the `gl_compatibility` renderer implements **only MSAA**:
setting TAA or FXAA on it logs "not available when using the Forward+ renderer"
and does nothing. So the fix is one lever, tied to tier:

| Tier | MSAA | Debanding |
|---|---|---|
| POTATO / LOW | off | off |
| MEDIUM | 2x | on |
| HIGH | 4x | on |

MSAA only multiplies the edges that exist, so it costs no extra draw calls and
no measurable CPU. Night districts also got filmic tonemapping so the neon
highlights stop clipping to flat white inside the glow pass.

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
| APK, arm64 only | 42.8 MB |
| APK, armv7 only | 46.1 MB |
| APK, universal | 72.1 MB |
| Web (wasm + pck) | 24.1 MB |

All four are built and published together by CI on Godot 4.7.2. The 32-bit
split is the one cheap low-end phones need, and it had silently disappeared:
`export_presets.cfg` contained two blocks both indexed `[preset.3]`, and Godot
drops a preset whose index collides without reporting anything. The emulator
preset is now `[preset.4]`, and the build refuses to run if any preset index
is duplicated or a required preset name is missing.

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

* **The APK is now actually run on an Android device in CI.** GitHub's Linux
  runners have KVM, so every build boots an x86_64 Android 33 AVD, installs
  the real APK, launches it and drives it. That run has passed: the activity
  starts, the process stays alive, no crash dialog, no SIGSEGV, five chapters
  rebuilt and raced, no frozen frames, no multi-second stall, node count
  bounded. Frame times from the emulator (median 18 ms on a software GPU) are
  a smoke signal, not a phone measurement.
* It is still an **emulator with a software rasteriser**, not a physical
  low-end phone. GPU-bound behaviour (fill rate, thermal throttling, a real
  Mali/Adreno driver) cannot be reproduced there. What the emulator proves is
  that the build installs, launches, renders, and the game logic survives on
  Android's own runtime.
* Screenshot evidence was briefly all-white after the switch to the emulator:
  SwiftShader gave the game no working GLES3 surface, so every frame was
  blank while the game itself was healthy. The harness now boots the AVD on
  host GL (Mesa/llvmpipe) with Vulkan disabled.
* Frame times measured in CI are on a software rasteriser and are not
  predictive of phone performance. They only catch pathological regressions.
* A `user://perf_report.txt` is written at runtime with the real device's
  adapter, CPU count, tier and worst frame. That is the file to read if a
  specific phone misbehaves.

## Culling and batching (this pass)

Measured with `tools/bench.gd` (9 views around the lap, llvmpipe, tier MEDIUM).
Frame time on a software renderer says nothing useful, so the numbers that
matter are draw calls and triangles submitted.

| Stage | Draw calls | Triangles |
|---|---|---|
| Baseline (one node per city piece) | 1858 | ~453,000 |
| City baked into 44 chunks, Godot 4.3 | 326 | ~251,000 |
| Same source, Godot 4.7.2 | **214** | ~221,000 |
| Worst case (start straight, 4.7.2) | 384 | ~358,000 |

Moving from 4.3 to 4.7.2 cut draw calls by a third with **no code change**:
4.7's batching merges more of the same material state per frame, so the same
44 chunks and 5 cars are submitted in fewer calls. Mid-lap dropped from
155-162 draws to 135-162.

Anti-aliasing was added in the same pass (see below) and is free in draw
calls: 217 vs 214 draws, identical 7.0 ms/143 fps of CPU time.

What changed:

- **Car body bake.** Each GLB car was 15 meshes / 36 surfaces, submitted for
  colour *and* again for the shadow map: ~175 draw calls for five cars. The
  body is merged per material into one mesh instance (20 surfaces), with the
  four animated wheels left as nodes. Cars are now ~32 draw calls.
- **City chunks.** All 294 city pieces are baked into 44 chunk meshes, one
  material each (vertex-coloured). One chunk is one draw call *and* one
  bounding box, so Godot's frustum culling keeps working. An earlier attempt
  used one MultiMesh spanning the whole lap: it had fewer draw calls but three
  times the triangles, because merging removes the frustum test.
- **Distance cull.** Chunks outside the tier budget
  (`CULL_FAR_BY_TIER = [170, 230, 300, 400]` m) are switched off, swept at
  6 Hz and only when the camera has actually moved.
- **Car LOD.** Rivals further than 85 m render as a two-box proxy tinted to
  their livery; the player's car is always full detail.
- **Crowd.** 140 spectators were 64-segment capsules (~2200 triangles each,
  312k total). At six segments they look identical and cost 60 triangles.

## The story gate is gone

The career intro/outro dialogue used to sit between the menu and the track, and
it only advanced on **an explicit tap**: the first press completed the
typewriter, the second moved to the next line. Nothing auto-advanced and there
was no timeout, while the chapter's world was being rebuilt behind the box. On
a phone that is indistinguishable from the loading bug: the screen sits on a
finished-looking line and the game never starts unless the player happens to
keep tapping.

It is removed. One tap on the menu goes straight to the countdown; finishing a
race pays the prize and opens the garage with no outro to click through. The
`STORY` table is still the chapter table (districts, rival names, intros as
unused data) so careers and save files are unchanged. If a chapter's world does
not exist yet, the loading line shows while it stages a step per frame.

`tools/boot_test.tscn` now asserts the opposite of what it used to: no dialogue
box appears, the first tap reaches the countdown, and no chapter-load step runs
longer than 900 ms.

## Boot and story flow

The loading screen is a staged build: one slice per frame, with a progress
percentage and a **watchdog**. If any stage overruns 9 s it is skipped and
logged to `user://boot.log` -- a frozen loading screen is not an acceptable
failure mode, and before this a single throwing stage stopped the game forever.

The first tap on the menu no longer rebuilds the world. The boot already built
that chapter, so the story appears immediately; the first-tap cost went from
949 ms to ~0 ms. Later chapter changes are split across three frames
(track, scenery, cars) instead of one ~950 ms stall.

### The interface could be skipped entirely (found on the emulator)

The Android emulator run found the worst bug in this pass. The watchdog was
measuring **total** boot time rather than the current stage: `_boot_stage_started`
was set once and never advanced, so once boot passed 9 s the comparison stayed
true forever and every remaining stage was skipped, one per frame, in a burst.
Stage 6 is the only place the HUD and the menu labels are created, so a slow
phone got a game with **no interface at all** — no menu, no speed, no lap
counter, no result screen — and wrote to the null labels every frame:

```
[Boot] stage 6 overran (9007 ms), skipping
SCRIPT ERROR: Invalid assignment of property or key 'text' ... base Nil
SCRIPT ERROR: Cannot call method 'queue_redraw' on a null value.
```

That is precisely the low-end-phone case, on every launch, and nothing in the
headless gates caught it because a fast machine never hits the budget.

Fixed: the clock restarts after every stage and after every skip, so the
budget is genuinely per-stage. A skipped stage may cost scenery; it may never
cost the interface — the skip path and `_finish_boot()` both call
`_ensure_core_ui()`, which rebuilds the HUD, labels and audio if they are
missing. The HUD is also built *before* the audio synthesis, which is the
slowest stage on a weak CPU. `tools/watchdog_test.tscn` forces the condition
with a 1 ms stage budget: it fails 2 assertions on the old code and passes 10
now, and it is gated in CI.

`tools/boot_test.tscn` gates all of this in CI: boot budget, menu state,
first-tap budget, story visible, story leads into a race, no freeze during it.

| Boot milestone | Before | After |
|---|---|---|
| World built, loading screen finished | 2.1 s (no cap, could hang) | 2.1 s, 9 s watchdog per stage |
| First tap -> story on screen | 949 ms freeze | ~0 ms |
| Chapter change | ~950 ms stall | three frames, 80-130 ms each |
| Worst frame during the story | 949 ms | 273 ms |

## Per-frame CPU (4.7.2)

Measured with `tools/cpucost.tscn`, which times each system directly and is
independent of the rasteriser, so it transfers to a phone (where the CPU, not
the GPU, is usually the limit). Microseconds per frame:

| System | Before | After |
|---|---|---|
| update_visuals (5 cars) | 135 | 89 |
| step_skid | 116 | 95 |
| update_travel_city | 12 | 7.4 |
| **total driven** | **543** | **512** |
| **total, LOW tier** | 538 | **430** |

What changed:

- **Drift smoke and dust share one mesh and one material.** Every puff used to
  allocate a `SphereMesh`, a `StandardMaterial3D`, a mesh instance and its RIDs;
  two puffs per car per 50 ms made the allocator the busiest thing in a drift,
  and a collection is a visible hitch.
- **Skid marks iterate live slots only** and skip the instance-colour write when
  the fade value has not changed. It used to walk all 288 slots and write 288
  colours every frame, dirtying the whole MultiMesh buffer.
- **The travel-city grid is rebuilt only when the camera crosses a cell.** It
  walked a (2·span+1)² neighbourhood every 0.4 s, and building a block inside
  that walk is what produced the 2.7 ms single-frame spikes.
- **LOW tier and below skip rival eye-candy.** Body roll, squash, wheel spin,
  dust and skid ribbons are per-car per-frame work; on a weak phone the rivals
  are distance proxies for most of the lap anyway. The player's car keeps all of
  it. `--tier=` on `cpucost.tscn` reproduces the comparison.
