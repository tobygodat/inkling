import contextlib
import json
import os
import select
import shutil
import sqlite3
import subprocess
import tempfile
import time
from pathlib import Path

from notes import binary, env, out, root


def run(work):
    data = work / "Data"
    docs = data / "documents"
    docs.mkdir(parents=True)
    draft = docs / "draft.md"
    draft.write_text("Private draft")
    vault = work / "Field notes"
    essays = vault / "Essays"
    (essays / "Ideas").mkdir(parents=True)
    (vault / "Journal").mkdir()
    path = "Essays/The crossing.md"
    moving = "Essays/Ideas/Ferry.md"
    private = "Journal/Tuesday.md"
    original = "# The crossing\n\nAt the end of the lane, the water is still. A night heron waits on the opposite bank."
    (vault / path).write_text(original)
    (vault / moving).write_text("Ferry times")
    (vault / private).write_text("Private heron")
    (essays / "Link.md").symlink_to(draft)
    (essays / "Alias").symlink_to(docs)
    settings = dict(env, INKLING_AGENT_PROOF="1", INKLING_DATA_DIR=str(data))
    with contextlib.ExitStack() as stack:
        def start(command, **args):
            process = stack.enter_context(subprocess.Popen(command, **args))
            stack.callback(lambda: process.kill() if process.poll() is None else None)
            return process

        app = start([binary], env=settings)

        def await_step(name):
            deadline = time.monotonic() + 35
            while not (data / f"{name}.ready").exists():
                assert app.poll() is None, (name, app.returncode)
                assert time.monotonic() < deadline, name
                time.sleep(.01)
            print(name, flush=True)

        def proceed(name, following):
            (data / f"{name}.done").touch()
            if following:
                await_step(following)

        await_step("private")
        cfg = json.loads((data / "config.json").read_text())["mcpServers"]["inkling-notes"]
        assert Path(cfg["command"]) == binary and cfg["env"] == {"INKLING_DATA_DIR": str(data)}
        command = [cfg["command"], *cfg["args"]]
        for wrong in ("", str(work / "Other")):
            isolated = settings | {"INKLING_DATA_DIR": wrong}
            assert subprocess.run(command, env=isolated, input=b"", timeout=5).returncode == 2
        mcp = start(command, env=settings | cfg["env"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)

        def rpc(method, **params):
            mcp.stdin.write(json.dumps(dict(jsonrpc="2.0", id=1, method=method, params=params)) + "\n")
            mcp.stdin.flush()
            assert select.select([mcp.stdout], [], [], 18)[0], method
            return json.loads(mcp.stdout.readline())

        def call(name, error=False, **args):
            reply = rpc("tools/call", name=name, arguments=args)["result"]
            assert reply.get("isError", False) == error, (name, reply)
            return reply["content"][0]["text"]

        def read(name):
            return json.loads(call("read_note", path=name))

        def write(name, note, **kwargs):
            return call(name, policy=note["policy"], version=note["version"], **kwargs)

        assert rpc("initialize", protocolVersion="2025-06-18")["result"]["protocolVersion"] == "2025-06-18"
        assert {t["name"] for t in rpc("tools/list")["result"]["tools"]} == {
            "list_notes", "read_note", "search_notes", "create_note", "edit_note", "move_note"}
        for name in ["delete_note", "list_documents", "read_draft", "search_library"]:
            assert "error" in rpc("tools/call", name=name, arguments={})
        assert not json.loads(call("list_notes"))["items"]
        assert not json.loads(call("search_notes", query="heron"))["items"]
        call("read_note", error=True, path=path)
        proceed("private", "only")
        note = read(path)
        assert note["body"] == original
        legacy_calls = [{"jsonrpc": "2.0", "id": i, "method": "tools/call",
                         "params": {"name": name, "arguments": args}}
                        for i, (name, args) in enumerate([
                            ("list_documents", {}), ("read_draft", {}), ("search_library", {"query": "heron"}),
                            ("read_document", {"document_id": path}), ("read_note", {"path": path})])]
        old = subprocess.run([work / "inkling-mcp", "--stdio"], input="".join(json.dumps(c) + "\n" for c in legacy_calls),
                             env=settings, timeout=10, text=True, capture_output=True, check=True)
        replies = [json.loads(line) for line in old.stdout.splitlines()]
        assert len(replies) == 5 and "Private draft" in old.stdout and "night heron" not in old.stdout
        assert "The crossing" not in str(replies[:3]) and replies[3]["result"]["isError"] and "error" in replies[4]
        listing = json.loads(call("list_notes"))
        assert {i["path"] for i in listing["items"]} == {"Essays", "Essays/Ideas", path, moving}
        assert [i["path"] for i in json.loads(call("search_notes", query="heron"))["items"]] == [path]
        assert "Only me" in call("create_note", error=True, path="Essays/a.md", policy=note["policy"], body="x")
        assert "Only me" in write("edit_note", note, error=True, path=path, body="x")
        assert "Only me" in write("move_note", note, error=True, path=path, destination="Essays/a.md")
        proceed("only", "ask")
        write("edit_note", note, error=True, path=path, body="Stale policy")
        note = read(path)
        assert "Suggested" in write("edit_note", note, path=path, body=original + "\n\nThe first ferry leaves at dawn.")
        assert "Suggested" in call("create_note", path="Essays/New.md", policy=note["policy"], body="New")
        assert "Suggested" in write("move_note", read(moving), path=moving, destination="Essays/Times.md")
        assert "Suggested" in call("create_note", path="Essays/Rejected.md", policy=note["policy"], body="No")
        assert not (essays / "New.md").exists() and (vault / moving).exists() and (vault / path).read_text() == original
        proceed("ask", "stale")
        assert (essays / "New.md").read_text() == "New" and (essays / "Times.md").read_text() == "Ferry times"
        assert not (essays / "Rejected.md").exists() and not (vault / moving).exists()
        assert "Suggested" in write("edit_note", read(path), path=path, body="Not approved")
        proceed("stale", "busy")
        before = read(path)
        assert before["body"] == original
        assert "writer" in write("edit_note", before, error=True, path=path, body="Not while composing")
        proceed("busy", "direct")
        write("edit_note", before, error=True, path=path, body="Outdated")
        note = read(path)
        assert note["body"] == original + "朝"
        for bad in [private, "journal/Tuesday.md", "Essays/../Journal/Tuesday.md", "Essays//Times.md",
                    str(draft), "Essays/Link.md", "Essays/Alias/draft.md", "Essays/.hidden.md", "Essays/Nul\0.md"]:
            call("read_note", error=True, path=bad)
            call("create_note", error=True, path=bad, policy=note["policy"], body="No")
            write("move_note", note, error=True, path=path, destination=bad)
        assert call("create_note", path=moving, policy=note["policy"], body="6:00") == "Saved."
        assert write("move_note", read(moving), path=moving, destination="Essays/Dawn.md") == "Saved."
        assert write("edit_note", note, path=path, body="By an agent") == "Saved."
        assert read(path)["body"] == "By an agent"
        # A first page inside a note: the note goes into a folder of its name, and only its words stay put.
        assert call("create_note", path="Essays/Dawn/Tide.md", policy=note["policy"], body="High at six") == "Saved."
        assert not (essays / "Dawn.md").exists() and read("Essays/Dawn/Dawn.md")["body"] == "6:00"
        held = {i["path"]: i.get("note") for i in json.loads(call("list_notes"))["items"]}
        assert held["Essays/Dawn"] == "Essays/Dawn/Dawn.md" and held["Essays"] is None and "Essays/Dawn/Tide.md" in held
        assert "pages" in write("move_note", read("Essays/Dawn/Dawn.md"), error=True, path="Essays/Dawn/Dawn.md", destination="Essays/Dusk.md")
        assert write("edit_note", read("Essays/Dawn/Tide.md"), path="Essays/Dawn/Tide.md", body="High at seven") == "Saved."
        call("create_note", error=True, path="Journal/Tuesday/Page.md", policy=note["policy"], body="No")
        assert not (vault / "Journal" / "Tuesday").exists()
        proceed("direct", None)
        assert app.wait(timeout=30) == 0, app.returncode
        call("list_notes", error=True)
        mcp.stdin.close()
        assert mcp.wait(timeout=5) == 0
    assert (vault / path).read_text() == original + "朝" and (vault / private).read_text() == "Private heron"
    assert [*docs.iterdir()] == [draft] and draft.read_text() == "Private draft"
    assert {p.relative_to(vault).as_posix() for p in vault.rglob("*")} == {
        "Essays", "Essays/Ideas", path, "Essays/Times.md", "Essays/Dawn", "Essays/Dawn/Dawn.md", "Essays/Dawn/Tide.md", "Essays/New.md",
        "Essays/Link.md", "Essays/Alias", "Journal", private}
    with sqlite3.connect(next((data / "Folders").glob("*.sqlite"))) as db:
        actors = [r[0] for r in db.execute("SELECT actor FROM history WHERE actor<>''")]
        assert len(actors) == 8 and all("Agent" in a for a in actors), actors
    for image in data.glob("*.png"):
        shutil.copyfile(image, out / image.name)
    if settings.get("INKLING_NOTE_FILM"):
        subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-framerate", "12", "-i", str(data / "frame%d.jpg"),
                        "-vf", "scale=1280:-2", "-c:v", "libx264", "-pix_fmt", "yuv420p", "-threads", "3",
                        "-movflags", "+faststart", str(out / "agents.mp4")], check=True)
    print("Mac app + MCP: private, read-only, suggest, accept, reject, restore, revoke, IME, direct writes, history and isolation passed")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="inkling-notes.", dir="/private/tmp") as tmp:
        work = Path(tmp)
        subprocess.run([Path.home() / ".blood/bin/blood", "build", "mcp", "-o", work / "inkling-mcp"], cwd=root, check=True)
        subprocess.run([root / "build.sh", "mac"], cwd=root, env=dict(env, INKLING_DATA_DIR=str(work / "Data")), check=True)
        run(work)
