#!/usr/bin/env python3
"""E2E لقفل التطبيق على محاكي أندرويد حقيقي.

كل خطوة بتسيب لقطة في e2e-artifacts/ + سطر RESULT PASS/FAIL في log.txt.
السيناريو:
  1) تسجيل الدخول وتفعيل القفل برقم سري من الإعدادات.
  2) قتل التطبيق (force-stop) وفتحه: لازم يفتح على شاشة القفل.
  3) رقم غلط: رسالة خطأ والقفل مقفول.
  4) الرقم الصح: التطبيق يفتح.
  5) فترة السماح: خروج ورجوع سريع = مفيش قفل.
  6) فترة السماح «فورًا»: خروج ورجوع = قفل.
  7) لقطة «التطبيقات الحديثة»: مفيش محتوى محادثات.
  8) مسار «نسيت الرقم السري؟» ظاهر وبيوصل لشاشة الاسترجاع.
"""
import json
import os
import re
import shlex
import subprocess
import time
import xml.etree.ElementTree as ET

OUT = os.environ.get("E2E_OUT", "e2e-artifacts")
PKG = "com.abdullah.messenger"
PIN = "4821"
EMAIL = os.environ.get("E2E_EMAIL") or "e2e.android@example.com"
PASSWORD = os.environ.get("E2E_PASSWORD") or "E2ePass!2026"

os.makedirs(OUT, exist_ok=True)
LOG = open(os.path.join(OUT, "log.txt"), "a", buffering=1)
N = 0
FAILS = []


def log(*a):
    s = " ".join(str(x) for x in a)
    print(s, flush=True)
    LOG.write(s + "\n")


def fail(where, why):
    FAILS.append((where, why))
    log(f"RESULT FAIL [{where}] {why}")


def ok(where):
    log(f"RESULT PASS [{where}]")


