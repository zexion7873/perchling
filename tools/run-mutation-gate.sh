#!/usr/bin/env bash
# The harnesses guard the code; this guards the harnesses. This repo has
# shipped green assertions that tested nothing at least four times, twice in
# one afternoon — so a CI that only runs the harnesses would have passed every
# one of those. Each case here generates a mutant from HEAD carrying a defect
# a harness exists to catch, and asserts the harness goes RED against it.
#
# Mutants are generated fresh with a textual replacement, never committed as
# copies (copies drift from HEAD silently). Two guards per case, both learned
# the hard way: the anchor must be FOUND (a replacement that matches nothing
# tests the clean tree and passes forever), and the output must DIFFER.
#
# Runs locally exactly as it runs in CI: bash tools/run-mutation-gate.sh
set -u
cd "$(dirname "$0")/.."

SCRATCH=$(mktemp -d) || exit 1
trap 'rm -rf "$SCRATCH"' EXIT

pass=0; fail=0

mutate() { # mutate <src> <out> <old> <new>  -> 0 ok, 2 anchor missing
  python3 - "$1" "$2" "$3" "$4" <<'PY'
import io, sys
src, out, old, new = sys.argv[1:5]
s = io.open(src, encoding="utf-8").read()
if old not in s: sys.exit(2)
io.open(out, "w", encoding="utf-8").write(s.replace(old, new, 1))
PY
}

gate() { # gate <name> <src> <envvar> <harness> <old> <new>
  local name="$1" src="$2" envvar="$3" harness="$4" old="$5" new="$6"
  local out="$SCRATCH/$name.${src##*.}"
  if ! mutate "$src" "$out" "$old" "$new"; then
    echo "FAIL $name: anchor not found in $src — this case is testing the clean tree"
    fail=$((fail + 1)); return
  fi
  if cmp -s "$src" "$out"; then
    echo "FAIL $name: mutation left $src unchanged"
    fail=$((fail + 1)); return
  fi
  env "$envvar=$out" bash "$harness" > "$SCRATCH/$name.log" 2>&1
  local rc=$?
  if [ "$rc" -eq 0 ]; then
    echo "FAIL $name: $harness stayed GREEN against this mutant"
    sed 's/^/    /' "$SCRATCH/$name.log" | tail -5
    fail=$((fail + 1)); return
  fi
  # Exit 2 is this repo's "skipped, not run" convention. A harness that refused
  # to run proves nothing about the mutant — counting it as a catch is how the
  # first CI run passed mirror-without-consent on a runner where the pose
  # harness had skipped under Reduce Motion.
  if [ "$rc" -eq 2 ]; then
    echo "FAIL $name: $harness SKIPPED (exit 2) — nothing was tested"
    sed 's/^/    /' "$SCRATCH/$name.log" | tail -3
    fail=$((fail + 1)); return
  fi
  # A nonzero exit alone is not a catch: every harness's infra guard also
  # exits 1, before any assertion runs. A broken toolchain once turned all
  # nine harnesses into preflight deaths and this gate reported "10 caught,
  # 0 escaped". Count what came back, not what the exit code implies.
  local red; red=$(grep -c '^FAIL\|^  FAIL' "$SCRATCH/$name.log" 2>/dev/null)
  if [ "${red:-0}" -eq 0 ]; then
    echo "FAIL $name: $harness exited $rc with no red assertion — infra died before testing"
    sed 's/^/    /' "$SCRATCH/$name.log" | tail -5
    fail=$((fail + 1)); return
  fi
  echo "ok   $name (harness went red: $red assertions)"
  pass=$((pass + 1))
}

# --- release manifests (cheapest of all, first) -------------------------------
# These run in milliseconds and guard the one line that actually reaches an
# install, so they report before anything compiles.

gate manifest-unparseable plugin/.claude-plugin/plugin.json PERCHLING_PLUGIN_JSON tools/run-release-checks.sh \
  '  "license": "MIT",' \
  '  "license": "MIT"'

# The anchor is the version line's SHAPE, so it survives every 1.x release and
# needs one edit at 2.0.0 — at which point mutate() reports "anchor not found"
# and this case fails loudly rather than passing against a clean tree.
gate version-goes-backwards plugin/.claude-plugin/plugin.json PERCHLING_PLUGIN_JSON tools/run-release-checks.sh \
  '"version": "1.' \
  '"version": "0.'

# plugin.json and marketplace.json carry two copies of one description, and
# they have drifted before: one promised half a megabyte while the other
# promised a megabyte. Nothing held them together until the check this reds.
gate description-drift .claude-plugin/marketplace.json PERCHLING_MARKETPLACE_JSON tools/run-release-checks.sh \
  'no Electron.' \
  'no Electron!'

# The six-space indent is LOAD-BEARING. `"name": "perchling"` occurs twice in
# marketplace.json and mutate() replaces only the first; the top-level one is
# never read by the harness, so the naive anchor leaves it 6 passed, 0 failed
# and this case reports a false "stayed GREEN".
gate name-drift .claude-plugin/marketplace.json PERCHLING_MARKETPLACE_JSON tools/run-release-checks.sh \
  '      "name": "perchling",' \
  '      "name": "perchling-pet",'

# version-goes-backwards cannot reach the semver regex: 0.16.0 satisfies it and
# reds the comparison instead. A leading zero is the shape that fails the regex
# while still comparing forward (01.16.0 parses as [1,16,0] >= [1,15,1]), so
# this is the only one of the five that discriminates that branch.
gate version-not-semver plugin/.claude-plugin/plugin.json PERCHLING_PLUGIN_JSON tools/run-release-checks.sh \
  '"version": "1.' \
  '"version": "01.'

# --- shell layer (cheap, first) ----------------------------------------------

gate sid-shape-unchecked plugin/scripts/state.sh PERCHLING_STATE_SH tools/run-state-checks.sh \
  '  case "$sid" in '"''"'|*[!A-Za-z0-9_-]*) sid= ;; esac' \
  '  :'

