import re, sys
path = sys.argv[1] if len(sys.argv) > 1 else 'shade.xml'
try:
    xml = open(path, encoding='utf-8', errors='replace').read()
except Exception:
    print('160 150'); sys.exit(0)
nodes = re.findall(r'<node[^>]*>', xml)
def center(b):
    x1, y1, x2, y2 = map(int, b)
    return (x1 + x2) // 2, (y1 + y2) // 2
pick = None
for want in ('رسالة جديدة', 'افتح التطبيق', 'رسالة'):
    for n in nodes:
        t = re.search(r'text="([^"]*)"', n)
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', n)
        if not t or not b:
            continue
        if want in t.group(1) and 'رسايل شغال' not in t.group(1):
            pick = center(b.groups()); break
    if pick: break
if not pick:
    for n in nodes:
        t = re.search(r'text="([^"]*)"', n)
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', n)
        if t and b and t.group(1).strip() and 'رسايل شغال' not in t.group(1):
            x1, y1, x2, y2 = map(int, b.groups())
            if y1 > 60 and y2 < 400:
                pick = center(b.groups()); break
if not pick:
    pick = (160, 150)
print(pick[0], pick[1])
