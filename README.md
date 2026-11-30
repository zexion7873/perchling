<div align="center">

# 🐣 Perchling

[![CI: harnesses](https://github.com/zexion7873/perchling/actions/workflows/harnesses.yml/badge.svg)](https://github.com/zexion7873/perchling/actions/workflows/harnesses.yml)

<img src="docs/moods.gif" width="600" alt="The perchling pet — a small husky in blue goggles — in its five moods: idle sitting calmly, running hunched over a laptop, waiting sat up and watching, done with its mouth open in a grin, and error with a red cross through each eye.">

**A tiny pixel creature that perches on the corner of your screen and reacts to
Claude Code — so you can look away from the terminal and still know when it
needs you.**

[![License: MIT](https://img.shields.io/github/license/zexion7873/perchling?style=flat)](LICENSE)
[![Platform: macOS only](https://img.shields.io/badge/platform-macOS-lightgrey?style=flat)](#-install)
[![Dependencies: none](https://img.shields.io/badge/dependencies-none-brightgreen?style=flat)](#-how-it-works)

No Electron. No WebSocket server. No log scraping. One native Swift binary,
driven straight off Claude Code hook events.

</div>

---

## 🚀 Install

### 🤖 Hand it to your agent

Paste this and walk away:

```text
Fetch and follow https://raw.githubusercontent.com/zexion7873/perchling/main/llms-install.md
```

It runs the preflight, installs from the CLI, and launches the pet on the spot
instead of leaving you to wait for your next session. Recipe in
[llms-install.md](llms-install.md).

### 🧑 Or type it yourself

From inside a Claude Code session:

```text
/plugin marketplace add zexion7873/perchling
/plugin install perchling@perchling
```

The pet appears on your next session and builds itself from source — a few
seconds on first launch, and again after every plugin update.

> [!IMPORTANT]
> **Requirements:** macOS with Xcode Command Line Tools (`xcode-select --install`),
> and a Claude Code new enough to know every hook event this plugin declares —
> one it does not recognise is dropped without an error, and on older CLIs it
> takes every other hook in the file with it. The newest event here,
> `PermissionRequest`, was accepted as far back as 2.1.109; older than that is
> unmeasured. If the pet never appears and `pet.sh status` looks healthy, update
> the CLI before filing a bug.
> Everywhere else the hooks exit without doing anything, and `pet.sh status`,
> `build`, `stop`, `disable`, `enable` and `wake` answer that perchling runs only
> on macOS. On Windows even that is unverified: nobody has measured whether a
> Windows host hands the hooks a usable plugin path, and if it does, an install
> older than 1.21.2 has Windows line endings in its scripts, which fail every
> prompt until the plugin is updated.

---

## 🎭 What it does

|   | State | Trigger | What you see |
|:-:|-------|---------|--------------|
| 👁️ | **running** | you submit a prompt, tools execute, a background subagent or workflow is still working | hunches over a laptop and works |
| 👀 | **waiting** | permission prompt, a question for you, a plan to approve, an MCP server asking for input, a usage-limit pause to resume | stops and stares straight at you, wide-eyed, twitching |
| 🎉 | **done** | turn or agent completed, no background subagent or workflow still working | sits up grinning, ears perked |
| 😢 | **error** | an API failure ended the turn | droops, a red cross through each eye |
| 💤 | **idle** | nothing happening | sits and breathes, tail curled |

Drag it and it leans into the pull, feet planted, and rights itself when you
let go. Let go at speed and it skids across the desktop until it settles —
catch it mid-slide to stop it. Click it and it hops, then throws you back to
Claude — the desktop app if it's running, otherwise whatever was frontmost when
the pet launched. Drag it anywhere; the position sticks.

Right-click for **Tuck away**, **Mute notifications**, **Disable**, or
**Quit** — [Controls](#-controls) has which is which.

### 💬 The speech bubble

A bubble above its head shows what it's doing over a line of context: your
prompt while it works, then a snippet of Claude's reply once the turn ends — or,
when the turn died instead, the error that killed it, so the frown says why.
With more than one session open it names the session it is quoting.

When it's waiting on you, the status names the blocked tool and counts the
minutes — "waiting for you… · Bash · 12m" is a permission prompt you've been
ignoring for twelve. The session tray shows the same detail with the tool's
full name however long, plus a per-session odometer: "7t" for the seven prompts
you have fed it. Status words are translated for Chinese and Japanese systems.
It's a frosted, click-through overlay, so it never steals a click.

It also floats over every Space and over full-screen apps, so what it quotes
can land in a screen share or a recording. Right-click the pet and tick **Hide
prompts and replies** before you present: the bubble keeps its status line and
drops the quoted text. [PRIVACY.md](PRIVACY.md#what-it-puts-on-screen) has what
macOS will and won't hide for you.

A small disc sits beside the top of its head. Click it to fold the bubble away
or bring it back; the choice sticks across restarts. When something happened
while you were looking elsewhere, the disc turns into a count of how much you
missed — coming back to Claude, or opening the bubble, clears it.

The bubble and the disc share a theme: right-click the pet and pick one under
**Bubble theme** — the warm amber default, a neutral graphite, or a deep-sea
abyss blue. It belongs to you, not the pet, so swapping pets never repaints it.

### 🔔 When you've looked away

**waiting**, **done** and **error** each post a macOS notification with a
chirp — but only while you're in another app. Look at Claude and it shuts up.
It works the other way round too: switch away while a session is still waiting
on you and one nudge follows you out, once per wait. **Mute notifications** in
the right-click menu turns the banners and the chirp off; the unread count on
the disc stays, so a muted pet still keeps score.

> [!NOTE]
> macOS attributes these notifications to "Script Editor". Allow them when the
> first one asks, or they're dropped silently.

### 🗂️ With several sessions open

It shows the most attention-worthy state across all of them — **waiting >
error > done > running** — so one chatty session can't drown out another that
actually needs you. **Right-click to see which is which:** every live session
gets a row named after the CLI's own name for the session — in the desktop
app, the same title its sidebar shows — falling back to its project
directory, plus what it's doing — the one that wants you first.

```
perchling — waiting for you…
dotfiles — thinking…
scratch — chilling…
```

Two rows that would otherwise show the same name get a short ` · id`
appended so you can still tell them apart.

Clicking a row brings Claude forward, the same as tapping the pet — it can't
jump you to an individual terminal tab. Stale moods expire on their own, so a
session killed mid-flight can't leave the pet bouncing forever. It honours the
system Reduce Motion setting throughout.

---

## 🎨 Custom pets

Don't like the creature? Ask Claude for a different one — any of these works:

```text
draw me a cat pet
make my pet a dragon
換寵物，畫一隻水獺
```

The bundled `draw-pet` skill has Claude design a **`pet.json`** — a palette
plus one pixel grid per mood — validate it, and install it. The pet transforms
live within a second. No rebuild, no restart, no image files.

```json
{
  "name": "sprout",
  "scale": 2,
  "palette": { "b": "#61b56b", "o": "#244a2e", "k": "#1d3524" },
  "moods": {
    "idle": [
      "..bbbb..", ".bbbbbb.", "bbobbobb", "bbbbbbbb",
      "bbbkkbbb", "bbbbbbbb", ".bbbbbb.", "..bbbb.."
    ]
  }
}
```

> [!TIP]
> `scale` is the sharpness dial. A small grid at `"scale": 4` gives the chunky
> retro look; a grid twice as wide at `"scale": 2` fills about the same corner
> of your screen with four times the detail.

The format lives in [`plugin/skills/draw-pet/SKILL.md`](plugin/skills/draw-pet/SKILL.md).

### 👁️ Eyes that follow

Add an optional `eyes` block and a pet stops staring straight ahead: its eyes
drift toward the cursor while it waits, and blink on their own.

```json
"eyes": { "box": [32, 44, 39, 24], "socket": "i" }
```

`box` is `[x, y, width, height]` around the eyes and `socket` the palette key
behind them — the color the vacated pixels take when the eyes move, so the box
has to sit on a flat field. `range` (default 2) is how far they travel and
`lid` overrides the blink color, which is otherwise picked from the box.
`perchling --validate` reports the box it read and what it could build from it.

`"range": 0` is worth knowing about: it buys the blink and switches the gaze
off. Use it when the eyes have no flat margin to slide into, because the blink
repaints the whole box and so needs no margin at all, while a gaze with nowhere
to go smears the face instead.

### 🎞️ Anything that needs more than one frame

A mood is a single grid, so everything that moves lives in a top-level
`sequences` block of its own rather than inside `moods`:

```json
"sequences": {
  "hover": { "frames": ["...", "..."], "steps": [[0, 150], [1, 150]], "plays": 2 },
  "drag":  { "frames": ["...", "..."], "steps": [[0, 100], [1, 100]], "mirror": true },
  "tap":   { "frames": ["...", "...", "..."], "steps": [[0, 140], [1, 140], [2, 280]] },
  "done":  { "frames": ["...", "..."], "steps": [[0, 280], [1, 110], [0, 140]] }
}
```

`steps` is the animation and it is required. Each entry is `[frame, ms]` — "draw
this frame, hold it this long" — so `frames` is just a pool of poses whose order
means nothing. A pose may appear more than once with a different hold, which is
what `done` does above: three beats off two drawings. Durations round to the
50ms tick, and `perchling --validate` prints the timeline it actually built.

Three of the names are reactions: `hover` plays when the cursor arrives, `drag`
loops while the pet is held, and `tap` plays when the pet is clicked — a pet
that ships `tap` frames replaces the little hop every pet does by default.
`"plays": 2` on `hover` or `tap` runs the timeline twice — a double hop off one
copy of the art — and it means nothing on anything that already loops until
something else stops it. The other five are the moods themselves —
`idle`, `running`, `waiting`, `done`, `error` — and naming one makes that mood
animate, looping for as long as the pet is in it and starting over when it
arrives. Every one is optional and independent. The mood's own grid in `moods`
stays required either way: it is what shows while macOS Reduce Motion is on.

Draw `drag` facing right and add `"mirror": true` only if your pet may be
reflected — the renderer then flips the frames while the drag heads left, which
buys a second facing for no extra pixels, but it also reverses a badge or
lettering, so it is yours to grant. On anything else `mirror` does nothing;
a burst and a resting state have no direction of travel.

> [!WARNING]
> A pet gets exactly what it declares. No `eyes` block, no gaze and no blink;
> no `hover` frames, no hover reaction. And the two do not stack: a playing
> sequence takes the body over, so **a mood you animate is a mood that stops
> tracking the cursor and stops blinking**. `waiting` is the only mood that had
> both, and `idle` the gaze alone (cursor within 150 pt), so those two are the
> moods where the choice costs anything.
>
> The built-in spends that trade rather than dodging it: all eight sequences,
> no `eyes` at all — every mood moves, and it never blinks.
> `perchling --export` prints it, so a worked example is one command away.

### 📚 Your pet library

A pet is one JSON file, so sharing one is sending one file. Your pets live in
`~/.claude/perchling/pets/`, and `pet.json` is a symlink to whichever one is
active — **right-click the pet and open Pets** to switch, or to go back to the
built-in. The examples that ship with the plugin are listed there too, and get
copied into your library the first time you pick one. A copy you have not
edited keeps up with plugin updates on its own; the moment you edit it, it is
yours and updates never touch it again. The ones in
[`plugin/examples/`](plugin/examples/) are all animals that animate every mood
and every reaction. The built-in has no row of its own: it is the creature you
already have.

Remix the default instead of starting from a blank grid. Writing it straight
into the library puts it in the menu:

```bash
mkdir -p ~/.claude/perchling/pets
~/.claude/perchling/bin/perchling --export > ~/.claude/perchling/pets/mine.json
```

Delete `~/.claude/perchling/pet.json` and the built-in creature comes back,
live — which is exactly what the built-in row in the Pets menu does.

---

## 🔧 How it works

```mermaid
flowchart LR
    Hooks["Claude Code hooks<br/>start · prompt · notification · stop"]
    Files[("sessions/&lt;id&gt;<br/>one file per live session")]
    Fold["attention fold<br/>waiting &gt; error &gt; done &gt; running"]
    Pet["🐣 the overlay"]
    Exit["exits ~30s later"]

    Hooks -.->|"session start: pet.sh up"| Pet
    Hooks -->|"state.sh writes a mood"| Files
    Files -->|"polled every 400 ms"| Fold
    Fold --> Pet
    Files -.->|"last file removed"| Exit
```

Each session's mood is a file, and the same file is the liveness refcount —
re-stamped on every prompt, removed when the session ends, and retired an hour
later for sessions that end without saying so. That's the whole protocol: no
IPC, no daemon framework, no network traffic at runtime.

The built-in creature is a manifest shipped beside the binary, parsed by the
same loader a pet you draw goes through. `--export` hands that text back
verbatim, so the pet you see is exactly the file you can start editing.

---

## 🎛️ Controls

Right-click the pet for its menu. Three entries make it go away, and the
difference is not how firmly you close it — it is how long it stays gone and
what is allowed to bring it back:

| | The process | What brings it back |
|---|---|---|
| **Tuck away** | keeps running, just hidden | `pet.sh wake` — and nothing else: notifications still fire, but the pet stays hidden until you ask |
| **Quit perchling** | ends | the next session you start |
| **Disable** | ends, and leaves a marker behind | **only you**, with `pet.sh enable` |

Disable is the one with a memory: the marker survives restarts, reboots and new
projects until you take it away, and `pet.sh wake` will not override it.

The control script lives inside the installed plugin, under a directory named
for the version — so resolve the newest one rather than hardcoding a path:

```bash
pet=$(find "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/plugins/cache/perchling/perchling" -mindepth 3 -maxdepth 3 -type f -path '*/scripts/pet.sh' 2>/dev/null | sort -V | tail -1)
```

```bash
bash "$pet" status    # binary / process / state / session count
bash "$pet" build     # force a rebuild
bash "$pet" stop      # drop refcounts and kill the pet
bash "$pet" disable   # keep it off across sessions
bash "$pet" enable    # bring it back
bash "$pet" wake      # un-tuck a tucked pet
```

```bash
echo -n waiting > ~/.claude/perchling/state   # puppeteer it yourself
```

That file drives the face only, and no session owns it, so it expires on a
short leash of its own rather than when a session ends. The bubble keeps
quoting a real session throughout.

---

## 🧹 Uninstall

```text
/plugin uninstall perchling@perchling
```

That leaves `~/.claude/perchling` behind — the binary, its state, and **your pet
library**. Look before you remove it:

```bash
ls -l ~/.claude/perchling/pets ~/.claude/perchling/pet.json
```

The shipped pets in there are copies, and they come back the moment you pick one
again. Anything else is a pet you drew — and the `draw-pet` skill *moves* a
draft into the library rather than copying it, so that file can be the only one
in existence. `pet.json` counts too: it is usually a symlink, but it can be a
regular file holding a pet of its own.

Once you have checked, `rm -rf ~/.claude/perchling` removes the rest.

---

## ⚖️ Disclaimer

Unofficial community project. Not affiliated with, endorsed by, or sponsored by
Anthropic or OpenAI.
