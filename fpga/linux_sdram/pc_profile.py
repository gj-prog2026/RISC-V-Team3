#!/usr/bin/env python3
"""Profile where the CPU spends its cycles in a Verilator VCD.

Reads PC_F (and Current_mode, if present) from the trace, maps every PC to a
function using one or more symbol maps (System.map, or `nm -n` output for
OpenSBI), and prints cycles per function and per privilege mode.

usage:
  python3 pc_profile.py boot.vcd System.map [opensbi.map ...] [--top 30]
"""
import argparse, bisect, sys
from collections import Counter

MODES = {0: "U", 1: "S", 3: "M"}


def load_maps(paths):
    syms = []
    for p in paths:
        with open(p) as f:
            for line in f:
                parts = line.split()
                if len(parts) < 3:
                    continue
                addr, typ, name = parts[0], parts[1], parts[2]
                if typ not in "tTwW":                 # code symbols only
                    continue
                try:
                    syms.append((int(addr, 16), name))
                except ValueError:
                    pass
    syms.sort()
    return [a for a, _ in syms], [n for _, n in syms]


def lookup(addrs, names, pc):
    i = bisect.bisect_right(addrs, pc) - 1
    if i < 0:
        return f"?{pc:08x}"
    return names[i]


def find_ids(f):
    """Parse the header; return {id: name} for cpu.PC_F and Current_mode."""
    scope, want = [], {}
    for line in f:
        tok = line.split()
        if not tok:
            continue
        if tok[0] == "$scope":
            scope.append(tok[2])
        elif tok[0] == "$upscope":
            scope.pop()
        elif tok[0] == "$var":
            ident, name = tok[3], tok[4]
            path = ".".join(scope + [name])
            if path.endswith("top_sdram.cpu.PC_F") or path.endswith("TOP.top.PC_F"):
                want.setdefault(ident, "pc")
            elif path.endswith("privilege_inst.Current_mode"):
                want.setdefault(ident, "mode")
        elif tok[0] == "$enddefinitions":
            return want
    sys.exit("no $enddefinitions in the VCD header")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("vcd")
    ap.add_argument("maps", nargs="+")
    ap.add_argument("--top", type=int, default=30)
    ap.add_argument("--timescale", type=int, default=2, help="VCD time units per cycle (sim_tb dumps 2)")
    ap.add_argument("--start", type=int, default=0, help="only count from this VCD time (ps)")
    ap.add_argument("--end", type=int, default=None, help="only count up to this VCD time (ps)")
    ap.add_argument("--count", nargs="*", default=[], help="functions whose entries to count")
    ap.add_argument("--timeline", action="store_true", help="print every change of function in the range")
    a = ap.parse_args()

    addrs, names = load_maps(a.maps)
    print(f"{len(addrs)} code symbols loaded")

    with open(a.vcd) as f:
        ids = find_ids(f)
        if "pc" not in ids.values():
            sys.exit("PC_F not found in the VCD (expected TOP.top_sdram.cpu.PC_F)")
        pc_id = [k for k, v in ids.items() if v == "pc"][0]
        mode_id = next((k for k, v in ids.items() if v == "mode"), None)

        pc, mode, t_last, t_first = None, None, None, None
        per_func, per_mode, per_func_mode = Counter(), Counter(), Counter()
        entries = Counter()
        tl_prev = None

        def account(t):
            lo = max(t_last, a.start) if t_last is not None else None
            hi = t if a.end is None else min(t, a.end)
            if pc is not None and lo is not None and hi > lo:
                fn = lookup(addrs, names, pc)
                per_func[fn] += hi - lo
                m = MODES.get(mode, "?")
                per_mode[m] += hi - lo
                per_func_mode[(fn, m)] += hi - lo

        for line in f:
            c = line[0]
            if c == "#":
                t = int(line[1:])
                if t_first is None:
                    t_first = t
                continue
            if c == "b":
                val, ident = line[1:].split()
                if ident == pc_id or ident == mode_id:
                    account(t)
                    t_last = t
                    v = int(val.replace("x", "0").replace("z", "0"), 2)
                    if ident == pc_id:
                        pc = v
                        if a.timeline and t >= a.start and (a.end is None or t <= a.end):
                            fn = lookup(addrs, names, pc)
                            if fn != tl_prev:
                                print(f"{t:>10} ps  {MODES.get(mode, '?')}  {pc:08x}  {fn}")
                                tl_prev = fn
                        if a.count and (a.end is None or t <= a.end) and t >= a.start:
                            i = bisect.bisect_right(addrs, pc) - 1
                            if i >= 0 and addrs[i] == pc and names[i] in a.count:
                                entries[names[i]] += 1      # PC at the first instruction = a call
                    else:
                        mode = v
            elif t_last is None and pc is not None:
                t_last = t
        account(t)
        if t_last is None:
            t_last = t

    total = sum(per_func.values())
    if total == 0:
        sys.exit("no PC_F changes found")
    cyc = lambda u: u / a.timescale
    print(f"window: {cyc(total):,.0f} cycles counted\n")
    for fn in a.count:
        print(f"entries into {fn}: {entries[fn]}")
    if a.count:
        print()
    if per_mode:
        print("time per privilege mode:")
        for m, u in per_mode.most_common():
            print(f"  {m}: {cyc(u):>10,.0f} cycles  {100*u/total:5.1f}%")
        print()
    print(f"top {a.top} functions:")
    print(f"  {'cycles':>10}  {'%':>5}  mode  function")
    for (fn, m), u in per_func_mode.most_common(a.top):
        print(f"  {cyc(u):>10,.0f}  {100*u/total:5.1f}  {m:>4}  {fn}")


if __name__ == "__main__":
    main()