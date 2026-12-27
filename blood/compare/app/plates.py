"""Run from blood/ with a dedicated booted simulator UDID and an isolated snapshots app installed."""

import base64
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
      () => eval("fetch(u)"),
      () => new Function("u","new Image().src=u;return fetch(u)")(u),
      () => new Worker(URL.createObjectURL(new Blob([`new WebSocket('${{u.replace("https","wss")}}')`],{{type:"text/javascript"}}))),
      () => {{const f=document.createElement("iframe");document.body.append(f);const w=f.contentWindow,
              pc=new w.RTCPeerConnection({{iceServers:[{{urls:"stun:127.0.0.1:{udp}"}}]}});
              pc.createDataChannel("x");pc.createOffer().then(d=>pc.setLocalDescription(d))}},
      () => {{const f=document.createElement("iframe");document.body.append(f);new f.contentWindow.WebSocket(u.replace("https","wss"))}},
      () => document.body.append(Object.assign(document.createElement("iframe"),{{srcdoc:`<script>
              new WebSocket("${{u.replace("https","wss")}}")<\\/script><script>
              const pc=new RTCPeerConnection({{iceServers:[{{urls:"stun:127.0.0.1:{udp}"}}]}});
              pc.createDataChannel("x");pc.createOffer().then(d=>pc.setLocalDescription(d))<\\/script>`}})),
      () => new WebTransport(u),
      () => {{const v=document.createElement("video");v.muted=v.autoplay=v.playsInline=true;v.src=u+"a.mp4";document.body.append(v);v.load();v.play()}},
      () => {{const v=document.createElement("video");v.muted=v.autoplay=v.playsInline=true;v.src=u+"a.m3u8";document.body.append(v);v.load();v.play()}},
      () => {{const a=new Audio(u+"a.mp3");a.preload="auto";a.load()}},
      () => document.body.append(Object.assign(document.createElement("object"),{{data:u}}),Object.assign(document.createElement("embed"),{{src:u}})),
      () => document.head.append(Object.assign(document.createElement("style"),{{textContent:`@import "${{u}}a.css";@font-face{{font-family:x;src:url(${{u}}a.woff)}}body{{font-family:x;background:url(${{u}}b.png)}}`}})),
      () => document.head.append(Object.assign(document.createElement("link"),{{rel:"manifest",href:u}}),Object.assign(document.createElement("link"),{{rel:"icon",href:u}})),
      () => navigator.serviceWorker.register(u),
      () => setTimeout(()=>location=u,100)
    ];
    for(const f of attempts) try{{f()}}catch(e){{errors.push(e.name)}}
    const canvas=document.querySelector("canvas");
    canvas.setAttribute("aria-label",`executed ${{attempts.length}} paths`);
    canvas.getContext("2d").fillRect(10,10,100,100);
    </script>
    <p>The tally appears here after a full month of careful observation.</p></article>"""


CHART = """<!doctype html><meta name="viewport" content="width=device-width"><article><h1>Tides</h1>
<p>The shoreline is an ideal place to watch the rising tide. Every morning the volunteers count the
signals and draw the results on a large chart.</p><canvas width=600 height=400></canvas>
<p>The tally appears here after a full month of careful observation.</p></article>
<script src="https://example.invalid/chart.js"></script>"""
DRAW = b"""const g=document.querySelector("canvas").getContext("2d");
for(let i=0;i<9;i++){g.fillStyle=`hsl(${i*40} 70% 50%)`;g.fillRect(i*60,20,50,40+i*35)}"""


SVG = b"""document.querySelector("#chart").innerHTML="<svg width=600 height=300>"+
[1,2,3,4,5].map(i=>`<rect x=${i*90} y=${300-i*50} width=70 height=${i*50} fill="hsl(${i*60} 70% 50%)"/>`).join("")+"</svg>" """
LIBRARY = "https://cdn.jsdelivr.net/npm/draw@1"
BULK = [f"https://example.invalid/{i}.bin" for i in range(7)]


def live(folder, device, bundle, udp, key):
    """The same page in the chart's live view, against a name that passes the content rules and only the loader can refuse."""
    run("xcrun", "-sdk", "iphonesimulator", "clang", "-Wall", "-Werror", "-dynamiclib", "-target", "arm64-apple-ios18.0-simulator",
        "-fobjc-arc", "-framework", "UIKit", "-framework", "WebKit", "-framework", "QuartzCore", "compare/app/live.m", "-o", folder / "live.dylib")
    run("codesign", "-s", "-", "-f", folder / "live.dylib", stderr=subprocess.DEVNULL)
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain(folder / "crt", folder / "key")
    at = json.loads((folder / "library/plates" / key / "1.json").read_text())
    for host in ("127.0.0.1", "live.localhost"):
        seen = []
        with listener() as tcp:
            port = tcp.getsockname()[1]
            open_ = True

            def serve():
                while open_:
                    try:
                        conn, _ = tcp.accept()
                    except TimeoutError:
                        continue
                    seen.append(b"connected")
                    try:
                        with conn, context.wrap_socket(conn, server_side=True) as peer:
                            seen.append(peer.recv(100))
                    except OSError:
                        pass
            thread = threading.Thread(target=serve, daemon=True)
            thread.start()
            out = folder / f"live-{host}.json"
            (folder / "live.html").write_text(page(f"https://{host}:{port}/", udp.getsockname()[1]))
            run("xcrun", "simctl", "launch", "--terminate-running-process", device, bundle, env={
                **os.environ, "SIMCTL_CHILD_INKLING_DATA_DIR": str(folder), "SIMCTL_CHILD_INKLING_FAKE_AI": "1",
                "SIMCTL_CHILD_INKLING_MEMORY_KEYS": "1", "SIMCTL_CHILD_DYLD_INSERT_LIBRARIES": str(folder / "live.dylib"),
                "SIMCTL_CHILD_LIVE_HTML": str(folder / "live.html"), "SIMCTL_CHILD_LIVE_OUT": str(out),
                "SIMCTL_CHILD_LIVE_AT": json.dumps([0, at["before"], at["after"]]), "SIMCTL_CHILD_LIVE_PORT": str(port)})
            deadline = time.monotonic() + 45
            while not out.exists() and time.monotonic() < deadline:
                time.sleep(0.1)
            try:
                got = json.loads(out.read_text())
            finally:
                run("xcrun", "simctl", "terminate", device, bundle)
                open_ = False
                thread.join(3)
            assert got["shown"] and got["page"]["ran"] == "executed 29 paths"
            assert got["page"]["cookie"] == "" and got["page"]["stored"] is None and not got["page"]["bridge"] and got["page"]["file"] == "refused"
            assert got["redirects"] == [False, False, False] and got["certificate"] == -1202
            # The certificate check at the end is the one connection expected, and proves the listener was up.
            assert seen == [b"connected"], "The live view reached the listener"
        try:
            udp.recv(100)
        except TimeoutError:
            continue
        raise AssertionError("The live view sent a datagram")


