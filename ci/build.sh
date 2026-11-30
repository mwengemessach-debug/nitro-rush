#!/usr/bin/env bash
# NITRO RUSH build script - diagnostic edition
# Logs every stage to ci/build.log and pushes the log to branch ci/diag-log on exit,
# so any failure can be diagnosed without access to the Actions web UI.
set -uo pipefail
cd "$GITHUB_WORKSPACE"

LOG="$PWD/ci/build.log"
: > "$LOG"
FAILSTAGE="unknown"

log() { echo "$@" | tee -a "$LOG"; }

push_log() {
  git config user.name "github-actions[bot]" >/dev/null 2>&1
  git config user.email "41898282+github-actions[bot]@users.noreply.github.com" >/dev/null 2>&1
  git add "$LOG" >/dev/null 2>&1
  git commit -q -m "diag: build.log (result: $FAILSTAGE)" >/dev/null 2>&1
  git push -q origin "HEAD:ci/diag-log" >/dev/null 2>&1
}
trap push_log EXIT

die() { FAILSTAGE="$1"; log "!!! FAILED: $1"; exit 1; }
stage() { log ""; log "=== STAGE $1 ==="; }

log "build start $(date -u) branch=${GITHUB_REF_NAME:-?} java=${JAVA_HOME:-?}"

stage "1/7 sdkmanager"
SDKMGR="/usr/local/lib/android/sdk/cmdline-tools/latest/bin/sdkmanager"
if [ ! -x "$SDKMGR" ]; then
  SDKMGR="$(command -v sdkmanager || true)"
fi
log "using sdkmanager: ${SDKMGR:-NONE}"
ls /usr/local/lib/android/sdk/cmdline-tools >> "$LOG" 2>&1 || true
[ -n "$SDKMGR" ] || die "1/7 sdkmanager not found"
yes | "$SDKMGR" --licenses >> "$LOG" 2>&1 || true
"$SDKMGR" "platform-tools" "platforms;android-34" "build-tools;34.0.0" >> "$LOG" 2>&1 || die "1/7 sdkmanager install"

stage "2/7 godot editor"
wget -q https://github.com/godotengine/godot/releases/download/4.3-stable/Godot_v4.3-stable_linux.x86_64.zip || die "2/7 wget editor"
unzip -o -q Godot_v4.3-stable_linux.x86_64.zip || die "2/7 unzip editor"
chmod +x Godot_v4.3-stable_linux.x86_64

stage "3/7 export templates"
wget -q https://github.com/godotengine/godot/releases/download/4.3-stable/Godot_v4.3-stable_export_templates.tpz || die "3/7 wget templates"
unzip -o -q Godot_v4.3-stable_export_templates.tpz -d /tmp/templates || die "3/7 unzip templates"
mkdir -p "$HOME/.local/share/godot/export_templates/4.3.stable"
cp -v /tmp/templates/templates/* "$HOME/.local/share/godot/export_templates/4.3.stable/" >> "$LOG" 2>&1 || die "3/7 cp templates"
ls "$HOME/.local/share/godot/export_templates/4.3.stable/" >> "$LOG" 2>&1

stage "4/7 keystore"
mkdir -p ci
keytool -genkeypair -keystore "$PWD/ci/debug.keystore" -alias androiddebugkey \
  -storepass android -keypass android -keyalg RSA -keysize 2048 \
  -validity 10000 -dname "CN=Android Debug,O=Android,C=US" >> "$LOG" 2>&1 || die "4/7 keytool"

stage "5/7 preset + editor settings"
sed -i 's|^keystore/debug=""|keystore/debug="'"$PWD"'/ci/debug.keystore"|' export_presets.cfg || die "5/7 sed keystore"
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

stage "6/7 assemble + import + export"
cat scripts/parts/p*.txt > scripts/main.gd || die "6/7 assemble main.gd"
log "main.gd lines: $(wc -l < scripts/main.gd)"
./Godot_v4.3-stable_linux.x86_64 --headless --import . > import.log 2>&1 || true
./Godot_v4.3-stable_linux.x86_64 --headless --import . >> import.log 2>&1 || true
tail -50 import.log >> "$LOG" || true
mkdir -p builds
./Godot_v4.3-stable_linux.x86_64 --headless --export-debug "Android" builds/NitroRush.apk > export.log 2>&1 || { tail -100 export.log >> "$LOG"; die "6/7 godot export"; }
tail -30 export.log >> "$LOG" || true
test -f builds/NitroRush.apk || die "6/7 apk missing"
ls -la builds/ >> "$LOG"

stage "7/7 release"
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
  | jq -r '.id') || die "7/7 create release"
curl -sf -X POST -H "$AUTH" -H "Content-Type: application/vnd.android.package-archive" \
  --data-binary @builds/NitroRush.apk \
  "$UP/releases/$REL_ID/assets?name=NitroRush.apk" || die "7/7 upload apk"

FAILSTAGE="SUCCESS - APK published"
log "DONE - NitroRush.apk published to GitHub Releases."
