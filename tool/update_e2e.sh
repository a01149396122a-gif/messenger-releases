#!/usr/bin/env bash
# سكربت إثبات التحديث على المحاكي.
#
# ليه ملف مش سطور جوه الـworkflow: الـemulator-runner بينفّذ كل سطر لوحده
# بـsh -c، فأي for/do/done بيتكسر. هنا بيشتغل كملف واحد بـbash.
set -x

wait_for_log() {
  local marker="$1"
  local tries="$2"
  for _ in $(seq 1 "$tries"); do
    if adb logcat -d | grep -q "$marker"; then
      return 0
    fi
    sleep 2
  done
  echo "timeout waiting for $marker"
  return 1
}

adb wait-for-device
adb shell settings put global verifier_verify_adb_installs 0 || true

echo "== baseline install (the app that is already on the phone)"
adb install -r app-old.apk
adb shell dumpsys package com.abdullah.messenger | grep -E 'versionName|versionCode' | head -3 | tee before.txt
adb logcat -c

echo "== launch: the feed says build 150, so the app shows the forced update screen"
adb shell monkey -p com.abdullah.messenger -c android.intent.category.LAUNCHER 1
sleep 12
adb exec-out screencap -p > 01-blocking.png

echo "== start the in-app download (a user action, not a background download)"
python3 tool/e2e_tap.py "نزّل التحديث" --fallback 70,600 --wait 20
sleep 6
adb exec-out screencap -p > 02-downloading.png

echo "== wait until the file is downloaded and verified"
wait_for_log UPDATE_BLOCKED_INSTALL 150 || true
adb logcat -d | grep 'UPDATE_' | tail -5
adb exec-out screencap -p > 03-verified-blocked.png

echo "== android blocked the install; the app shows the one clear instruction"
echo "== (this is the user turning on installs from this app in settings)"
adb shell appops set com.abdullah.messenger REQUEST_INSTALL_PACKAGES allow || true
adb shell appops get com.abdullah.messenger REQUEST_INSTALL_PACKAGES || true
echo "== and through the real settings screen the instruction points at"
adb shell am start -a android.settings.MANAGE_UNKNOWN_APP_SOURCES -d package:com.abdullah.messenger || true
sleep 5
adb exec-out screencap -p > 03b-unknown-sources.png
python3 tool/e2e_tap.py "Allow from this source" "السماح من هذا المصدر" --wait 10 --fallback 160,260 || true
sleep 2
adb exec-out screencap -p > 03c-after-toggle.png
adb shell input keyevent 4
sleep 3
adb logcat -d | grep 'install permission' | tail -3
python3 tool/e2e_tap.py "سمحت؟ كمّل التثبيت" --fallback 85,275 --wait 20
wait_for_log UPDATE_INSTALL_STARTED 30 || true
sleep 5
adb exec-out screencap -p > 04-installer.png

echo "== confirm in the system installer"
python3 tool/e2e_tap.py "Update" "تحديث" "تثبيت" --wait 25 --fallback 250,555 || adb shell input keyevent 66
sleep 30
adb exec-out screencap -p > 05-after.png

echo "== installed version after the update"
adb shell dumpsys package com.abdullah.messenger | grep -E 'versionName|versionCode' | head -3 | tee after.txt
adb shell monkey -p com.abdullah.messenger -c android.intent.category.LAUNCHER 1 || true
sleep 10
adb exec-out screencap -p > 06-relaunch.png
adb logcat -d > logcat.txt || true
