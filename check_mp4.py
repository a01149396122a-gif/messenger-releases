import sys
for p in sys.argv[1:]:
    try:
        d = open(p, 'rb').read()
        print(p, 'size', len(d), 'moov', b'moov' in d, 'ftyp', d[4:8])
    except Exception as e:
        print(p, 'ERR', e)
