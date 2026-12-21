#!/usr/bin/env bash
set -x

signal() {
  gh api -X POST "repos/$REPO/git/refs" -f ref="refs/heads/$1" -f sha="$(git rev-parse HEAD)" >/dev/null 2>&1 || true
}
wait_ref() { # wait_ref <name> <seconds>
  local n=$1 end=$((SECONDS + $2))
  while [ $SECONDS -lt $end ]; do
    if gh api "repos/$REPO/git/ref/heads/$n" >/dev/null 2>&1; then echo "GOT $n"; return 0; fi
    sleep 2
  done
  echo "MISS $n"; return 1
}
count_app_notifs() {
  adb shell dumpsys notification --noredact 2>/dev/null | grep -c 'pkg=com.abdullah.messenger'
}
dump_ui() { # dump_ui <xmlfile>
  adb shell uiautomator dump /sdcard/dump.xml >/dev/null 2>&1 || true
  adb pull /sdcard/dump.xml "$1" >/dev/null 2>&1 || true
}
tap_text_if() { # tap_text_if <xmlfile> <text...> — بيدوس بس لو النص موجود فعلًا
  local xml=$1; shift
  dump_ui "$xml"
  local hit=0 w
  for w in "$@"; do grep -q "$w" "$xml" 2>/dev/null && hit=1; done
  if [ "$hit" != "1" ]; then echo "SKIP_TAP none of: $*"; return 0; fi
  local xy; xy=$(python3 parse_tap.py "$xml" "$@" || echo "160 150")
  echo "TAP $xy"
  adb shell input tap $xy || true
}

adb wait-for-device
adb shell settings put global window_animation_scale 0 || true
adb shell settings put global transition_animation_scale 0 || true
adb shell settings put global animator_duration_scale 0 || true
adb shell input keyevent 82 || true
sleep 2

adb install -r app.apk || adb install app.apk || true
adb shell pm list packages | grep -i abdullah || true
adb shell pm grant com.abdullah.messenger android.permission.POST_NOTIFICATIONS || true
adb shell appops set com.abdullah.messenger POST_NOTIFICATION allow || true
adb shell cmd deviceidle whitelist +com.abdullah.messenger || true

# ===== تسجيل ١: الفتح والدخول =====
adb shell screenrecord --time-limit 120 /sdcard/rec1.mp4 &
sleep 3
adb shell monkey -p com.abdullah.messenger -c android.intent.category.LAUNCHER 1 || true
sleep 14
adb exec-out screencap -p > p1-launch.png || true
adb shell input tap 160 353
sleep 3
adb shell input text "$E2E_EMAIL"
sleep 2
adb shell input keyevent 111
sleep 2
adb shell input tap 160 414
sleep 3
adb shell input text "$E2E_PASSWORD"
sleep 2
adb shell input keyevent 4
sleep 3
adb exec-out screencap -p > p2-filled.png || true
adb shell input tap 160 484
sleep 20
adb exec-out screencap -p > p3-loggedin.png || true
adb logcat -d > logcat-boot.txt || true
# حوار إعفاء البطارية الجديد (أول فتح): «مش دلوقتي» عشان نكمّل
tap_text_if ui-battery.xml "مش دلوقتي" "مش دالوقتي"
sleep 2
adb exec-out screencap -p > p3b-after-dialog.png || true
adb shell "kill -2 \$(pidof screenrecord)" || adb shell pkill -INT screenrecord || true
sleep 6
adb pull /sdcard/rec1.mp4 rec1.mp4 || true

if [ "$MODE" = "doze" ]; then
  # ===== Doze حقيقي: الجهاز على البطارية ومجبور يدخل idle =====
  adb shell dumpsys battery unplug || true
  adb shell dumpsys deviceidle force-idle || true
  sleep 10
  adb shell dumpsys deviceidle get deep || true
fi

# ===== تسجيل ٢: تصغير، إرسال، وصول الإشعار =====
adb shell screenrecord --time-limit 150 /sdcard/rec2.mp4 &
sleep 3
adb shell input keyevent 3
sleep 6
adb exec-out screencap -p > p4-home.png || true
adb shell dumpsys activity activities | grep -i mResumedActivity || true
adb shell dumpsys notification --noredact > notif-before.txt || true
B=$(grep -c 'pkg=com.abdullah.messenger' notif-before.txt 2>/dev/null); B=${B:-0}
echo "BASELINE=$B"
adb logcat -c || true
echo "READY_BACKGROUNDED"
signal "ready-$RUN_ID"

wait_ref "go-$RUN_ID" 90 || true

FOUND=0
for i in $(seq 1 40); do
  adb shell dumpsys notification --noredact > notif-now.txt 2>/dev/null || true
  N=$(grep -c 'pkg=com.abdullah.messenger' notif-now.txt 2>/dev/null); N=${N:-0}
  echo "poll $i before=$B now=$N"
  if [ "$N" -gt "$B" ]; then FOUND=1; echo "NOTIF_FOUND"; break; fi
  sleep 3
done
echo "FOUND=$FOUND"
[ "$FOUND" = "1" ] && signal "notif-$RUN_ID"
cp notif-now.txt notif-at-arrival.txt 2>/dev/null || true
grep -A 14 'pkg=com.abdullah.messenger' notif-at-arrival.txt | head -60 || true
adb exec-out screencap -p > p5-arrived.png || true
adb shell "kill -2 \$(pidof screenrecord)" || adb shell pkill -INT screenrecord || true
sleep 6
adb pull /sdcard/rec2.mp4 rec2.mp4 || true

if [ "$MODE" = "doze" ]; then
  adb shell dumpsys deviceidle unforce || true
  adb shell dumpsys battery reset || true
fi

# ===== تسجيل ٣: لوحة الإشعارات، الدوس، المحادثة =====
adb shell screenrecord --time-limit 60 /sdcard/rec3.mp4 &
sleep 3
adb shell cmd statusbar expand-notifications || true
sleep 3
adb exec-out screencap -p > p6-shade.png || true
tap_text_if ui-shade.xml "calltest2" "رسالة" "جديدة"
sleep 8
adb exec-out screencap -p > p7-opened.png || true
adb shell dumpsys activity activities | grep -i mResumedActivity || true
sleep 2
adb logcat -d > logcat.txt || true
grep -iE 'FLTFireMsgReceiver|FirebaseMessaging|push\]' logcat.txt | tail -40 || true
adb shell "kill -2 \$(pidof screenrecord)" || adb shell pkill -INT screenrecord || true
sleep 6
adb pull /sdcard/rec3.mp4 rec3.mp4 || true
python3 check_mp4.py rec1.mp4 rec2.mp4 rec3.mp4 || true
signal "done-$RUN_ID"
ls -l