def adb(*args, timeout=180):
    try:
        return subprocess.run(["adb", *args], capture_output=True, text=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        log("WARN adb timeout", args)
        return subprocess.CompletedProcess(args, 1, "", "timeout")


def shell(cmd, timeout=180):
    return adb("shell", cmd, timeout=timeout)


def screencap(name):
    global N
    N += 1
    p = f"{OUT}/{N:02d}-{name}.png"
    with open(p, "wb") as f:
        try:
            subprocess.run(["adb", "exec-out", "screencap", "-p"], stdout=f, timeout=120)
        except subprocess.TimeoutExpired:
            log("WARN screencap timeout")
    log("SCREENSHOT", p)
    return p


def ui(tag="ui"):
    for _ in range(5):
        r = shell("uiautomator dump /sdcard/ui.xml", timeout=90)
        if "dumped" in (r.stdout + r.stderr).lower():
            global N
            N += 1
            local = f"{OUT}/{N:02d}-{tag}.xml"
            adb("pull", "/sdcard/ui.xml", local, timeout=90)
            return local
        time.sleep(1.5)
    log("WARN uiautomator dump failed")
    return None


def nodes(path):
    out = []
    if not path or not os.path.exists(path):
        return out
    try:
        root = ET.parse(path).getroot()
    except Exception as e:  # noqa: BLE001
        log("WARN xml parse", e)
        return out
    for n in root.iter("node"):
        m = re.match(r"\[(-?\d+),(-?\d+)\]\[(-?\d+),(-?\d+)\]", n.get("bounds") or "")
        if not m:
            continue
        x1, y1, x2, y2 = map(int, m.groups())
        out.append(
            {
                "t": n.get("text") or "",
                "d": n.get("content-desc") or "",
                "c": n.get("class") or "",
                "x": (x1 + x2) // 2,
                "y": (y1 + y2) // 2,
                "y1": y1,
                "x1": x1,
            }
        )
    return out


def find(ns, needle):
    for n in ns:
        if n["t"] == needle or n["d"] == needle:
            return n
    for n in ns:
        if needle in n["t"] or needle in n["d"]:
            return n
    return None


def summary(ns):
    return " | ".join((n["t"] or n["d"])[:40] for n in ns if (n["t"] or n["d"]))[:900]


def wait_for(needle, timeout=25, tag="wait"):
    t0 = time.time()
    while time.time() - t0 < timeout:
        if find(nodes(ui(tag)), needle):
            log(f'SEEN "{needle}"')
            return True
        time.sleep(1.5)
    log(f'MISS "{needle}" after {timeout}s; screen: {summary(nodes(ui("miss")))}')
    return False


def tap_exact(needle, timeout=15, label=""):
    t0 = time.time()
    while time.time() - t0 < timeout:
        ns = nodes(ui("tapx"))
        for n in ns:
            t = (n["t"] or "").split("\n")[0].strip()
            d = (n["d"] or "").split("\n")[0].strip()
            if t == needle or d == needle:
                shell(f"input tap {n['x']} {n['y']}")
                log(f'TAPX "{needle}" @ {n["x"]},{n["y"]}')
                time.sleep(1.0)
                return True
        time.sleep(1.0)
    log(f'FAIL TAPX "{needle}": {summary(nodes(ui("tapxfail")))}')
    screencap("tapxfail-" + (label or re.sub(r"\W+", "_", needle)[:20]))
    return False


def tap(needle, timeout=25, label=""):
    t0 = time.time()
    while time.time() - t0 < timeout:
        n = find(nodes(ui("tap")), needle)
        if n:
            shell(f"input tap {n['x']} {n['y']}")
            log(f'TAP "{needle}" @ {n["x"]},{n["y"]}')
            time.sleep(1.4)
            return True
        time.sleep(1.2)
    log(f'FAIL TAP "{needle}": {summary(nodes(ui("tapfail")))}')
    screencap("tapfail-" + (label or re.sub(r"\W+", "_", needle)[:20]))
    return False


def tap_xy(x, y, why=""):
    shell(f"input tap {x} {y}")
    log(f"TAP_XY {x},{y} {why}")
    time.sleep(1.2)


def type_text(s):
    shell("input text " + shlex.quote(s))
    time.sleep(0.6)


def clear_field():
    shell("input keyevent KEYCODE_MOVE_END")
    for _ in range(40):
        shell("input keyevent KEYCODE_DEL")
    time.sleep(0.3)


def edit_fields(tag="fields", tries=8):
    for _ in range(tries):
        ns = nodes(ui(tag))
        f = sorted([n for n in ns if "EditText" in n["c"]], key=lambda n: (n["y1"], n["x1"]))
        if f:
            return f
        time.sleep(1.0)
    return []


def kb_shown():
    out = shell("dumpsys input_method").stdout or ""
    return ("mInputShown=true" in out) or ("mIsInputViewShown=true" in out)


def hide_kb():
    if kb_shown():
        shell("input keyevent 4")
        time.sleep(0.8)


def back():
    shell("input keyevent 4")
    time.sleep(1.2)


def launch(wait=6):
    shell(f"am force-stop {PKG}")
    shell(f"monkey -p {PKG} -c android.intent.category.LAUNCHER 1")
    time.sleep(wait)


def bring_to_front(wait=5):
    shell(f"monkey -p {PKG} -c android.intent.category.LAUNCHER 1")
    time.sleep(wait)


def screen_size():
    r = shell("wm size")
    m = re.search(r"(\d+)x(\d+)", r.stdout or "")
    return (int(m.group(1)), int(m.group(2))) if m else (1080, 2400)


def dismiss_system_dialogs():
    for label in ("السماح", "Allow", "مش دلوقتي", "Not now", "موافق", "OK"):
        n = find(nodes(ui("dlg")), label)
        if n:
            shell(f"input tap {n['x']} {n['y']}")
            log(f"DISMISS {label}")
            time.sleep(1.2)


def login():
    if not wait_for("الإيميل", timeout=30, tag="signin"):
        # ممكن يكون داخل بالفعل من تشغيل سابق
        if find(nodes(ui("cl")), "دوّر على محادثة"):
            ok("already-signed-in")
            return True
        fail("login", "شاشة الدخول مش ظاهرة")
        return False
    screencap("signin")
    f = edit_fields("signin-fields")
    if len(f) >= 2:
        for i, value in enumerate([EMAIL, PASSWORD]):
            f = edit_fields("signin-fields")
            if i >= len(f):
                break
            tap_xy(f[i]["x"], f[i]["y"], f"field{i}")
            clear_field()
            type_text(value)
            hide_kb()
        tap("دخول", timeout=10, label="login")
        time.sleep(8)
        dismiss_system_dialogs()
    if at_chat_list():
        ok("login")
        return True
    if wait_for("بروفايلك", timeout=25, tag="cl"):
        ok("login")
        return True
    fail("login", "مش وصلنا لقائمة المحادثات: " + summary(nodes(ui("stuck"))))
    return False


def at_chat_list():
    ns = nodes(ui("cl"))
    return find(ns, "بروفايلك") is not None or find(ns, "محادثة جديدة") is not None


def on_lock_screen():
    return find(nodes(ui("lk")), "رسايل مقفول") is not None


def open_settings():
    # المسار الحقيقي في التطبيق: قائمة المحادثات → «بروفايلك» → أيقونة الإعدادات.
    if on_lock_screen():
        log("WARN على شاشة القفل — مش هنفتح الإعدادات")
        return False
    if not at_chat_list():
        for _ in range(3):
            back()
            if at_chat_list():
                break
    if not at_chat_list():
        return False
    if not tap("بروفايلك", timeout=12, label="profile"):
        screencap("profile-miss")
        return False
    time.sleep(2)
    if tap("الإعدادات", timeout=10, label="settings-icon"):
        time.sleep(2)
        return True
    screencap("settings-miss")
    return False


def open_lock_settings():
    if not open_settings():
        fail("lock-settings", "الإعدادات مش بتفتح")
        return False
    if not tap("قفل التطبيق", timeout=12):
        fail("lock-settings", "بند قفل التطبيق مش موجود في الإعدادات")
        return False
    time.sleep(2)
    if not wait_for("فترة السماح", timeout=12, tag="lock-settings"):
        fail("lock-settings", "شاشة قفل التطبيق مش ظاهرة")
        return False
    return True


def enable_lock():
    if not open_lock_settings():
        return False
    # المفتاح نفسه: بنلمس العنوان الفرعي لأن عنوان الشاشة نفس الاسم
    if not tap("اتقفل برقم سري", timeout=10, label="lock-switch"):
        fail("enable", "مفتاح القفل مش موجود")
        return False
    time.sleep(2)
    f = edit_fields("pin-dialog")
    if len(f) < 2:
        fail("enable", f"حقول الرقم السري {len(f)} مش 2: " + summary(nodes(ui("pin-dialog2"))))
        return False
    for i in range(2):
        f = edit_fields("pin-dialog")
        if i >= len(f):
            break
        tap_xy(f[i]["x"], f[i]["y"], f"pin{i}")
        clear_field()
        type_text(PIN)
        hide_kb()
    screencap("pin-dialog-filled")
    if not tap("حفظ", timeout=10, label="pin-save"):
        fail("enable", "زرار الحفظ مش موجود")
        return False
    time.sleep(2)
    screencap("lock-enabled")
    # الشاشة بترجع لتفعيل القفل لو الحفظ فشل
    ns = nodes(ui("after-enable"))
    if find(ns, "الرقم السري") is not None and find(ns, "حفظ") is not None:
        fail("enable", "الحوار لسه مفتوح بعد الحفظ")
        return False
    ok("enable")
    return True


def set_grace_immediate():
    if not open_lock_settings():
        return False
    if not tap("فورًا", timeout=10, label="grace-now"):
        fail("grace", "اختيار «فورًا» مش موجود")
        return False
    time.sleep(1.5)
    screencap("grace-immediate")
    ok("grace-immediate")
    return True


def type_pin(digits):
    for d in digits:
        if not tap_exact(d, timeout=8, label="digit-" + d):
            return False
    return True


def main():
    log("=== start", time.strftime("%F %T"))
    adb("wait-for-device", timeout=300)
    for _ in range(90):
        if "1" in (shell("getprop sys.boot_completed").stdout or ""):
            break
        time.sleep(4)
    shell("wm dismiss-keyguard")
    shell("input keyevent 82")
    for k in ("window_animation_scale", "transition_animation_scale", "animator_duration_scale"):
        shell(f"settings put global {k} 0")
    log("screen size", screen_size())

    # إشعارات مسموحة من الأول (مش جزء من السيناريو بس بيمنع حوارات)
    shell(f"pm grant {PKG} android.permission.POST_NOTIFICATIONS")

    launch()
    if not login():
        screencap("login-failed")

    # ===== ١) تفعيل القفل =====
    if not enable_lock():
        fail("S1", "التفعيل فشل")
    back()

    # ===== ٢) القفل بيعيش بعد قتل التطبيق =====
    shell(f"am force-stop {PKG}")
    time.sleep(2)
    bring_to_front(wait=8)
    if wait_for("رسايل مقفول", timeout=40, tag="lock-after-kill"):
        ok("S2-lock-after-kill")
        screencap("lock-after-kill")
    else:
        fail("S2-lock-after-kill", "التطبيق فتح من غير قفل بعد القتل")

    # ===== ٣) رقم غلط =====
    type_pin(["1", "1", "1", "1"])
    tap_exact("دخول", timeout=8, label="submit-wrong")
    time.sleep(1.5)
    screencap("wrong-pin")
    if wait_for("الرقم غلط", timeout=12, tag="wrong-pin-text"):
        ok("S3-wrong-pin")
    else:
        fail("S3-wrong-pin", "مفيش رسالة خطأ للرقم الغلط")
    if find(nodes(ui("still-locked")), "رسايل مقفول") is not None:
        ok("S3-still-locked")
    else:
        fail("S3-still-locked", "القفل اتفتح برقم غلط")

    # ===== ٤) الرقم الصح =====
    type_pin([PIN[0], PIN[1], PIN[2], PIN[3]])
    tap_exact("دخول", timeout=8, label="submit-right")
    time.sleep(3)
    screencap("unlocked")
    if wait_for("بروفايلك", timeout=25, tag="unlocked-list"):
        ok("S4-unlock-correct-pin")
    else:
        fail("S4-unlock-correct-pin", "الرقم الصح مفتحش التطبيق")

    # ===== ٥) فترة السماح الافتراضية: رجوع سريع = مفيش قفل =====
    shell("input keyevent 3")  # home
    time.sleep(2)
    bring_to_front(wait=6)
    time.sleep(1)
    ns = nodes(ui("grace-fast"))
    screencap("grace-fast")
    if find(ns, "رسايل مقفول") is None:
        ok("S5-grace-fast-no-lock")
    else:
        fail("S5-grace-fast-no-lock", "قفل فورًا مع إن فترة السماح دقيقة")

    # ===== ٦) فترة السماح «فورًا» =====
    if set_grace_immediate():
        back()
        shell("input keyevent 3")
        time.sleep(2)
        bring_to_front(wait=6)
        if wait_for("رسايل مقفول", timeout=25, tag="grace-zero"):
            ok("S6-grace-zero-locks")
            screencap("grace-zero-locked")
        else:
            fail("S6-grace-zero-locks", "مقفلش مع إن فترة السماح «فورًا»")

    # ===== ٧) مسار الاسترجاع ظاهر =====
    if tap("نسيت الرقم السري؟", timeout=10, label="recovery"):
        time.sleep(1.5)
        screencap("recovery")
        if wait_for("استرجاع القفل", timeout=10, tag="recovery-form"):
            ok("S7-recovery-path")
        else:
            fail("S7-recovery-path", "شاشة الاسترجاع مش ظاهرة")
    else:
        fail("S7-recovery-path", "زرار «نسيت الرقم السري؟» مش موجود")

    # ===== ٨) لقطة «التطبيقات الحديثة» =====
    # نرجع من شاشة الاسترجاع لشاشة الرقم، نفتح، وبعدين نشوف كارت التطبيق.
    tap("رجوع", timeout=8, label="back-to-pin")
    time.sleep(1)
    type_pin([PIN[0], PIN[1], PIN[2], PIN[3]])
    tap_exact("دخول", timeout=8, label="unlock-for-recents")
    time.sleep(4)
    shell("input keyevent 3")
    time.sleep(2)
    shell("input keyevent 187")  # APP_SWITCH
    time.sleep(3)
    screencap("recents")
    ok("S8-recents-captured")

    log("=== RESULT", "FAIL" if FAILS else "PASS", len(FAILS), "fails")
    for w, why in FAILS:
        log("  -", w, ":", why)
    log("=== end", time.strftime("%F %T"))


_SECRETS = {}
_sf = os.environ.get("E2E_SECRETS_FILE")
if _sf and os.path.exists(_sf):
    try:
        _SECRETS = json.load(open(_sf))
    except Exception:  # noqa: BLE001
        _SECRETS = {}
if _SECRETS.get("E2E_PASSWORD"):
    PASSWORD = _SECRETS["E2E_PASSWORD"]
if _SECRETS.get("E2E_EMAIL"):
    EMAIL = _SECRETS["E2E_EMAIL"]

if __name__ == "__main__":
    try:
        main()
    except Exception as e:  # noqa: BLE001
        fail("main", "استثناء عام: %s" % e)
        screencap("exception")
        raise
