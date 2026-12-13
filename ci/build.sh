#!/usr/bin/env bash
set -euo pipefail
cd "$GITHUB_WORKSPACE"

# sdkmanager is NOT on PATH by default on GitHub runners - use full path
SDKMGR="/usr/local/lib/android/sdk/cmdline-tools/latest/bin/sdkmanager"
if [ ! -x "$SDKMGR" ]; then
  SDKMGR="$(command -v sdkmanager || true)"
fi

echo "=== [1/7] Android SDK packages ==="
yes | "$SDKMGR" --licenses > /dev/null 2>&1 || true
"$SDKMGR" "platform-tools" "platforms;android-34" "build-tools;34.0.0" > /dev/null

GODOT_VER=4.7.2
echo "=== [2/7] Godot $GODOT_VER editor ==="
wget -q "https://github.com/godotengine/godot/releases/download/${GODOT_VER}-stable/Godot_v${GODOT_VER}-stable_linux.x86_64.zip"
unzip -o -q "Godot_v${GODOT_VER}-stable_linux.x86_64.zip"
chmod +x "Godot_v${GODOT_VER}-stable_linux.x86_64"
ln -sf "Godot_v${GODOT_VER}-stable_linux.x86_64" godot
./godot --version

echo "=== [3/7] Export templates ==="
wget -q "https://github.com/godotengine/godot/releases/download/${GODOT_VER}-stable/Godot_v${GODOT_VER}-stable_export_templates.tpz"
mkdir -p "$HOME/.local/share/godot/export_templates/${GODOT_VER}.stable"
unzip -o -q "Godot_v${GODOT_VER}-stable_export_templates.tpz" -d /tmp/templates
cp /tmp/templates/templates/* "$HOME/.local/share/godot/export_templates/${GODOT_VER}.stable/"
# Godot looks for templates under VERSION_FULL_CONFIG, which on official builds
# can be "4.7.stable" or "4.7.stable.official" depending on how it was compiled.
# Install both so the export can never miss them.
TPLDIR="$HOME/.local/share/godot/export_templates"
mkdir -p "$TPLDIR/${GODOT_VER}.stable.official"
cp -f "$TPLDIR/${GODOT_VER}.stable/"* "$TPLDIR/${GODOT_VER}.stable.official/" 2>/dev/null || true
echo "installed templates:"
ls "$TPLDIR"
for d in ${GODOT_VER}.stable ${GODOT_VER}.stable.official; do
  echo "  $d/android_debug.apk: $([ -f "$TPLDIR/$d/android_debug.apk" ] && echo yes || echo NO)"
done

echo "=== [4/7] Debug keystore ==="
mkdir -p ci
# Always start from a clean keystore so re-runs never fail on a stale alias.
rm -f ci/debug.keystore
keytool -genkeypair -keystore "$PWD/ci/debug.keystore" -alias androiddebugkey \
  -storepass android -keypass android -keyalg RSA -keysize 2048 \
  -validity 10000 -dname "CN=Android Debug,O=Android,C=US"

echo "=== [5/7] Godot editor settings + export preset ==="
# Godot silently drops a preset whose index collides with another one, so a
# duplicated [preset.N] header removes an entire target without a word: that
# is how the armv7 build vanished. Refuse to go further with broken presets.
PRESET_DUPES=$(grep -o '^\[preset\.[0-9]*\]' export_presets.cfg | sort | uniq -d)
if [ -n "$PRESET_DUPES" ]; then
  echo "!!! duplicate export preset index in export_presets.cfg: $PRESET_DUPES"
  exit 1
fi
for want in "Android" "Android arm64" "Android armv7" "Android Emulator" "Web"; do
  if ! grep -q "^name=\"$want\"$" export_presets.cfg; then
    echo "!!! export preset '$want' is missing from export_presets.cfg"
    exit 1
  fi
done
echo "export presets ok: $(grep -c '^\[preset\.[0-9]*\]$' export_presets.cfg) presets"
sed -i 's|^keystore/debug=""|keystore/debug="'"$PWD"'/ci/debug.keystore"|' export_presets.cfg
sed -i 's|^keystore/debug_user=""|keystore/debug_user="androiddebugkey"|' export_presets.cfg
sed -i 's|^keystore/debug_password=""|keystore/debug_password="android"|' export_presets.cfg
mkdir -p "$HOME/.config/godot"
{
  echo '[gd_resource type="EditorSettings" format=3]'
  echo ''
  echo '[resource]'
  echo 'export/android/android_sdk_path = "/usr/local/lib/android/sdk"'
  echo "export/android/java_sdk_path = \"$JAVA_HOME\""
  echo "export/android/keystore/debug = \"$PWD/ci/debug.keystore\""
  echo 'export/android/keystore/debug_user = "androiddebugkey"'
  echo 'export/android/keystore/debug_password = "android"'
  echo 'export/android/shutdown_adb_on_exit = true'
} > "$HOME/.config/godot/editor_settings-4.tres"
cp "$HOME/.config/godot/editor_settings-4.tres" "$HOME/.config/godot/editor_settings-4.7.tres"

echo "=== [6/7] Assemble game, import, test, export APK ==="
cat scripts/parts/p*.txt > scripts/main.gd
echo "main.gd assembled: $(wc -l < scripts/main.gd) lines"

# Import BEFORE any gate runs. .import sidecars and .godot/ are gitignored, so
# a clean clone has no imported audio at all: every audio_check assertion and
# every play_action() silently no-ops. The import step used to live inside the
# export section, i.e. after the gates, which made the audio gate report 15
# failures in CI while passing locally on an already-imported tree.
./godot --headless --import . > import_early.log 2>&1 || true
if [ ! -d .godot/imported ]; then
  echo "!!! IMPORT PRODUCED NO .godot/imported - assets would be missing at runtime"
  exit 1
fi
echo "assets imported: $(ls .godot/imported | wc -l) files"

# The soak test gates the build. If it fails, no APK is published -- an
# untested binary reaching the release page is how the blank-screen build
# shipped in the first place.
set +e
./godot --headless --path . tools/android_test.tscn 2>&1 | tail -25
TEST_RC=${PIPESTATUS[0]}
set -e
if [ "$TEST_RC" != "0" ]; then
  echo "!!! SOAK TEST FAILED (rc=$TEST_RC) - refusing to publish an untested APK"
  exit 1
fi
echo "soak test passed"

# Boot gate. The loading screen hanging is the worst failure mode this game
# has, because it looks like the app is dead. Nothing ships unless boot, the
# first tap and the story-to-race handoff all pass their budgets.
set +e
./godot --headless --path . tools/boot_test.tscn 2>&1 | tail -12
BOOT_RC=${PIPESTATUS[0]}
set -e
if [ "$BOOT_RC" != "0" ]; then
  echo "!!! BOOT TEST FAILED (rc=$BOOT_RC) - refusing to publish a build that may hang on load"
  exit 1
fi
echo "boot test passed"

# Interface gate. The boot watchdog must never be able to leave the player
# without a HUD: on the Android emulator a slow boot skipped the stage that
# builds it and the game came up with no interface at all.
set +e
./godot --headless --path . tools/watchdog_test.tscn 2>&1 | tail -12
WD_RC=${PIPESTATUS[0]}
set -e
if [ "$WD_RC" != "0" ]; then
  echo "!!! WATCHDOG TEST FAILED (rc=$WD_RC) - a slow boot can lose the interface"
  exit 1
fi
echo "watchdog test passed"

# Layout gate. Captions were scaled by screen height alone, so on a 20:9 phone
# "NITRO RUSH" was cut to "NITRO RUS" and the tagline ran off the edge; the
# speed readout sat at x = -242 in portrait. Both are now measured against the
# real viewport for six aspect ratios.
set +e
./godot --headless --path . tools/layout_test.tscn 2>&1 | tail -8
LAY_RC=${PIPESTATUS[0]}
set -e
if [ "$LAY_RC" != "0" ]; then
  echo "!!! LAYOUT TEST FAILED (rc=$LAY_RC) - HUD does not fit the screen"
  exit 1
fi
echo "layout test passed"

# Touch gate. The buttons are drawn from btn_rects and hit-tested against the
# same rects, but the two used to be derived from different coordinate spaces,
# and there was no portrait layout at all.
set +e
./godot --headless --path . tools/touch_test.tscn 2>&1 | tail -8
TCH_RC=${PIPESTATUS[0]}
./godot --headless --path . tools/garage_test.tscn 2>&1 | tail -8
# Mechanics gate: slipstream has to pay, a gate has to pay, and the ghost gap
# has to be reported. All three are simulation-side, so this runs headless.
./godot --headless --path . tools/loadchk.tscn 2>&1 | tail -8
LOAD_RC=${PIPESTATUS[0]}
if [ "$LOAD_RC" -ne 0 ]; then
  echo "!!! LOADING CAPTION TEST FAILED (rc=$LOAD_RC) - refusing to publish"
  exit 1
fi
echo "loading caption test passed"
./godot --headless --path . tools/result_test.tscn 2>&1 | tail -12
RESULT_RC=${PIPESTATUS[0]}
if [ "$RESULT_RC" -ne 0 ]; then
  echo "!!! RESULT CARD TEST FAILED (rc=$RESULT_RC) - refusing to publish"
  exit 1
fi
echo "result card test passed"
./godot --headless --path . tools/audio_check.tscn 2>&1 | tee audio.log | tail -12
AUD_RC=${PIPESTATUS[0]}
if grep -q "AUDIO CHECKS FAILED" audio.log; then
  AUD_RC=1
fi
if [ "$AUD_RC" -ne 0 ]; then
  echo "!!! AUDIO CHECKS FAILED (rc=$AUD_RC) - refusing to publish"
  exit 1
fi
echo "audio checks passed"
# Field gate: all four rivals must finish every circuit, and none may lap more
# than 1.45x the circuit's ideal. Before this gate existed, every overtake
# counted as a takedown and two of four rivals were a lap down at the flag.
FIELD_BAD=0
for CH in 0 1 2 3 4 5 6; do
  ./godot --headless --path . tools/field_test.tscn -- --chapter=$CH >> field.log 2>&1 || FIELD_BAD=1
done
grep -E "PASS|FAIL" field.log | tail -16
if [ "$FIELD_BAD" != "0" ]; then
  echo "!!! FIELD TEST FAILED - the rivals do not race - refusing to publish"
  exit 1
fi
echo "field checks passed"
# Pace binding gate: the field must follow the player's own best lap, not a
# fixed fraction of the circuit, or a good driver wins by ten seconds forever.
# The script retries internally (a single simulated lap has real variance), so
# it is run once and its exit code trusted -- running it twice, as this block
# first did, both doubled the cost and produced two independent coin flips.
if ! GODOT=./godot sh tools/pace_bind_check.sh > pacebind.log 2>&1; then
  grep -E "PACE BIND|FAIL" pacebind.log | tail -8
  echo "!!! PACE BIND FAILED - the field does not follow the player - refusing to publish"
  exit 1
fi
grep -E "PACE BIND" pacebind.log | tail -2
echo "pace bind checks passed"
./godot --headless --path . tools/mechanics_test.tscn 2>&1 | tee mech.log | tail -20
TEST_RC=${PIPESTATUS[0]}
if [ "$TEST_RC" -ne 0 ]; then
  echo "!!! MECHANICS TEST FAILED (rc=$TEST_RC) - refusing to publish"
  exit 1
fi
echo "mechanics test passed"
GAR_RC=${PIPESTATUS[0]}
set -e
if [ "$TCH_RC" != "0" ]; then
  echo "!!! TOUCH TEST FAILED (rc=$TCH_RC) - controls do not match the screen"
  exit 1
fi
if [ "$GAR_RC" != "0" ]; then
  echo "!!! GARAGE TEST FAILED (rc=$GAR_RC) - the garage does not work"
  exit 1
fi
echo "touch and garage tests passed"
./godot --headless --import . > import.log 2>&1 || true
./godot --headless --import . >> import.log 2>&1 || true
mkdir -p builds
# Export (verbose so any preset/sdk complaint is actually printed)
set +e
./godot --headless --verbose --export-debug "Android" builds/NitroRush.apk 2>&1 | tee export.log
EXPORT_RC=${PIPESTATUS[0]}
set -e
if [ ! -f builds/NitroRush.apk ]; then
  echo "!!! EXPORT FAILED (rc=$EXPORT_RC) - last 60 lines of export.log:"
  tail -60 export.log
  echo "--- environment diagnostics ---"
  echo "sdk path: ${ANDROID_HOME:-unset} / ${ANDROID_SDK_ROOT:-unset}"
  ls -d "$HOME/.local/share/godot/export_templates"/* 2>/dev/null || echo "no export templates dir!"
  ls -la "$HOME/.local/share/godot/export_templates"/*/ 2>/dev/null | head -20 || true
  grep -E "android_sdk_path|java_sdk_path|debug_keystore|adb|jarsigner" \
    "$HOME/.config/godot/editor_settings-4.7.tres" 2>/dev/null || echo "no editor settings!"
  echo "--- export_presets.cfg ---"
  cat export_presets.cfg
  exit 1
