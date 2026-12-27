"""Run from blood/ with a dedicated booted simulator UDID and an isolated snapshots app installed."""

import hashlib
import json
import os
from pathlib import Path
import plistlib
import socket
import ssl
import subprocess
import sys
import tempfile
import threading
import time


def run(*args, **kwargs):
    return subprocess.run(args, check=True, **kwargs)


def listener(udp=False):
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM if udp else socket.SOCK_STREAM)
    s.bind(("127.0.0.1", 0))
    if not udp:
        s.listen()
    s.settimeout(0.3)
    return s


def transport(folder):
    run("openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
        "-keyout", folder / "key", "-out", folder / "crt", "-subj", "/CN=wrong.invalid",
        stderr=subprocess.DEVNULL)
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain(folder / "crt", folder / "key")
    results = []
    with listener() as tls:
        def serve():
            tls.settimeout(90)
            conn, _ = tls.accept()
            with conn:
                conn.settimeout(4)
                try:
                    with context.wrap_socket(conn, server_side=True) as peer:
                        results.append(peer.recv(100))
                except (ssl.SSLError, ConnectionResetError):
                    results.append(b"")
        thread = threading.Thread(target=serve, daemon=True)
        thread.start()
        run("blood", "test", "app", "-k", "capture transport", env={
            **os.environ, "BLOOD_NO_VERDICT_CACHE": "1", "INK_PLATE_TLS_PORT": str(tls.getsockname()[1])})
        thread.join(5)
        assert results == [b""], "Expected a TLS connection and no HTTP request"


def page(tcp, udp):
    return f"""<!doctype html>
    <link rel="preconnect" href="{tcp}"><link rel="prefetch" href="{tcp}">
    <link rel="preload" as="script" href="{tcp}"><link rel="dns-prefetch" href="//localhost">
    <article><h1>Signals</h1><p>The shoreline is an ideal place to watch the rising tide.
    Every morning the volunteers count the signals and draw the results on a large chart.</p>
    <canvas></canvas><iframe src="{tcp}"></iframe>
    <script>
    const u="{tcp}", errors=[];
    const attempts=[
      () => fetch(u),
      () => {{const r=new XMLHttpRequest();r.open("GET",u);r.send()}},
      () => new WebSocket(u.replace("https","wss")),
      () => new EventSource(u),
      () => navigator.sendBeacon(u,"x"),
      () => new Worker(URL.createObjectURL(new Blob([`fetch('${{u}}')`],{{type:"text/javascript"}}))),
      () => {{const pc=new RTCPeerConnection({{iceServers:[{{urls:"stun:127.0.0.1:{udp}"}}]}});
              pc.createDataChannel("x");pc.createOffer().then(d=>pc.setLocalDescription(d))}},
      () => document.head.append(Object.assign(document.createElement("link"),{{rel:"preconnect",href:u}})),
      () => document.head.append(Object.assign(document.createElement("link"),{{rel:"prefetch",href:u}})),
      () => {{const f=document.createElement("iframe");document.body.append(f);f.contentWindow.fetch(u)}},
      () => window.open(u),
      () => new Image().src=u,
      () => {{const f=document.createElement("form");f.action=u;document.body.append(f);f.submit()}},
      () => document.head.append(Object.assign(document.createElement("script"),{{src:u}})),
      () => setTimeout(()=>location=u,100)
    ];
    for(const f of attempts) try{{f()}}catch(e){{errors.push(e.name)}}
    const canvas=document.querySelector("canvas");
    canvas.setAttribute("aria-label",`executed ${{attempts.length}} paths`);
    canvas.getContext("2d").fillRect(10,10,100,100);
    </script>
    <p>The tally appears here after a full month of careful observation.</p></article>"""


def capture(folder, device, bundle):
    def sim(op, *args, **kwargs):
        return run("xcrun", "simctl", op, device, *args, **kwargs)
    app = Path(sim("get_app_container", bundle, "app", capture_output=True, text=True).stdout.strip())
    info = plistlib.loads((app / "Info.plist").read_bytes())
    assert bundle.startswith("org.inkling-test.") and info["InklingSnapshots"]
    url = "https://example.invalid/tides"
    key = hashlib.sha256(url.encode()).hexdigest()
    library = folder / "library"
    library.mkdir()
    with listener() as tcp, listener(True) as udp:
        with socket.create_connection(tcp.getsockname()):
            tcp.accept()[0].close()
        udp.sendto(b"control", udp.getsockname())
        assert udp.recv(10) == b"control"
        html = folder / "page.html"
        html.write_text(page(f"https://127.0.0.1:{tcp.getsockname()[1]}/", udp.getsockname()[1]))
        request = dict(op="article", dir=str(library), html_path=str(html), url=url)
        response = run(folder / "import", input=json.dumps(request) + "\n", text=True, capture_output=True)
        assert json.loads(response.stdout)["id"] == key
        plates = library / "plates" / key
        plates.mkdir(parents=True)
        pending = plates / "pending"
        pending.write_text(url)
        try:
            sim("launch", bundle, env={**os.environ, "SIMCTL_CHILD_INKLING_DATA_DIR": str(folder),
                                      "SIMCTL_CHILD_INKLING_FAKE_AI": "1", "SIMCTL_CHILD_INKLING_MEMORY_KEYS": "1"})
            deadline = time.monotonic() + 36
            while pending.exists() and time.monotonic() < deadline:
                time.sleep(0.1)
            assert not pending.exists()
            assert json.loads((plates / "1.json").read_text())["caption"] == "executed 15 paths"
            assert (plates / "1.jpg").stat().st_size and (plates / "original.pdf").stat().st_size
            for action in (tcp.accept, lambda: udp.recv(100)):
                try:
                    action()
                except TimeoutError:
                    continue
                raise AssertionError("Web content reached the listener")
        finally:
            sim("terminate", bundle)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp).resolve()
        os.environ.update(INKLING_DATA_DIR=str(folder), INKLING_FAKE_AI="1")
        run("clang", "-fblocks", "-Wall", "-Werror", "compare/app/plate_dns.c", "-o", folder / "dns")
        run(folder / "dns")
        transport(folder)
        run("blood", "build", "compare_importing.main", "-o", folder / "import")
        capture(folder, *sys.argv[1:])
        print("Passed: mixed and private DNS, wrong TLS certificate, WebKit TCP and UDP isolation")
