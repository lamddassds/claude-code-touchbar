#!/bin/sh
# Builds Touchbar Claude, puts it in ~/Applications, installs the Claude Code hooks and starts it.
#   ./install.sh            build + install + hooks + launch   (run it again any time to update)
#   ./install.sh --login    also start it at login and restart it if it ever crashes (remembered for updates)
#   ./install.sh --uninstall
set -e
cd "$(dirname "$0")"
HOOK_DIR="$HOME/.claude/claudebar"
SETTINGS="$HOME/.claude/settings.json"
AGENT="$HOME/Library/LaunchAgents/com.touchbarclaude.app.plist"
# Optional: TOUCHBAR_CLAUDE_APP_NAME, TOUCHBAR_CLAUDE_APP_DIR (default ~/Applications), TOUCHBAR_CLAUDE_ICON (.icns)
NAME="${TOUCHBAR_CLAUDE_APP_NAME:-Touchbar Claude}"
export TOUCHBAR_CLAUDE_APP_NAME="$NAME"
APP_DIR="${TOUCHBAR_CLAUDE_APP_DIR:-$HOME/Applications}"
APP="$APP_DIR/$NAME.app"
LABEL="com.touchbarclaude.app"

if [ "$1" = "--uninstall" ]; then
  [ -f "$SETTINGS" ] && python3 - "$SETTINGS" <<'PY'
import json, sys
p = sys.argv[1]
s = json.load(open(p))
hooks = s.get("hooks", {})
for ev in list(hooks):
    hooks[ev] = [g for g in hooks[ev] if not any(("claudebar-hook" in h.get("command", "") or "claudebar-permission" in h.get("command", "")) for h in g.get("hooks", []))]
    if not hooks[ev]: del hooks[ev]
if not hooks: s.pop("hooks", None)
if "claudebar" in s.get("statusLine", {}).get("command", ""): s.pop("statusLine")
json.dump(s, open(p, "w"), indent=2)
PY
  launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
  rm -f "$AGENT"
  pkill -x TouchbarClaude 2>/dev/null || true
  rm -rf "$HOOK_DIR" "$APP"
  echo "Touchbar Claude removed."
  exit 0
fi

command -v swiftc >/dev/null 2>&1 || { echo "Swift not found. Install the Command Line Tools first: xcode-select --install" >&2; exit 1; }

./build.sh
mkdir -p "$APP_DIR"
# Stop the running copy. If it's a login item, unload it first, or launchd would restart the old one.
LOGIN=0
[ "$1" = "--login" ] && LOGIN=1
if launchctl print "gui/$(id -u)/$LABEL" >/dev/null 2>&1; then
  LOGIN=1
  launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
fi
pkill -x TouchbarClaude 2>/dev/null || true
sleep 0.5
rm -rf "$APP"
ditto "build/$NAME.app" "$APP"

mkdir -p "$HOOK_DIR"
cp hooks/claudebar-hook.sh "$HOOK_DIR/claudebar-hook.sh"
chmod +x "$HOOK_DIR/claudebar-hook.sh"
cp hooks/claudebar-statusline.sh "$HOOK_DIR/claudebar-statusline.sh"
chmod +x "$HOOK_DIR/claudebar-statusline.sh"
cp hooks/claudebar-permission.py "$HOOK_DIR/claudebar-permission.py"

mkdir -p "$(dirname "$SETTINGS")"
[ -f "$SETTINGS" ] && cp "$SETTINGS" "$SETTINGS.claudebar-backup"
python3 - "$SETTINGS" <<'PY'
import json, os, sys
p = sys.argv[1]
s = json.load(open(p)) if os.path.exists(p) else {}
cmd = lambda st: '"$HOME/.claude/claudebar/claudebar-hook.sh" ' + st
wanted = [
    ("SessionStart", None, "idle"),
    ("UserPromptSubmit", None, "working"),
    ("PreToolUse", "*", "working"),
    ("PostToolUse", "*", "working"),
    ("Notification", "permission_prompt", "waiting"),
    ("Stop", None, "done"),
    ("SessionEnd", None, "end"),
]
hooks = s.setdefault("hooks", {})
ours = lambda g: any(("claudebar-hook" in h.get("command", "") or "claudebar-permission" in h.get("command", "")) for h in g.get("hooks", []))
for ev, matcher, st in wanted:
    groups = [g for g in hooks.get(ev, []) if not ours(g)]
    g = {"hooks": [{"type": "command", "command": cmd(st), "timeout": 5}]}
    if matcher: g = {"matcher": matcher, **g}
    groups.append(g)
    hooks[ev] = groups
# Permission requests on the Touch Bar (Deny / Hold to Allow). It waits beside Claude's own dialog.
hooks["PermissionRequest"] = [g for g in hooks.get("PermissionRequest", []) if not ours(g)] + [
    {"hooks": [{"type": "command", "command": '/usr/bin/python3 "$HOME/.claude/claudebar/claudebar-permission.py"', "timeout": 60}]}]
# Status line: only claim it if you don't already have one (it prints nothing).
if "statusLine" not in s:
    s["statusLine"] = {"type": "command", "command": '"$HOME/.claude/claudebar/claudebar-statusline.sh"'}
elif "claudebar" not in s["statusLine"].get("command", ""):
    print("You already have a statusLine, so plan usage % won't be shown on the Touch Bar (see README).")
json.dump(s, open(p, "w"), indent=2)
print("Hooks installed in", p)
PY

if [ "$LOGIN" = 1 ]; then
  # Starts at login, and comes back by itself if it ever crashes. Quitting it from the menu keeps it quit.
  mkdir -p "$HOME/Library/LaunchAgents"
  cat > "$AGENT" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array><string>$APP/Contents/MacOS/TouchbarClaude</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
  <key>ThrottleInterval</key><integer>5</integer>
  <key>ProcessType</key><string>Interactive</string>
</dict></plist>
PLIST
  launchctl bootstrap "gui/$(id -u)" "$AGENT"
  echo "Touchbar Claude starts at login and restarts itself if it crashes."
else
  open "$APP"
fi
echo "Touchbar Claude is running. Look at your Touch Bar."
