"""Run the optional NSURLSession test with only a loopback listener."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import os, subprocess, threading, time

class Handler(BaseHTTPRequestHandler):
    def do_POST(self):
        assert self.headers["X-Ink"] == "test"
        assert self.rfile.read(int(self.headers["Content-Length"])) == b"hello"
        self.send_response(201)
        self.send_header("X-Echo", "ok")
        self.end_headers()
        self.wfile.write(b"world")

    def do_GET(self):
        if self.path == "/away":
            self.send_response(302)
            self.send_header("Location", "/landed")
            self.end_headers()
            return
        if self.path == "/silent":
            time.sleep(1)
            return
        if self.path == "/large":
            self.send_response(200)
            self.send_header("Content-Length", str(20 << 20))
            self.end_headers()
            try:
                self.wfile.write(bytes(20 << 20))
            except OSError:
                pass
            return
        assert self.headers["x-api-key"] is None, "a credential followed a redirect"
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.end_headers()
        self.wfile.write(b"first")
        self.wfile.flush()
        # Steady bytes keep the idle timer quiet, so only the total limit can end this one.
        for _ in range(16 if self.path == "/slow" else 0):
            time.sleep(0.25)
            try:
                self.wfile.write(b".")
                self.wfile.flush()
            except OSError:
                return
        time.sleep(0.5)
        self.wfile.write(b"second")

with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
    threading.Thread(target=server.serve_forever, daemon=True).start()
    subprocess.run(["blood","test","native","-k","loopback","--show-output"], check=True,
                   env=dict(os.environ, INK_TEST_PORT=str(server.server_port)), timeout=45)
