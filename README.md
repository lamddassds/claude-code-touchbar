<h1 align="center">Claude Code Touch Bar</h1>

<p align="center">
  <b>Clawd lives on your MacBook Pro Touch Bar.</b><br>
  See what Claude Code is doing, answer its permission prompts with one finger,<br>
  /compact, switch model or effort, and control music, brightness and volume, all in one quiet pixel style.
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
- ✋ **Answer Claude with one finger.** *Needs you · Bash · npm test* → big **Deny** and **Allow** buttons in the middle of the bar.
- 📊 **See your limits.** 5-hour, weekly and per-model usage as small pixel meters right on the bar, the same numbers `/usage` shows.
- ⚡ **Steer the chat.** Tap *Context* for context and usage with a **Compact** button, tap *Model* to preview Haiku / Sonnet / Opus / Fable, hold it for an effort slider up to **ultracode**, with a **FAST** switch right beside it. **Back** puts your choice in Claude's message box; you press Return.
- 👑 **Dressed for the model.** A crown for Opus, a beret for Sonnet, a sprout for Haiku, a wizard hat for Fable.
- 🎵 **The bar you actually use.** Song, ⏮ ⏯ ⏭, brightness and volume, drawn in Clawd's pixel style.
- 🪶 **Tiny.** Native Swift, under 20 MB of memory, no Electron. The only thing it ever asks the internet is your plan usage, from Anthropic.

<br>

## Every state

#### Dressed for the model

<table>
  <tr>
    <td align="center"><img src="docs/gallery/outfit-opus.png" alt="Clawd with a gold crown: Opus"><br><b>Opus</b>: crown</td>
    <td align="center"><img src="docs/gallery/outfit-sonnet.png" alt="Clawd with a blue beret: Sonnet"><br><b>Sonnet</b>: beret</td>
  </tr>
  <tr>
    <td align="center"><img src="docs/gallery/outfit-haiku.png" alt="Clawd with a green sprout: Haiku"><br><b>Haiku</b>: sprout</td>
    <td align="center"><img src="docs/gallery/outfit-fable.png" alt="Clawd with a purple wizard hat: Fable"><br><b>Fable</b>: wizard hat</td>
  </tr>
</table>

The outfit follows the model of the session on the bar (menu bar icon → *Outfit for the model* to turn it off).

#### Claude's side

**Ready**: waiting for your prompt. The small meter on the right is your plan usage (here 34 % of the 5-hour window)
<img src="docs/gallery/ready.png" alt="Ready: waiting for your prompt, and a small 5H usage meter" width="100%">

**Working**: a new Claude word every few seconds, what it's doing, for how long
<img src="docs/gallery/working.png" alt="Hustling... Editing files 2m 14s" width="100%">

**Needs you**: what Claude wants to run
<img src="docs/gallery/needs-you.png" alt="Needs you: Bash npm test" width="100%">

**Done!**: confetti, then a flag
<img src="docs/gallery/done.png" alt="Done! Finished in 3m 12s, with confetti" width="100%">

**Details**: tap the words for model, context and plan usage
<img src="docs/gallery/details.png" alt="Model Opus 5.5 high, context 184k of 1M, 5-hour and weekly usage, project" width="100%">

#### Plan usage

Always in view: a small meter at the right of the bar. It shows the 5-hour window (or the week, on plans without one),
plus the chat's own model when it has a tighter weekly limit, like Fable here. Green, then gold, then red
<img src="docs/gallery/usage-meter.png" alt="Ready, with WEEK 68 % (gold) and FABLE 99 % (red) meters" width="100%">

**Tap the meter, or Context**: context and every limit, big, with when each one resets. Compacting is a button of its own
there, so a tap on Context only looks
<img src="docs/gallery/usage-fable.png" alt="Fable chat: context 612k of 1M, Fable 99 % (red), week 68 %, and a Compact button" width="100%">

The fullest limit comes first; if the bar is too narrow for all of them, the ones with the most room left are left out

#### A little game