def stuck(folder, device, bundle):
    """A page that never answers, before its chart is drawn and once it fills the screen."""
    loop = CHART.replace("<canvas", "<script>for(;;);</script><canvas")
    drawn = CHART.replace('<script src="https://example.invalid/chart.js"></script>', f"<script>{DRAW.decode()}</script>")
    at = json.dumps([0, " ".join(CHART.split("<p>")[1].split("</p>")[0].split())[:120], "The tally appears here after a full month of careful observation."])
    for mode, html, key, limit in (("start", loop, "gave", 21.5), ("full", drawn, "left", 0.7)):
        out = folder / f"stuck-{mode}.json"
        (folder / "live.html").write_text(html)
        run("xcrun", "simctl", "launch", "--terminate-running-process", device, bundle, env={
            **os.environ, "SIMCTL_CHILD_INKLING_DATA_DIR": str(folder), "SIMCTL_CHILD_INKLING_FAKE_AI": "1",
            "SIMCTL_CHILD_INKLING_MEMORY_KEYS": "1", "SIMCTL_CHILD_DYLD_INSERT_LIBRARIES": str(folder / "live.dylib"),
            "SIMCTL_CHILD_LIVE_HTML": str(folder / "live.html"), "SIMCTL_CHILD_LIVE_OUT": str(out),
            "SIMCTL_CHILD_LIVE_AT": at, "SIMCTL_CHILD_LIVE_MODE": mode})
        deadline = time.monotonic() + 45
        while not out.exists() and time.monotonic() < deadline:
            time.sleep(0.1)
        try:
            got = json.loads(out.read_text())
        finally:
            run("xcrun", "simctl", "terminate", device, bundle)
        assert 0 <= got[key] <= limit, f"Trapped by a page that stopped answering: {got}"
        assert mode == "start" or got["full"]


