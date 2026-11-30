<h1 align="center">Claude Code Touch Bar</h1>

<p align="center">
  <b>Clawd lives on your MacBook Pro Touch Bar.</b><br>
  See what Claude Code is doing, answer its permission prompts with one finger,<br>
  and control music, brightness and volume, all in the same quiet pixel style.
</p>

<p align="center">
  <img src="docs/demo.gif" alt="Claude Code on the MacBook Pro Touch Bar: Clawd goes from Ready to working, asks for permission, you hold Allow, and he celebrates Done" width="100%">
</p>

<p align="center">
  <img alt="macOS Touch Bar" src="https://img.shields.io/badge/MacBook%20Pro-Touch%20Bar-black?logo=apple">
  <img alt="Native Swift" src="https://img.shields.io/badge/Swift-native-F05138?logo=swift&logoColor=white">
  <img alt="No network" src="https://img.shields.io/badge/network-none-2ea44f">
  <img alt="Claude desktop app and terminal" src="https://img.shields.io/badge/Claude%20Code-app%20%2B%20terminal-D97757">
  <img alt="MIT License" src="https://img.shields.io/badge/license-MIT-blue">
</p>

```bash
git clone https://github.com/lamddassds/claude-code-touchbar.git && cd claude-code-touchbar && ./install.sh --login
```

<br>

## Why

- 👀 **Glance, don't switch.** Thinking, editing, running a command, done: it's on the bar while you read something else.
- ✋ **Answer Claude with one finger.** *Needs you · Bash · npm test* → tap **Deny** or hold **Allow**.
- 🎵 **The bar you actually use.** Song, ⏮ ⏯ ⏭, brightness and volume, drawn in Clawd's pixel style.
- 🪶 **Tiny.** Native Swift, under 10 MB of memory, no Electron, nothing sent anywhere.

<br>

## Every state

<table>
  <tr><td><b>Ready</b><br><sub>waiting for your prompt</sub></td><td><img src="docs/ready.png" alt="Ready: waiting for your prompt"></td></tr>
  <tr><td><b>Working</b><br><sub>a new Claude word every few seconds, what it's doing, for how long</sub></td><td><img src="docs/working.png" alt="Hustling... Editing files 2m 14s"></td></tr>
  <tr><td><b>Needs you</b><br><sub>what Claude wants to run</sub></td><td><img src="docs/needs-you.png" alt="Needs you: Bash npm test, with Deny and Allow"></td></tr>
  <tr><td><b>Hold to allow</b><br><sub>the 8 segments fill, then it allows</sub></td><td><img src="docs/hold-to-allow.png" alt="Holding Allow: five of eight segments green"></td></tr>
  <tr><td><b>Too long to judge</b><br><sub>no Allow on the bar, read it in Claude</sub></td><td><img src="docs/open-in-claude.png" alt="A long chained git command: Deny or Open in Claude"></td></tr>
  <tr><td><b>Done!</b><br><sub>confetti, then a flag</sub></td><td><img src="docs/done.png" alt="Done! Finished in 3m 12s, with confetti"></td></tr>
  <tr><td><b>Details</b><br><sub>tap the words</sub></td><td><img src="docs/details.png" alt="Model Opus 5.5 high, context 84k of 200k, 5-hour and weekly usage, project"></td></tr>
  <tr><td><b>Paused</b><br><sub>Spotify or Music</sub></td><td><img src="docs/paused.png" alt="Music paused: grey note and play button"></td></tr>
  <tr><td><b>No player open</b><br><sub>just the calm bar</sub></td><td><img src="docs/no-music.png" alt="No music: only brightness and volume on the right"></td></tr>
  <tr><td><b>Screen off</b><br><sub>the moon means brightness 0</sub></td><td><img src="docs/screen-off.png" alt="Brightness at zero: a moon instead of the sun"></td></tr>
  <tr><td><b>Muted</b></td><td><img src="docs/muted.png" alt="Muted speaker"></td></tr>
</table>

<br>

## Touch

| Touch | What happens |
|---|---|
| **Tap Clawd** | Jump to the Claude window (desktop app, Terminal, iTerm, VS Code…) |
| **Tap the words** | Model and effort, context, plan usage, project and branch, for 15 s (holding anywhere works too) |
| **✗ Deny** | Tap: Claude gets a no |
| **✓ Allow** | Hold until all 8 segments are green (0.6 s). A quick brush never approves anything |
| **Slide on ☀ or 🔊** | Set brightness or volume, like a trackpad: no jump where your finger lands |
| **Tap ☀** | Screen off (the sun becomes a moon). Tap the moon to get your brightness back |
| **Tap 🔊** | Mute / unmute |
| **Swipe the song** | ← next song, → previous song. Tap it to open the player |
| **Tap ✕** | Fold the bar away. Clawd waits in the Control Strip, tap him to bring it back |