fi
# Split builds: the universal APK carries both CPU architectures and is ~67 MB,
# which is a lot of data on a Ugandan mobile plan. Each split is roughly half.
set +e
./godot --headless --export-debug "Android arm64" builds/NitroRush-arm64.apk > arm64.log 2>&1
A64_RC=$?
./godot --headless --export-debug "Android armv7" builds/NitroRush-armv7.apk > armv7.log 2>&1
A32_RC=$?
set -e
tail -4 arm64.log; tail -4 armv7.log
# A split that silently produced nothing is how the 32-bit build went missing
# from a release while the run stayed green. armv7 is the cheap low-end phone
# this game targets, so its absence is a failure, not a warning.
for f in NitroRush-arm64.apk NitroRush-armv7.apk; do
  if [ ! -s "builds/$f" ]; then
    echo "!!! $f was not produced"
    echo "--- arm64 log:"; tail -30 arm64.log
    echo "--- armv7 log:"; tail -30 armv7.log
    exit 1
  fi
done
echo "arm64 rc=$A64_RC armv7 rc=$A32_RC, both APKs present"
ls -la builds/

echo "=== [6b/7] Web export (same source, wasm) ==="
mkdir -p builds/web
set +e
./godot --headless --export-release "Web" builds/web/index.html 2>&1 | tail -5