# The argument path unchecked: `pet.sh down '../../x'` reaches `rm -f` with the
# path the caller typed, two levels above sessions/.
gate sid-arg-unchecked plugin/scripts/pet.sh PERCHLING_PET_SH tools/run-prune-checks.sh \
  '  case "$1" in *[!A-Za-z0-9_-]*) ;; *) printf '"'"'%s'"'"' "$1" ;; esac' \
  '  printf '"'"'%s'"'"' "$1"'

# The owner's start time left out: a recycled pid keeps a force-quit session's
# row up for the whole staleness hour, the bug #166 names.
gate owner-start-unrecorded plugin/scripts/pet.sh PERCHLING_PET_SH tools/run-prune-checks.sh \
  "    printf '%s\\n%s' \"\$owner\" \"\$started\"" \
  "    printf '%s' \"\$owner\""

gate prune-never-retires plugin/scripts/pet.sh PERCHLING_PET_SH tools/run-prune-checks.sh \
  '  find "$SESSIONS" -maxdepth 1 -type f -mmin +60 -exec rm -f {} + 2>/dev/null' \
  '  :'

# An upgraded install keeps the last prompt or reply an older release left in
# `say`, forever, after the privacy policy says it is gone.
gate retired-say-kept plugin/scripts/pet.sh PERCHLING_PET_SH tools/run-prune-checks.sh \
  '  rm -f "$ROOT/say"' \
  '  :'

# SessionStart writes the session file before state.sh ever runs, so without
# this the project path sits world-readable under the hook's default umask.
gate up-session-world-readable plugin/scripts/pet.sh PERCHLING_PET_SH tools/run-prune-checks.sh \
  'umask 077' \
  ':'

gate up-home-left-open plugin/scripts/pet.sh PERCHLING_PET_SH tools/run-prune-checks.sh \
  'chmod 700 "$ROOT" 2>/dev/null' \
  ':'

# Auto-compaction mid-turn writes idle over running, and the pose stops while the CLI works.
gate compaction-resets-mood plugin/scripts/pet.sh PERCHLING_PET_SH tools/run-prune-checks.sh \
  'if [ "$src" != compact ] || [ -z "$(find "$SESSIONS/$sid" -mmin -60 2>/dev/null)" ]; then' \
  'if :; then'

# Every start with a payload keeps the old mood: a resumed session wakes on a stale waiting.
gate start-keeps-mood plugin/scripts/pet.sh PERCHLING_PET_SH tools/run-prune-checks.sh \
  'if [ "$src" != compact ] || [ -z "$(find "$SESSIONS/$sid" -mmin -60 2>/dev/null)" ]; then' \
  'if [ -z "$src" ] || [ -z "$(find "$SESSIONS/$sid" -mmin -60 2>/dev/null)" ]; then'

# A compaction keeps an hour-old file unwritten: the prune in the same call deletes it and its owner.
gate compaction-ignores-age plugin/scripts/pet.sh PERCHLING_PET_SH tools/run-prune-checks.sh \
  'if [ "$src" != compact ] || [ -z "$(find "$SESSIONS/$sid" -mmin -60 2>/dev/null)" ]; then' \
  'if [ "$src" != compact ] || [ ! -e "$SESSIONS/$sid" ]; then'

# A compaction for a session with no file writes none, and the owner loop retires the owner just written.
gate compaction-skips-unwritten plugin/scripts/pet.sh PERCHLING_PET_SH tools/run-prune-checks.sh \
  'if [ "$src" != compact ] || [ -z "$(find "$SESSIONS/$sid" -mmin -60 2>/dev/null)" ]; then' \
  'if [ "$src" != compact ]; then'

# A hook killed mid-write keeps its caption on disk in a temp nothing reads,
# for good.
gate orphan-temp-kept plugin/scripts/pet.sh PERCHLING_PET_SH tools/run-prune-checks.sh \
  "  find \"\$ROOT\" -maxdepth 1 -type f -name '.sess.*' -mmin +60 -exec rm -f {} + 2>/dev/null" \
  '  :'

# The umask reads as noise in a hot path: every session file goes back to
# world-readable, carrying a quote of the user's prompt.
gate session-file-world-readable plugin/scripts/state.sh PERCHLING_STATE_SH tools/run-state-checks.sh \
  'umask 077' \
  ':'

# A global caption written back "for the fallback": it outlives every session
# and is never deleted.
gate caption-outlives-session plugin/scripts/state.sh PERCHLING_STATE_SH tools/run-state-checks.sh \
  '  # Written LAST, because line 3 is the caption' \
  '  [ -n "$snippet" ] && printf '"'%s'"' "$snippet" > "$d/say"
  # Written LAST, because line 3 is the caption'

# The platform gate opened: every prompt on Windows or Linux writes a runtime
# home for a pet that cannot exist there, and nothing errors.
gate hook-gate-open plugin/scripts/state.sh PERCHLING_STATE_SH tools/run-state-checks.sh \
  '[[ $OSTYPE == darwin* ]] || exit 0' \
  '[[ $OSTYPE == * ]] || exit 0'

# The same gate on SessionStart: cmd_up past it creates the sessions directory
# and tries a build that can only fail.
gate up-gate-open plugin/scripts/pet.sh PERCHLING_PET_SH tools/run-toggle-checks.sh \
  '  macos || exit 0
  [ -e "$ROOT/disabled" ] && exit 0' \
  '  [ -e "$ROOT/disabled" ] && exit 0'

# The fence gone: off macOS the six commands a person types answer for a pet
# that does not exist, `disable` writing its flag and saying so.
gate fence-missing plugin/scripts/pet.sh PERCHLING_PET_SH tools/run-toggle-checks.sh \
  'if ! macos; then' \
  'if false; then'

# cmd_up refuses on the same flag cmd_enable is there to clear, so an enable
# that stops clearing it prints its line, exits 0, and starts nothing — the
# exact "enable does nothing" report, with no error anywhere.
gate enable-honours-disabled plugin/scripts/pet.sh PERCHLING_PET_SH tools/run-toggle-checks.sh \
  '  rm -f "$ROOT/disabled"' \
  '  :'

