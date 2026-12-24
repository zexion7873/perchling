# Launch, build, state.sh and hooks invariants

Moved verbatim from `AGENTS.md`, which now carries only each layer's most
lethal rule and a pointer here. Every bullet below was earned by a shipped bug
or a measured dead end — nothing in this file is style. New invariants for this
layer belong HERE, written the same way: what was measured, what it rules out,
and what the alternative lost to.

## The launch lock, and the lock inside the lock

**Agents are not the only way to get several pets, and blaming them was the
wrong diagnosis.** Three overlays were observed on the user's desktop at once
with no agent involved: three ordinary sessions hit `SessionStart` inside the
same few milliseconds and `cmd_up`'s check-and-launch had nothing atomic
between its halves. The window is a property of the machine and it MOVES:
callers staggered by **4–12 ms each launch their own pet** here, where the
figure was 4–16 when first measured, and past the top of it the first pet is
already visible and the rest correctly stand down. `launch_once` closes it with
a `mkdir` mutex — macOS ships no `flock(1)` — and the lock is held until the
child is VISIBLE to `running()`, not merely until `nohup` returns, because
releasing at spawn time only narrows the window rather than closing it. It is
reclaimed after a minute so a process killed mid-launch cannot wedge every
future session start.

**Reclaiming that lock is a second critical section, and 1.13.0 shipped it as a
plain check-then-act — the same defect one level in**, measured at four pets
from eight callers. The trap worth carrying out of `launch_once`'s own comment:
making the reclaim ATOMIC does not fix it, and was measured failing the same
way. `rmdir` is a genuinely exclusive claim, but the staleness verdict it acts
on comes from a `find`, and a fork+exec is long enough for somebody else to
reclaim and take the lock. Serialising reclaim is what works, and the freshness
re-test inside that lock is load-bearing rather than belt-and-braces: dropping
it alone still launches two.

The reclaim also has to survive a lock it cannot `rmdir`. That call refuses a
non-empty directory and nothing else clears the lock, so anything that ever
lands inside one wedges every future launch permanently — the exact failure the
reclaim exists to prevent. Nothing writes in there, so it takes an outside
cause, which is the kind of thing a lock has to survive rather than assume away.
A stale lock that will not `rmdir` is RENAMED aside: one syscall, works on a
non-empty directory, and leaves the debris where a human can look at it.
`rm -rf` on a path built from an environment variable is not something this
script should own.

Releasing the lock from a signal trap is its own trap. bash RESUMES the
interrupted command list after an INT/TERM handler returns, so a handler that
removes the lock frees it while the critical section keeps running — a
concurrent SessionStart takes it, and the resumed trailing `rmdir` then
deletes THAT caller's fresh lock (reproduced on /bin/bash 3.2, the shell every
hook runs under). The INT/TERM handlers therefore `exit`, and the EXIT trap
alone cleans up, exactly once.

**A visibility wait that runs out is recorded, because it is the one path left
to a second pet and it leaves no other trace.** With the lock and reclaim
logic cleared (#175: macOS `find -mmin -1` measured as a real under-a-minute
test), the holder releases the lock in exactly two cases — its child became
visible to `running()`, or 50 × 0.1 s passed and it did not. The second is
deliberate (a lock held for a child that may never appear would wedge every
later start) and is also how `launched=2` happens: the next caller finds the
lock free and `running()` still false. `launch_once`'s stderr is `/dev/null`
and the child's exit is nobody's to collect, so the expiry path appends one
line — epoch, the script's pid, the wait — to `$ROOT/.launch.unseen` (last
twenty kept, staged and renamed), and only on that path, so a healthy launch
costs no fork. `pet.sh status` reports the file; `run-launch-race.sh` prints
it under a `stale-lock-contended` failure so the next one says which path
produced it, and pins the write with an exiting stub, the one place the
harness rules allow a child that is never visible — that is the condition
under test.

## The invariants