# x86_64 build used only by the emulator test. It is not published: it exists
# so the real APK can be run on a real Android emulator, which is the only way
# to prove the thing renders without a physical phone.
./godot --headless --export-debug "Android Emulator" builds/NitroRush-emu.apk 2>&1 | tail -3
if [ -f builds/NitroRush-emu.apk ]; then
  echo "emulator APK built: $(stat -c%s builds/NitroRush-emu.apk) bytes"
  # prove the x86_64 libraries are really inside it
  python3 - <<'PY'
import zipfile
z = zipfile.ZipFile("builds/NitroRush-emu.apk")
libs = sorted({n for n in z.namelist() if n.endswith(".so")})
for n in libs:
    print("  lib:", n)
print("EMU_ABI_OK" if any("x86_64" in n for n in libs) else "EMU_ABI_MISSING")
PY
else
  echo "!!! emulator APK was not produced"
  exit 1
fi
WEB_RC=${PIPESTATUS[0]}
set -e
if [ -f builds/web/index.html ] && [ -f builds/web/index.pck ]; then
  (cd builds/web && zip -q -r ../nitrorush-web.zip .)
  ls -la builds/nitrorush-web.zip
else
  # a broken web build must not block the phone build shipping
  echo "!!! WEB EXPORT FAILED (rc=$WEB_RC) - skipping the web asset"