# The guard, not the block: `  if [ -e "$ROOT/disabled" ]; then` occurs once
# (cmd_up spells its own test `[ -e "$ROOT/disabled" ] && exit 0`). Without it,
# wake writes the marker and reports success on an install the user turned off.
gate wake-ignores-disabled plugin/scripts/pet.sh PERCHLING_PET_SH tools/run-toggle-checks.sh \
  '  if [ -e "$ROOT/disabled" ]; then' \
  '  if false; then'

# The lie ac98cee removed, restored. cmd_up backgrounds the launch and exits, so
# a leaked fresh lock stops the pet with nobody able to see it; the only thing
# that can be right here is the wording, and nothing pinned it.
gate wake-claims-success plugin/scripts/pet.sh PERCHLING_PET_SH tools/run-toggle-checks.sh \
  "  echo \"perchling waking — 'pet.sh status' says whether it came up\"" \
  '  echo "perchling awake"'

# cmd_up is the only other thing that creates $ROOT and it starts with
# `macos || exit 0`, so on a fresh install `disable` announced success while its
# touch failed to stderr and the next session start launched the pet anyway.
gate disable-needs-no-home plugin/scripts/pet.sh PERCHLING_PET_SH tools/run-toggle-checks.sh \
  '  mkdir -p "$ROOT"
  touch "$ROOT/disabled"' \
  '  touch "$ROOT/disabled"'

gate rebuild-loop plugin/scripts/pet.sh PERCHLING_PET_SH tools/run-build-gate.sh \
  '  if { [ ! -x "$BIN" ] || [ "$SRC" -nt "$BIN" ]; } && { [ ! -s "$BUILDLOG" ] || [ ! "$BUILDLOG" -nt "$SRC" ]; }; then' \
  '  if { [ ! -x "$BIN" ] || [ "$SRC" -nt "$BIN" ]; }; then'

# The other direction on the same line: a gate that honours an EMPTY log as a
# recorded failure lets a compile killed midway (empty log newer than source)
# block every future rebuild, silently.
gate empty-log-blocks-rebuild plugin/scripts/pet.sh PERCHLING_PET_SH tools/run-build-gate.sh \
  '  if { [ ! -x "$BIN" ] || [ "$SRC" -nt "$BIN" ]; } && { [ ! -s "$BUILDLOG" ] || [ ! "$BUILDLOG" -nt "$SRC" ]; }; then' \
  '  if { [ ! -x "$BIN" ] || [ "$SRC" -nt "$BIN" ]; } && [ ! "$BUILDLOG" -nt "$SRC" ]; then'

# LAST-match sid extraction: a well-formed UUID inside a nested payload object
# takes the refcount filename from the real session. The shape check cannot
# see this — the ghost id is a perfectly shaped UUID — so only the routing
# assertion catches it.
gate sid-misrouted plugin/scripts/state.sh PERCHLING_STATE_SH tools/run-state-checks.sh \
  "    *'\"session_id\"'*) sid=\${payload#*'\"session_id\"'}; sid=\${sid#*'\"'}; sid=\${sid%%'\"'*} ;;" \
  "    *'\"session_id\"'*) sid=\$(printf '%s' \"\$payload\" | sed -n 's/.*\"session_id\"[[:space:]]*:[[:space:]]*\"\\([^\"]*\\)\".*/\\1/p' | head -1) ;;"

# The same last-match regression on the waiting detail: a "tool_name" inside
# tool_input wins over the CLI's own, and the bubble names a tool the payload
# chose. Cosmetic where the sid was structural, but the same one-character
# review slip (# to ##).
gate tool-misrouted plugin/scripts/state.sh PERCHLING_STATE_SH tools/run-state-checks.sh \
  "      *'\"tool_name\"'*) tool=\${payload#*'\"tool_name\"'}" \
  "      *'\"tool_name\"'*) tool=\${payload##*'\"tool_name\"'}"

# The carry-forward dropped: on a terminal host one permission decision fires
# PermissionRequest and then Notification, and the second write blanks the
# detail the first just recorded — the feature works in every test that fires
# one hook and fails on the host that fires two.
gate tool-detail-blanked plugin/scripts/state.sh PERCHLING_STATE_SH tools/run-state-checks.sh \
  '    if [ "${1:-}" = waiting ] && [ -z "$tool" ]; then
      tool="$prev4"
    fi' \
  '    :'

# The prompt read from any event: a tool batch carrying an Agent call's brief
# in tool_input captions the bubble with it and ticks the odometer, because the
# greedy sed takes the last "prompt" in the blob wherever it sits. The same
# gate is what keeps a session cron's prompt out of the bubble on a Stop whose
# final message has no text (the reply-absent case); the done branch's own
# reset used to cover that and was retired as a second guard on one path.
gate prompt-read-from-any-event plugin/scripts/state.sh PERCHLING_STATE_SH tools/run-state-checks.sh \
  '  if [ "$event" = UserPromptSubmit ]; then' \
  '  if true; then'

# The count read in bash's default base: a line 5 of `08` is octal, and the
# hook errors to stderr and exits non-zero.
gate odometer-reads-octal plugin/scripts/state.sh PERCHLING_STATE_SH tools/run-state-checks.sh \
  '    [ -n "$turn" ] && turns=$((10#${prev5:-0} + 1))' \
  '    [ -n "$turn" ] && turns=$((${prev5:-0} + 1))'

# The odometer counts machinery: drop the snippet guard and every running
# hook increments — tool batches, task notifications — so the tray reports a
# session ridden ten times harder than its human ever asked.
gate odometer-counts-machinery plugin/scripts/state.sh PERCHLING_STATE_SH tools/run-state-checks.sh \
  '    [ "${1:-}" = running ] && [ -n "$snippet" ] && turn=1' \
  '    [ "${1:-}" = running ] && turn=1'