**Hold the black part of the bar for 2 seconds** (beside the words or beside Project; an orange line fills along the
bottom), or hold Clawd for 5 seconds: he starts running. Tap to jump over the cacti (keep the finger down a moment for a higher
jump); it gets faster the longer you last, and the bar keeps your best score. Tap to play again, hold to quit. If Claude
needs you, the game makes room at once
<img src="docs/game.gif" alt="Clawd running along the Touch Bar and jumping over little pixel cacti, score counting up" width="100%">
<img src="docs/gallery/game-over.png" alt="Game over: New best! Tap to play again, hold to quit, best 731" width="100%">

#### Answering Claude

**Deny** in grey, **Allow** in Claude orange, in the middle of the bar where macOS puts its own buttons
<img src="docs/gallery/deny-allow-middle.png" alt="Big Deny (grey) and Allow (orange) buttons" width="100%">

**Hold to allow**: a light band fills the button, then it allows (a quick tap shows *Hold to allow*)
<img src="docs/gallery/hold-to-allow-middle.png" alt="Allow being held: the left part of the orange button is lighter" width="100%">

**Too long to judge on the bar**: Deny, or read it in Claude
<img src="docs/gallery/open-in-claude-middle.png" alt="Deny or Open in Claude for a long chained command" width="100%">

#### Steering the chat

**Tap Model**: the model picker. Tapping a model only previews it, Clawd tries on its outfit
<img src="docs/gallery/model-preview.png" alt="Sonnet chosen (orange, underlined), Clawd wearing the beret; a dot under Opus, the model in use; a Back button" width="100%">

**Hold Model** (or hold a model in the picker, say Fable): that model's own screen. The effort slider, low to max, then
**ultracode**, and the **FAST** switch beside it
<img src="docs/gallery/effort-picker.png" alt="Effort slider set to high, a Back button, and a FAST switch that is off" width="100%">
<img src="docs/gallery/effort-ultracode.png" alt="Effort slider on ultracode, its letters in flowing warm colours" width="100%">
<img src="docs/gallery/effort-fast.png" alt="Effort xhigh with FAST switched on: a gold bolt and a small orange dot for the waiting change" width="100%">

**Only what the model can do**: FAST only on models with fast mode (Opus 5.5, Fable 5.2), the slider reaches ultracode only where
the model has xhigh effort, read from the model list Claude Code keeps on your Mac. Sonnet gets no FAST switch
<img src="docs/gallery/effort-sonnet.png" alt="Sonnet 5.5 (beret): effort slider up to ultracode, no FAST switch" width="100%">

Nothing is sent while you choose: model, effort and FAST are collected (a small orange dot marks each change, Clawd already
wears the new hat). **Back** (or a tap beside the details) puts the command in Claude's message box, **you press Return**.
Several changes come one after another: the next one appears once you've sent the one before. Only what really changed;
if the details just time out, nothing is added.
A model that can't do fast mode or ultracode gets them switched off first, so Claude never answers *unsupported model*.
They only go to the chat you opened the details for: if another chat is open in Claude by then, nothing is added.

#### Several chats

The bar shows the chat you used last (the one you have open in the Claude app), with its name. A quiet **+N** on the right
counts the others, in the colour of the most urgent one (gold asks, orange works, green just finished). A chat that needs you
always comes first.
<img src="docs/gallery/sessions.png" alt="Hustling... Editing files 2m 14s · my-app, and a gold +2 on the right" width="100%">

**Hold Clawd** (or tap **+N**): every running chat as a little Clawd in its model's hat, with the chat's name and what it's doing.
Tap one and the bar shows that chat.
<img src="docs/gallery/chats.png" alt="Three little Clawds: Mac setup working (crown), Website redesign needs you (wizard hat), Quick fix idle (sprout)" width="100%">

**The details stay calm**: no switches there. Ultracode shows in the MODEL label (its letters flowing), fast mode as a small gold bolt after the model's name
<img src="docs/gallery/details-ultra.png" alt="MODEL · ULTRACODE in flowing colours, Opus 5.5 with a gold bolt, context and project" width="100%">

**Compact** (on the usage screen): `/compact` in the message box, ready for your Return
<img src="docs/gallery/sent-compact.png" alt="Ready, Press Return to send /compact" width="100%">

