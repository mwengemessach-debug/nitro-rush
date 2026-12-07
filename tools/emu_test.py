#!/usr/bin/env python3
"""
Drives Nitro Rush on a real Android emulator and proves it works.

This does not trust anything the game prints: it reads the pixels of the
device screen with adb screencap. A screenshot that is a single flat colour is
the blank-screen failure mode; a screenshot with real variety is a rendered
frame. It also checks the process is alive and collected no fatal errors.

Exit code 0 only if every check passes.
"""
import os
import re
import struct
import subprocess
import sys
import time

PKG = "com.ashnaai.nitrorush"
OUT = "emu_shots"
fails = []
notes = []


def sh(cmd, timeout=120, check=False):
    p = subprocess.run(cmd, shell=True, capture_output=True, text=True,
                       timeout=timeout)
    if check and p.returncode != 0:
        notes.append(f"cmd failed ({p.returncode}): {cmd}\n{p.stderr[:400]}")
    return p


def adb(cmd, timeout=120):
    return sh(f"adb {cmd}", timeout=timeout)


def png_size(path):
    """Width and height straight out of the PNG header.

    This is the only reliable source: `wm size` reports the display in its
    natural orientation, but the game runs in landscape, so taps computed from
    it landed off-screen and did nothing.
    """
    try:
        d = open(path, "rb").read(24)
        w, h = struct.unpack(">II", d[16:24])
        return int(w), int(h)
    except Exception:
        return 1080, 1920


def screen_size():
    tmp = shot("00_size")
    return png_size(tmp)


def tap(x, y):
    adb(f"shell input tap {x} {y}")
    time.sleep(0.35)


def shot(name):
    os.makedirs(OUT, exist_ok=True)
    remote = f"/sdcard/{name}.png"
    local = os.path.join(OUT, f"{name}.png")
    # exec-out streams the PNG straight from the device; the shell+pull route
    # can hand back a stale or partially written file on some images.
    try:
        r = subprocess.run(["adb", "exec-out", "screencap", "-p"],
                           capture_output=True, timeout=120)
        if r.returncode == 0 and len(r.stdout) > 1000:
            with open(local, "wb") as f:
                f.write(r.stdout)
            if screenshot_is_rendered(local):
                return local
    except Exception:
        pass
    adb(f"shell screencap -p {remote}")
    adb(f"pull {remote} {local}")
    return local


def shot_bytes(path):
    return os.path.getsize(path) if os.path.exists(path) else 0