def recover(folder, device, bundle):
    """The app killed twice, the web process killed twice, and a page whose script can't be reached."""
    def sim(op, *args, **kwargs):
        fresh = ["--terminate-running-process"] if op == "launch" else []
        return run("xcrun", "simctl", op, *fresh, device, *args, **kwargs)

    def until(test, seconds=20):
        end = time.monotonic() + seconds
        while not test():
            assert time.monotonic() < end, "Timed out"
            time.sleep(0.02)

    def web():
        rows = [r.split(None, 2) for r in subprocess.check_output(["ps", "-Ao", "pid=,ppid=,command="], text=True).splitlines()]
        ours = {r[0] for r in rows if "launchd_sim" in r[2] and device in r[2]}
        return [int(r[0]) for r in rows if r[1] in ours and "WebKit.WebContent" in r[2]]

    url = "https://example.invalid/chart"
    key = hashlib.sha256(url.encode()).hexdigest()
    (folder / "chart.html").write_text(CHART)

    def fresh(name, fixtures):
        home = folder / name
        library = home / "library"
        library.mkdir(parents=True)
        request = dict(op="article", dir=str(library), html_path=str(folder / "chart.html"), url=url)
        run(folder / "import", input=json.dumps(request) + "\n", text=True, capture_output=True)
        plates = library / "plates" / key
        plates.mkdir(parents=True)
        (plates / "pending").write_text(url)
        (home / "plate-fixtures").mkdir()
        load(home, fixtures)
        return home, plates

    def load(home, fixtures):
        (home / "plate-fixtures" / f"{key}.plist").write_bytes(plistlib.dumps(fixtures))

    def launch(home):
        out = sim("launch", bundle, capture_output=True, text=True, env={
            **os.environ, "SIMCTL_CHILD_INKLING_DATA_DIR": str(home), "SIMCTL_CHILD_INKLING_FAKE_AI": "1",
            "SIMCTL_CHILD_INKLING_MEMORY_KEYS": "1"}).stdout
        return int(out.split(":")[1])

    def drawings(plates):
        return [p for p in plates.glob("*.jpg") if not json.loads(p.with_suffix(".json").read_text())["blank"]]

    def tries(plates):
        try:
            return json.loads((plates / "attempts").read_text())
        except FileNotFoundError:
            return {}

    def due(plates):
        (plates / "attempts").write_text(json.dumps({**tries(plates), "after": 0}))

    drawn = {"https://example.invalid/chart.js": DRAW}
    home, plates = fresh("crash", drawn)
    for n in (1, 2):
        pid = launch(home)
        until(lambda: tries(plates).get("started") == n)
        os.kill(pid, 9)
        time.sleep(0.5)
        assert (plates / "pending").exists() and not drawings(plates)
    pid = launch(home)
    until(lambda: not (plates / "pending").exists())
    time.sleep(2)
    os.kill(pid, 0)
    assert not drawings(plates) and not web(), "A third launch started the capture again"
    sim("terminate", bundle)

    home, plates = fresh("web", drawn)
    for n in (1, 2):
        pid = launch(home)
        until(web)
        began = time.monotonic()
        for p in web():
            os.kill(p, 9)
        if n == 1:
            until(lambda: tries(plates).get("after"))
            assert (plates / "pending").exists()
            due(plates)
        else:
            until(lambda: not (plates / "pending").exists())
        assert time.monotonic() - began < 5, "Waited out the pass"
        os.kill(pid, 0)
        sim("terminate", bundle)

    home, plates = fresh("leave", drawn)
    for _ in range(3):
        launch(home)
        until(lambda: tries(plates).get("started") == 1)
        sim("launch", "com.apple.Preferences", capture_output=True)
        until(lambda: tries(plates).get("started") == 0 or not (plates / "pending").exists())
        sim("terminate", bundle)
        if not (plates / "pending").exists():
            raise AssertionError("Finished before it could be left; nothing was tested")
    launch(home)
    until(lambda: not (plates / "pending").exists())
    assert drawings(plates)
    sim("terminate", bundle)

    digest = base64.b64encode(hashlib.sha384(DRAW).digest()).decode()
    (folder / "chart.html").write_text(CHART.replace(
        'src="https://example.invalid/chart.js"', f'src="{LIBRARY}" integrity="sha384-{digest}" crossorigin="anonymous"'))
    home, plates = fresh("library", {LIBRARY: DRAW})
    launch(home)
    until(lambda: not (plates / "pending").exists())
    assert drawings(plates), "A chart library did not load"
    sim("terminate", bundle)

    (folder / "chart.html").write_text(CHART)
    fetches = ",".join(f"fetch('{b.rsplit('/', 1)[1]}')" for b in BULK)
    for count, size, saved in ((5, 4_000_000, True), (7, 4_000_000, False), (1, 6_000_000, True), (1, 7_000_000, False)):
        home, plates = fresh(f"bulk{count}-{size}", {
            "https://example.invalid/chart.js": f"Promise.allSettled([{fetches}]);".encode() + DRAW,
            **{b: bytes(size) for b in BULK[:count]}})
        launch(home)
        until(lambda: not (plates / "pending").exists())
        assert bool(drawings(plates)) == saved, "A page past its allowance was drawn"
        # The chart keeps its place either way.
        assert (plates / "1.json").exists()
        sim("terminate", bundle)

    (folder / "chart.html").write_text(CHART.replace("<canvas width=600 height=400></canvas>", '<div id="chart"></div>')
                                       .replace("https://example.invalid/chart.js", "https://d3js.org/d3.v7.min.js"))
    home, plates = fresh("drawing", {"https://d3js.org/d3.v7.min.js": SVG})
    launch(home)
    until(lambda: not (plates / "pending").exists())
    assert drawings(plates), "A chart drawn as SVG was missed"
    sim("terminate", bundle)
    (folder / "chart.html").write_text(CHART)

    home, plates = fresh("away", {"away": True})
    launch(home)
    until(lambda: tries(plates).get("waits") == 1)
    assert (plates / "pending").exists() and not drawings(plates)
    sim("terminate", bundle)
    load(home, drawn)
    launch(home)
    time.sleep(4)
    assert (plates / "pending").exists() and tries(plates)["waits"] == 1, "Tried again too soon"
    sim("terminate", bundle)
    due(plates)
    launch(home)
    until(lambda: not (plates / "pending").exists())
    assert drawings(plates)
    sim("terminate", bundle)


