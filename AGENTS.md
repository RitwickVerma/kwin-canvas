# Working on kwin-canvas

An infinite canvas for KDE Plasma: a KWin QML effect that draws every window on
one unbounded plane, a wallpaper that draws the plane at 1:1, a panel applet, a
terminal CLI, and an optional C++ plugin that hands the open canvas's input to
the real windows. This file is the way in for whoever works here next, a person
or an agent: the commands, the conventions, what is deliberate, and what has
already cost someone a session.

The model lives in [docs/architecture.md](docs/architecture.md); where the work
stands right now is [docs/status.md](docs/status.md).

## The four rules

1. **Never test in the live session.** The effect moves windows and grabs
   input, so a bad build is a session you cannot use. Everything goes through
   the nested KWin first: `make play` to look at it, `make test` to prove it.
   That includes driving it: no `kwin-canvas open`, no debug-channel slide, no
   screenshot or recording of the live desktop, no `make hot`, unless the user
   asked for that in the message. The user may be in a game. Run tests hidden
   (`NEST_VIRTUAL=1`, below), and remember the nest uses the real GPU: leave
   long soaks until the user says the machine is free. For Claude Code,
   `.claude/hooks/guard-bash.sh` blocks the usual forms of these (a speed bump,
   not a sandbox; `bash .claude/hooks/test-guard-bash.sh` tests it, and its
   `lib-cmd.sh` is vendored, so it is never edited here).
2. **A QML edit needs a nest restart** (`make nest-reload`), not `make reload`:
   KWin's QML engine holds the component it compiled, so neither a reload nor
   clearing the QML cache picks up a new `main.qml`. In a live session only a
   new Plasma session does. The one exception is the scene tree: `ui.qml` is
   loaded through a version-stamped URL, so a UI edit there applies with
   `make hot` (it bumps the `HotRev` knob and the engine recompiles the
   scene live). The effect's logic still lives in `main.qml` and still needs
   the restart, and so does the plugin (KWin loads plugins at start; the
   installed copy is `/usr/lib/qt6/plugins/kwin/plugins`, installed by hand
   with `sudo`, which an agent cannot do). A hot reload swaps `ui.qml` and
   not `main.qml`, so a live scene can sit over an older effect: whatever
   `ui.qml` reads from `effect` must be allowed to be missing (check the
   property or function exists before using it), or the live journal fills
   with `TypeError`s.
3. **Measured, not assumed.** A scenario measures the effect's own state
   (`make nest-cmd CMD=state`), a screenshot pins the pixels, and a commit
   message ends with a `Verified:` paragraph naming the commands that passed.
4. **Keep [docs/status.md](docs/status.md) current.** It is the one file that is
   meant to go stale: update it when you stop.

## Commands

`make` alone lists every target. The ones that matter:

```bash
make deps                    # what is missing on this machine, and how to install it
make deps-install            # ... with pacman
make lint                    # REUSE metadata + QML syntax + shell syntax + the dead-code census (what CI runs)
make lint-reuse              # copyright and licence metadata, REUSE 3.3
make lint-qml                # every .qml file, failing on a [syntax] warning
make lint-shell              # bash -n on every script, then shellcheck at error severity (.shellcheckrc)
make lint-deadcode           # tools/deadcode.sh: nothing declared may be referenced only at its declaration
make lint-python             # vulture over the Python: no dead functions, imports or variables

make tools                   # build/tools/fakeinput, the fake-input client
make fixtures                # regenerate tests/fixtures (committed; CI diffs them)

make play                    # nest + fixture apps arranged + canvas open: look at it
make play ARGS=--closed      # ... at 1:1 with the canvas closed
make nest                    # the bare nest
make nest-cmd CMD=state      # drive the effect without a mouse
make nest-cmd CMD="zoom 0.4 960 540"
make nest-shot               # screenshot the nest
make nest-log                # tail the nested KWin's log
make nest-reload             # reinstall, restart the nest, relaunch clients
make nest-down               # stop it
make nest-clean              # kill leftovers of nests whose state is gone

make test                    # all scenarios, ~45 min; the last full run's figures are at the top of docs/status.md
NEST_VIRTUAL=1 make test ...   # the same on a virtual framebuffer: no window opens on your desktop
make test ARGS=60            # scenarios whose file name matches
make test-panel ARGS=117     # with Plasma's default panel in the nest (the dock scenarios, 117 and 149)
make test ARGS="--update-golden 93"   # re-record that scenario's golden shots
make test-two-outputs        # NEST_OUTPUTS=2, the 91 scenarios
make test-shim               # tests/shim/* under the plane-input preload shim
make golden                  # re-record every golden screenshot
make demo                    # scripted session with real input; stills, frames, mp4, gif
```

