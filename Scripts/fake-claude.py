#!/usr/bin/python3
"""Stands in for Claude in the self-test: speaks the same protocol, costs nothing, and misbehaves on request."""
import json, os, sys, threading, time, queue
a = sys.argv[1:]
other = os.path.exists(os.path.join(os.environ.get("COMPOSR_HOME", "/nowhere"), "other-account"))
if a[:2] == ["auth", "status"]: print(json.dumps({"loggedIn": True, "email": "other@example.com" if other else "someone@example.com"})); sys.exit(0)
home = os.environ.get("COMPOSR_HOME", "/nowhere"); vf = os.path.join(home, "claude-version")
if a[:1] == ["--version"]: print((open(vf).read() if os.path.exists(vf) else "2.1.331") + " (Claude Code)"); sys.exit(0)
if a[:1] == ["update"]:
    time.sleep(0.3)
    if not os.path.exists(os.path.join(home, "update-fails")): open(vf, "w").write("2.1.358")
    sys.exit(0)
resume = a[a.index("--resume") + 1] if "--resume" in a else None
if resume == "gone": print(json.dumps({"type": "result", "is_error": True, "result": "No conversation found with session ID: gone"}), flush=True); sys.exit(1)
sid = resume or "s-%d" % int(time.time() * 1000); q = queue.Queue(); stop = threading.Event()
def say(o): o["session_id"] = sid; print(json.dumps(o), flush=True)
def read():
    for l in sys.stdin:
        m = json.loads(l)
        if m["type"] == "control_request": stop.set()
        else: q.put(m)
    q.put(None)
threading.Thread(target=read, daemon=True).start(); n = 0
while (m := q.get()) is not None:
    n += 1; t = [c["text"] for c in m["message"]["content"]]; now, ask = t[0], t[-1]; stop.clear()
    if "crash" in ask: sys.stderr.write("it broke\n"); sys.exit(3)
    if "used up" in ask and not other: say({"type": "result", "is_error": True, "result": "You've hit your limit \u00b7 resets 8pm"}); continue
    say({"type": "stream_event", "event": {"type": "message_start"}})
    if "slow" in ask:
        say({"type": "stream_event", "event": {"type": "content_block_delta", "delta": {"text": "half an ans"}}}); stop.wait(6); time.sleep(0.3); say({"type": "result", "is_error": False, "result": "LATE ANSWER"}); continue
    w = "turn %d, %s, %s: %s" % (n, "resumed" if resume else "new", "sees " + ("the song" if "Song \"" in now else "nothing") + (" and what came before" if any("<earlier>" in x for x in t[1:-1]) else ""), ask)
    for i in range(0, len(w), 6): say({"type": "stream_event", "event": {"type": "content_block_delta", "delta": {"text": w[i:i + 6]}}}); time.sleep(0.02)
    say({"type": "result", "is_error": False, "result": w})