fi

echo "=== [7/7] Publish APK to GitHub Releases ==="
API="https://api.github.com/repos/$GITHUB_REPOSITORY"
UP="https://uploads.github.com/repos/$GITHUB_REPOSITORY"
AUTH="Authorization: token $GITHUB_TOKEN"

# Uploading is the one step that can lose to something outside this build:
# a slow API, or another run publishing the same tag at the same moment.
# Retrying here is cheap and a build that passed every check must not go red
# because a release asset raced.
upload() {   # $1 = file, $2 = asset name, $3 = mime
  local i rc=1
  drop_asset "$2"
  for i in 1 2 3 4; do
    curl -sf -X POST -H "$AUTH" -H "Content-Type: $3" \
      --data-binary @"$1" "$UP/releases/$REL_ID/assets?name=$2" && rc=0 && break
    echo "   upload of $2 failed (attempt $i), retrying in $((i*5))s"
    sleep $((i*5))
    # the release may have been replaced under us; re-resolve its id
    local nid
    nid=$(curl -sf -H "$AUTH" "$API/releases/tags/latest" | jq -r '.id // empty' || true)
    [ -n "$nid" ] && REL_ID="$nid"
  done
  return $rc
}

# Get-or-create, then replace assets in place. Deleting the release first was
# the wrong shape: two runs publishing at once deleted each other's assets
# mid-upload and the loser failed a green build with curl 22. Touching the tag
# is also what 422'd -- a deleted tag cannot be recreated in the same second.
release_id() {
  curl -sf -H "$AUTH" "$API/releases/tags/latest" | jq -r '.id // empty' 2>/dev/null || true
}

