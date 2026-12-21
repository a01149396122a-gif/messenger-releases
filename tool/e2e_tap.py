#!/usr/bin/env python3
"""مساعد صغير لسكربت المحاكي: بيدوّر على عنصر بالاسم في شجرة الـUI ويدوس عليه.

بيشتغل مع `uiautomator dump`. التطبيق Flutter، وشجرة الـUI عند أندرويد
مش بتعرض نصوص Flutter إلا لو الـsemantics متفعّلة، فبعد ما البحث النصي
يفشل بنجرّب إحداثيات معروفة من سكرين شوت (--fallback x,y).

الاستخدام:
    e2e_tap.py "نص" ["نص تاني"] [--fallback 70,600] [--wait 30]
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


def tap(x: int, y: int) -> None:
    subprocess.run(["adb", "shell", "input", "tap", str(x), str(y)], check=False)


def main() -> int:
    args = sys.argv[1:]
    fallback = None
    wait = 30
    texts = []
    i = 0
    while i < len(args):
        if args[i] == "--fallback":
            fallback = args[i + 1]
            i += 2
        elif args[i] == "--wait":
            wait = int(args[i + 1])
            i += 2
        else:
            texts.append(args[i])
            i += 1
    if not texts and not fallback:
        print("usage: e2e_tap.py <text> [more text...] [--fallback x,y] [--wait s]")
        return 2

    deadline = time.time() + wait
    while texts and time.time() < deadline:
        hit = find(dump(), texts)
        if hit:
            x, y, label = hit
            print(f"tap {x} {y} ({label})")
            tap(x, y)
            return 0
        time.sleep(2)

    if fallback:
        x, y = (int(v) for v in fallback.split(","))
        print(f"fallback tap {x} {y} (no text match: {', '.join(texts)})")
        tap(x, y)
        return 0

    print("not found: " + ", ".join(texts))
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
