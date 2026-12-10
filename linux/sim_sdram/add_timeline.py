import sys
p = sys.argv[1]
s = open(p).read()
if "--timeline" in s:
    sys.exit("already has --timeline, nothing to do")
edits = [
    ('    ap.add_argument("--count", nargs="*", default=[], help="functions whose entries to count")\n',
     '    ap.add_argument("--timeline", action="store_true", help="print every change of function in the range")\n'),
    ('        entries = Counter()\n',
     '        tl_prev = None\n'),
    ('                    if ident == pc_id:\n                        pc = v\n',
     '                        if a.timeline and t >= a.start and (a.end is None or t <= a.end):\n'
     '                            fn = lookup(addrs, names, pc)\n'
     '                            if fn != tl_prev:\n'
     '                                print(f"{t:>10} ps  {MODES.get(mode, \'?\')}  {pc:08x}  {fn}")\n'
     '                                tl_prev = fn\n'),
]
for anchor, add in edits:
    if s.count(anchor) != 1:
        sys.exit(f"could not find exactly one place for:\n{anchor}")
    s = s.replace(anchor, anchor + add)
open(p, "w").write(s)
print("added --timeline to", p)
