"""The silence a listener hears between takes, by kind: pauses.py <out/narration folder> <pp.txt> <little-women.txt>

Compares each `<name>-before.wav` with `<name>.wav`. A take ends in digital silence, which is how the
joins are found. Silence is counted from the last 5 ms above -46 dBFS to the next."""
import os, re, sys, wave
import numpy as np
from collections import defaultdict
folder = sys.argv[1]
def letters(s):
    for a, b in (("Mister", "Mr"), ("Missus", "Mrs"), ("Aye", "Ay"), ("aye", "ay")): s = s.replace(a, b)
    return re.sub(r"[^a-z]", "", s.lower())
paragraphs = [l for f in sys.argv[2:] for l in open(f, encoding="utf-8").read().split("\n")]
def takes(name):
    return [l.split("\t")[1] for l in open(f"{folder}/{name}.txt", encoding="utf-8") if "\t" in l]
def joins(name):
    with wave.open(f"{folder}/{name}.wav") as w: x = np.frombuffer(w.readframes(w.getnframes()), np.int16)
    zero = np.r_[0, (x == 0).astype(np.int8), 0]
    step = np.flatnonzero(np.diff(zero))
    runs = [(a, b) for a, b in zip(step[::2], step[1::2]) if b - a >= 24 * 20]
    n = 120
    loud = np.sqrt(np.mean((x[: len(x) // n * n].astype(float) / 32768).reshape(-1, n) ** 2, axis=1)) > 0.005
    out = []
    for a, b in runs:
        i, j = a // n, b // n
        while i > 0 and not loud[i - 1]: i -= 1
        while j < len(loud) and not loud[j]: j += 1
        out.append((j - i) * 5)
    return out
def kinds(name, texts):
    """Where each take sits, from the page it was read from."""
    whole = [letters(p) for p in paragraphs]
    out, para, at = [], None, 0
    places = []
    for t in texts:
        key = letters(t)
        if para is not None and whole[para].startswith(key, at): places.append((para, at)); at += len(key); continue
        options = [i for i, p in enumerate(whole) if p.startswith(key)] if para is None else [i for i in range(para + 1, min(para + 6, len(whole))) if whole[i].startswith(key)]
        if t.lower().startswith("chapter") or not options: places.append(None); continue
        # The passage follows on, so the right match is the one the next takes agree with.
        para, at = options[0], len(key); places.append((para, 0))
    for k in range(len(texts) - 1):
        a, b, here, then = texts[k].strip(), texts[k + 1].strip(), places[k], places[k + 1]
        ended = re.search(r"[.!?…][”’]?$", a) is not None
        if a.lower().startswith("chapter"): out.append("5 after a heading")
        elif here and then and here[0] == then[0]:
            quote = lambda s, p, o: s.startswith(("“", "‘")) or False
            told = [not (paragraphs[p[0]].count("“", 0, cut(p)) > paragraphs[p[0]].count("”", 0, cut(p)) or s.startswith("“")) for s, p in ((a, here), (b, then))]
            if told[0] != told[1]: out.append("2 quote and telling, new sentence" if ended and re.match(r"[“A-Z]", b) and not (told[1] and SAID.match(b)) else "1 quote and its tag")
            else: out.append("2 sentence" if ended else "0 inside a sentence")
        else: out.append("3 reply" if b.startswith("“") and a.endswith("”") else "4 paragraph")
    return out
SAID = re.compile(r"(said|cried|replied|returned|was the next)")
def cut(p):
    n = 0
    for i, c in enumerate(paragraphs[p[0]]):
        if n >= p[1] and re.match(r"[A-Za-z]", c): return i
        n += bool(re.match(r"[A-Za-z]", c))
    return len(paragraphs[p[0]])
total = {}
for when in ("-before", ""):
    seen = defaultdict(list)
    for name in ("plain", "cast", "other"):
        if not os.path.exists(f"{folder}/{name}{when}.wav"): continue
        texts, gaps = takes(name + when), joins(name + when)
        assert len(gaps) == len(texts), (name, when, len(gaps), len(texts))
        for kind, gap in zip(kinds(name, texts), gaps): seen[kind].append(gap)
        if "-v" in sys.argv: [print(g, k, "|", t[-30:]) for t, k, g in zip(texts, kinds(name, texts), gaps)]
    total[when] = seen
print(f"{'silence heard, ms':38}{'before':>24}{'after':>24}")
for kind in sorted(set(total["-before"]) | set(total[""])):
    row = "".join(f"{(f'{int(np.median(v))} ({min(v)}-{max(v)}) n={len(v)}' if (v := total[w].get(kind)) else '-'):>24}" for w in ("-before", ""))
    print(f"{kind[2:]:38}{row}")