<br>

## Answer Claude from the Touch Bar

When Claude Code asks for permission, the request shows up on the bar at the same time as Claude's own dialog.
Answer in either place; if you answer in Claude, the bar clears by itself.

- **Allow** is only offered for requests you can read in full on the bar: a Bash command, URL or search of at most
  80 characters on one line, without `;` `&&` `|` backticks or `$( )`. Anything longer, chained or a file edit gets
  **Deny** and **Open in Claude** instead.
- It never says "always": every request is a single yes or no.

**macOS dialogs too.** When any app or macOS asks something (Allow / Don't Allow, passwords, Accessibility,
"Open anyway"…), the bar steps aside so the Touch Bar shows that dialog's own buttons, then Clawd comes back.
macOS doesn't let other apps press the buttons of its security prompts, so those stay Apple's.

<br>

## Install

You need a **MacBook Pro with a Touch Bar** (13", 15" or 16"; the layout adapts to the bar's width) and the
Command Line Tools (`xcode-select --install`). No full Xcode, no Homebrew.

```bash
git clone https://github.com/lamddassds/claude-code-touchbar.git
cd claude-code-touchbar
./install.sh --login
```

That builds the app, puts it in `~/Applications`, adds the Claude Code hooks to `~/.claude/settings.json`
(a backup is saved next to it), starts it at every login and restarts it if it ever crashes.
Use `./install.sh` without `--login` if you'd rather start it yourself.

The first time you press ⏯ ⏮ ⏭, macOS may ask whether Touchbar Claude may control Spotify or Music. Click **OK**.

- **Update:** `git pull && ./install.sh`
- **Uninstall:** `./install.sh --uninstall` removes the app, the hooks and the login item.
- **Original look:** menu bar icon → *Music, brightness & volume* off gives you the status-only bar next to
  Apple's Control Strip.

### Already have a status line?

The installer leaves your status line in place, so the context limit and plan usage won't show in the details.
To get both, add this near the top of your status line script:

```bash
input=$(cat)
[ -x "$HOME/.claude/claudebar/claudebar-statusline.sh" ] && printf '%s' "$input" | "$HOME/.claude/claudebar/claudebar-statusline.sh"
```

If your script already reads `input=$(cat)`, add only the second line.

<br>

## Privacy and performance

- **No network.** Status and permission requests go through small files in `~/.claude/claudebar`, written by
  Claude Code hooks. Music info comes from the notifications Spotify and Music already broadcast on your Mac.
- **Light.** Measured on a 2018 13" MacBook Pro (Intel i5, 8 GB, macOS 15.7): about 11 % of one CPU core while
  Clawd animates, under 10 MB of memory.
- It uses private Touch Bar, brightness and media APIs (the same ones Pock and MTMR use), so a future macOS
  update could break parts of it.

<details>
<summary><b>For contributors</b></summary>

- Every picture above is drawn by the app itself: `"build/Touchbar Claude.app/Contents/MacOS/TouchbarClaude" --render docs`
  (and `--render-frames <folder>` for the GIF frames).
- Preview a state on the real bar: menu bar icon → *Preview animation*, or post the distributed notification
  `com.touchbarclaude.preview` with `idle`, `working`, `waiting`, `done`, `details`, `hide` or `show`.

</details>

<br>

## Credits

This is a fork of **[Touchbar Claude](https://github.com/nokzon/touchbar-claude) by [Janelle Tan](https://github.com/nokzon)**,
who made Clawd, his animations, the hooks and the status logic. Go give it a star!

Music, brightness and volume, permission answers on the bar, stepping aside for dialogs, the calm full-width layout,
the renderer and the installer for `~/Applications` were added by
**[LoudFlow](https://loudflow.ai/?utm_source=github&utm_medium=readme&utm_campaign=claude-code-touchbar)**.

<br>

## Made by LoudFlow

**[LoudFlow](https://loudflow.ai/?utm_source=github&utm_medium=readme&utm_campaign=claude-code-touchbar)** reads text aloud for you.
Select text anywhere on your Mac or Windows PC and hear it in a natural voice. Built for people who'd rather listen than read.
Only you see your texts.

<br>

## License

[MIT](LICENSE). Original © Janelle Tan, additions © LoudFlow. If you share or build on this, please keep the
copyright notice and link back to the original project.

*Not affiliated with Anthropic. Claude, Claude Code and Clawd are trademarks of Anthropic.*