def screenshot_is_rendered(path):
    """True if the screenshot contains an actual rendered frame.

    A blank-screen crash produces a PNG that is one flat colour (or black).
    Decoding is done with Godot itself, so the runner needs no extra Python
    packages: a tiny throwaway project loads the PNG and counts distinct
    colours on a sampled grid.
    """
    probe_dir = "emu_probe"
    os.makedirs(probe_dir, exist_ok=True)
    abs_path = os.path.abspath(path)
    with open(os.path.join(probe_dir, "probe.gd"), "w") as f:
        f.write(
            "extends SceneTree\n"
            "func _init() -> void:\n"
            f"\tvar img := Image.load_from_file(\"{abs_path}\")\n"
            "\tif img == null:\n"
            "\t\tprint(\"PROBE ERR\")\n"
            "\t\tquit(1)\n"
            "\t\treturn\n"
            "\tvar seen := {}\n"
            "\tvar step := maxi(1, img.get_width() / 160)\n"
            "\tfor y in range(0, img.get_height(), step):\n"
            "\t\tfor x in range(0, img.get_width(), step):\n"
            "\t\t\tvar c := img.get_pixel(x, y)\n"
            "\t\t\tseen[\"%d_%d_%d\" % [int(c.r * 31), int(c.g * 31), int(c.b * 31)]] = true\n"
            "\tvar lit := 0\n"
            "\tvar tot := 0\n"
            "\tfor y in range(0, img.get_height(), 8):\n"
            "\t\tfor x in range(0, img.get_width(), 8):\n"
            "\t\t\ttot += 1\n"
            "\t\t\tvar c2 := img.get_pixel(x, y)\n"
            "\t\t\tif maxf(c2.r, maxf(c2.g, c2.b)) > 0.12:\n"
            "\t\t\t\tlit += 1\n"
            "\tprint(\"PROBE colours=\", seen.size(), \" lit=\", lit, \" of \", tot, \" size=\", img.get_width(), \"x\", img.get_height())\n"
            "\tquit(0)\n"
        )
    godot = os.environ.get("GODOT_BIN", "./godot")
    if not os.path.exists(godot):
        ok = [c for c in ("/tmp/tools/Godot_v4.7.2-stable_linux.x86_64",
                          "./Godot_v4.7.2-stable_linux.x86_64")
              if os.path.exists(c)]
        godot = ok[0] if ok else godot
    out = sh(f"{godot} --headless --path . --script res://emu_probe/probe.gd",
             timeout=120)
    m = re.search(r"colours=(\d+)", out.stdout + out.stderr)
    # a 3D view that failed to render leaves the HUD text on black: many
    # colours (antialiased glyph edges) but almost no lit pixels
    lit = re.search(r"lit=(\d+)", out.stdout + out.stderr)
    if not m:
        notes.append(f"probe failed for {path}: {(out.stdout + out.stderr)[-200:]}")
        return False
    colours = int(m.group(1))
    lit = int(lit.group(1)) if lit else -1
    print(f"   {os.path.basename(path)}: {colours} distinct colours, {lit} lit samples")
    if lit >= 0:
        return colours >= 8 and lit > 20
    return colours >= 8


def check(ok, what, detail=""):
    if ok:
        print(f"  PASS  {what}")
    else:
        print(f"  FAIL  {what}  {detail}")
        fails.append(what)


def main():
    os.makedirs(OUT, exist_ok=True)
    try:
        run()
    finally:
        finish()