# The autopsy arm forgotten: StopFailure still flips the mood, but the bubble
# keeps whatever it last said while the CLI's own error text sits unread in
# the payload — the pet frowns and refuses to say why, with every other state
# line green.
gate error-autopsy-forgotten plugin/scripts/state.sh PERCHLING_STATE_SH tools/run-state-checks.sh \
  '  if [ "${1:-}" = done ] || [ "${1:-}" = error ]; then' \
  '  if [ "${1:-}" = done ]; then'

# The BRE-shaped body: every reply that quotes anything shrinks to the words
# before its first quote mark.
gate reply-stops-at-escaped-quote plugin/scripts/state.sh PERCHLING_STATE_SH tools/run-state-checks.sh \
  "          | sed -nE '1s/^[[:space:]]*:[[:space:]]*\"(([^\"\\]|\\\\.)*).*/\\1/p' \\" \
  "          | sed -nE '1s/^[[:space:]]*:[[:space:]]*\"([^\"]*).*/\\1/p' \\"

# Demanding the closing quote reads as tidying the regex, and silences every
# reply long enough that dd's one read ends inside it.
gate reply-needs-closing-quote plugin/scripts/state.sh PERCHLING_STATE_SH tools/run-state-checks.sh \
  "          | sed -nE '1s/^[[:space:]]*:[[:space:]]*\"(([^\"\\]|\\\\.)*).*/\\1/p' \\" \
  "          | sed -nE '1s/^[[:space:]]*:[[:space:]]*\"(([^\"\\]|\\\\.)*)\".*/\\1/p' \\"

# One extra # takes the LAST key, and the caption goes to whatever embedded
# object serialised after the CLI's own — the sid's ghost-row bug, in the bubble.
gate reply-takes-last-match plugin/scripts/state.sh PERCHLING_STATE_SH tools/run-state-checks.sh \
  "        reply=\${payload#*'\"last_assistant_message\"'}" \
  "        reply=\${payload##*'\"last_assistant_message\"'}"

# background_tasks ignored: a turn that handed its work to agents shouts done
# while they are still working.
gate background-tasks-ignored plugin/scripts/state.sh PERCHLING_STATE_SH tools/run-state-checks.sh \
  "*'\"type\":\"workflow\"'*) mood=running ;;" \
  "*'\"type\":\"workflow\"'*) : ;;"

# The global state file written from \$1: foldMoods folds it, so the face still
# says done for its leash while the row says running.
gate state-file-from-arg plugin/scripts/state.sh PERCHLING_STATE_SH tools/run-state-checks.sh \
  "  printf '%s' \"\$mood\" > \"\$d/.state.\$\$\"" \
  "  printf '%s' \"\${1:-idle}\" > \"\$d/.state.\$\$\""

# A denylist: every label the CLI adds later (dream, memory import) silently
# swallows done.
gate background-denylist plugin/scripts/state.sh PERCHLING_STATE_SH tools/run-state-checks.sh \
  "*'\"type\":\"subagent\"'*|*'\"type\":\"workflow\"'*) mood=running ;;" \
  "*'\"type\":\"shell\"'*) ;; *'\"type\":'*) mood=running ;;"

# An idle agent-team teammate promoted: every lead Stop reads running while the
# team exists, and done never shows.
gate teammate-promoted plugin/scripts/state.sh PERCHLING_STATE_SH tools/run-state-checks.sh \
  "*'\"type\":\"workflow\"'*) mood=running ;;" \
  "*'\"type\":\"workflow\"'*|*'\"type\":\"teammate\"'*) mood=running ;;"

# A long-running cloud session promoted: the same, for as long as it lives.
gate cloud-session-promoted plugin/scripts/state.sh PERCHLING_STATE_SH tools/run-state-checks.sh \
  "*'\"type\":\"workflow\"'*) mood=running ;;" \
  "*'\"type\":\"workflow\"'*|*'\"type\":\"cloud session\"'*) mood=running ;;"

# The odometer keyed on the rewritten mood: every Stop with an agent running
# counts as a typed prompt.
gate turn-keyed-on-mood plugin/scripts/state.sh PERCHLING_STATE_SH tools/run-state-checks.sh \
  '    [ "${1:-}" = running ] && [ -n "$snippet" ] && turn=1' \
  '    [ "$mood" = running ] && [ -n "$snippet" ] && turn=1'

# A failed turn hidden behind its agents: StopFailure's error read as running.
gate error-promoted plugin/scripts/state.sh PERCHLING_STATE_SH tools/run-state-checks.sh \
  '  if [ "$mood" = done ]; then
    case "$payload" in' \
  '  if [ "$mood" = done ] || [ "$mood" = error ]; then
    case "$payload" in'

# The slice left open: a key serialised after session_crons decides the mood.
gate background-slice-unbounded plugin/scripts/state.sh PERCHLING_STATE_SH tools/run-state-checks.sh \
  "; bg=\${bg%%'\"session_crons\"'*}" \
  ''

# A refresh that never runs is the pre-record behaviour restored for every
# pet: picked copies frozen at pick time while the shipped art moves on —
# the exact user report (#103) this loop exists to close.
gate library-never-refreshed plugin/scripts/pet.sh PERCHLING_PET_SH tools/run-library-refresh.sh \
  '    cp "$src" "$ROOT/.pet.$$" 2>/dev/null && mv -f "$ROOT/.pet.$$" "$lib" 2>/dev/null &&
      cp "$src" "$ROOT/.snap.$$" 2>/dev/null && mv -f "$ROOT/.snap.$$" "$snap" 2>/dev/null' \
  '    :'

# The pristine guard is the one line between "refresh" and "clobber a
# hand-tuned pet" — the loss the whole snapshot mechanism exists to prevent,
# and removing it reads in review like simplifying a redundant cmp.
gate library-clobbers-edits plugin/scripts/pet.sh PERCHLING_PET_SH tools/run-library-refresh.sh \
  '    cmp -s "$lib" "$snap" || continue' \
  '    :'

# The heal arm is the kill-window insurance: without it a refresh killed
# between its two writes leaves copy != snapshot, which reads as a user edit,
# and that pet silently freezes forever.
gate library-heal-removed plugin/scripts/pet.sh PERCHLING_PET_SH tools/run-library-refresh.sh \
  '      cmp -s "$src" "$snap" || { cp "$src" "$ROOT/.snap.$$" 2>/dev/null && mv -f "$ROOT/.snap.$$" "$snap" 2>/dev/null; }' \
  '      :'