#### Music, brightness, volume

**Playing**: the note bobs, ⏮ ⏸ ⏭
<img src="docs/gallery/music-right.png" alt="Midnight Drive by Lofi Beats playing, with brightness and volume" width="100%">

**Paused**
<img src="docs/gallery/paused-right.png" alt="Music paused: grey note and play button" width="100%">

**No player open**: just brightness and volume
<img src="docs/gallery/no-music-right.png" alt="No music: only brightness and volume" width="100%">

**Screen off**: the moon means brightness 0
<img src="docs/gallery/screen-off-right.png" alt="Brightness at zero: a moon instead of the sun" width="100%">

**Muted**
<img src="docs/gallery/muted-right.png" alt="Muted speaker" width="100%">

<br>

## Touch

| Touch | What happens |
|---|---|
| **Tap the bar** | Details: model and effort (⚡ when fast mode is on), context, plan usage, project and branch (15 s) |
| **Hold Clawd** | Every running chat as a little Clawd in its model's hat (with 2 or more chats); tap one to show it |
| **Tap +N** | The same overview of the other chats |
| **Hold the black bar 2 s** (or Clawd 5 s) | A little game: tap to jump over the cacti, hold to quit after a crash |
| **Details → tap Clawd** | Jump to the Claude window (desktop app, Terminal, iTerm, VS Code…) |
| **Tap the usage meter** | Context and plan usage, big, with a Compact button |
| **Details → tap Context** | The same usage screen. **Compact** there puts `/compact` in the message box |
| **Details → tap Model** | Model picker: Haiku, Sonnet, Opus, Fable (small to big, with the newest version Claude knows); tap one to preview it |
| **Details → hold Model** | Effort slider: low, medium, high, xhigh, max, ultracode, and FAST beside it (holding a model in the picker opens it too) |
| **Effort screen → tap FAST** | Fast mode on / off (`/fast on`, `/fast off`), only on models that have it |
| **Tap beside the details** | Close them and send what you changed. If they just time out, nothing is sent |
| **‹ Back** | Puts what you chose in the message box (model, then effort, then FAST: each after you sent the one before). Nothing chosen: back to the details |
| **Deny** (grey) | Tap: Claude gets a no |
| **Allow** (orange) | Hold until the light band has filled it (0.6 s). A quick brush never approves anything |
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

## Steer the chat from the Touch Bar

Open the details (tap the words), then tap **Context** for the usage screen and its **Compact** button, tap **Model** to choose a model, or hold
**Model** for the effort slider (up to `ultracode`) with the **FAST** switch beside it (shown only for models that have fast mode).
When you tap **Back** or close the details (a tap beside them), Touchbar Claude puts the command in that chat's message box
(the desktop app, or a terminal / editor running Claude Code) and **stops there: you read it and press Return**. With several
changes, the next one appears once you've sent the one before (the bar sees it in the chat's transcript), so two commands
never end up glued together (that gave *Unknown model*). It adds nothing when another chat is open, when something is already
written in the message box, or when Claude is asking you something. Without Accessibility it can't type at all: then the
command goes on the clipboard and the bar says "paste with ⌘V". What it did is in `~/.claude/claudebar/commands.log`.

- The model list is Haiku, Sonnet, Opus, Fable, each with the newest version Claude knows on your Mac (read from
  the model list Claude Code keeps in `~/.claude/cache/model-catalog` and the models your chats use), and any new model family shows up after Fable by itself.
  Picking sends the full name of the newest one, e.g. `/model claude-opus-5-5`, exactly as Claude lists it.
- FAST follows what your replies say (they carry `speed`). Ultracode follows the chat's own settings in the Claude app; for
  terminal sessions it shows what this bar last set. Ultracode also needs dynamic workflows on your account (off by
  default on the Pro plan); if they're off, Claude refuses it and the bar can't tell.