def run():
    os.makedirs(OUT, exist_ok=True)
    adb("start-server")
    time.sleep(2)
    p = adb("devices")
    print("devices:\n" + p.stdout)

    # ---- 1. install
    apk = "builds/NitroRush-emu.apk"
    print(f"installing {apk} ({os.path.getsize(apk) / 1e6:.1f} MB)")
    r = adb(f"install -r -t {apk}", timeout=420)
    check("Success" in r.stdout, "APK installs on the device", r.stdout[-300:] + r.stderr[-300:])
    if "Success" not in r.stdout:
        return

    # ---- 2. launch and wait for the first rendered frame
    # Android shows a one-time "Viewing full screen - Got it" dialog over any
    # immersive app. On a phone the player taps it once; here it must not eat
    # the tap that is supposed to start the game.
    adb("shell settings put secure immersive_mode_confirmations confirmed")
    # Software GLES cost scales with pixels. At the Pixel 5's native 2340x1080
    # this emulator renders ~12 frames in a minute, so the game never gets past
    # the first dialogue line and the 3D view looks black simply because it has
    # not been drawn yet. Drop to a phone-plausible 1280x600 first: it is still
    # a real Android surface, just one the software rasteriser can keep up with.
    adb("shell wm size 1280x600")
    adb("shell wm density 160")
    time.sleep(3)
    adb(f"shell am force-stop {PKG}")
    adb(f"shell logcat -c")
    adb(f"shell monkey -p {PKG} -c android.intent.category.LAUNCHER 1", timeout=60)
    booted = False
    for i in range(60):
        time.sleep(2)
        g = sh(f"adb shell dumpsys gfxinfo {PKG} framestats | head -5")
        pid = adb(f"shell pidof {PKG}").stdout.strip()
        if pid and i >= 2:
            booted = True
            print(f"  process up after {(i + 1) * 2}s (pid {pid})")
            break
    check(booted, "game process starts and stays alive")
    if not booted:
        return

    time.sleep(20)
    W, H = screen_size()
    print(f"screen {W}x{H}")
    # if the immersive prompt is still up, dismiss it: it sits in the middle and
    # its "Got it" button is right of centre
    for _ in range(2):
        tap(int(W * 0.65), int(H * 0.52))
        time.sleep(1.0)

    # ---- 3. the app must be the thing on screen, not a crash dialog
    focus = adb("shell dumpsys window | grep -E 'mCurrentFocus|mFocusedApp'").stdout
    crash = adb("shell dumpsys activity processes | grep -i 'crash' | head -3").stdout
    print("  focus:", focus.strip()[:200])
    on_top = PKG in focus or "GodotApp" in focus or "godot" in focus.lower()
    check(on_top, "game window is on top (no crash dialog)", (focus + crash)[:300])

    s0 = shot("01_boot")
    print(f"  boot screenshot: {s0}")
    time.sleep(6)
    s1 = shot("02_menu")
    print(f"  menu screenshot: {s1}")
    check(screenshot_is_rendered(s1), "menu renders real pixels (not a blank screen)", s1)

    # ---- 4. tap through the menu and the story
    taps = 0
    for i in range(9):
        tap(W // 2, int(H * 0.55))
        taps += 1
        time.sleep(1.2)
    shot("03_story")
    for i in range(12):
        tap(W // 2, int(H * 0.55))
        taps += 1
        time.sleep(1.0)
    s4 = shot("04_race")
    print(f"  race screenshot: {s4}")
    print(f"  {taps} taps sent at {W}x{H}")
    check(screenshot_is_rendered(s4), "the race renders real pixels", s4)

    # ---- 5. hold "accelerate": touch the right hand side of the screen
    for i in range(3):
        adb(f"shell input swipe {int(W * 0.8)} {int(H * 0.8)} {int(W * 0.8)} {int(H * 0.8)} 2500")
    s5 = shot("05_driving")
    check(screenshot_is_rendered(s5), "the game still renders after driving", s5)

    # ---- 5b. the frame must change over time, i.e. the game is animating
    s_a = shot("06_anim_a")
    time.sleep(3.0)
    s_b = shot("06_anim_b")
    import hashlib
    ha = hashlib.sha256(open(s_a, "rb").read()).hexdigest()
    hb = hashlib.sha256(open(s_b, "rb").read()).hexdigest()
    check(ha != hb, "the game is animating (two frames differ)", f"{ha[:8]} == {hb[:8]}")

    # ---- 6. everything still alive after ~40 s of play, no fatal errors
    pid2 = adb(f"shell pidof {PKG}").stdout.strip()
    check(bool(pid2), "still running after tapping into the race", "process gone")
    log = adb("shell logcat -d -s Godot:* AndroidRuntime:E DEBUG:*:* libc:*").stdout
    fatal = [ln for ln in log.splitlines() if "FATAL" in ln or "SIGSEGV" in ln]
    check(not fatal, "no fatal error or SIGSEGV in logcat", "\n".join(fatal[:5]))
    for ln in log.splitlines():
        if "Godot" in ln or "Boot" in ln or "Cull" in ln:
            print("   log>", ln[:180])

    # ---- 7. frame timing the device actually reported
    gfx = adb(f"shell dumpsys gfxinfo {PKG}").stdout
    for ln in gfx.splitlines():
        if any(k in ln for k in ("Total frames rendered", "Janky frames",
                                 "50th percentile", "90th percentile",
                                 "99th percentile", "Number Missed Vsync")):
            print("   gfx>", ln.strip())


def finish():
    print()
    if fails:
        print("EMULATOR CHECKS FAILED: " + "; ".join(fails))
        sys.exit(1)
    print("EMULATOR CHECKS PASSED")
    sys.exit(0)


if __name__ == "__main__":
    main()