`make install`, `make reload`, `make enable`, `make status` and
`./configure.sh install|uninstall|enable|disable|status|try` touch the **live
session**. Use them to try something on your own desktop, never as the evidence
that a change is correct. `make test`, `make play`, `make demo` and `make golden`
all depend on `install`, so they leave the packages installed in `~/.local/share`
for the live session too: the nest loads the effect from there, which is also why
a scenario sees exactly what `make install` produced.

Deeper: `source dev/nest.sh` exposes `up`, `down`, `run`, `cmd`, `shot`,
`input`, `js 'CODE'`, `probe NAME`, `fixtures` and the rest without running
anything, and `tools/kwin-canvas exit|cancel|open|toggle|status` is the same
debug channel from a terminal. `docs/testing.md` documents both.

## What to run before you claim a change works

Cheapest first, and stop where the change warrants:

1. **While editing**: `bash -n FILE.sh`, `/usr/lib/qt6/bin/qmllint FILE.qml`.
   The Qt5 `qmllint` in `/usr/bin` answers to the same name and is the wrong
   one, and qmllint returns 0 even on a syntax error, so grep its output for
   `[syntax]` (which is exactly what `make lint-qml` does).
2. **`make lint`** — metadata, QML and shell, in about a second, and exactly
   what the CI jobs run, so a red pipeline reproduces here.
3. **`make test ARGS=<name>`** — one or two scenarios in a nest, a minute or two:
   the right size for a change you can describe in one sentence.
4. **`make test`** — the whole suite against a fresh nest, about 45 minutes
   for 126 scenarios (the latest figures are at the top of `docs/status.md`;
   the runner repairs window sizes after some scenarios, cause found on 114
   only, see `docs/testing.md`). The runner
   puts the desk back after each scenario and prints `desk reset after NAME` when
   it had to: that line names a scenario that leaks, fix it there. Run every
   failure alone before believing it, and bisect before blaming a change. The
   skips say what they cannot check here:
   `91-two-outputs`, because it needs a two-output nest — `make
   test-two-outputs` gives it that — and `135-decoration`, because the canvas
   decoration loads only under `NEST_DECOR=canvas` (`make test-decor`).
5. **Screenshots.** A change that shows on screen usually moves a golden: run the
   affected scenario, look at `build/test/NAME.diff.png`, and re-record with
   `make test ARGS="--update-golden NAME"` **only when the new picture is what
   you mean**. A golden diff is evidence, not noise: say in the commit what
   moved and why.
6. **`make fixtures && git diff --exit-code -- tests/fixtures`** when you touch
   `tests/fixtures/gen.py`: CI fails when the committed fixtures are not the
   generator's output.

## The tree