# --- swift layer -------------------------------------------------------------

gate eyes-box-overflows plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-manifest-checks.sh \
  'b[0] <= dims.w - b[2], b[1] <= dims.h - b[3] else {' \
  'b[0] + b[2] <= dims.w, b[1] + b[3] <= dims.h else {'

# Without the palette guard, the CR/LF fixture is not "accepted": it traps in
# synthBlinkFrame (exit 133) — the byte fast path counted its row as 8 cells,
# the grapheme walk builds 7, and the eye box indexes the 8th.
gate crlf-palette-key plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-manifest-checks.sh \
  '        guard ch != "\r", ch != "\n" else {
            throw PetError("palette keys must not be CR/LF line-break characters")
        }' \
  '        _ = ch'

# Liveness decided from file mtime alone: an idle-but-open session (a long
# meeting) crosses the staleness cutoff beside a provably live owner, and the
# pet self-terminates 30 seconds later with only SessionStart able to bring
# it back.
gate live-owner-ignored plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-session-harness.sh \
  '            owners.insert(pid)
            live = true
            continue' \
  '            owners.insert(pid)'

# A clamp that never fires restores a saved origin onto a display that is no
# longer there — menu, tap and drag all unreachable.
gate stranded-restore-unclamped plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-session-harness.sh \
  '    guard !screens.contains(where: { $0.intersects(frame) }), let vf = home else { return nil }' \
  '    guard screens.isEmpty, let vf = home else { return nil }'

gate blank-frame-collapses plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-manifest-checks.sh \
  'frames.compactMap { $0.firstIndex { $0.contains { $0 != nil } } }.min()' \
  'frames.map { $0.firstIndex { $0.contains { $0 != nil } } ?? 0 }.min()'

# The scale bounds, dropped: 0.9 and 4.1 then load fine, and the failure the
# range exists for — a pet scaled to nothing or to four screens — arrives with
# no error anywhere, on a value the author probably fat-fingered.
gate scale-range-unguarded plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-manifest-checks.sh \
  'guard let n = s as? Double, (1.0...4.0).contains(n) else {' \
  'guard let n = s as? Double else {'

# The report regressed to the Int() cast: --validate calls 1.4 "@1x", which is
# the one report an author has about their own scale, wrong by up to a third.
gate scale-report-truncated plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-manifest-checks.sh \
  '            let scaleText = pet.scale == pet.scale.rounded()
                ? "\(Int(pet.scale))" : "\(pet.scale)"' \
  '            let scaleText = "\(Int(pet.scale))"'

# pid 0 and -1 accepted as owners: kill(0, 0) and kill(-1, 0) both succeed,
# so a corrupt record is alive forever and the idle-quit never fires.
gate owner-pid-zero-trusted plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-session-harness.sh \
  '    guard let first = lines.first, let pid = pid_t(first), pid > 1 else { return nil }' \
  '    guard let first = lines.first, let pid = pid_t(first), pid != 1 else { return nil }'

# The recorded start ignored: a recycled pid is the owner it never was.
gate owner-start-ignored plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-session-harness.sh \
  '    if let want = r.start, let t = started(r.pid), lstartUTC(t) != want { return false }' \
  '    if let want = r.start, let t = started(r.pid), lstartUTC(t) != want { _ = want }'

# The slug uncapped: a 300-character name makes moveItem fail with
# ENAMETOOLONG, and every pick ends in a bare beep.
gate slug-uncapped plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-session-harness.sh \
  '    while out.utf8.count > SLUG_MAX_BYTES { out.removeLast() }' \
  '    while false { out.removeLast() }'

# A cwd basename drawn raw: a folder named with an escape or a bidi override
# draws its tray row reversed or split.
gate cwd-label-raw plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-session-harness.sh \
  '    return r.cwd.map { stripControls(URL(fileURLWithPath: $0, isDirectory: true).lastPathComponent) }' \
  '    return r.cwd.map { URL(fileURLWithPath: $0, isDirectory: true).lastPathComponent }'

# A pets/ filename drawn raw in the menu.
gate pet-row-raw plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-session-harness.sh \
  '            return PetChoice(name: stripControls(url.deletingPathExtension().lastPathComponent),' \
  '            return PetChoice(name: url.deletingPathExtension().lastPathComponent,'

# The manifest size cap gone: a multi-hundred-MB pets/*.json is read and
# parsed whole on the main thread on every right-click.
gate manifest-size-uncapped plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-manifest-checks.sh \
  '        if let size = v.fileSize, size > MANIFEST_MAX_BYTES {' \
  '        if let size = v.fileSize, size < 0 {'

# The regular-file check gone: a FIFO at the path blocks the read forever.
gate manifest-fifo-read plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-manifest-checks.sh \
  '        guard v.isRegularFile == true else { throw PetError("\(url.path) is not a regular file") }' \
  '        guard v.isRegularFile != nil else { throw PetError("\(url.path) is not a regular file") }'

# The flag consumed by existence alone: removeItem is recursive, so a directory
# at <root>/wake goes with its contents on the next poll tick.
gate wake-flag-recursive plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-session-harness.sh \
  '    guard type == .typeRegular || type == .typeSymbolicLink else { return false }' \
  '    _ = type'

gate rescue-swallowed plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-session-harness.sh \
  '    try migrateLoosePet(root: root)' \
  '    try? migrateLoosePet(root: root)'

# An adopt that stops recording the pick-time bytes leaves cmd_up's refresh
# with no proof for any future pick — the machinery stays green while every
# new pick quietly re-ships the frozen-at-pick-time bug.
gate adopt-records-nothing plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-session-harness.sh \
  '        try? fm.copyItem(at: src, to: snap)' \
  '        _ = snap'