- macOS asks once to allow **Touchbar Claude** in *System Settings → Privacy & Security → Accessibility*
  (needed to type). It asks by itself a few seconds after the first launch of each build, which also puts the app
  in that list, so you only flip its switch. After an update (`./install.sh`) you may have to switch it off and on again there.
  While it's missing, the menu bar icon's menu shows **⚠︎ Allow typing (Accessibility)…**, which opens that page, and
  `~/.claude/claudebar/commands.log` says so at every start.
- It never types while Claude is waiting for a permission answer, only into Claude or a terminal, and never after
  text that's already in the message box (it says so instead).
- **The Mac's own questions** (access to a drive or folder, Accessibility, a password, "Open anyway"): the bar steps aside
  and brings the question forward, so the Touch Bar shows Apple's own buttons for it. Only once per question, never while
  you're typing, and the bar never presses those buttons itself: the answer stays yours.

## Plan usage: where the numbers come from

The Claude desktop app runs no status line, so the usage numbers don't reach the bar by themselves. The bar asks
Anthropic for them (`api.anthropic.com/api/oauth/usage`, the endpoint `/usage` uses) every 3 minutes, with Claude Code's
own sign-in, read from your Keychain through `/usr/bin/security` (Claude Code keeps it there with that same tool, so macOS
doesn't ask). It only reads: the sign-in is never stored, logged or renewed by the bar, and goes nowhere else.
When that sign-in has expired (the desktop app doesn't renew it), the bar runs Claude Code's own `claude -p /usage` once,
quietly (no model, no saved chat, no hooks; about 20 s), which renews it the normal way. That happens at most every 30 minutes.
Context sizes come from Claude Code's model list (1M for current models). Don't want any of it? Menu bar icon →
*Plan usage* off.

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
- **Your own name, folder and icon** (for example to find the app easily in System Settings): set
  `TOUCHBAR_CLAUDE_APP_NAME`, `TOUCHBAR_CLAUDE_APP_DIR` and `TOUCHBAR_CLAUDE_ICON` (a `.icns` file) before `./install.sh`.
- **Uninstall:** `./install.sh --uninstall` removes the app, the hooks and the login item.
- **Keep Accessibility across updates:** the app is signed ad hoc, so macOS asks for the Accessibility switch again after
  every build. Sign it with your own code signing identity instead and it stays allowed:
  `TOUCHBAR_CLAUDE_SIGN_IDENTITY="<name or SHA-1>" ./install.sh --login` (a self-signed certificate made for code signing is enough).
- **Original look:** menu bar icon → *Music, brightness & volume* off gives you the status-only bar next to
  Apple's Control Strip.

### Already have a status line?

The installer leaves your status line in place. The bar asks Anthropic for your plan usage anyway (see above); to give
it the numbers from your terminal sessions too, add this near the top of your status line script:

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
- **Quick to start.** Long chats make transcripts of 100+ MB; reading all of one took 6 to 9 seconds and ~400 MB.
  Now only the end of the file is read (the latest reply is there): about 0.1 s, a few MB. Clawd shows after about
  1 to 3 seconds after a restart (measured 1.0 to 3.2 s, before 3.0 to 12.4 s).
- It uses private Touch Bar, brightness and media APIs (the same ones Pock and MTMR use), so a future macOS
  update could break parts of it.

<details>
<summary><b>For contributors</b></summary>

- Every picture above is drawn by the app itself: `"build/Touchbar Claude.app/Contents/MacOS/TouchbarClaude" --render docs`
  (and `--render-frames <folder>` for the GIF frames).
- Preview a state on the real bar: menu bar icon → *Preview animation*, or post the distributed notification
  `com.touchbarclaude.preview` with `idle`, `working`, `waiting`, `done`, `details`, `hide` or `show`
  (`selftest-type` types a test word into Terminal, to check the Accessibility permission works).

</details>

<br>

## Credits

This is a fork of **[Touchbar Claude](https://github.com/nokzon/touchbar-claude) by [Janelle Tan](https://github.com/nokzon)**,
who made Clawd, his animations, the hooks and the status logic. Go give it a star!

Music, brightness and volume, permission answers on the bar, slash commands, the model outfits, the effort slider,
stepping aside for dialogs, the calm full-width layout,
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
