#!/usr/bin/env bash
# Reproducible live iOS Simulator screenshot capture for Savvy App Store slides.
#
# Captures 6 real Savvy UI screens (matching ios/docs/aso/screenshot-copy.json)
# across Savvy's 5 in-app languages (en, zh-Hant, zh-Hans, ja, ko) on a 6.9"
# iPhone Pro Max simulator using the built-in simulator-only offline review
# fixture (LivePlanningReviewFixture + SAVE_UI_TEST_GALLERY_COLLECTION=1) and
# DebugBridge loopback automation.
#
# Zero modifications to Swift/iOS app source code. Zero live network/ASC calls.
#
# Usage:
#   ios/scripts/capture-appstore-screenshots.sh [lang1 lang2 ...]
#   SAVE_CAPTURE_SIM_ID=<udid> SAVE_CAPTURE_APP_PATH=<SAVE.app> ios/scripts/capture-appstore-screenshots.sh
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT_ROOT="${SAVE_CAPTURE_OUT_DIR:-$REPO_ROOT/docs/aso/raw-captures}"
BUNDLE_ID="com.wanderly.app"

# Auto-detect the largest available Pro Max simulator if SAVE_CAPTURE_SIM_ID is unset.
if [[ -n "${SAVE_CAPTURE_SIM_ID:-}" ]]; then
  SIM_ID="$SAVE_CAPTURE_SIM_ID"
else
  SIM_ID="$(xcrun simctl list devices available | awk -F '[()]' '/iPhone .*Pro Max/ {print $2; exit}')"
fi
if [[ -z "$SIM_ID" ]]; then
  echo "error: no available iPhone Pro Max simulator found; set SAVE_CAPTURE_SIM_ID." >&2
  exit 1
fi

# Locate Debug-iphonesimulator SAVE.app (use existing build if present; otherwise build).
if [[ -n "${SAVE_CAPTURE_APP_PATH:-}" ]]; then
  APP_PATH="$SAVE_CAPTURE_APP_PATH"
else
  APP_PATH="$(ls -dt "$HOME"/Library/Developer/Xcode/DerivedData/SAV-E-*/Build/Products/Debug-iphonesimulator/SAVE.app 2>/dev/null | head -n 1 || true)"
fi

if [[ -z "$APP_PATH" || ! -d "$APP_PATH" ]]; then
  echo "==> No cached Debug-iphonesimulator SAVE.app found; building with xcodebuild..."
  DERIVED_DATA="${SAVE_CAPTURE_DERIVED_DATA:-/tmp/savvy-sim-capture-dd}"
  xcodebuild build \
    -project "$REPO_ROOT/SAV-E.xcodeproj" \
    -scheme SAV-E \
    -destination "platform=iOS Simulator,id=$SIM_ID" \
    -derivedDataPath "$DERIVED_DATA" \
    CODE_SIGNING_ALLOWED=NO >/tmp/savvy-sim-build.log
  APP_PATH="$DERIVED_DATA/Build/Products/Debug-iphonesimulator/SAVE.app"
fi

if [[ "$#" -gt 0 ]]; then
  LANGS=("$@")
else
  LANGS=("en" "zh-Hant" "zh-Hans" "ja" "ko")
fi

echo "==> Simulator: $SIM_ID"
echo "==> App bundle: $APP_PATH"
echo "==> Output root: $OUT_ROOT"
echo "==> Languages: ${LANGS[*]}"

xcrun simctl boot "$SIM_ID" 2>/dev/null || true
xcrun simctl bootstatus "$SIM_ID" -b
xcrun simctl status_bar "$SIM_ID" override \
  --time "09:41" \
  --dataNetwork wifi \
  --wifiMode active \
  --wifiBars 3 \
  --cellularMode active \
  --cellularBars 4 \
  --batteryState charged \
  --batteryLevel 100
xcrun simctl install "$SIM_ID" "$APP_PATH"

for lang in "${LANGS[@]}"; do
  lang_dir="$OUT_ROOT/$lang"
  mkdir -p "$lang_dir"
  storage_id="$(uuidgen)"

  case "$lang" in
    en)      apple_locale="en_US" ;;
    zh-Hant) apple_locale="zh_Hant_TW" ;;
    zh-Hans) apple_locale="zh_Hans_CN" ;;
    ja)      apple_locale="ja_JP" ;;
    ko)      apple_locale="ko_KR" ;;
    *)       apple_locale="en_US" ;;
  esac

  echo "==> Capturing locale: $lang (AppleLocale=$apple_locale)"
  xcrun simctl terminate "$SIM_ID" "$BUNDLE_ID" 2>/dev/null || true
  sleep 0.5

  SIMCTL_CHILD_SAVE_UI_TEST_STORAGE_ID="$storage_id" \
  SIMCTL_CHILD_SAVE_UI_TEST_LANGUAGE="$lang" \
  SIMCTL_CHILD_SAVE_UI_TEST_GALLERY_COLLECTION="1" \
  xcrun simctl launch "$SIM_ID" "$BUNDLE_ID" \
    --uitest-live-review-rail \
    --uitest-review-demo-offline \
    --uitest-force-light \
    --uitest-location-denied \
    -AppleLanguages "($lang)" \
    -AppleLocale "$apple_locale" >/dev/null

  python3 - "$SIM_ID" "$BUNDLE_ID" "$lang_dir" "$lang" <<'PY'
