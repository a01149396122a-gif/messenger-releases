#!/usr/bin/env python3
"""مساعد صغير لسكربت المحاكي: بيدوّر على عنصر بالاسم في شجرة الـUI ويدوس عليه.

بيشتغل مع `uiautomator dump`، وبيطبع إحداثيات المركز عشان السكربت يدوس
بـ`adb shell input tap`. بيرجع كود 1 لو العنصر مش موجود (السكربت بيتعامل
مع ده كـ«لسه مظهرش»).
"""
import re
import subprocess
import sys
import time


def dump() -> str:
    subprocess.run(
        ["adb", "shell", "uiautomator", "dump", "/sdcard/ui.xml"],
        check=False, capture_output=True,
    )
    out = subprocess.run(
        ["adb", "shell", "cat", "/sdcard/ui.xml"],
        check=False, capture_output=True, text=True,
    )
    return out.stdout


def find(xml: str, texts):
    nodes = re.findall(r"<node[^>]*>", xml)
    for want in texts:
        for node in nodes:
            t = re.search(r'text="([^"]*)"', node)
            b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', node)
            if not t or not b:
                continue
            if want in t.group(1):
                x1, y1, x2, y2 = map(int, b.groups())
                return (x1 + x2) // 2, (y1 + y2) // 2, t.group(1)
    return None


def main() -> int:
    texts = sys.argv[1:]
    if not texts:
        print("usage: e2e_tap.py <text> [more text...]")
        return 2
    deadline = time.time() + 120
    while time.time() < deadline:
        hit = find(dump(), texts)
        if hit:
            x, y, label = hit
            print(f"tap {x} {y} ({label})")
            subprocess.run(["adb", "shell", "input", "tap", str(x), str(y)], check=False)
            return 0
        time.sleep(2)
    print("not found: " + ", ".join(texts))
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
