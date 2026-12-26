import ctypes
import math
import statistics
import subprocess
import tempfile
import time
from pathlib import Path

from notes import binary, env, root


def ticks():
    lib = ctypes.CDLL(None)
    cpu = (ctypes.c_uint * 4)()
    count = ctypes.c_uint(4)
    assert lib.host_statistics(lib.mach_host_self(), 3, ctypes.byref(cpu), ctypes.byref(count)) == 0
    return list(cpu)


def idle(before):
    delta = [(y - x) % (1 << 32) for x, y in zip(before, ticks())]
    return delta[2] / sum(delta) * 100


def quiet():
    for _ in range(120):
        snap = ticks()
        time.sleep(1)
        if idle(snap) >= 70:
            return
    raise RuntimeError("busy")


def page(work, i):
    return work / "Field notes" / f"Shelf {i//100}" / f"Page {i}.md"


def body(i, n):
    count = 65536 if i == n - 1 else 4096
    text = f"# Page {i}\n\n" + ("A bird flies low along the water. " * 8 + "\n\n") * 256
    marker = f"\n\nkingfisher{1000000+i}\n"
    return (text[:count - len(marker)] + marker).encode()


def trial(work, n):
    data = work / "Data"
    data.mkdir(exist_ok=True, parents=True)
    for i in range(n):
        f = page(work, i)
        if not i % 100:
            f.parent.mkdir(exist_ok=True, parents=True)
        if not f.exists() or f.stat().st_size not in (4096, 65536):
            f.write_bytes(body(i, n))
    quiet()
    snap = ticks()
    subprocess.run([binary], env=dict(env, INKLING_DATA_DIR=str(data), INKLING_NOTE_BENCH=str(n)),
                   timeout=180, check=True)
    load = idle(snap)
    samples = [list(map(float, line.split())) for line in (data / "timings").read_text().splitlines()]
    assert len(samples) == 7
    for i, sample in enumerate(samples):
        k = (n - 1) * (i + 1) // 7
        assert sample[0] == len(body(k, n))
        assert page(work, k).read_bytes() == body(k, n) + f"\n\nA new line {i}.".encode()
        assert min(sample[1:]) > 0
    return load, samples


def stats(values):
    line = sorted(values)
    return [round(v, 1) for v in (statistics.median(line), line[math.ceil(.95 * len(line))-1], min(line), max(line))]


def measure(work):
    sizes = [10, 1000, 20000]
    results = {n: [] for n in sizes}
    for r in range(5):
        for n in sizes[::1 if r % 2 == 0 else -1]:
            for _ in range(6):
                load, samples = trial(work / str(n), n)
                print("round", r+1, n, "idle", round(load, 1), "ms", samples, flush=True)
                if load >= 70:
                    results[n].extend(samples)
                    break
            else:
                raise RuntimeError("no quiet run")
    for n, samples in results.items():
        for size in [4096, 65536]:
            subset = [s for s in samples if s[0] == size]
            print(n, size, len(subset), "open/search/watch median,p95,min,max ms",
                  [stats([s[c] for s in subset]) for c in range(1, 4)])


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="inkling-notes.", dir="/private/tmp") as tmp:
        work = Path(tmp)
        subprocess.run([root / "build.sh", "mac"], cwd=root, env=dict(env, INKLING_DATA_DIR=str(work / "Data")), check=True)
        measure(work)