- **Not every wait announces itself, and not every announcement reaches the
  plugin.** `waiting` has three triggers, and they cover different failures
  rather than duplicating each other. `PermissionRequest` fires whenever a tool
  call needs a permission decision; it takes no matcher because the point is
  that it does not depend on knowing which tools block. The `PreToolUse` matcher
  covers the affordances that block on a human WITHOUT entering the permission
  flow at all — asking a question, presenting a plan — which no permission event
  can see. The `Notification` matcher is an exact list of notification types —
  a matcher made only of letters, digits, `_ - , |` and spaces is compared
  whole, never as a regex — so `permission_prompt` does not catch
  `worker_permission_prompt`. The list therefore names every type that blocks
  on a human, and `run-release-checks.sh` holds it to all seven: the session's
  own and a worker's permission prompt (`permission_prompt`,
  `worker_permission_prompt`), `agent_needs_input`, an MCP server's form or
  link (`elicitation_dialog`, `elicitation_url_dialog`), and a usage-limit
  resume the CLI cannot finish alone (`quota_auto_resume_stale`,
  `quota_auto_resume_disabled`). 2.1.311 emits at least seventeen types, most
  of them news rather than debts, so a wildcard would turn every one into a
  wait. The `Elicitation` event key (2.1.76) would see MCP input directly, but
  a new key is the compatibility decision in the next bullet and waits for a
  2.1.118 `plugin validate` run.
  **In the Claude Code desktop app the third one did not fire, measured
  2026-08-05.** The app launches the CLI with
  `--permission-mode auto --permission-prompt-tool stdio`, so a decision leaves
  as a control-protocol `can_use_tool` request and the app draws its own dialog,
  and Claude Code's own notification path was not reached. CLI 2.1.233's
  changelog fixes exactly this ("Notification hooks not firing for permission
  prompts when running under Claude Desktop or VS Code"), and 2026-11-02 on
  2.1.311 confirmed it in passing: every permission dialog held open in the
  desktop app got a second `waiting` write about 6s after `PermissionRequest`'s,
  which only the `Notification` arm can produce. The table's middle row is that
  older CLI's. The 2026-08-05 measurement, one prompt and a forced
  `permissions.ask` rule, varying only the host:

  | host / path | fires at the permission decision |
  |---|---|
  | interactive terminal CLI | `PermissionRequest`, then `Notification` |
  | `--permission-prompt-tool stdio` (what the desktop app runs) | `PermissionRequest` only |
  | headless `-p` | neither, even though the decision was genuinely required |

  So **headless is not a proxy for either host** — a probe run under `-p` that
  sees nothing has measured nothing. The user-facing macOS banner and the
  plugin-facing hook event are separate mechanisms too; seeing the banner says
  nothing about the hook, which is the easy way to get this backwards.
  `PreToolUse` still cannot cover the permission gap — it runs before the
  permission check, so it cannot tell a call that will prompt from one that will
  just run — and that is exactly why `PermissionRequest` is its own arm instead
  of a wider `PreToolUse` matcher. It does not fire when a rule or the
  classifier already allowed the call, so it cannot manufacture a false
  `waiting`, and a false one would self-heal anyway: nothing has to clear
  `waiting`, the next tool batch writes `running` on its own.
- **Adding an event name to `plugin/hooks/hooks.json` is a compatibility decision, and
  how badly it bites depends on the CLI the user is running.** An unknown event
  key used to void EVERY hook in the file, not just its own entry — the pet
  never launched at all, no `SessionStart`, no error anywhere the user could
  see. Measured one variable at a time with throwaway plugins and a
  `UserPromptSubmit` canary: `UserPromptSubmit` alone fires, `PermissionRequest`
  + `UserPromptSubmit` fires, and adding one bogus key to either kills both.

  **2.1.258 no longer does this, and the change was measured at runtime rather
  than read off the message.** `claude plugin validate` now answers a bogus key
  with a WARNING — `unknown hook event; entry ignored at runtime` — instead of
  the old `Invalid key in record` error. A throwaway plugin declaring one bogus
  event beside a real `SessionStart` fired the real one, so the entry really is
  dropped alone. The boundary sits somewhere between 2.1.118 and 2.1.258 and
  was not narrowed. **This does not make an unknown key safe**: every CLI old
  enough still takes the whole file down, and the newer one silently drops the
  behaviour the key was added for, which is its own bug with no error message.
  `run-hooks-check.sh` matches both message shapes for that reason, and its
  mutation half is what caught the wording moving — it went red the day the CLI
  shipped, on the daily schedule, with the repo untouched.

  **A `--settings` file does the exact opposite and ignores unknown keys**, so a
  probe run with `claude --settings` proves nothing about this file; they are
  separate validators with opposite failure modes, and the permissive one is the
  easy one to reach for. The published docs describe the permissive behaviour
  for both, and are wrong about plugins. `bash tools/run-hooks-check.sh` is the
  gate; it validates `plugin/`, never the repo, because `claude plugin
  validate` pointed at the repo finds `.claude-plugin/marketplace.json` and
  validates that instead, never reaching hooks.json. Before adding an event,
  establish how far back it is accepted by running an old CLI's own `plugin
  validate` — the tarballs are on npm and that subcommand needs no auth.
  `PermissionRequest` was cleared this way back to 2.1.109, over a hundred
  releases; 2.0.x demands auth before validating and was not measured.
- **`pgrep -f "$BIN"` cannot answer "is the pet running", because the probes see
  each other.** `-f` matches any process whose whole argv CONTAINS the pattern,
  and a concurrent `pgrep -f "$BIN"` has that path in its own argv. Measured:
  eight simultaneous probes against a path **no process was running from** all
  eight reported a hit. So the same burst of session starts that can launch
  several pets can also launch NONE — every caller concludes one is already up —
  and `pet.sh status` will say `running` beside an empty screen. `running()`
  therefore uses `pgrep -x -f`, which requires the argv to EQUAL "$BIN": the
  overlay's does, since it is exec'd as `nohup "$BIN"`, and a probe's never can.
  The three `pkill` sites carry `-x` for the same reason — without it a teardown
  can match and kill somebody's in-flight `pgrep`. Two consequences for anyone
  writing a harness. A shebang-script stub is invisible to `-x -f`, because its
  argv is `/bin/bash <path>` — but do not read that as "so copy the real
  binary", which satisfies it and opens a pet window; the stub rule has a third
  clause and it is in [harnesses.md](harnesses.md), beside the stub rules.
  And `pgrep -x perchling` was rejected as the alternative precisely because it
  matches by process NAME and would see an unrelated install, which breaks the
  scratch-`CLAUDE_CONFIG_DIR` isolation every test here depends on.

  **`-x` is not enough on its own, because the pattern is a REGEX and `$BIN` is
  a path the user chose.** A config directory named `cfg+test (1)` makes `+` a
  quantifier and `(1)` a group, and the pattern then matches nothing: measured
  against a process genuinely running from such a path, `pgrep -x -f "$BIN"`
  reports NOT FOUND. Both halves break at once and neither says so — `running()`
  reports stopped beside a visible pet, so each session start adds another, and
  all three `pkill` sites match nothing, so `stop` and `disable` stop nothing.
  `BIN_RE` is escaped once beside `BIN` and is what all four uses match on.
  Matching literally with `ps -Awwo args= | grep -qxF` removes the class of bug
  instead of escaping it, and lost on cost: 33.9ms against pgrep's 20.7 per
  call, in a function polled up to 50 times per launch.

  The assertion for this must be the ALREADY-RUNNING shape, never a stampede.
  A stampede cannot see it: the lock serialises the callers, the holder spins
  out its full five seconds waiting for a pet `running()` will never admit to,
  and the rest stand down against a genuinely fresh lock — one launch, green,
  against the broken script. The damage lands between session starts, where no
  lock is left to mask it. The first version of that assertion scored 13/13
  against the mutant it existed to catch.
- **`state.sh` runs on every prompt and every tool batch.** Keep it cheap, never
  let it fail a hook, and do not add a `jq` dependency — the existing `sed`
  extraction style is deliberate. Hook payloads arrive as one blob on a pipe the
  harness holds open, so it reads with a single `dd bs=65536 count=1` rather
  than to EOF.

  **Which key wins is a position rule, and it differs by field.** `session_id`,
  `tool_name`, `hook_event_name` and `last_assistant_message` are first-match
  prefix-strips: the CLI's own key leads the payload and every embedded object
  serialises after it. `cwd` keeps the greedy last-match sed because it is a
  label on a tray row and never resolved. `prompt` is neither: a
  `UserPromptSubmit` is the only event whose top-level payload carries one, but
  a `PostToolBatch` can carry an Agent call's brief at `tool_input.prompt`, and
  the greedy sed took it — the bubble quoted a subagent's instructions and the
  odometer counted the tool batch as a typed prompt. The snippet is therefore
  read only when `hook_event_name` is `UserPromptSubmit`, which also spares
  every tool batch the sed fork. `run-state-checks.sh` pins it with a nested
  `prompt` on a `PostToolBatch`, and its mutant.
- **A sid typed as an argument is a filename too.** `pet.sh up <sid>` and
  `pet.sh down <sid>` take `$1` before they look at the payload, and the value
  reaches the same `mv -f` and `rm -f` the payload's does. The payload path has
  had its shape check since the ghost-row bug; the argument path had none, and
  `pet.sh down '../../x'` removed a file two levels above `sessions/`. Only the
  user can type that — but `SKILL.md`, `README.md` and `llms-install.md` all tell
  an agent to run the script, and an agent's arguments come from a conversation.
  `sid_arg` applies the one alphabet, and rejected means EMPTY, never repaired:
  `cmd_up` falls through to the payload and then `manual`, `cmd_down` to the
  payload and then nothing, exactly where an unparseable payload lands.
  `run-prune-checks.sh` pins both, on the victim's CONTENT, with a mutant.
- **The `wake` flag is a file, and only a file is consumed.** `pet.sh wake`
  touches `<root>/wake`; the overlay's poll removes it and un-tucks. The removal
  is `FileManager.removeItem`, which is recursive, and the poll runs every
  400 ms for as long as the pet is up — so an existence test alone would wipe a
  DIRECTORY at that path with everything in it, silently, under `try?`.
  `consumeWakeFlag` reads the type first and leaves anything that is not a
  regular file or a link where it was; `run-session-harness.sh` pins it with a
  directory holding a file, and its mutant.

  **It honours `disabled` too, and that is what makes `disable` mean it.**
  `cmd_up` has always read the flag, so a disabled install launched no pet, but
  the hot path kept running a `dd`, five `sed`s and three writes on every
  prompt and every tool batch of every session for a user who had turned the
  pet off. The test is a shell builtin before the `mkdir`, so a disabled
  install also stops recreating the runtime home. Refcounts stop being
  re-stamped while it is set, which is the intended shape rather than a cost:
  `cmd_down` still removes them at `SessionEnd` so nothing leaks, a live
  session re-announces itself on its next hook after `enable`, and one too
  stale to do that is one the staleness window would have retired anyway.
- **A `Stop` whose turn handed work to background agents writes running, not
  done.** Captured 2026-11-02 on CLI 2.1.311 with a fake Messages API and a
  fresh config: a `Stop` fired while a backgrounded Agent ran carries
  `"background_tasks":[{…"type":"subagent","status":"running"…}]`, one with
  only a backgrounded Bash carries `"type":"shell"`, and the next `Stop` after
  either finishes carries `[]`. `state.sh` slices `background_tasks` up to
  `session_crons` with builtins and promotes on an ALLOWLIST — `subagent`
  and `workflow` — because 2.1.311 also emits machinery labels (dream,
  auto-mode scan, memory import) that a denylist would let swallow done for
  good, and a shell alone stays done: a backgrounded command is not the
  session working. `teammate` and `cloud session` are left out. Measured on
  an interactive 2.1.311 with agent teams on: an agent-team teammate stays
  at `"status":"running"` after it goes idle (only its `isIdle` flips). Read
  from the binary, not measured: a cloud session the CLI marks long-running
  stays at running for its whole life. The payload carries neither flag,
  and the CLI's own delegated-work test excludes both. Promoting them held
  every lead `Stop` at running while a team existed, so done never showed.
  Only `done` is promoted, so a `StopFailure`'s error stays visible behind
  its agents. The reply stays the caption, and the odometer's `turn` stays
  keyed on `$1`, so a promoted
  `Stop` never counts as a prompt. Escaped text cannot match the patterns —
  every quote inside a JSON string carries a backslash — and a reply long
  enough to push the key past `dd`'s 64KB read degrades to done, which is
  the behaviour before this existed. Rejected: a `session_crons` rule (a
  recurring cron is not work in flight) and `UserPromptSubmit`'s `source`
  (declared by the schema, absent from both 2.1.311 payload builders).

  **The global `state` file is written from that decided mood, never `$1`,
  and still before the session file.** `foldMoods` folds it as an input of
  its own, so a `done` left there shows for its leash beside a row saying
  running. The tty path has no payload and keeps writing its argument.
  `run-state-checks.sh` pins the decided mood, with a mutant, and the tty
  path's argument, without one; nothing pins the write order.
- **Whether the machine can build is a different question from whether the pet
  can run, and four separate ways of conflating them are all silent.** Every
  one of these was found by measurement after looking correct; the
  toolchain probe still has no harness, and `run-build-gate.sh` pins the
  log and the reason.

  `command -v swiftc` is not a capability check. `/usr/bin/swiftc` is an xcrun
  stub macOS ships whether or not a toolchain is installed — 118KB, root-owned,
  78 hard links, one per `/usr/bin` dev tool — so it succeeds on exactly the
  machine the guard exists to reject. Hence `macos()` and `supported()` are
  two predicates: the probe costs ~117ms per exec, and `cmd_up` runs at every
  `SessionStart`, so gating the LAUNCH on it both wastes that on every session
  and refuses to start an already-built binary on a machine whose Xcode later
  vanished. `cmd_up` takes the cheap one; only the build path pays for the real
  one.

  The probe's output is held, not passed through. An unaccepted Xcode licence
  fails `swiftc --version` exactly like an absent toolchain, and only the
  compiler's own words tell them apart — but `--version` also writes an
  unterminated `swift-driver version: … ` banner to stderr when it SUCCEEDS,
  and `supported()`'s stderr is the build log, so passing it through fuses the
  banner onto the first diagnostic and into the status headline.

  **`$ROOT/build.log` belongs to the build, not to whoever called it.** A
  caller-side redirect cannot own it twice over. It holds the file open, so a
  `rm` inside `cmd_build` would unlink the very inode the reason is still
  being written to and the log would vanish on failure. And it CREATES the
  marker the moment compilation starts: a compile killed midway — Ctrl-C, or
  the 30s SessionStart hook timeout on a cold machine — left an empty log
  newer than `$SRC`, which the rebuild gate read as "already tried", so a
  fresh install wedged with no binary, no message, and no rebuild until a
  release moved `$SRC`'s mtime. `cmd_build` therefore stages stderr to a `$$`
  temp, prints it either way — a successful build's WARNINGS are most of the
  value of running `pet.sh build` by hand, and capturing them to a file about
  to be removed eats them silently — publishes it as `$BUILDLOG` only on a
  known nonzero exit (backfilling a one-line reason when the compiler died
  saying nothing, so a published log is never empty), and removes both on
  success. The rebuild gate honours only a NON-EMPTY log, so an empty file
  from any other origin cannot block rebuilds.

  That is not enough on its own, because `cmd_up` builds only when the binary
  is missing or stale, so on a healthy install no session start runs a build at
  all and nothing retracts a reason. A dev checkout's `pet.sh build` failing
  against its own `$SRC` while sharing one runtime home, or a transient
  breakage fixed in a way that never moves `$SRC`'s mtime, would otherwise
  leave `status` naming a build nobody can retract beside a binary it calls
  `(built)`. So `cmd_up` removes the log on the branch where it does NOT
  build: every other line of `status` reports current state, and this one must
  too.

  **Finding the reason in a swiftc log is subtraction, not a pattern.** The
  message comes first and its source excerpt after, so `tail -1` reports
  `951 |  }`. An unanchored match for `error:` finds the excerpt's own caret
  line, or one of the nine lines in `pet.swift` that contain that text — the
  `moodRank`/`moodTTL` tables and the mood-wording table. And a column anchor
  does not save it: swiftc right-aligns each excerpt's line number to the width
  of the WHOLE FILE, so in a four-digit source every quoted line from 1000 up
  starts at column 0 too, and all nine sit up there. (The line count
  is deliberately not written down here — it moves with every change, and what
  the argument needs is only that the file is over a thousand lines.) What every excerpt line
  does carry is the ` | ` gutter, so the headline drops those and takes the
  first `error:` among what remains.

  **The gutter filter could not be shown load-bearing, and the fixture that
  tried is committed anyway.** `swiftc` emits NO warnings once it has an error,
  so a failed build's log is always one diagnostic followed by its own excerpt —
  and `grep -m1` therefore reaches the real message before any excerpt line,
  filter or no filter. Two constructions were tried, both siting a warning on
  the `moodTTL` row so its excerpt would precede the error; the compiler printed
  no warning either time. The filter stays because it costs nothing and another
  compiler mode may order things differently, but `run-build-gate.sh` labels the
  assertion covering it a negative control rather than pretending otherwise.
  What the fixture DOES pin is the `tail -1` mistake, which reds two
  assertions.

  A hand-written fake `swiftc` is why two of these shipped green: the fixture
  put its error on the last line, which the real compiler never does. Fake the
  interface, never the output format — capture that from one real run.

  **A failed build gets three things right, and each of them is a separate
  branch.** It must not corrupt the binary: `compile()` writes `swiftc`'s
  output to a `$$`-suffixed staging name in `bin/` and renames on zero exit,
  because a compile killed partway through the old in-place write left a
  truncated 0755 file with an mtime newer than `$SRC` — exactly what the
  rebuild gate reads as current, so nothing rebuilt it, `status` called it
  `(built)`, and the install was wedged with no path back. A `$$` name rather
  than a lock: concurrent session starts after a plugin update then build their
  own copies of the same source and the last rename wins, which is harmless,
  where a lock is a second wedgeable mutex bought to save CPU in a window that
  opens once per release. It must not empty the desktop: the `pkill` runs only
  on the branch where `cmd_build` SUCCEEDED, since a failure returns before
  `launch_once` is ever reached and nothing puts a pet back — and `rename()`
  over a running executable succeeds where a write returns `ETXTBSY`, so
  clearing the path first buys nothing anyway. And it must not repeat: a
  `$BUILDLOG` newer than `$SRC` means this exact source has already been tried,
  and without that test a source that compiles for the author and not on this
  machine burns a full `swiftc -O` inside the 30s hook timeout on every session
  start, forever, and still ends with no pet. That third test is why the
  log-retracting branch is now an explicit `elif` on "present AND current"
  rather than a bare `else`: the `else` of the widened condition also catches
  "needs a build, already failed", and deleting the reason there is deleting
  the only thing that stops the loop. The test reads "non-empty AND newer",
  never "newer" alone — the empty half is the interrupted-build wedge above.

  `tools/run-build-gate.sh` pins all three of those, and takes
  `PERCHLING_PET_SH` so it can be shown to FAIL: against the pre-fix
  script it goes red on `pet-survives-failed-build` and `no-rebuild-loop`.
  `empty-marker-does-not-wedge` pins the staged log from the other side — an
  empty marker newer than the source must not stop a rebuild — by reproducing
  the artifact state directly rather than killing a live `swiftc`: the kill's
  timing belongs to the machine, the state it leaves does not.
  Only those two discriminate — `binary-untouched`, `reason-recorded` and
  `no-staging-debris` pass against that mutant too, because `swiftc` writes no
  output at all on a parse error, and they are negative controls rather than
  coverage. Its mtimes are set with `touch -t`, never by writing the file: the
  first version let `cc`, `touch` and `swiftc` land inside the same second and
  `-nt` then answered differently run to run, which produced three verdicts
  from three runs and none of them about the code.
- **Only `cmd_up` launches the pet, and of the hook events only `SessionStart`
  reaches it.** Everything else — `UserPromptSubmit`, `PostToolBatch`, `Stop`,
  `StopFailure`, `PreToolUse`, `PermissionRequest`, `Notification` — runs
  `state.sh`, which writes the global state file and the session refcount and
  starts nothing. So a pet
  killed mid-session by `pet.sh stop`, by the menu's Quit, or by a crash does
  NOT come back on the next prompt: it comes back when a new session starts, or
  from `pet.sh up`, `pet.sh enable` or `pet.sh wake`, each of which calls
  `cmd_up` when nothing is running. This is easy to get backwards — and was, in
  advice given to the user — because the next prompt visibly does re-stamp
  `sessions/<sid>`, so the refcount returns without the process.
- **Every script here must be LF, and `.gitattributes` is the only thing holding
  that.** Git for Windows installs with `core.autocrlf=true`, the marketplace
  clone honours it, and bash treats the CR as part of the token: a CRLF
  `state.sh` fails at `exit 0<CR>` on its platform gate under Git Bash (and at
  `case "$payload" in<CR>` on a Mac, measured on bash 3.2), and a CRLF `pet.sh`
  shrugs off `set -u<CR>` as an invalid option and dies at its first function
  definition — both exit 2 before any platform-aware line runs. Exit 2 is the
  one status a hook must never return by accident: on `UserPromptSubmit` it
  blocks and erases the prompt, so a CRLF install on Windows does not go quiet
  — it eats every prompt. The dying `state.sh`
  also runs a few lines first and leaves a directory literally named
  `perchling<CR><CR>` under the config dir. `* text=auto eol=lf` pins every text
  file, and the two hook scripts carry the note at their top. An attribute added
  later renormalises nothing an existing clone already has — `git pull` rewrites
  only the files the pulled commits touch — so an install cloned before the
  attribute keeps CRLF in every untouched file until it is removed and re-added,
  and any future fix to line endings must touch the scripts it means to repair.
- **Both writers of `sessions/<sid>` set `umask 077`, and only the second one
  used to.** `pet.sh up` runs first at `SessionStart`: it creates the runtime
  home, `sessions/` and `owners/`, writes the session file with the project
  path, and launches the overlay, which creates directories of its own. Under
  the hook's inherited umask (022 on a stock Mac) that left 755 directories and
  a 644 session file until `state.sh` rewrote it, against `PRIVACY.md`'s
  owner-only promise. `run-prune-checks.sh` runs `up` under `umask 022` and
  asserts 600. `mkdir -p` never tightens a directory that already exists, so an
  install created before the fix keeps 755 directories; `cmd_up` therefore
  `chmod 700`s the runtime home on every start, which closes everything below
  it without walking the tree. The same harness starts from a 755 home and
  asserts 700.
- **Off macOS the hooks stay silent and a person gets told.** `up` and `down`
  are what the hooks run, so they exit 0 without a word everywhere `bash`
  runs them; the next bullet is where it does not. `status`, `stop`,
  `disable`, `enable`, `wake` and `build` are someone asking. Without the
  fence, `disable` writes its flag and says so,
  `enable` announces a start that `cmd_up` then skips, `stop` reports stopping
  a pet that never existed, and `build` refuses but leaves a runtime home and a
  failure log. The dispatch refuses all six with one stderr line and exit 1,
  before anything is written. Both gates test `$OSTYPE` rather than `uname`: a
  builtin costs `state.sh` no fork on every prompt, and bash keeps an `OSTYPE`
  it inherits from the environment (measured on 3.2), which is how
  `run-toggle-checks.sh` and `run-state-checks.sh` stand in for Windows with
  `OSTYPE=msys` — each dies as infra if its bash will not take the fake. A fake
  `uname` on `PATH` did the same job and lost on the fork. Nothing tells an
  off-macOS user at session start that the plugin is inert: the one channel
  that would reach them without reading as a hook error, a `SessionStart`
  `systemMessage`, has never been observed on a Windows host.
- **`PreToolUse` and `PermissionRequest` carry `"onFailure": "continue"`, because
  on Windows an unset one can block the user.** Without Git Bash, Claude Code
  runs a shell-form hook in PowerShell, and from 2.1.299 a `PreToolUse` or
  `PermissionRequest` hook that then fails refuses the action, as does
  `PreSkillShellCommand`, which arrived in 2.1.332. `bash` missing there would
  block every question and plan and deny every permission prompt, before the
  `$OSTYPE` gate could run. That outcome is from Claude Code's hooks reference,
  not from a Windows run. The field exists
  from 2.1.295 and is harmless before it: on 2.1.118, the oldest CLI whose
  runtime loads this file, and on 2.1.294 every hook a probe turn reaches still
  fired with the field present, while a bogus event key on 2.1.118 silenced
  them all. On 2.1.353 `block` refused a question whose hook exited 1 and
  `continue` let it through, so the plugin loader does read the field.
  `run-release-checks.sh` holds it on all three events, and refuses `block` on
  any event: a failure on `UserPromptSubmit` would then stop the prompt.