gate nudge-never-fires plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-session-harness.sh \
  '    if wasLooking, nudged != display { return (true, display) }' \
  '    if false, nudged != display { return (true, display) }'

gate state-leash-unclamped plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-session-harness.sh \
  '        let ttl = min(moodTTL[s.mood] ?? 0, 300)' \
  '        let ttl = moodTTL[s.mood] ?? 0'

# The patience meter quietly removed: waitAge answers nil forever and every
# surface shows a bare "waiting for you…" — green everywhere except the one
# assertion that asks for the number.
gate wait-age-never-shows plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-session-harness.sh \
  '    return m >= 1 ? "\(m)m" : nil' \
  '    return nil'

# Friction dropped from the skid: the launch speed never bleeds, so a flick
# glides until the screen edge stops it — every release ends at a wall.
gate skid-friction-dropped plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-session-harness.sh \
  '    var dx = v.dx * SKID_DECAY, dy = v.dy * SKID_DECAY' \
  '    var dx = v.dx, dy = v.dy'

# The clamp keeps the axis speed it just cancelled: the pet pins itself
# against the screen edge at full velocity instead of running the wall.
gate skid-edge-keeps-speed plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-session-harness.sh \
  '    if cx != x { dx = 0; x = cx }' \
  '    if cx != x { x = cx }'

# The bubble's tool token admitted without reserving the age slot: the tool
# appears during the first minute and vanishes when the counter arrives —
# a status that changes width by the clock, on the half of the line that
# promises never to truncate.
gate bubble-budget-unreserved plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-session-harness.sh \
  '        if advances(withTool) + advances(" · 59m") <= STATUS_BUDGET { s = withTool }' \
  '        if advances(withTool) <= STATUS_BUDGET { s = withTool }'

# A captionless top session borrowing the next row's caption: the face reports
# one session while the bubble quotes another, with nothing saying so.
gate caption-borrowed plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-session-harness.sh \
  '            hideCaption ? "" : top.say ?? "")' \
  '            hideCaption ? "" : top.say ?? rows.lazy.compactMap { $0.say }.first ?? "")'

# "Hide prompts and replies" ticked and the caption drawn anyway: the one
# control that keeps a pasted secret off a shared screen does nothing (#163).
gate caption-hide-ignored plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-session-harness.sh \
  '            hideCaption ? "" : top.say ?? "")' \
  '            top.say ?? "")'

# The registry overruling done and error: a finished turn's news is wiped the
# moment the CLI goes idle, a few milliseconds after the Stop that announced it.
gate registry-lowers-done plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-session-harness.sh \
  '    guard mood == .running || mood == .waiting,
          let e, let status = e.status' \
  '    guard let e, let status = e.status'

# Any stamp wins, older or simultaneous: the CLI's previous word overrules the
# hook that just superseded it.
gate registry-older-stamp-wins plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-session-harness.sh \
  '          at.timeIntervalSince(stamp) > sameEvent else { return (mood, stamp) }' \
  '          true else { return (mood, stamp) }'

# A dead pid's entry kept: the registry file a crashed CLI left behind decides
# the mood of whoever reuses the session id.
gate registry-dead-pid-trusted plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-session-harness.sh \
  '        if let pid, !alive(pid_t(pid)) { continue }' \
  '        if let pid, !alive(pid_t(pid)) { _ = pid }'

