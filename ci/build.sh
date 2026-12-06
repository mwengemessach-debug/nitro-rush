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

echo "=== [2/7] Godot 4.3 editor ==="
wget -q https://github.com/godotengine/godot/releases/download/4.3-stable/Godot_v4.3-stable_linux.x86_64.zip
unzip -o -q Godot_v4.3-stable_linux.x86_64.zip
chmod +x Godot_v4.3-stable_linux.x86_64

echo "=== [3/7] Export templates ==="
wget -q https://github.com/godotengine/godot/releases/download/4.3-stable/Godot_v4.3-stable_export_templates.tpz
mkdir -p "$HOME/.local/share/godot/export_templates/4.3.stable"
unzip -o -q Godot_v4.3-stable_export_templates.tpz -d /tmp/templates
cp /tmp/templates/templates/* "$HOME/.local/share/godot/export_templates/4.3.stable/"
# Godot looks for templates under VERSION_FULL_CONFIG, which on official builds
# can be "4.3.stable" or "4.3.stable.official" depending on how it was compiled.
# Install both so the export can never miss them.
TPLDIR="$HOME/.local/share/godot/export_templates"
mkdir -p "$TPLDIR/4.3.stable.official"
cp -f "$TPLDIR/4.3.stable/"* "$TPLDIR/4.3.stable.official/" 2>/dev/null || true
echo "installed templates:"
ls "$TPLDIR"
for d in 4.3.stable 4.3.stable.official; do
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
cp "$HOME/.config/godot/editor_settings-4.tres" "$HOME/.config/godot/editor_settings-4.3.tres"

echo "=== [6/7] Assemble game, import, test, export APK ==="
cat scripts/parts/p*.txt > scripts/main.gd
echo "main.gd assembled: $(wc -l < scripts/main.gd) lines"

# The soak test gates the build. If it fails, no APK is published -- an
# untested binary reaching the release page is how the blank-screen build
# shipped in the first place.
set +e
./Godot_v4.3-stable_linux.x86_64 --headless --path . tools/android_test.tscn 2>&1 | tail -25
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
./Godot_v4.3-stable_linux.x86_64 --headless --path . tools/boot_test.tscn 2>&1 | tail -12
BOOT_RC=${PIPESTATUS[0]}
set -e
if [ "$BOOT_RC" != "0" ]; then
  echo "!!! BOOT TEST FAILED (rc=$BOOT_RC) - refusing to publish a build that may hang on load"
  exit 1
fi
echo "boot test passed"
./Godot_v4.3-stable_linux.x86_64 --headless --import . > import.log 2>&1 || true
./Godot_v4.3-stable_linux.x86_64 --headless --import . >> import.log 2>&1 || true
mkdir -p builds
# Export (verbose so any preset/sdk complaint is actually printed)
set +e
./Godot_v4.3-stable_linux.x86_64 --headless --verbose --export-debug "Android" builds/NitroRush.apk 2>&1 | tee export.log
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
    "$HOME/.config/godot/editor_settings-4.3.tres" 2>/dev/null || echo "no editor settings!"
  echo "--- export_presets.cfg ---"
  cat export_presets.cfg
  exit 1
fi
# Split builds: the universal APK carries both CPU architectures and is ~67 MB,
# which is a lot of data on a Ugandan mobile plan. Each split is roughly half.
set +e
./Godot_v4.3-stable_linux.x86_64 --headless --export-debug "Android arm64" builds/NitroRush-arm64.apk 2>&1 | tail -3
./Godot_v4.3-stable_linux.x86_64 --headless --export-debug "Android armv7" builds/NitroRush-armv7.apk 2>&1 | tail -3
set -e
ls -la builds/

echo "=== [6b/7] Web export (same source, wasm) ==="
mkdir -p builds/web
set +e
./Godot_v4.3-stable_linux.x86_64 --headless --export-release "Web" builds/web/index.html 2>&1 | tail -5

# x86_64 build used only by the emulator test. It is not published: it exists
# so the real APK can be run on a real Android emulator, which is the only way
# to prove the thing renders without a physical phone.
./Godot_v4.3-stable_linux.x86_64 --headless --export-debug "Android Emulator" builds/NitroRush-emu.apk 2>&1 | tail -3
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

OLD_ID=$(curl -sf -H "$AUTH" "$API/releases/tags/latest" | jq -r '.id // empty' || true)
if [ -n "$OLD_ID" ]; then
  curl -sf -X DELETE -H "$AUTH" "$API/releases/$OLD_ID" || true
  curl -sf -X DELETE -H "$AUTH" "$API/git/refs/tags/latest" || true
fi

REL_ID=$(curl -sf -X POST -H "$AUTH" -H "Accept: application/vnd.github.v3+json" \
  "$API/releases" \
  -d '{"tag_name":"latest","target_commitish":"main","name":"Nitro Rush APK","prerelease":true}' \
  | jq -r '.id')

curl -sf -X POST -H "$AUTH" -H "Content-Type: application/vnd.android.package-archive" \
  --data-binary @builds/NitroRush.apk \
  "$UP/releases/$REL_ID/assets?name=NitroRush.apk"

for a in NitroRush-arm64.apk NitroRush-armv7.apk; do
  if [ -f "builds/$a" ]; then
    curl -sf -X POST -H "$AUTH" -H "Content-Type: application/vnd.android.package-archive" \
      --data-binary @"builds/$a" \
      "$UP/releases/$REL_ID/assets?name=$a"
    echo "uploaded $a"
  fi
done

# The web build is uploaded too. This release is recreated from scratch on
# every push, so anything uploaded by hand disappears -- it has to be built
# here or it is not really published.
if [ -f builds/nitrorush-web.zip ]; then
  curl -sf -X POST -H "$AUTH" -H "Content-Type: application/zip" \
    --data-binary @builds/nitrorush-web.zip \
    "$UP/releases/$REL_ID/assets?name=nitrorush-web.zip"
  echo ""
  echo "web build published: nitrorush-web.zip"
fi

echo ""
echo "DONE - NitroRush.apk published to GitHub Releases."