| Path | What it holds |
|---|---|
| `effect/contents/ui/main.qml` | The canvas: 7k lines, the whole effect — snapshot, ground, frames, thumbnails, pan, zoom, pick, commit; `ui.qml` is the scene tree (2.4k), `logic.js` the pure functions |
| `effect/contents/ui/config.ui` | The settings form. **Every knob is declared in `effect/contents/config/main.xml` first** — that file is the schema |
| `shared/Ground.qml` | The ground renderer, copied into the effect and the wallpaper at stage time: one edit has to suit both |
| `wallpaper/` | The ground at 1:1 in a real plasmashell |
| `applet/` | The panel button that fires the canvas chord |
| `plugin/` | The optional pass-through plugin: a KWin plugin plus an input filter (C++) |
| `tools/kwin-canvas` | The CLI: the debug channel from a terminal or a VT |
| `tools/fakeinput.c` | The fake-input client the tests and the demo drive |
| `tests/run.sh`, `tests/lib.sh` | The runner and its vocabulary: `c`, `sget`, `eget`, `setcfg`, `snap`, `assert_same`, `assert_differs`, `arrange`, `input`, `push_border`, `kwinjs` (a KWin script run in the nest, as a tiler would act on a window) |
| `tests/scenarios/NN-name.sh` | Scenarios: sourced fragments, mode 644, no shebang; each sets `scenario_desc` and defines `run_scenario` |
| `tests/golden/`, `tests/fixtures/` | Committed screenshots, and fixtures generated from `gen.py` |
| `tests/shim/`, `tests/run-shim.sh` | The plane-input scenarios, under `dev/spike/preload` |
| `dev/nest.sh` | The nested-KWin harness: sourceable, its own bus, config, activities and log |
| `dev/deps.sh`, `dev/play.sh` | The dependency check, and the prepared nest |
| `dev/spike/preload/` | The `LD_PRELOAD` shim (1.1k lines of C++) that lets the canvas pass input without the plugin |
| `packaging/` | PKGBUILD templates and the install scriptlet |
| `docs/` | `docs/README.md` indexes them: architecture (the model, KWin API facts, limits, ideas), multimonitor (the two-camera design), testing (the harness and its traps), install, recovery, tour, vision, shader-integration, release-notes, status, status-archive, images |
| `VERSION` | Read by the Makefile; bumping it is part of a release |

## Where the thinking is written down