# A status with no pid behind it trusted: nothing can show the writer is alive.
gate registry-unknown-pid-trusted plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-session-harness.sh \
  '        if pid != nil {
            e.status' \
  '        if true {
            e.status'

# A dialog the user opened (a picker, a settings panel) shouts "waiting for you"
# at the person who is already looking at it.
gate dialog-open-raises plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-session-harness.sh \
  '    case "waiting" where e.waitingFor.map({ $0 != "dialog open" }) ?? false: return (.waiting, at)' \
  '    case "waiting" where e.waitingFor != nil: return (.waiting, at)'

# The raise switched off: dialog-open-raises stays green against it, so the arm
# that exists to fire needs its own red.
gate raise-never-fires plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-session-harness.sh \
  '    case "waiting" where e.waitingFor.map({ $0 != "dialog open" }) ?? false: return (.waiting, at)' \
  '    case "waiting" where false: return (.waiting, at)'

# A long build decays to idle at 900s while the CLI still says busy.
gate busy-still-decays plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-session-harness.sh \
  'mood: !busy && now.timeIntervalSince(at) > ttl ? .idle : mood,' \
  'mood: now.timeIntervalSince(at) > ttl ? .idle : mood,'

# The state file counted as news when it only echoes a row: an approved
# permission keeps the face at waiting for the whole tool, registry or not.
gate state-echo-counted plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-session-harness.sh \
  '        echo = live.contains { s.stamp.timeIntervalSince($0.stamp) <= sameEvent }' \
  '        echo = false'

# The echo rings: a wait the registry raised rings again when the Notification hook writes it 6s later.
gate echo-rings-twice plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-session-harness.sh \
  '        if !heard, m != prev, m == .waiting' \
  '        if m != prev, m == .waiting'

# Rows deduped too: a second session's permission prompt rings nothing while the first still waits.
gate rows-heard-too plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-session-harness.sh \
  '        let heard = key == "state" && live.contains { $0.mood == m }' \
  '        let heard = live.contains { $0.mood == m && $0.sid != key }'

# The state file never rings: a puppeteered wait with no row behind it goes silent.
gate state-never-rings plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-session-harness.sh \
  '        if !heard, m != prev, m == .waiting' \
  '        if key != "state", m != prev, m == .waiting'

# A crashed CLI's pid reused: its last busy holds a dead session's running row past the decay.
gate pid-reuse-trusted plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-session-harness.sh \
  '           lstartUTC(t) != want { continue }' \
  '           false { continue }'

# Every record with a procStart dropped: the CLI's word is never taken again.
gate procstart-always-differs plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-session-harness.sh \
  '           lstartUTC(t) != want { continue }' \
  '           true { continue }'

# An unreadable start time read as another process: one failed sysctl drops a live session's word.
gate unread-start-is-dead plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-session-harness.sh \
  'let t = started(pid_t(pid)),
           lstartUTC(t) != want' \
  'case let t = started(pid_t(pid)),
           t.map(lstartUTC) != want'

# A record from before procStart read as another process: an older CLI's sessions lose their word.
gate no-procstart-is-dead plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-session-harness.sh \
  'let want = obj["procStart"] as? String,' \
  'case let want = obj["procStart"] as? String ?? "",'

# The day unpadded: every start on the 1st to the 9th mismatches, and a live CLI is dropped.
gate lstart-day-unpadded plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-session-harness.sh \
  'String(format: "%2d %02d' \
  'String(format: "%d %02d'

# The day always space-led: every start on the 10th to the 31st mismatches.
gate lstart-day-double-spaced plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-session-harness.sh \
  'String(format: "%2d %02d' \
  'String(format: " %d %02d'

# A missing pid answers a start time of zero instead of none.
gate no-process-has-start plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-session-harness.sh \
  '    guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }' \
  '    guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return nil }'

# The kernel's start time misread: every live CLI looks like a reused pid.
gate start-time-misread plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-session-harness.sh \
  '    return info.kp_proc.p_starttime.tv_sec' \
  '    return info.kp_proc.p_starttime.tv_sec + 1'

gate mirror-without-consent plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-pose-harness.sh \
  'flipped: s.mirror && dragFacingLeft)' \
  'flipped: dragFacingLeft)'

# The shear stacked back onto a mirrored drag: every shipped pet mirrors its
# drag, so this mutant is the block that slides out of the face and swaps
# sides with the drag direction — on every pet, silently.
gate lean-stacks-on-mirrored-drag plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-pose-harness.sh \
  '        if seq?.kind == .drag, activePet.sequences[.drag]?.mirror == true { ln = 0 }' \
  '        '

# The carve-out widened to every drag: a direction-blind drag loses its only
# direction signal, and only the unmirrored control can see that.
gate lean-lost-on-unmirrored-drag plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-pose-harness.sh \
  '        if seq?.kind == .drag, activePet.sequences[.drag]?.mirror == true { ln = 0 }' \
  '        if seq?.kind == .drag { ln = 0 }'

# The unsorted walk: five defective moods, and an unsorted Dictionary picks a
# different one per process. The case asserts BOTH that eight runs agree and
# that they name `done`, the alphabetically first — agreement alone would let a
# lucky unsorted run pass.
gate moods-walk-unordered plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-manifest-checks.sh \
  'for (key, rows) in moodsRaw.sorted(by: { $0.key < $1.key }) {' \
  'for (key, rows) in moodsRaw {'

# No pet.json IS the built-in — removing the link is what `useBuiltIn` does — so
# the old behaviour described a healthy install as broken and put the format's
# only reference behind writing 460KB to disk first.
gate no-petjson-reports-broken plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-manifest-checks.sh \
  '        let useBuiltinText = argv.count < 3
            && (try? FileManager.default.attributesOfItem(atPath: installed.path)) == nil' \
  '        let useBuiltinText = false'

# The other direction on the same line. `fileExists` FOLLOWS the link, so a
# dangling pet.json reads as absent and gets answered with a cheerful OK about
# the built-in — a broken install reported as healthy.
gate dangling-petjson-masked plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-manifest-checks.sh \
  '(try? FileManager.default.attributesOfItem(atPath: installed.path)) == nil' \
  '!FileManager.default.fileExists(atPath: installed.path)'

# A shared manifest's name and unknown keys go to the reader's terminal raw, so
# an ESC in them can retitle the window or rewrite the report it sits in.
gate validate-name-raw plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-manifest-checks.sh \
  'print("OK: \(cleanName(pet.name))' \
  'print("OK: \(pet.name)'

# Same terminal, the error path: PetError quotes the offending key verbatim.
gate validate-error-raw plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-manifest-checks.sh \
  'invalid pet manifest: \(stripControls("\(error)"))' \
  'invalid pet manifest: \(error)'

# The art check globs examples/ with no override, so the one grid a mutant can
# reach is the placeholder embedded in pet.swift: one eye pixel reopened inside
# its outline is a hole the desktop shows through.
gate art-hole-unnoticed plugin/scripts/pet.swift PERCHLING_PET_SWIFT tools/run-art-checks.sh \
  '"bbbkwkbbbbkwkbbb",' \
  '"bbbk.kbbbbkwkbbb",'

# --- the expensive one, last -------------------------------------------------
# launch-race is ~34s; every cheap case above has already reported by the time
# this starts. The mutant is the UNESCAPED pattern, not the missing -x: a raw
# path in a regex makes running() blind under `cfg+test (1)` — the + becomes a
# quantifier — so the regex-safe-path scenario reds deterministically. The -x
# removal was tried here first and ESCAPED: probe-self-match detects it only
# when two concurrent pgreps happen to overlap, and on the run that decided
# this comment, none did. A gate case that fails only sometimes teaches people
# to re-run the gate, which is worse than not having the case.

gate binre-unescaped plugin/scripts/pet.sh PERCHLING_PET_SH tools/run-launch-race.sh \
  "BIN_RE=\$(printf '%s' \"\$BIN\" | sed 's/[][(){}.*+?^\$|\\\\]/\\\\&/g')" \
  'BIN_RE="$BIN"'

# The self-match probe evals running() out of pet.sh by sed. A legitimate
# refactor that makes the body delegate to a helper leaves the extraction
# callable but blind — every probe exits 127 into a clean "miss", and the
# assertion scores 0 hits among 8 verdicts having run no pgrep. Only the
# positive control (a stub genuinely live at $BIN must produce a HIT) can go
# red here: the delegated running() works fine inside pet.sh itself, so every
# launch scenario stays green against this mutant.
gate running-delegated plugin/scripts/pet.sh PERCHLING_PET_SH tools/run-launch-race.sh \
  'running() { pgrep -x -f "$BIN_RE" >/dev/null 2>&1; }' \
  'running() { __rn; }
__rn() { pgrep -x -f "$BIN_RE" >/dev/null 2>&1; }'

# `rmdir` refuses a non-empty directory, and the rename is the only thing that
# clears one it refused. Without it a stale lock with anything inside it wedges
# startup permanently — the reclaim runs, the `rmdir` fails silently, the
# re-`mkdir` fails, and every future session start returns having launched
# nothing. Only wedged-lock-cleared reaches the fallback: every other scenario's
# lock is absent, fresh, or empty, and an empty one `rmdir`s fine. The
# replacement keeps the `2>/dev/null` because the line above ends in `&&` — the
# mutant has to stay a valid right-hand side, not merely a different string.
# The expiry unrecorded: a visibility wait that ran out leaves no trace, and
# the next launched=2 is a guess again (#175).
gate launch-wait-expiry-unrecorded plugin/scripts/pet.sh PERCHLING_PET_SH tools/run-launch-race.sh \
  "        printf '%s pid=%s waited=%ss\\n' \"\$(date +%s)\" \"\$\$\" \"\$((waited / 10))\"" \
  "        :"

gate wedged-lock-never-cleared plugin/scripts/pet.sh PERCHLING_PET_SH tools/run-launch-race.sh \
  '      { rmdir "$lock" 2>/dev/null || mv "$lock" "$ROOT/.launch.wedged.$$" 2>/dev/null; }' \
  '      rmdir "$lock" 2>/dev/null'

# `.gitattributes` is the whole Windows story: without the pin, Git for Windows
# checks the hook scripts out CRLF and state.sh exits 2 on every prompt. The
# mutant keeps a valid attributes line rather than emptying the file, so what
# reds is the missing eol pin and not an unparseable one.
gate gitattributes-lf-pin-gone .gitattributes PERCHLING_GITATTRIBUTES tools/run-release-checks.sh \
  '*	text=auto eol=lf' \
  '*	text=auto'

# The pin can be intact while a CR reaches a tracked file anyway — a commit from
# a checkout older than the pin. One CR on the shebang is enough to make bash
# read `#!/bin/bash\r` and is the smallest mutant that proves the byte check
# runs; the pin assertion cannot see it, which is why these are two lines.
gate hook-script-carries-cr plugin/scripts/state.sh PERCHLING_STATE_SH tools/run-release-checks.sh \
  '#!/bin/bash' \
  $'#!/bin/bash\r'

# The README hero's `width=` and the GIF's own Logical Screen Descriptor are one
# fact written twice, and a browser handed the wrong one resamples pixel art
# into mush while still loading and animating — the failure a reviewer's eye is
# least likely to stop on. The anchor carries the src alongside the number so it
# cannot drift onto some other image's width; it does pin TODAY's number, so a
# deliberate hero resize breaks it and mutate() says "anchor not found" rather
# than quietly testing a clean tree.
gate readme-width-drifts README.md PERCHLING_README tools/run-release-checks.sh \
  'src="docs/moods.gif" width="600"' \
  'src="docs/moods.gif" width="640"'

# The icon renamed or moved while plugin.json keeps the old path: nothing an
# install can see breaks, and the directory listing quietly loses its picture.
gate icon-path-dangles plugin/.claude-plugin/plugin.json PERCHLING_PLUGIN_JSON tools/run-release-checks.sh \
  '"icon": "./.claude-plugin/icon.png"' \
  '"icon": "./.claude-plugin/icon-renamed.png"'

# The real defect is a script being RENAMED while hooks.json keeps the old name,
# which mutate() cannot stage — it edits text, it does not move files. Mutating
# the reference instead reaches the same assertion from the other side: a name in
# hooks.json with no file behind it. Only the first of eight state.sh references
# is replaced and that is enough, because the check collects a SET of paths and
# one unreachable member reds it.
gate hook-path-renamed plugin/hooks/hooks.json PERCHLING_HOOKS_JSON tools/run-release-checks.sh \
  '/scripts/state.sh' \
  '/scripts/state-renamed.sh'

# Unbraced, the skill's build fallback reaches the shell as `/scripts/pet.sh`.
gate skill-root-unbraced plugin/skills/draw-pet/SKILL.md PERCHLING_SKILL_MD tools/run-release-checks.sh \
  'bash "${CLAUDE_PLUGIN_ROOT}/scripts/pet.sh" build' \
  'bash "$CLAUDE_PLUGIN_ROOT/scripts/pet.sh" build'

# One type dropped from the exact-list matcher: that wait (here a usage-limit
# resume) never reaches the pet, and nothing else in the repo notices.
gate waiting-type-dropped plugin/hooks/hooks.json PERCHLING_HOOKS_JSON tools/run-release-checks.sh \
  '|quota_auto_resume_stale|quota_auto_resume_disabled",' \
  '|quota_auto_resume_stale",'

# One case per arm: a check that stopped reading any one would pass the others'.
gate prompt-failure-blocks plugin/hooks/hooks.json PERCHLING_HOOKS_JSON tools/run-release-checks.sh \
  '"timeout": 5
          }
        ]
      }
    ],
    "PreToolUse"' \
  '"timeout": 5,
            "onFailure": "block"
          }
        ]
      }
    ],
    "PreToolUse"'

gate pretooluse-failure-blocks plugin/hooks/hooks.json PERCHLING_HOOKS_JSON tools/run-release-checks.sh \
  '            "timeout": 5,
            "onFailure": "continue"
          }
        ]
      }
    ],
    "PermissionRequest"' \
  '            "timeout": 5
          }
        ]
      }
    ],
    "PermissionRequest"'

gate permission-failure-blocks plugin/hooks/hooks.json PERCHLING_HOOKS_JSON tools/run-release-checks.sh \
  '            "timeout": 5,
            "onFailure": "continue"
          }
        ]
      }
    ],
    "PostToolBatch"' \
  '            "timeout": 5
          }
        ]
      }
    ],
    "PostToolBatch"'

echo "---"
echo "$pass mutants caught, $fail escaped"
[ "$fail" = 0 ]