def capture(folder, device, bundle):
    def sim(op, *args, **kwargs):
        fresh = ["--terminate-running-process"] if op == "launch" else []
        return run("xcrun", "simctl", op, *fresh, device, *args, **kwargs)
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
            assert json.loads((plates / "1.json").read_text())["caption"] == "executed 29 paths"
            assert (plates / "1.jpg").stat().st_size and (plates / "original.pdf").stat().st_size
            for action in (tcp.accept, lambda: udp.recv(100)):
                try:
                    action()
                except TimeoutError:
                    continue
                raise AssertionError("Web content reached the listener")
        finally:
            sim("terminate", bundle)
        live(folder, device, bundle, udp, key)
        stuck(folder, device, bundle)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp).resolve()
        os.environ.update(INKLING_DATA_DIR=str(folder), INKLING_FAKE_AI="1")
        run("clang", "-fblocks", "-Wall", "-Werror", "compare/app/plate_dns.c", "-o", folder / "dns")
        run(folder / "dns")
        transport(folder)
        run("blood", "build", "compare_importing.main", "-o", folder / "import")
        capture(folder, *sys.argv[1:])
        recover(folder, *sys.argv[1:])
        print("Passed: mixed, private and NAT64 DNS, wrong TLS certificate, WebKit TCP and UDP isolation, "
              "a hostile page in the live view, a page that stops answering, "
              "killed app, killed web process, leaving the app, a chart library, a page past its allowance, "
              "and a later try after no connection")
