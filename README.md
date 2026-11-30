# Claude Code Touch Bar

**Clawd lives on your MacBook Pro Touch Bar and shows what Claude Code is doing:** thinking, needs you, done.
Plus music, brightness and volume controls in the same calm pixel style.

<p align="center">
  <img src="docs/demo.gif" alt="Claude Code status on the MacBook Pro Touch Bar: Clawd goes from Ready to working, Needs you and Done, with Spotify, brightness and volume controls on the right" width="100%">
</p>

<p align="center">
  <img alt="macOS" src="https://img.shields.io/badge/macOS-Touch%20Bar-black?logo=apple">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-native-F05138?logo=swift&logoColor=white">
  <img alt="No network" src="https://img.shields.io/badge/network-none-2ea44f">
  <img alt="MIT License" src="https://img.shields.io/badge/license-MIT-blue">
</p>

Glance down instead of switching windows. When Claude Code is waiting for your permission, the bar says
**Needs you**. When it's finished, Clawd celebrates. It works with the **Claude desktop app** and with
**Claude Code in the terminal**, across several sessions at once.

<br>

## What's on the bar

| | |
|---|---|
| **Ready** | Waiting for your prompt |
| **Working** | A new Claude spinner word every few seconds (*Doodling…*, *Hustling…*), what it's doing (*Editing files · 2m 10s*) and how many sessions are busy |
| **Needs you** | Claude is asking for permission: what it wants (*Bash · npm test*) with **Deny** and **Hold to Allow** right on the bar |
| **Done!** | Confetti, a flag, and how long it took |
| **♫ Music** | Song · artist with ⏮ ⏯ ⏭ for Spotify or Apple Music. Only there while a player is open |
| **☀ Brightness** | 8 pixel segments, slide to set |
| **🔊 Volume** | 8 pixel segments, slide to set |

<p align="center"><img src="docs/permission-de.png" alt="Touch Bar showing Needs you: Bash · npm test, with Deny and Hold to Allow buttons (German system language)" width="100%"></p>
<p align="center"><img src="docs/done.png" alt="Touch Bar showing Done! All finished, with confetti" width="100%"></p>

<br>

## Gestures

| Touch | What happens |
|---|---|
| Tap Clawd | Jump to the Claude window (desktop app, Terminal, iTerm, VS Code…) |
| Tap the words (or hold anywhere) | Model and effort, context used, plan usage, project and branch, for 15 s |
| **Deny** | Tap: Claude gets a no |
| **Hold to Allow** | Keep your finger on it until it's green (0.6 s). A quick brush never approves anything |
| Slide on ☀ or 🔊 | Set brightness or volume, like a trackpad (no jump where your finger lands) |
| Tap ☀ | **Night mode**: very dim. Tap again to go back to your brightness |
| Tap 🔊 | Mute / unmute |
| Swipe the song name | ← next song, → previous song. Tap it to open the player |
| Tap ✕ | Fold the bar away. Clawd stays in the Control Strip, tap him to bring it back |

<br>

## Answer Claude from the Touch Bar

When Claude Code asks for permission, the request shows up on the bar at the same time as Claude's own
dialog. Answer in either place; if you answer in Claude, the bar clears by itself.

- **Allow** is only offered for requests you can read in full on the bar: a Bash command, URL or search of
  at most 80 characters on one line, without `;` `&&` `|` backticks or `$( )`. Anything longer, chained or a
  file edit gets **Deny** and **Open in Claude** instead.
- It never says "always": every request is a single yes or no.
- The buttons follow your system language (English or German).

And when **any app or macOS** shows a dialog (Allow / Don't Allow, passwords, Accessibility, "Open anyway"…),
the bar steps aside so the Touch Bar shows that dialog's own buttons, then comes back by itself.

<br>

## Install

You need a **MacBook Pro with a Touch Bar** (13", 15" or 16"; the layout adapts to the bar's width) and the
Command Line Tools (`xcode-select --install`).
No full Xcode, no Homebrew, no Electron.

```bash
git clone https://github.com/lamddassds/claude-code-touchbar.git
cd claude-code-touchbar
./install.sh --login
```

That builds the app, puts it in `~/Applications`, adds the Claude Code hooks to `~/.claude/settings.json`
(a backup is saved next to it) and starts it at every login. Use `./install.sh` without `--login` if you'd
rather start it yourself.

The first time you press ⏯ ⏮ ⏭, macOS may ask whether Touchbar Claude may control Spotify or Music. Click **OK**.

### Already have a status line?

The installer leaves your status line in place, so the context limit and plan usage won't show when you hold Clawd.
To get both, add this near the top of your status line script:

```bash
input=$(cat)
[ -x "$HOME/.claude/claudebar/claudebar-statusline.sh" ] && printf '%s' "$input" | "$HOME/.claude/claudebar/claudebar-statusline.sh"
```

If your script already reads `input=$(cat)`, add only the second line.

<br>

## Everyday use

- **Menu bar icon → Music, brightness & volume**: turn the controls off to get the original status-only bar
  next to Apple's Control Strip.
- **Menu bar icon → Preview animation**: see every state without running Claude.
- **Update**: `git pull && ./install.sh` (add `--login` if you use it).
- **Uninstall**: `./install.sh --uninstall` removes the app, the hooks and the login item.

<br>

## Privacy and performance

- **No network.** Status and permission requests go through small files in `~/.claude/claudebar`, written by Claude Code hooks.
  Music info comes from the notifications Spotify and Music already broadcast on your Mac.
- **Light.** Measured on a 2018 13" MacBook Pro (Intel i5, 8 GB, macOS 15.7): about 11 % of one CPU core
  while Clawd animates, about 9 MB of memory.
- It uses private Touch Bar, brightness and media APIs (the same ones Pock and MTMR use), so a future
  macOS update could break parts of it.

<br>

## Credits

This is a fork of **[Touchbar Claude](https://github.com/nokzon/touchbar-claude) by [Janelle Tan](https://github.com/nokzon)**,
who made Clawd, his animations, the hooks and the status logic. Go give it a star!

The music, brightness and volume controls, night mode, the calmer full-width layout and the installer
for `~/Applications` were added by **[LoudFlow](https://loudflow.ai/?utm_source=github&utm_medium=readme&utm_campaign=claude-code-touchbar)**.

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
