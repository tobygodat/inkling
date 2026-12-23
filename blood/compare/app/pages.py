"""Compare the shipping loaders byte for byte, including the final address or error."""
import http.server
import os
from pathlib import Path
import subprocess
import threading

root = Path(os.environ["INKLING_DATA_DIR"])
mib = 1024 * 1024
cases = {
    "utf8": ("text/html", "雪 🍂".encode()),
    "western": ('text/html; Charset="windows-1252"', "“Coffee” €".encode("cp1252")),
    "latin1": ("text/plain; charset=ISO-8859-1", "café".encode("latin1")),
    "fallback": ("text/plain; charset=UTF-8", b"caf\xe9"),
    "unknown": ("text/html; charset=x-test-invalid", b"caf\xe9"),
    "japan": ("text/html; charset=Shift_JIS", "朝の海".encode("shift_jis")),
    "korea": ("text/html; charset=EUC-KR", "바닷가".encode("euc_kr")),
    "china": ("text/html; charset=GB2312", "海边".encode("gb2312")),
    "gbk": ("application/xhtml+xml; charset=GBK", "书店".encode("gbk")),
    "invalid": ("text/html; charset=utf-8", b"\x81\x9d"),
    "short": ("text/plain", b""),
    "article": ("text/html", b"<article>After the redirect</article>"),
    "status": ("text/html", b"not now"),
    "pdf": ("application/pdf", b"%PDF"),
    "preview": ("text/html", b"p" * (6 * mib + 1)),
    "larger": ("text/html", b"a" * (16 * mib + 1)),
    "exact": ("text/plain", b"b" * (25 * mib)),
    "oversize": ("text/html", b"c" * (25 * mib + 1)),
    "streamed": ("text/html", b"d" * (25 * mib + 1)),
}
requests = []
class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        key = self.path[1:]
        mime, body = cases[key]
        requests.append((key, self.headers.get("User-Agent")))
        self.send_response({"short": 302, "status": 503}.get(key, 200))
        if key == "short":
            self.send_header("Location", "/article")
        self.send_header("Content-Type", mime)
        if key != "streamed":
            self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        try:
            self.wfile.write(body)
        except (BrokenPipeError, ConnectionResetError):
            pass  # both loaders can reject a response before the first byte

with http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
    threading.Thread(target=server.serve_forever, daemon=True).start()
    origin = f"http://127.0.0.1:{server.server_port}/"
    (root / "urls").write_text("\n".join(origin + name for name in cases))
    try:
        subprocess.run([root / "reference"], check=True, timeout=140)
        swift = requests.copy()
        requests.clear()
        subprocess.run(["out/mac/Inkling.app/Contents/MacOS/Inkling"], check=True, timeout=140)
    finally:
        server.shutdown()
assert swift == requests and len(swift) == len(cases) + 1 and swift[0][1], (swift, requests)
bad = 0
for i, key in enumerate(cases):
    reference = (root / f"swift-{i}").read_bytes()
    blood = (root / f"blood-{i}").read_bytes()
    print(key, len(reference), len(blood), "ok" if reference == blood else (reference[:130], blood[:130]))
    bad += reference != blood
print(f"{len(cases)} page comparisons, {len(swift)} requests per loader, {bad} mismatches")
raise SystemExit(bool(bad))
