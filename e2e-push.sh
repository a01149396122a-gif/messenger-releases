#!/usr/bin/env bash
set -x

signal() {
  gh api -X POST "repos/$REPO/git/refs" -f ref="refs/heads/$1" -f sha="$(git rev-parse HEAD)" >/dev/null 2>&1 || true
}

adb wait-for-device
adb shell settings put global window_animation_scale 0 || true
adb shell settings put global transition_animation_scale 0 || true
adb shell settings put global animator_duration_scale 0 || true
adb shell input keyevent 82 || true
sleep 2

adb install -r app.apk || adb install app.apk || true
adb shell pm list packages | grep -i abdullah || true
# إذن الإشعارات من الأول عشان الحوار ما يقفش قدام التسجيل
adb shell pm grant com.abdullah.messenger android.permission.POST_NOTIFICATIONS || true
adb shell appops set com.abdullah.messenger POST_NOTIFICATION allow || true
# المحاكي بيدخل Doze بسرعة وده بيأخر تسليم FCM دقيقة ونص
adb shell dumpsys deviceidle disable || true
adb shell cmd deviceidle whitelist +com.abdullah.messenger || true
adb shell am set-standby-bucket com.abdullah.messenger active || true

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
adb shell dumpsys activity activities | grep -i mResumedActivity || true
adb shell "kill -2 \$(pidof screenrecord)" || adb shell pkill -INT screenrecord || true
sleep 6
adb pull /sdcard/rec1.mp4 rec1.mp4 || true
# قفل حوار البطارية قبل التصغير
adb shell input keyevent 4 || true
sleep 2
ls -l rec1.mp4 || true

# ===== تسجيل ٢: تصغير التطبيق، الإشعار =====
adb shell screenrecord --time-limit 180 /sdcard/rec2.mp4 &
sleep 3
adb shell input keyevent 3
sleep 6
adb exec-out screencap -p > p4-home.png || true
adb shell dumpsys activity activities | grep -i mResumedActivity || true
# دالة push بتسيب أي مستخدم آخر ظهوره أقل من ٣٠ ثانية (النبضة كل ٢٠ ثانية،
# فآخر نبضة بتكون عند لحظة التصغير). ٦٠ ثانية بتخلي الفارق ٦٠+ ثانية بأمان.
sleep 60
adb shell dumpsys notification --noredact > notif-before.txt || true
adb logcat -c || true
echo "READY_BACKGROUNDED"
signal "ready-$RUN_ID"

GOT=0
for i in $(seq 1 30); do
  if gh api "repos/$REPO/git/ref/heads/go-$RUN_ID" >/dev/null 2>&1; then
    GOT=1; echo "GOT_SEND"; break
  fi
  sleep 2
done
echo "GOT=$GOT"

FOUND=0
for i in $(seq 1 36); do
  adb shell dumpsys notification --noredact > notif-now.txt 2>/dev/null || true
  B=$(grep -c 'pkg=com.abdullah.messenger' notif-before.txt 2>/dev/null); B=${B:-0}
  N=$(grep -c 'pkg=com.abdullah.messenger' notif-now.txt 2>/dev/null); N=${N:-0}
  echo "poll $i before=$B now=$N"
  if [ "$N" -gt "$B" ]; then FOUND=1; echo "NOTIF_FOUND"; break; fi
  sleep 5
done
echo "FOUND=$FOUND"
[ "$FOUND" = "1" ] && signal "notif-$RUN_ID"
cp notif-now.txt notif-at-arrival.txt 2>/dev/null || true
grep -A 14 'pkg=com.abdullah.messenger' notif-at-arrival.txt | head -80 || true
adb exec-out screencap -p > p5-arrived.png || true
adb shell "kill -2 \$(pidof screenrecord)" || adb shell pkill -INT screenrecord || true
sleep 6
adb pull /sdcard/rec2.mp4 rec2.mp4 || true

# ===== تسجيل ٣: فتح لوحة الإشعارات، الدوس عليه، المحادثة =====
adb shell screenrecord --time-limit 60 /sdcard/rec3.mp4 &
sleep 3
adb shell cmd statusbar expand-notifications || true
sleep 4
adb exec-out screencap -p > p6-shade.png || true
adb shell uiautomator dump /sdcard/shade.xml || true
adb pull /sdcard/shade.xml shade.xml || true
TAP=$(python3 parse_shade.py shade.xml || echo "160 150")
echo "TAP=$TAP"
adb shell input tap $TAP || true
sleep 8
adb exec-out screencap -p > p7-opened.png || true
adb shell dumpsys activity activities | grep -i mResumedActivity || true
sleep 3
adb logcat -d > logcat.txt || true
grep -iE 'firebase|fcm|messaging' logcat.txt | tail -80 || true
adb shell "kill -2 \$(pidof screenrecord)" || adb shell pkill -INT screenrecord || true
sleep 6
adb pull /sdcard/rec3.mp4 rec3.mp4 || true
python3 check_mp4.py rec1.mp4 rec2.mp4 rec3.mp4 || true
signal "done-$RUN_ID"
ls -l