- **`docs/architecture.md`** — the model, the KWin API facts this rests on, one
  section per feature, `Known limits`, and `Next` (upstream's own idea list).
  Add a section here when you add a subsystem.
- **`docs/testing.md`** — the harness, the scenario vocabulary, what CI checks,
  and `Things that cost time`, where the hard-won specifics live.
- **`docs/status.md`** — where the fork stands: verified, not verifiable here,
  open decisions, next candidates, and the latest few sessions. Older session
  logs live in **`docs/status-archive.md`**.
- **`docs/release-notes.md`** — user-visible changes, newest under `Unreleased:`.
  Anything a user can see gets a line, in the same prose voice as the rest.
- **`README.md`** — what the project is, for someone deciding whether to use it.

## Finding your way

`effect/contents/ui/main.qml` is 7k lines, so search before reading. If
`graphify-out/` exists (local, gitignored, built with `graphify`), start at
`graphify-out/GRAPH_REPORT.md`, then `graphify explain "NAME"` or
`graphify path "A" "B"` for how two pieces connect. The graph is a map of an
older tree, not a check: it goes stale with every edit, so confirm a hit with
`grep` before relying on it, and never commit `graphify-out/`.

## Conventions this repo holds you to

- **SPDX headers.** Every file that can carry a comment starts with its copyright
  line and an `SPDX-License-Identifier` of `GPL-2.0-or-later`. Files that cannot
  carry one (PNGs, the JSON and XML KWin parses, `VERSION`, the text fixtures) are
  listed in `REUSE.toml`. `make lint-reuse` fails otherwise: a new file needs a
  header or an entry of its own, and upstream's line is never replaced by yours.
  (Write the two tags exactly as the other files do — a tag inside prose counts as
  a tag, which is how this bullet was first written and how `reuse lint` caught it.)
- **Attribution.** The copyright line names who wrote the file: upstream's author
  for upstream's files, this fork's for what the fork added. Generated artifacts
  (goldens, fixtures) carry the project author.
- **Commit messages** are prose in this shape: a title saying what changed, bullets
  naming the files and the reasoning, then a `Verified:` paragraph with the
  commands and their results. No `feat:`/`fix:` prefixes.
- **British spelling** in prose (`licence`, `colour`, `neighbour`), as upstream.
- **Scenarios are sourced, never run**: mode 644, no shebang, `scenario_desc` and
  `run_scenario`, and a `snap` only where the pixels matter. Look at `ls
  tests/scenarios` for the next free number (two files once took 141). A new
  scenario earns its place by failing without the change it pins: run it with
  the fix disabled and say so in the commit. A new golden needs a `REUSE.toml`
  entry, and a helper nobody calls fails the dead-code census.
- **`state` is the measurement.** When a scenario needs something the effect
  knows, add a field to the `state` line in `main.qml` and a case in `sget`
  (`undo=`, `bookmarks=`, `moves=`, `dragraw=` were added that way) rather than
  inferring it from pixels.
- **Shell** is bash with `set -uo pipefail`, and a script that sources another
  carries a `# shellcheck source=` comment whether or not the linter is installed.
- **The Makefile** is tabs, and every target documents itself with a trailing
  `## text` so `make` stays the index of what this repo can do.
- **Docs are part of the change.** If the code and a doc disagree, one of them is
  a bug: fix whichever is wrong in the same commit, and add a line to
  `docs/release-notes.md` for anything a user can see.

## Deliberate, not accidental — do not "fix" these

- **No `.clang-format`.** The C++ predates one and is not clean under any base
  style: under the closest (`WebKit` + `Allman` + right-aligned pointers)
  `clang-format` rewrites `dev/spike/preload/shim.cpp` (576 lines),
  `tools/fakeinput.c` (120), `plugin/passthrough.cpp` (80) and `tools/keys.h`
  (61), while `plugin/main.cpp` and `plugin/passthrough.h` come out unchanged. A
  config the tree violates is worse than none. Add one only with the reformat
  commit that makes it true.
- **Docs and images are GPL-2.0-or-later**, not `CC-BY-SA-4.0`: one licence
  across the tree. Revisit in `REUSE.toml` if that ever matters.
- **CI has no scenario job.** `.gitlab-ci.yml` runs in a bare
  `archlinux:latest` with no compositor: it lints (REUSE, QML, shellcheck at
  error severity, the dead-code census, vulture), runs `make unit` (the pure
  logic in node, the CLI's doctor and perf in bash against fixtures; the CLI
  test needs `diffutils`, which is in the job's pacman line) and builds. The
  scenarios stay local because they need a nested KWin with real windows.
  `docs/testing.md` says this out loud rather than pretending.
- **Goldens and fixtures are committed**, and CI checks that `make fixtures`
  reproduces the fixtures byte for byte.
- **The nest turns the motion knobs off** (`SmoothZoom`, `PanInertia`,
  `WindowPhysics`, `MovesGlide`) so a scenario measures the canvas and not the
  spring; `94-physics` is the scenario that turns them on. A scenario expecting
  instant motion is not wrong.
- **Tests run on a quiet nest, and the nest's wallpaper is a picture.** A video
  or scene wallpaper (Wallpaper Engine, waywallen) takes a different code path
  (`wallpaperPicture`, the desktop-window thumbnail) that the nest cannot
  run. `143-slide-wallpaper` stands in with the world-map plugin, which is not
  a picture; anything that depends on a real video is checked live, by the user.
- **`qmllint` is called by absolute path** (`/usr/lib/qt6/bin/qmllint`) because
  the Qt5 build in `/usr/bin` answers to the same name.
- **A release is two steps, because `main` takes merge requests only.**
  `make release-prepare VERSION=X.Y.Z` pushes `release/X.Y.Z` (cut from
  `origin/main`, `VERSION` bumped) and opens its MR; release notes go into `main`
  before that. Once it is merged, `make release-publish` on `main` at `origin/main`
  tags the merge commit, pushes only the tag and makes the GitHub release; then
  `make aur` and `make aur-passthrough`. `dev/release.sh` refuses a dirty checkout,
  a HEAD that is not `origin/main`, a `VERSION` that does not match, and an
  existing tag.
- **`make release-publish`, `make aur` and `make aur-passthrough`** publish to the
  upstream project's GitHub releases and AUR packages. Do not run them from a
  fork; `docs/status.md` has this fork's remote setup.

## Traps, and where the rest of them are

`docs/testing.md` → `Things that cost time` is the long list. The ones that bite
first:

- **The QML component cache**: `make reload`, and unload/load, reuse the component
  KWin compiled at load. Restart the nest; a live session needs a new Plasma
  session.
- **The camera animates.** A `view` read right after `open`, `origin`, `home` or a
  zoom is mid-flight, and any delta measured from it is wrong. Poll `state` until
  it settles — the `cam=` field says when it has — or you will report a wild pan.
- **A held button needs an injector that stays alive.** `printf ... | input`
  blocks until its stream ends, the injector exiting *is* a release, and `sleep`
  in the stream is milliseconds (`sleep 5` is 5 ms, not 5 s). To read state
  during a hold, background it with a long tail.
- **A run of clicks needs one injector too.** A `fakeinput` per click makes KWin drop and
  re-add the seat's pointer around each one (40 capability changes for 10 clicks), and a
  client loses about a third of its presses and releases while it rebinds - which reads as a
  bug in whatever you are testing. Put the clicks in one stream with `sleep` between them.
  And a real mouse's side buttons are `side` and `extra` (BTN_SIDE, BTN_EXTRA); `back` and
  `forward` are the rarer BTN_BACK and BTN_FORWARD.
- **A drag needs motion events**: `glide X Y 1 1` is a jump and pans nothing,
  while `glide X Y 10 20` pans by the full delta.
- **Read the effect's log, not `visible=true`**: a JS exception mid-commit leaves
  the canvas open. `make nest-log`, and grep for `TypeError`.
- **Everything that talks to the nest uses the nest's bus** (`$STATE/bus`), from
  the other side the CLI sets `DBUS_SESSION_BUS_ADDRESS` itself, and an empty
  variable would silently fall back to the live session's bus.
- **`make nest-clean`** when you are done: portals and kactivitymanagerd outlive
  the private bus they were activated on.
- **`evaluateScript` returns what the script `print()`s**, not its last
  expression. A query that ends in a bare `r;` answers empty, and the code
  that waited on it silently never ran (the ground wallpaper stopped
  following the camera for a day).
- **`KWin.DesktopBackground` draws only Plasma's own picture wallpapers.** For a
  video or scene it paints solid black, and the monitor frames carried that
  black across the screen in every fly. The scene asks plasmashell which
  plugins are active (`wallpaperDrawable`) and shows the desktop window
  instead.
- **KWin keeps restore geometry in screen coordinates**, and a script can
  neither read nor write it (`docs/architecture.md`, *States KWin keeps in
  screen coordinates*). Anything the canvas moves by sliding the view leaves a
  maximized or tiled window's restore spot stale; the effect corrects it.
- **A screenshot takes about 300 ms**, so it cannot catch a 400 ms animation
  reliably, and a flash a frame long shows in one slide in sixty. Measure it
  with a loop of many slides and a varied offset, count the hits, and compare
  against the unfixed build: a handful of clean runs proves nothing. Screen
  recording needs a portal permission nobody is there to click.
- **Controls:** to prove a fix, disable it and watch the check fail. Copy the
  file aside first, restore it by `cp`, and `diff` it afterwards; a `git
  stash` of a file that also carries a new `state` field takes the field with
  it and the control reads empty.

## Upstream, the fork, and the two things that cannot be built here

- Remotes: `origin` is this fork (GitLab, `ritwick7/kwin-canvas`), `upstream` is
  [`aaronsb/kwin-canvas`](https://github.com/aaronsb/kwin-canvas). The fork's own
  work is `git log --oneline upstream/main..HEAD`. Push to `origin`; upstream
  takes a merge request from a person's account, not a push.
- **The pass-through plugin builds here** (`extra-cmake-modules` is
  installed), so `85-passthrough` and `87-passthrough-zoom` run for real.
  `make plugin` builds it; the nest loads it from `build/plugin/bin`.
- **The shim does not build here either**: `dev/spike/preload/shim.cpp` pins the
  libkwin build-id it was written against (kwin 6.7.5-1) and this machine's
  libkwin differs, so `tests/run-shim.sh` reports the skip before compiling.
  Either needs a machine whose KWin matches; until then both are checked by
  reading, and the skips in the suite are honest rather than green.
- **The live-session half is untested**: the `evaluateScript` handoff and the
  wallpaper plugin have been rendered in isolation, not inside a real
  plasmashell (`docs/architecture.md` → `Known limits`).

## If you are the next session

Read `docs/status.md`, do the work, then update it: what you verified, what you
could not, what you decided and why. Leave the tree with `make lint` green, the
scenarios you touched green, and a commit in the shape above. `CLAUDE.md` is a
pointer to this file for tools that look for that name; if another tool wants its
own (`GEMINI.md`, `.cursor/rules/`), make it a pointer too, not a second copy of
these rules.
