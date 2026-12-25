"""Proves the voice download against a server on this machine that misbehaves. Never the real host.
Usage: install.py <speechproof> <genuine pack folder> <empty work folder>"""
import http.server, os, shutil, signal, subprocess, sys, threading, time

proof, pack, work = sys.argv[1:4]
MODEL = "model_quantized.onnx"
files = {n: open(os.path.join(pack, n), "rb").read() for n in os.listdir(pack) if n.endswith((".onnx", ".bin"))}
total = sum(map(len, files.values()))
rules, log = {}, []

class Host(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        name = os.path.basename(self.path)
        if rules.get("redirect") and not self.path.startswith("/cdn/"):
            self.send_response(302); self.send_header("Location", "/cdn/" + name)
            self.send_header("Content-Length", "0"); self.end_headers(); return
        body, asked = files[name], self.headers.get("Range")
        start = int(asked[6:-1]) if asked else 0
        entry = [name, start, 0]; log.append(entry)
        if rules.get("status"): self.send_error(rules["status"]); return
        if name == MODEL and rules.get("wrong"): body = bytes(len(body))
        if start and rules.get("ignore_range"): start = 0
        if start >= len(body): self.send_error(416); return
        self.send_response(206 if start else 200)
        if start:
            shown = start + rules.get("lie", 0)
            self.send_header("Content-Range", f"bytes {shown}-{len(body) - 1}/{len(body)}")
        self.send_header("Content-Length", str(len(body) - start)); self.end_headers()
        end = min(len(body), start + rules.get("cut", len(body)))
        try:
            while start < end:
                part = body[start:min(end, start + 262144)]
                self.wfile.write(part); start += len(part); entry[2] += len(part)
                time.sleep(rules.get("slow", 0.004))
        except OSError: pass
        if start < len(body): self.close_connection = True; self.connection.close()

server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Host)
threading.Thread(target=server.serve_forever, daemon=True).start()
base = f"http://127.0.0.1:{server.server_port}"
voices = os.path.join(work, "InklingVoices"); target = os.path.join(voices, "kokoro-v1")
stage = os.path.join(voices, ".installing")

def begin(**r): rules.clear(); rules.update(r); log.clear()
def start(): return subprocess.Popen([proof, "install", target, base], stdout=subprocess.DEVNULL)
def install(): return start().wait()
def sent(): return sum(e[2] for e in log)
def clean(): shutil.rmtree(voices, ignore_errors=True)
def staged(): p = os.path.join(stage, MODEL); return os.path.getsize(p) if os.path.exists(p) else 0
def genuine(): return all(open(os.path.join(target, n), "rb").read() == b for n, b in files.items()) and not os.path.exists(stage)
def show(what, ok, note=""):
    print(f"  {'ok ' if ok else 'BAD'} {what}{': ' + note if note else ''}", flush=True)
    if not ok: print("     ", log); sys.exit(1)

begin(); clean()
show("a clean download", install() == 0 and genuine() and sent() == total, f"{total:,} bytes")
# This Mac can send faster than the app reads. What doesn't fit its buffer ends the try, and the next goes on.
begin(slow=0); clean()
show("as fast as this Mac goes", install() == 0 and genuine(), f"{len(log)} requests, {sent() / total:.2f}x the pack")
begin(cut=20_000_000, redirect=True); clean()
r = install()
show("cut every 20 MB, behind a redirect", r == 0 and genuine() and any(e[1] for e in log), f"{len(log)} requests, {sent() / total:.2f}x the pack")
begin(slow=0.02); clean()
p = start()
while staged() < 30_000_000 and p.poll() is None: time.sleep(0.05)
p.send_signal(signal.SIGKILL); p.wait(); had = staged()
begin(); r = install()
show("killed partway, then opened again", r == 0 and genuine() and log[0][1] == had > 0 and sent() == total - had, f"went on from {had:,}")
begin(cut=30_000_000); clean(); p = start()
while staged() < 30_000_000 and p.poll() is None: time.sleep(0.01)
rules["status"] = 503; r = p.wait(); had = staged()
show("the host goes away", r != 0 and had > 0 and not os.path.exists(target), f"kept {had:,}")
begin(ignore_range=True); r = install()
show("a host without ranges", r == 0 and genuine() and sent() == total, "started over")
for what, rule in (("a range that isn't the one asked for", {"lie": 7}), ("a wrong file kept", {})):
    clean(); os.makedirs(stage); open(os.path.join(stage, MODEL), "wb").write(files[MODEL][:1_000_000] if rule else bytes(1_000_000))
    begin(**rule); r = install()
    show(what, r == 0 and genuine() and [e[1] for e in log[:2]] == [1_000_000, 0], "fetched again from the start")
clean(); begin(wrong=True); r = install()
show("another file under the model's name", r == 2 and staged() == 0 and not os.path.exists(target), "refused, not kept")
clean(); server.shutdown()
