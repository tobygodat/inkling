import sqlite3
import subprocess
import tempfile
import time
from pathlib import Path

from notes import binary, env, root


def run(work, mode):
    data = work / "Data"
    data.mkdir()
    vault = work / "Field notes"
    vault.mkdir()
    paper = vault / "Paper.md"
    paper.write_bytes(b"original")

    def git(*args):
        subprocess.run(["git", "-c", "core.hooksPath=/dev/null", "-c", "core.fsmonitor=false", *args],
                       cwd=vault, env={"PATH": "/usr/bin:/bin", "HOME": str(work),
                                       "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1"},
                       timeout=20, check=True)

    checkout = mode.startswith("checkout")
    if checkout:
        git("init", "-q")
        paper.write_bytes(b"edited")
        for i in range(1000):
            (vault / f"P{i}.md").write_text(f"checkedout {i}\n")
        git("add", ".")
        for path in vault.glob("*.md"):
            path.write_text("scratchmarker")
        paper.write_bytes(b"original")

    settings = dict(env, INKLING_DATA_DIR=str(data), INKLING_NOTE_FAULT=mode)
    if mode == "disconnect":
        subprocess.run([binary], env=settings, timeout=30, check=True)
        assert paper.read_bytes() == b"original typed"
        print("passed", mode, flush=True)
        return
    with paper.open("r+b") as writer, subprocess.Popen([binary], env=settings) as app:
        try:
            end = time.monotonic() + 30
            while not (data / "ready").exists():
                assert app.poll() is None and time.monotonic() < end, (mode, app.returncode)
                time.sleep(.005)
            if checkout:
                git("checkout", "--", ".")
                assert app.wait(20) == 0, (mode, app.returncode)
                beside = vault / "Paper, edited in another app.md"
                if mode == "checkout":
                    assert paper.read_text() == "original朝"
                    assert beside.read_bytes() == b"edited"
                else:
                    # The letter was saved before git replaced the file, so git's text stands and the letter is a version.
                    assert paper.read_bytes() == b"edited" and not beside.exists()
                    with sqlite3.connect(next((data / "Folders").glob("*.sqlite"))) as db:
                        kept = [body for body, in db.execute(
                            "SELECT h.body FROM history h JOIN notes n ON n.id=h.id WHERE n.path='Paper.md'")]
                        assert "original朝" in kept and "original" in kept, kept
                for i in range(1000):
                    assert (vault / f"P{i}.md").read_text() == f"checkedout {i}\n"
            elif mode == "late":
                writer.write(b"outside")
                writer.truncate()
                writer.flush()
                (data / "done").touch()
                assert app.wait(20) == 0, (mode, app.returncode)
                assert paper.read_bytes() == b"typed"
            else:
                app.kill()
                app.wait(5)
                assert paper.read_bytes() == (b"original" if mode == "before" else b"typed")
                recovery = "agent-recover" if mode == "agent" else "recover"
                subprocess.run([binary], env=dict(settings, INKLING_NOTE_FAULT=recovery), timeout=20, check=True)
                assert sorted(f.read_bytes() for f in vault.iterdir()) == [b"typed"]
                if mode == "agent":
                    with sqlite3.connect(next((data / "Folders").glob("*.sqlite"))) as db:
                        assert db.execute("SELECT body,actor FROM history ORDER BY seq").fetchall() == [
                            ("original", ""), ("typed", " · Agent")]
                        assert not db.execute("SELECT * FROM agent_write").fetchall()
        finally:
            if app.poll() is None:
                app.kill()
    print("passed", mode, flush=True)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="inkling-notes.", dir="/private/tmp") as tmp:
        work = Path(tmp)
        subprocess.run([root / "build.sh", "mac"], cwd=root, env=dict(env, INKLING_DATA_DIR=str(work / "Data")), check=True)
        for case in ("disconnect", "before", "after", "agent", "late", "checkout", "checkout-saved"):
            (work / case).mkdir()
            run(work / case, case)
