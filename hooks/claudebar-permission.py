#!/usr/bin/env python3
"""Claude Code PermissionRequest hook: puts the request on the Touch Bar (Deny / Hold to Allow).

It runs alongside Claude's own permission dialog, so you can answer either place:
- answered on the Touch Bar -> prints allow / deny for Claude Code
- answered in Claude, timed out (50 s), or Touchbar Claude isn't running -> prints nothing,
  and Claude's own dialog decides as usual.

Allow is only offered for requests you can read in full on the bar: a Bash command, URL or search
of at most 80 characters on one line, without chaining (; & | backticks $( )). Anything else gets
Deny or "Open in Claude".
"""
import json, os, re, subprocess, sys, time

home = os.path.expanduser("~/.claude/claudebar")

try:
    data = json.load(sys.stdin)
except Exception:
    sys.exit(0)
if subprocess.run(["/usr/bin/pgrep", "-xq", "TouchbarClaude"]).returncode != 0:
    sys.exit(0)

sid = re.sub(r"[^A-Za-z0-9_-]", "", str(data.get("session_id") or "default")) or "default"
tool = str(data.get("tool_name") or "")
ti = data.get("tool_input") or {}
raw = ""
for key in ("command", "url", "query", "file_path", "notebook_path", "pattern", "description", "prompt"):
    if isinstance(ti, dict) and ti.get(key):
        raw = str(ti[key])
        break
summary = " ".join(raw.split())[:200]
allowable = (tool in ("Bash", "WebFetch", "WebSearch") and 0 < len(raw) <= 80
             and not re.search(r"[\n\r;&|`]|\$\(", raw))

ask_dir = os.path.join(home, "ask")
os.makedirs(ask_dir, exist_ok=True)
rid = "%d.%d" % (os.getpid(), int(time.time() * 1000))
asked = time.time()
ask = os.path.join(ask_dir, sid + ".json")
answer = os.path.join(ask_dir, sid + ".answer.json")
state = os.path.join(home, "sessions", sid)


def remove(path):
    try:
        os.remove(path)
    except FileNotFoundError:
        pass


def moved_on():
    """Claude carried on (you answered in its own dialog): the session's status changed after we asked."""
    try:
        parts = open(state).read().split()
        return len(parts) >= 4 and parts[0] != "waiting" and float(parts[3]) > asked + 0.5
    except (OSError, ValueError):
        return False


remove(answer)
with open(ask + ".tmp", "w") as f:
    json.dump({"id": rid, "t": asked, "tool": tool, "summary": summary, "allowable": allowable}, f)
os.replace(ask + ".tmp", ask)

decision = None
try:
    for _ in range(250):   # 50 s
        if os.path.exists(answer):
            try:
                a = json.load(open(answer))
            except Exception:
                a = {}
            if a.get("id") == rid:
                if a.get("decision") == "allow" and allowable:
                    decision = {"behavior": "allow"}
                elif a.get("decision") == "deny":
                    decision = {"behavior": "deny", "message": "Denied from the Touch Bar."}
                break
        if moved_on():
            break
        time.sleep(0.2)
finally:
    try:
        if json.load(open(ask)).get("id") == rid:   # a newer request may have taken the slot
            remove(ask)
    except Exception:
        pass
    remove(answer)

if decision:
    print(json.dumps({"hookSpecificOutput": {"hookEventName": "PermissionRequest", "decision": decision}}))
sys.exit(0)