import json
import subprocess
import sys
import time
import urllib.request
import uuid
from pathlib import Path
from PIL import Image

sim_id, bundle_id, out_dir_str, lang = sys.argv[1:5]
out_dir = Path(out_dir_str)
base = "http://127.0.0.1:9999"

# Wait for DebugBridge StateServer
for _ in range(40):
    try:
        with urllib.request.urlopen(base + "/healthz", timeout=2) as r:
            r.read()
            break
    except Exception:
        time.sleep(0.5)
else:
    raise SystemExit(f"[{lang}] StateServer did not start on {base}")

container = subprocess.check_output(
    ["xcrun", "simctl", "get_app_container", sim_id, bundle_id, "data"],
    text=True,
).strip()
token_path = Path(container) / "tmp" / "gstack-ios-qa.token"
for _ in range(20):
    if token_path.exists():
        break
    time.sleep(0.25)
boot_token = token_path.read_text().strip()
new_token = str(uuid.uuid4()) + str(uuid.uuid4())

def req(method, path, body=None, token=None, session=None):
    headers = {"Accept": "application/json"}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    if session:
        headers["X-Session-Id"] = session
    data = json.dumps(body).encode() if body is not None else None
    if data:
        headers["Content-Type"] = "application/json"
    r = urllib.request.Request(base + path, data=data, headers=headers, method=method)
    with urllib.request.urlopen(r, timeout=15) as resp:
        return json.loads(resp.read().decode())

req("POST", "/auth/rotate", {"new_token": new_token}, token=boot_token)
sess = req("POST", "/session/acquire", token=new_token)["session_id"]

def tap(x, y, wait=2.0):
    req("POST", "/tap", {"x": x, "y": y}, token=new_token, session=sess)
    time.sleep(wait)

def swipe(fx, fy, tx, ty, wait=1.5):
    req("POST", "/swipe", {"from_x": fx, "from_y": fy, "to_x": tx, "to_y": ty}, token=new_token, session=sess)
    time.sleep(wait)

def snap(filename):
    dest = out_dir / filename
    subprocess.run(
        ["xcrun", "simctl", "io", sim_id, "screenshot", str(dest)],
        check=True,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    # Normalize to opaque RGB PNG (Apple ASC requirement + smaller clean assets)
    with Image.open(dest) as img:
        rgb = img.convert("RGB")
        rgb.save(dest, format="PNG", optimize=True)
        print(f"  [{lang}] {filename}: {rgb.size[0]}x{rgb.size[1]} {rgb.mode} ({dest.stat().st_size} bytes)")

# Allow initial Check-ins / Memory Walk photos to settle
time.sleep(2.0)

# Slide 06: Offline Passport / Check-ins with TPE city stamps & visited places
snap("06-offline-passport.png")

# Slide 04: Unified Savvy AI Dock ("Search your map or ask Savvy")
tap(398, 890, wait=2.0)
snap("04-savvy-ai-dock.png")
# Close AI dock (top-right X button)
tap(402, 98, wait=1.5)

# Slide 02: Map Tab (Apple MapKit + Savvy Map Stamps)
tap(161, 890, wait=4.5)
snap("02-map-stamps.png")

# Slide 05: Saved 2-Column Photo Wall
tap(67, 890, wait=2.5)
snap("05-saved-photo-wall.png")

# Slide 01: 1-Tap Capture Glass Sheet (Paste link / Screenshot / + Manual / Starter packs)
tap(340, 890, wait=1.8)
snap("01-capture-anywhere.png")
# Dismiss Saved tools sheet (tap Saved icon pill on bottom-left of sheet bar)
tap(42, 890, wait=1.5)

# Slide 03: Place Detail with Ad-Free Social Review Evidence ("What people say")
# Row 2 right card (Meiguanyuan) has rich real photo + ad-free consensus review
tap(325, 490, wait=2.2)
swipe(220, 820, 220, 560, wait=1.5)
snap("03-review-with-evidence.png")

req("POST", "/session/release", token=new_token)
PY

  xcrun simctl terminate "$SIM_ID" "$BUNDLE_ID" 2>/dev/null || true
done

echo "==> All captures complete in $OUT_ROOT"
