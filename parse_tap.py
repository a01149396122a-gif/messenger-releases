import re, sys
# usage: parse_tap.py <xml> <substring> [<substring> ...]
path = sys.argv[1]
wants = sys.argv[2:] or ['رسالة']
try:
    xml = open(path, encoding='utf-8', errors='replace').read()
except Exception:
    print('160 150'); sys.exit(0)
nodes = re.findall(r'<node[^>]*>', xml)
def center(b):
    x1, y1, x2, y2 = map(int, b)
    return (x1 + x2) // 2, (y1 + y2) // 2
for want in wants:
    for n in nodes:
        t = re.search(r'text="([^"]*)"', n)
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', n)
        if not t or not b:
            continue
        if want in t.group(1):
            x, y = center(b.groups())
            print(x, y); sys.exit(0)
print('160 150')