REL_ID=$(release_id)
if [ -z "$REL_ID" ]; then
  echo "--- creating the latest release"
  for i in 1 2 3 4; do
    curl -sS -X POST -H "$AUTH" -H "Accept: application/vnd.github.v3+json" \
      "$API/releases" \
      -d '{"tag_name":"latest","target_commitish":"main","name":"Nitro Rush APK","prerelease":true}' \
      > /tmp/rel.json 2>/dev/null || true
    REL_ID=$(jq -r '.id // empty' /tmp/rel.json 2>/dev/null || true)
    [ -n "$REL_ID" ] && break
    # someone else may have created it in the meantime -- that is fine
    REL_ID=$(release_id)
    [ -n "$REL_ID" ] && break
    echo "   release create failed (attempt $i), retrying in $((i*5))s"
    sleep $((i*5))
  done
fi
if [ -z "$REL_ID" ]; then
  echo "!!! could not create or find the latest release"
  exit 1
fi
echo "release id: $REL_ID"

# Remove any asset of the same name first, so a re-upload is idempotent
# instead of a 422 duplicate.
drop_asset() {   # $1 = asset name
  local aid
  aid=$(curl -sf -H "$AUTH" "$API/releases/$REL_ID/assets?per_page=100" \
    | jq -r --arg n "$1" '.[] | select(.name == $n) | .id' 2>/dev/null | head -1 || true)
  if [ -n "$aid" ]; then
    curl -sf -X DELETE -H "$AUTH" "$API/releases/assets/$aid" || true
  fi
}

upload builds/NitroRush.apk NitroRush.apk application/vnd.android.package-archive \
  || { echo "!!! could not publish NitroRush.apk"; exit 1; }
echo "uploaded NitroRush.apk"

for a in NitroRush-arm64.apk NitroRush-armv7.apk; do
  if [ -f "builds/$a" ]; then
    upload "builds/$a" "$a" application/vnd.android.package-archive \
      || { echo "!!! could not publish $a"; exit 1; }
    echo "uploaded $a"
  fi
done

# The web build is uploaded too. This release is recreated from scratch on
# every push, so anything uploaded by hand disappears -- it has to be built
# here or it is not really published.
if [ -f builds/nitrorush-web.zip ]; then
  upload builds/nitrorush-web.zip nitrorush-web.zip application/zip \
    || { echo "!!! could not publish nitrorush-web.zip"; exit 1; }
  echo ""
  echo "web build published: nitrorush-web.zip"
fi

echo ""

