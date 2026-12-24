"""film.py FOLDER/MOVE [view ...]: what the track of a filmed move says.

Without views: for each step, how long the press held the main thread, then every view that
moved within its parent, when it came to rest, and any frame that broke from the one before.
A step's own frame (+0) only starts animations, so a view that is elsewhere in it has popped.
With views: where they are in the window in every frame.
"""
import collections, sys

rows, steps = collections.defaultdict(dict), []
for line in open(sys.argv[1].rstrip("/") + "/track.tsv"):
    part = line.rstrip("\n").split("\t")
    if part[1] == "step":
        steps.append((int(part[0]), part[2], part[3]))
    else:
        rows[part[1]][int(part[0])] = tuple(map(float, part[2:]))
last = max(max(v) for v in rows.values())
if len(sys.argv) > 2:
    for key in sys.argv[2:]:
        old = None
        for i, r in sorted(rows[key].items()):
            if r[:5] != old:
                print(f"{i:4} {key:20} x {r[0]:8.2f}  y {r[1]:8.2f}  w {r[2]:8.2f}  h {r[3]:8.2f}  a {r[4]:.3f}")
            old = r[:5]
    sys.exit()
for n, (start, name, ms) in enumerate(steps):
    end = steps[n + 1][0] if n + 1 < len(steps) else last + 1
    print(f"\n{name}  frame {start}, {ms} ms")
    lines = collections.defaultdict(list)
    for key, seen in sorted(rows.items()):
        breaks, rest, speed = [], -1, (0,) * 5
        for i in range(start - 1, end):
            a, b = seen.get(i - 1), seen.get(i)
            if not a or not b:
                if i >= start and (a or b) and (a or b)[4] > 0.02:
                    rest = max(rest, i)
                    breaks.append(f"+{i - start} {'gone' if a else 'there'}")
                continue
            if max(a[4], b[4]) <= 0.02:
                continue
            delta = [y - x for x, y in zip(a[5:], b[5:])]
            if i >= start and (max(map(abs, delta[:4])) > 0.4 or abs(delta[4]) > 0.01):
                rest = i
            jolt = [abs(d - s) for d, s in zip(delta, speed)]
            if a[9] <= 0.02 or b[9] <= 0.02:
                jolt[:4] = [0] * 4
            if i >= start and (max(jolt[:4]) > 60 or jolt[4] > 0.4 or i == start and (max(jolt[:4]) > 1.5 or jolt[4] > 0.05)):
                breaks.append(f"+{i - start} " + " ".join(f"{k}{x:g}>{y:g}" for k, x, y, d in zip("xywha", a[5:], b[5:], delta) if abs(d) > 0.02))
            speed = delta
        if rest >= start:
            lines[(rest - start, "; ".join(breaks[:4]))].append(key)
    for (rest, breaks), keys in sorted(lines.items(), key=lambda e: e[1]):
        print(f"  {rest / 60 * 1000:4.0f} ms  {' '.join(keys)}{'  POP ' + breaks if breaks else ''}")