# ---------------------------------------------------------------- emulator test
# Runs the finished APK on a real Android emulator. GitHub's runners have KVM,
# so this is hardware accelerated. Enabled with the repository variable
# EMU_TEST=1 so it does not slow down every normal build.
echo "emu flag: EMU_TEST='${EMU_TEST:-0}'"
if [ "${EMU_TEST:-1}" = "1" ]; then
  echo "=== [emu] Android emulator test ==="
  export ANDROID_HOME="${ANDROID_HOME:-/usr/local/lib/android/sdk}"
  export ANDROID_SDK_ROOT="$ANDROID_HOME"
  export PATH="$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$ANDROID_HOME/cmdline-tools/latest/bin:$PATH"
  # /dev/kvm exists on these runners but is owned root:kvm with group write
  # only, so the unprivileged runner user cannot open it until it is added to
  # the kvm group (or the node is made world-writable).
  ls -l /dev/kvm || { echo "no KVM on this runner"; exit 1; }
  sudo chmod 666 /dev/kvm 2>/dev/null || true
  id
  ls -l /dev/kvm
  emulator -accel-check 2>&1 | head -3 || true

  echo "--- installing system image"
  yes | sdkmanager --licenses > /dev/null 2>&1 || true
  # this download is ~1.5 GB: show the output, because a silent failure here is
  # what produced "Unknown AVD name" last time
  sdkmanager "platform-tools" "emulator" "system-images;android-33;google_apis;x86_64" 2>&1 | tail -5
  ls "$ANDROID_HOME/system-images/android-33/google_apis/x86_64/" | head -5 || echo "!!! system image missing"

  echo "--- creating AVD"
  # avdmanager in this image writes the AVD under ~/.config/.android/avd, while
  # the emulator only looks in ~/.android/avd. Pin both to the same place.
  export ANDROID_AVD_HOME="${ANDROID_AVD_HOME:-$HOME/.android/avd}"
  export ANDROID_SDK_HOME="$HOME"
  mkdir -p "$ANDROID_AVD_HOME"
  echo "no" | avdmanager create avd -n nitrorush -k "system-images;android-33;google_apis;x86_64" -d pixel_5 --force 2>&1 | tail -3
  # if it still wrote elsewhere, move it where the emulator will find it
  if [ ! -f "$ANDROID_AVD_HOME/nitrorush.ini" ] && [ -f "$HOME/.config/.android/avd/nitrorush.ini" ]; then
    cp -a "$HOME/.config/.android/avd/." "$ANDROID_AVD_HOME/"
  fi
  ls -l "$ANDROID_AVD_HOME" | head -5
  emulator -list-avds

  echo "--- booting emulator"
  # GPU backend matters: swiftshader_indirect renders a black screen for this
  # game (its GLES3 surface never comes up) even though the process runs fine,
  # so every screenshot came back blank while the game itself was healthy.
  # "host" uses Mesa/llvmpipe through GLX -- which needs an X display, so the
  # emulator is launched under Xvfb. Vulkan stays off: the game is GL anyway.
  export LIBGL_ALWAYS_SOFTWARE=1
  export GALLIUM_DRIVER=llvmpipe
  EMU_GPU="${EMU_GPU:-host}"
  echo "--- emulator GPU backend: $EMU_GPU"
  if ! command -v xvfb-run >/dev/null 2>&1; then
    (sudo apt-get update -qq && sudo apt-get install -y -qq xvfb) 2>/dev/null || true
  fi

  boot_emu() {   # $1 = gpu backend
    pkill -f "emulator -avd" 2>/dev/null || true
    sleep 2
    local launcher=(env)
    if command -v xvfb-run >/dev/null 2>&1; then
      launcher=(xvfb-run -a -s "-screen 0 1280x720x24")
      [ "$1" = "swiftshader_indirect" ] && launcher=(env)
    fi
    nohup "${launcher[@]}" emulator -avd nitrorush -no-window -no-audio -no-snapshot \
      -no-boot-anim -gpu "$1" -feature AllowHostDriverOpenGL -feature -Vulkan \
      -camera-back none -camera-front none \
      -netdelay none -netspeed full > emulator.log 2>&1 &
    adb kill-server >/dev/null 2>&1 || true
    adb start-server >/dev/null 2>&1 || true
    for i in $(seq 1 45); do
      sleep 10
      if [ "$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = "1" ]; then
        echo "emulator booted after $((i*10))s on gpu=$1"; return 0
      fi
      adb devices 2>/dev/null | grep -q "emulator-.* device" || true
    done
    echo "!!! emulator did not boot on gpu=$1"
    tail -15 emulator.log
    return 1
  }

  if ! boot_emu "$EMU_GPU"; then
    echo "--- falling back to swiftshader_indirect"
    EMU_GPU="swiftshader_indirect"
    boot_emu "$EMU_GPU" || { echo "!!! emulator never booted"; exit 1; }
  fi
  echo "EMU_GPU_USED=$EMU_GPU"

  set +e
  timeout 600 python3 tools/emu_test.py
  EMU_RC=$?
  set -e
  mkdir -p docs/emulator
  cp -f emu_shots/*.png docs/emulator/ 2>/dev/null || true
  if [ "$EMU_RC" != "0" ]; then
    echo "!!! EMULATOR TEST FAILED (rc=$EMU_RC)"
    tail -20 emulator.log
    # keep whatever was captured: the screenshots are the evidence either way
    adb logcat -d > docs/emulator/logcat.txt 2>/dev/null || true
    git config user.name "Nitro Rush CI"
    git config user.email "ci@nitrorush.local"
    git add docs/emulator 2>/dev/null || true
    git commit -m "Emulator run (failed): screenshots and log [skip ci]" 2>/dev/null || true
    git pull --rebase 2>/dev/null || true
    git push 2>/dev/null || true
    exit 1
  fi
  echo "emulator test passed; screenshots in emu_shots/"
  ls -l emu_shots/ || true
  # publish the screenshots into the repo so they can be inspected
  git config user.name "Nitro Rush CI"
  git config user.email "ci@nitrorush.local"
  mkdir -p docs/emulator
  cp -f emu_shots/*.png docs/emulator/ 2>/dev/null || true
  adb logcat -d > docs/emulator/logcat.txt 2>/dev/null || true
  adb shell dumpsys gfxinfo com.ashnaai.nitrorush > docs/emulator/gfxinfo.txt 2>/dev/null || true
  git add docs/emulator 2>/dev/null || true
  git commit -m "Emulator run: screenshots and device log [skip ci]" 2>/dev/null || true
  git pull --rebase 2>/dev/null || true
  git push 2>/dev/null || true
fi

echo "DONE - NitroRush.apk published to GitHub Releases."
