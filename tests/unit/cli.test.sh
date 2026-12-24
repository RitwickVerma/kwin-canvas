#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Ritwick Verma <verma1997@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
# Tests for the CLI's two read-only commands, `kwin-canvas doctor` and
# `kwin-canvas perf`, against a fixture home, a fake qdbus6 and a fake journal:
# no session, no nest and nothing outside a temp directory is touched. Run
# with `make unit`; a failing check prints its name and the output it saw.
set -uo pipefail

# The install comparison and this test both lean on diffutils (CI: the archlinux image
# needs it in the pacman line).
for tool in diff cmp; do
    command -v "$tool" >/dev/null 2>&1 || { echo "cli.test.sh: $tool is missing (Arch: pacman -S diffutils)" >&2; exit 1; }
done

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
CLI="$HERE/tools/kwin-canvas"
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

pass=0
fail=0
out=""
rc=0

check() { # NAME CONDITION-EXIT-STATUS
    if [ "$2" -eq 0 ]; then
        pass=$((pass + 1))
    else
        fail=$((fail + 1))
        printf 'FAIL %s\n%s\n' "$1" "$out" >&2
    fi
}
has() { # NAME TEXT: the last output contains TEXT
    printf '%s\n' "$out" | grep -qF -- "$2"
    check "$1" $?
}
lacks() { # NAME TEXT
    ! printf '%s\n' "$out" | grep -qF -- "$2"
    check "$1" $?
}
exit_is() { # NAME CODE
    [ "$rc" -eq "$2" ]
    check "$1 (exit $rc, wanted $2)" $?
}

# ---- the fixture: what `make install` leaves, a quiet KWin, a clean config ----
H="$T/home"
DATA="$H/.local/share"
CFG="$H/.config"
PLUG="$T/plugins"
mkdir -p "$DATA/kwin/effects" "$DATA/kwin/decorations" "$DATA/plasma/plasmoids" "$DATA/plasma/wallpapers" "$H/.local/bin" "$CFG" "$PLUG" "$T/bin"

# The source tree doctor compares with: links to the checkout's packages and nothing else, so
# the checkout's own git-ignored build/ (a built plugin on the maintainer's machine, none in CI) never
# reaches a check. Tests that need a build make one under $T/repo/build.
REPO_FIXTURE="$T/repo"
mkdir -p "$REPO_FIXTURE"
for d in effect wallpaper applet applet-decor applet-map decoration shared tools VERSION; do
    ln -sfn "$HERE/$d" "$REPO_FIXTURE/$d"
done

install_fixture() {
    rm -rf "$DATA" "$H/.local/bin/kwin-canvas"
    mkdir -p "$DATA/kwin/effects" "$DATA/kwin/decorations" "$DATA/plasma/plasmoids" "$DATA/plasma/wallpapers" "$H/.local/bin"
    cp -r "$HERE/effect" "$DATA/kwin/effects/kwin-canvas"
    cp "$HERE/shared/Ground.qml" "$DATA/kwin/effects/kwin-canvas/contents/ui/Ground.qml"
    cp -r "$HERE/wallpaper" "$DATA/plasma/wallpapers/kwin-canvas-ground"
    cp "$HERE/shared/Ground.qml" "$DATA/plasma/wallpapers/kwin-canvas-ground/contents/ui/Ground.qml"
    cp -r "$HERE/applet" "$DATA/plasma/plasmoids/org.kde.kwin.canvas.toggle"
    cp -r "$HERE/applet-decor" "$DATA/plasma/plasmoids/org.kde.kwin.canvas.decor"
    cp -r "$HERE/applet-map" "$DATA/plasma/plasmoids/org.kde.kwin.canvas.map"
    cp -r "$HERE/decoration" "$DATA/kwin/decorations/kwin-canvas-decoration"
    cp "$CLI" "$H/.local/bin/kwin-canvas"
}
write_kwinrc() { # extra lines for the [Effect-kwin-canvas] group
    {
        printf '[Effect-kwin-canvas]\nHotRev=0\n%s\n\n' "${1:-}"
        printf '[Plugins]\nkwin-canvasEnabled=%s\n%s\n\n' "${2:-true}" "${3:-}"
        printf '[org.kde.kdecoration2]\nButtonsOnLeft=%s\nButtonsOnRight=%s\nlibrary=org.kde.kwin.aurorae\ntheme=kwin-canvas-decoration\n' "${4:-XSFAI}" "${5:-}"
    } > "$CFG/kwinrc"
}
write_shortcuts() {
    cat > "$CFG/kglobalshortcutsrc" <<'EOF'
[kwin]
Canvas Home=Meta+Ctrl+Space,none,Canvas: return home\\, to the origin
Canvas Fit=none,none,Canvas: zoom to fit
Canvas Switcher=Meta+Tab,none,Canvas: the switcher
Window Close=Alt+F4\tCtrl+Alt+Q,Alt+F4,Close Window
Dup A=Alt+X,none,Foo A
Dup B=Alt+X,none,Foo B

[services][mousetiler.desktop]
_k_friendly_name=Meta+Ctrl+Space
Mouse Tiler: Change Mode=Ctrl+Meta+Space,none,Mouse Tiler: Change Mode
Mouse Tiler: Other=Ctrl+Meta+Z,none,Mouse Tiler: Other
EOF
}
write_clean_shortcuts() {
    grep -v 'Mouse Tiler: Change Mode' "$CFG/kglobalshortcutsrc" > "$T/rc" && mv "$T/rc" "$CFG/kglobalshortcutsrc"
}

# A qdbus6 that answers from FAKE_* variables; FAKE_LOAD unset means the plugin is silent.
cat > "$T/bin/qdbus6" <<'EOF'
#!/bin/sh
case "$*" in
    *isEffectLoaded\ zoom) [ -n "${FAKE_ZOOM:-}" ] && echo "$FAKE_ZOOM" || exit 1 ;;
    *isEffectLoaded\ kwin-canvas) [ "${FAKE_LOADED:-true}" = fail ] && exit 1; echo "${FAKE_LOADED:-true}" ;;
    *Passthrough.load) [ -n "${FAKE_LOAD:-}" ] && echo "$FAKE_LOAD" || exit 1 ;;
    *Passthrough.probe) echo yes ;;
    *reconfigureEffect*) exit 0 ;;
    *) exit 1 ;;
esac
EOF
chmod 755 "$T/bin/qdbus6"
: > "$PLUG/kwin_canvas_passthrough.so"

NOW=$(date +%s)
doctor() { # runs the repo's CLI over the fixture; session started in the future, so nothing is stale
    out=$(env PATH="$T/bin:$PATH" DOCTOR_REPO="${REPO:-$REPO_FIXTURE}" DOCTOR_HOME="$H" DOCTOR_PLUGIN_DIR="$PLUG" DOCTOR_KWIN_VERSION="${KWV-6.8.0}" \
        DOCTOR_KWIN_START="${KSTART:-$((NOW + 1000))}" DOCTOR_PLASMA_START="${PSTART:-$((NOW + 1000))}" \
        FAKE_LOAD="${FAKE_LOAD-cpu=10 load=0.50 mem=40 gpu=5}" FAKE_ZOOM="${FAKE_ZOOM-false}" FAKE_LOADED="${FAKE_LOADED-true}" \
        DOCTOR_PERF_FILE="${PERF-$T/perf-none}" DOCTOR_JOURNAL_FILE="${JOURNAL-$T/journal-none}" bash "$CLI" doctor 2>&1)
    rc=$?
}

install_fixture; write_kwinrc; write_shortcuts; write_clean_shortcuts
unset REPO KSTART PSTART

# ---- doctor: a clean machine ----
doctor
exit_is "clean: exit 0" 0
has "clean: effect matches" "OK    installed  effect matches the repo"
has "clean: CLI matches" "OK    installed  the CLI matches the repo"
has "clean: plugin installed, no build to compare" "no build in the repo to compare it with"
has "clean: nothing stale" "OK    session    main.qml is older than the session"
has "clean: no shortcut conflict" "OK    shortcuts  no key sequence is active"
has "clean: zoom off" "OK    shortcuts  KDE's Zoom effect is not on"
has "clean: ladder full" "OK    ladder     Auto mode, full fidelity now: cpu 10"
has "clean: summary" "0 fail"
lacks "clean: no FAIL line" "FAIL "

# ---- doctor: the frame timings ----
: > "$T/perf-none"
has "frames: none logged is information only" "INFO  frames     no frame timings in the journal"
printf '%s\n' "kwin-canvas perf: ticks n=200 p50=16 p95=20 max=40" "kwin-canvas perf: built n=30 moving=0" > "$T/perf-good"
PERF="$T/perf-good" doctor
has "frames: on time and nothing built while moving" "OK    frames     1 canvas sessions since boot kept their frames on time"
printf '%s\n' "kwin-canvas perf: ticks n=50 p50=250 p95=250 max=718" "kwin-canvas perf: built n=30 moving=0" > "$T/perf-slow"
PERF="$T/perf-slow" doctor
has "frames: a 718 ms frame warns" "WARN  frames     1 of 1 canvas sessions since boot had a frame of 250 ms"
printf '%s\n' "kwin-canvas perf: ticks n=200 p50=16 p95=20 max=40" "kwin-canvas perf: built n=300 moving=79 weave=79" > "$T/perf-built"
PERF="$T/perf-built" doctor
has "frames: a rebuild while moving warns (an old line, no frames count)" "WARN  frames     1 canvas sessions since boot rebuilt scene items in many frames"
printf '%s\n' "kwin-canvas perf: ticks n=60 p50=16 p95=20 max=40" "kwin-canvas perf: built n=17 moving=4 frames=1 of=60 badge=2 chip=2" > "$T/perf-oneoff"
PERF="$T/perf-oneoff" doctor
has "frames: a window opening mid-flight (one frame) is not a rebuild" "OK    frames     1 canvas sessions since boot kept their frames on time and rebuilt nothing"
printf '%s\n' "kwin-canvas perf: ticks n=60 p50=16 p95=20 max=40" "kwin-canvas perf: built n=200 moving=55 frames=50 of=60 weave=50" > "$T/perf-loop"
PERF="$T/perf-loop" doctor
has "frames: building in most moving frames is a rebuild" "WARN  frames     1 canvas sessions since boot rebuilt scene items in many frames"
exit_is "frames: a warning is not a failure" 0
unset PERF

# ---- doctor: installed against the repo ----
echo "// drift" >> "$DATA/kwin/effects/kwin-canvas/contents/ui/main.qml"
doctor
exit_is "drift: still exit 0" 0
has "drift: effect warns" "WARN  installed  effect differs from the repo in 1 file(s) (contents/ui/main.qml)"
install_fixture
echo "// drift" >> "$DATA/plasma/wallpapers/kwin-canvas-ground/contents/ui/Ground.qml"
doctor
has "drift: shared Ground.qml compared" "WARN  installed  wallpaper differs from the repo in 1 file(s) (contents/ui/Ground.qml)"
install_fixture
echo "# drift" >> "$H/.local/bin/kwin-canvas"
doctor
has "drift: CLI warns" "WARN  installed  the CLI differs from the repo"
install_fixture
rm -rf "$DATA/plasma/plasmoids/org.kde.kwin.canvas.decor"
doctor
exit_is "missing package: exit 1" 1
has "missing package: FAIL names it" "FAIL  installed  decor applet is not installed"
install_fixture
echo x > "$DATA/kwin/decorations/kwin-canvas-decoration/stray"
doctor
has "stale file in the installed copy" "WARN  installed  decoration differs from the repo in 1 file(s)"
install_fixture

# the plugin: a build that is not what is installed
mkdir -p "$T/repo/build/plugin/bin/kwin/plugins"
echo different > "$T/repo/build/plugin/bin/kwin/plugins/kwin_canvas_passthrough.so"
REPO="$T/repo" doctor
has "plugin: differs from the build" "WARN  installed  the plugin differs from the repo's build"
cp "$PLUG/kwin_canvas_passthrough.so" "$T/repo/build/plugin/bin/kwin/plugins/kwin_canvas_passthrough.so"
REPO="$T/repo" doctor
has "plugin: matches the build" "OK    installed  the plugin matches the repo's build"
rm -rf "$T/repo/build"
rm -f "$PLUG/kwin_canvas_passthrough.so"
doctor
has "plugin: absent is a warning" "WARN  installed  the pass-through plugin is not installed"
: > "$PLUG/kwin_canvas_passthrough.so"

# no diff or cmp on the PATH: said, not a false OK
mkdir -p "$T/nodiff"
for tool in awk cat cut date dirname fold find grep head id ps paste pgrep readlink sed sleep sort stat tail tr wc; do
    ln -sf "$(command -v "$tool")" "$T/nodiff/$tool"
done
out=$(env PATH="$T/nodiff:$T/bin" DOCTOR_REPO="$REPO_FIXTURE" DOCTOR_HOME="$H" DOCTOR_PLUGIN_DIR="$PLUG" DOCTOR_KWIN_START=$((NOW + 1000)) DOCTOR_PLASMA_START=$((NOW + 1000)) FAKE_LOAD="cpu=1 load=0 mem=1 gpu=-1" FAKE_ZOOM=false "$BASH" "$CLI" doctor 2>&1)
rc=$?
has "no diffutils: warns" "WARN  installed  diffutils missing, install comparison skipped"
lacks "no diffutils: no false OK on a comparison" "matches the repo"
exit_is "no diffutils: still not a failure" 0

# a CLI run from outside a checkout has nothing to compare with
mkdir -p "$T/loose"
cp "$CLI" "$T/loose/kwin-canvas"
out=$(env PATH="$T/bin:$PATH" DOCTOR_HOME="$H" DOCTOR_PLUGIN_DIR="$PLUG" DOCTOR_KWIN_START=$((NOW + 1000)) DOCTOR_PLASMA_START=$((NOW + 1000)) FAKE_LOAD="cpu=1 load=0 mem=1 gpu=-1" DOCTOR_PERF_FILE="$T/perf-none" DOCTOR_JOURNAL_FILE="$T/journal-none" bash "$T/loose/kwin-canvas" doctor 2>&1)
rc=$?
has "no checkout: says so" "no source tree to compare with"
exit_is "no checkout: not a failure" 0

# ---- doctor: the session is older than the files ----
KSTART=$((NOW - 5000)) PSTART=$((NOW - 5000)) doctor
has "stale: main.qml" "WARN  session    main.qml is newer than the session: relogin to load it"
has "stale: ui.qml with no hot reload after it" "WARN  session    ui.qml is newer than the session and no hot reload followed it"
has "stale: applets" "WARN  session    an applet or the ground wallpaper is newer than plasmashell"
exit_is "stale: warnings are not failures" 0
write_kwinrc "HotRev=7"
KSTART=$((NOW - 5000)) doctor
has "stale: ui.qml hot-load is unknown, said so" "INFO  session    ui.qml is newer than the session; whether it was hot-loaded is unknown (a heuristic only"
lacks "stale: ui.qml hot-load is not claimed OK" "OK    session    ui.qml"
exit_is "stale: INFO is not a failure" 0
has "stale: INFO is not counted" "0 fail"
write_kwinrc

# ---- doctor: shortcuts ----
write_shortcuts
doctor
exit_is "conflict: exit 1" 1
has "conflict: FAIL names the canvas action, commas unescaped" 'FAIL  shortcuts  Meta+Ctrl+Space is bound to "Canvas: return home, to the origin" | "Mouse Tiler: Change Mode"'
lacks "conflict: no Foo (not a Canvas action)" "Foo A"
lacks "conflict: _k_friendly_name is not a binding" "Meta+Z"
lacks "conflict: a tab-separated second key is not a clash" "Alt+F4"
write_clean_shortcuts
FAKE_ZOOM=true doctor
has "zoom: loaded warns" "WARN  shortcuts  KDE's Zoom effect is on"
exit_is "zoom: only a warning" 0
FAKE_ZOOM="" write_kwinrc "" true "zoomEnabled=true"
FAKE_ZOOM="" doctor
has "zoom: kwinrc fallback when KWin does not answer" "WARN  shortcuts  KDE's Zoom effect is on"
FAKE_ZOOM="" write_kwinrc "" true "zoomEnabled=false"
FAKE_ZOOM="" doctor
has "zoom: kwinrc off when KWin does not answer" "OK    shortcuts  KDE's Zoom effect is not on"
FAKE_ZOOM="" write_kwinrc "" true ""
FAKE_ZOOM="" doctor
has "zoom: unset key counts as on when KWin does not answer" "WARN  shortcuts  KDE's Zoom effect is on"
has "zoom: unset key says why" "kwinrc has no zoomEnabled, so on as KDE ships it"
lacks "zoom: the warning does not credit make enable" "make enable"
write_kwinrc

# ---- doctor: the fidelity ladder ----
FAKE_LOAD="cpu=85 load=1.00 mem=50 gpu=-1" doctor
has "ladder: cpu 85 is minimal" "WARN  ladder     Auto mode, the machine is busy: the overworld would run at rung 2 (minimal)"
has "ladder: gpu absent said so" "gpu not readable"
FAKE_LOAD="cpu=10 load=0.1 mem=98 gpu=5" doctor
has "ladder: memory 98 is bare" "rung 3 (bare)"
FAKE_LOAD="cpu=10 load=0.1 mem=40 gpu=62" doctor
has "ladder: gpu 62 is reduced" "rung 1 (reduced)"
write_kwinrc "GpuReduced=70"
FAKE_LOAD="cpu=10 load=0.1 mem=40 gpu=62" doctor
has "ladder: a tuned threshold is honoured" "OK    ladder     Auto mode, full fidelity now"
write_kwinrc "QualityMode=Full"
FAKE_LOAD="cpu=99 load=9 mem=40 gpu=5" doctor
has "ladder: a held mode says so" "OK    ladder     mode Full holds its rung"
write_kwinrc
FAKE_LOAD="" doctor
has "ladder: a silent plugin is a warning" "WARN  ladder     the pass-through plugin does not answer"
exit_is "ladder: silent plugin is not a failure" 0

# ---- doctor: enabled state and the bar's letters ----
write_kwinrc "" false
FAKE_LOADED=false doctor
has "enabled: off warns" "WARN  enabled    the effect is not enabled"
doctor
has "enabled: loaded but not enabled warns" "WARN  enabled    the effect is loaded now but kwinrc does not enable it"
write_kwinrc "" true
FAKE_LOADED=false doctor
exit_is "enabled but not loaded: exit 1" 1
has "enabled but not loaded: FAIL" "FAIL  enabled    the effect is enabled in kwinrc but KWin has not loaded it"
write_kwinrc "" true "" "MSL" "HIAXE_"
doctor
has "buttons: bar-only letters" "only the bar draws: M H"
has "buttons: applet-only letter" "only the applet draws: E"
has "buttons: letters neither draws" "neither draws: L"
has "buttons: both sides read" "buttons left 'MSL' right 'HIAXE_'"
write_kwinrc

# ---- perf ----
cat > "$T/journal" <<'EOF'
Oct 16 12:00:00 host kwin_wayland[1]: qml: kwin-canvas perf: open
kwin-canvas perf: open
kwin-canvas perf: open
kwin-canvas perf: first-paint ms=10
kwin-canvas perf: first-paint ms=20
kwin-canvas perf: first-paint ms=30
kwin-canvas perf: first-paint ms=40
kwin-canvas perf: settle ms=100 zoom=0.5
kwin-canvas perf: settle ms=300 zoom=0.4
kwin-canvas perf: settle ms=200 zoom=0.45
kwin-canvas perf: slide dist=1200 ms=380
kwin-canvas perf: ticks n=120 p50=16.6 p95=21.1 max=48.2
kwin-canvas perf: hover-fetch ms=7
something unrelated
EOF
out=$(bash "$CLI" perf --from "$T/journal" 2>&1)
rc=$?
exit_is "perf: exit 0" 0
has "perf: line count" "13 lines"
has "perf: open counted" "open         -          3"
has "perf: first-paint stats" "first-paint  ms         4        10        25        40        40"
has "perf: settle ms sorted before stats" "settle       ms         3       100       200       300       300"
has "perf: a decimal key" "settle       zoom       3       0.4      0.45       0.5       0.5"
has "perf: ticks p50 is a float" "ticks        p50        1      16.6      16.6      16.6      16.6"
has "perf: slide dist" "slide        dist       1      1200      1200      1200      1200"
has "perf: hover-fetch" "hover-fetch  ms         1         7         7         7         7"
: > "$T/empty"
out=$(bash "$CLI" perf --from "$T/empty" 2>&1)
rc=$?
exit_is "perf: nothing to read is not an error" 0
has "perf: says plainly nothing was found" "no perf lines since"
out=$(bash "$CLI" perf --bogus 2>&1)
rc=$?
exit_is "perf: an unknown option fails" 1
out=$(bash "$CLI" perf --from "$T/does-not-exist" 2>&1)
rc=$?
exit_is "perf: an unreadable file fails" 1

# ---- the plugin's version against the running KWin ----
# The factory stamp KWin checks is "PluginFactoryInterface<version>" inside the .so.
printf 'x org.kde.kwin.PluginFactoryInterface6.8.0 y' > "$PLUG/kwin_canvas_passthrough.so"
doctor
has "plugin version: matching is OK" "OK    plugin     built for KWin 6.8.0, the version running"
KWV=6.9.0 doctor
exit_is "plugin version: mismatch is a FAIL, exit 1" 1
has "plugin version: FAIL names both versions" "FAIL  plugin     built for KWin 6.8.0 but this is KWin 6.9.0"
has "plugin version: FAIL names the symptom and the fix" "make plugin"
KWV= doctor
has "plugin version: unknown KWin is not a mismatch" "INFO  plugin     cannot read"
: > "$PLUG/kwin_canvas_passthrough.so"
doctor
has "plugin version: an unstamped file is not a mismatch" "INFO  plugin     cannot read"
rm -f "$PLUG/kwin_canvas_passthrough.so"
doctor
has "plugin version: absent plugin is INFO" "INFO  plugin     no pass-through plugin installed"
unset KWV
printf 'x org.kde.kwin.PluginFactoryInterface6.8.0 y' > "$PLUG/kwin_canvas_passthrough.so"
pc() { out=$(env PATH="$T/bin:$PATH" DOCTOR_PLUGIN_DIR="$PLUG" DOCTOR_KWIN_VERSION="$1" bash "$CLI" plugincheck "${@:2}" 2>&1); rc=$?; }
pc 6.8.0
exit_is "plugincheck: match exits 0" 0
pc 6.9.0
exit_is "plugincheck: mismatch exits 1" 1
has "plugincheck: says built for and running" "built for KWin 6.8.0 but this is KWin 6.9.0"
printf '#!/bin/sh\necho "$@" > "%s/notified"\n' "$T" > "$T/bin/notify-send"; chmod 755 "$T/bin/notify-send"
rm -f "$T/notified"; pc 6.8.0 --notify
[ ! -e "$T/notified" ]; check "plugincheck: no notification when it matches" $?
pc 6.9.0 --notify
[ -s "$T/notified" ]; check "plugincheck: --notify raises one on a mismatch" $?
pc 6.9.0 --after 0 --notify
[ -s "$T/notified" ]; check "plugincheck: --after 0 still notifies" $?
pc 6.9.0 --bogus
exit_is "plugincheck: an unknown option exits 2" 2
rm -f "$T/notified" "$T/bin/notify-send"; pc 6.9.0
[ ! -e "$T/notified" ]; check "plugincheck: no --notify, no notification" $?

# ---- QML errors: doctor, check ----
: > "$T/journal-none"
cat > "$T/journal-bad" <<'EOF'
file:///home/u/.local/share/kwin/effects/kwin-canvas/contents/ui/ui.qml?rev=52:22:5: Grip is not a type
file:///home/u/.local/share/kwin/effects/kwin-canvas/contents/ui/ui.qml?rev=52:22:5: Grip is not a type
file:///home/u/.local/share/kwin/effects/kwin-canvas/contents/ui/ui.qml?rev=52:1430:9: QML Loader: Binding loop detected for property "active":
qrc:/qt/qml/org/kde/plasma/components/Menu.qml:30:26: TypeError: Cannot read property 'width' of null
kwin-canvas ui: loaded
EOF
cat > "$T/journal-decor" <<'EOF'
file:///home/u/.local/share/kwin/decorations/kwin-canvas-decoration/contents/ui/main.qml:32:1: QML Decoration: Binding loop detected for property "accent":
EOF
doctor
has "qml: none logged is OK" "OK    qml        no QML error from the canvas logged since boot"
JOURNAL="$T/journal-bad" doctor
has "qml: the effect's errors fail, counted once each, named as the effect's" "FAIL  qml        2 distinct QML errors from the canvas since boot, the first: effect ui.qml:1430:9: QML Loader"
lacks "qml: Plasma's own Menu.qml is not ours" "Menu.qml"
has "qml: the advice holds for a stale session and a bug alike" "a relogin onto the installed code clears what is already fixed"
lacks "qml: no blind reinstall advice" "half built"
JOURNAL="$T/journal-decor" doctor
has "qml: the decoration's error is named as the decoration's, not the effect's" "FAIL  qml        1 distinct QML errors from the canvas since boot, the first: decoration main.qml:32:1: QML Decoration"

# ---- the spot book's login line: doctor ----
cat > "$T/journal-spots" <<'EOF'
kwin-canvas spots: a login put back 2 windows, held 0 moves by another restorer, book 30 spots
kwin-canvas spots: a login put back 4 windows, held 3 moves by another restorer (brave-browser 2, dev.zed.Zed 1), book 41 spots
EOF
doctor
has "spots: no line since boot is said, not counted" "INFO  spots      no login summary since boot"
JOURNAL="$T/journal-spots" doctor
has "spots: the last login's line, held moves an OK" "OK    spots      a login put back 4 windows, held 3 moves by another restorer (brave-browser 2, dev.zed.Zed 1), book 41 spots"
lacks "spots: only the last login" "put back 2 windows"
write_kwinrc "RestoreSpots=false"
JOURNAL="$T/journal-spots" doctor
has "spots: RestoreSpots off is said" "INFO  spots      RestoreSpots is off"
lacks "spots: no other restorer, no warning" "Remember Window Positions"
write_kwinrc "" true "rememberwindowpositionsEnabled=true"
JOURNAL="$T/journal-spots" doctor
has "spots: another restorer warns" "WARN  spots      the Remember Window Positions script is on"
has "spots: and the login's line is still there" "OK    spots      a login put back 4 windows"
write_kwinrc
ck() { out=$(env PATH="$T/bin:$PATH" DOCTOR_PLUGIN_DIR="$PLUG" DOCTOR_KWIN_VERSION="${KWV:-6.8.0}" DOCTOR_JOURNAL_FILE="$1" bash "$CLI" check "${@:2}" 2>&1); rc=$?; }
ck "$T/journal-none"
exit_is "check: plugin matches and no QML error exits 0" 0
printf '#!/bin/sh\necho "$@" >> "%s/notified"\n' "$T" > "$T/bin/notify-send"; chmod 755 "$T/bin/notify-send"
rm -f "$T/notified"; ck "$T/journal-bad" --notify
exit_is "check: QML errors exit 1" 1
grep -q "partly broken" "$T/notified"; check "check: --notify raises the QML notification" $?
rm -f "$T/notified"; KWV=6.9.0 ck "$T/journal-none" --notify
exit_is "check: a plugin mismatch exits 1" 1
grep -q "kwin-canvas fix-plugin" "$T/notified"; check "check: the plugin notification names fix-plugin" $?
rm -f "$T/notified" "$T/bin/notify-send"
# ---- fix-plugin ----
mkdir -p "$T/frepo/effect" "$T/frepo/build/plugin/bin/kwin/plugins" "$T/fdest"; : > "$T/frepo/effect/metadata.json"; : > "$T/frepo/VERSION"
printf 'plugin:\n\t@printf "x org.kde.kwin.PluginFactoryInterface6.8.0 y" > build/plugin/bin/kwin/plugins/kwin_canvas_passthrough.so\n' > "$T/frepo/Makefile"
out=$(env PATH="$T/bin:$PATH" DOCTOR_REPO="$T/frepo" DOCTOR_PLUGIN_DIR="$T/fdest" DOCTOR_KWIN_VERSION=6.8.0 FIX_SUDO=env bash "$CLI" fix-plugin 2>&1); rc=$?
exit_is "fix-plugin: builds and installs, exit 0" 0
[ -f "$T/fdest/kwin_canvas_passthrough.so" ]; check "fix-plugin: the plugin lands in the plugin dir" $?
has "fix-plugin: says what it built and to relogin" "built for KWin 6.8.0. Log out and back in"
cp "$CLI" "$T/cli-copy"; out=$(cd / && env PATH="$T/bin:$PATH" KWIN_CANVAS_REPO= bash "$T/cli-copy" fix-plugin 2>&1); rc=$?
exit_is "fix-plugin: no checkout exits 1" 1
has "fix-plugin: no checkout says how to point at one" "set KWIN_CANVAS_REPO"

# ---- setup ----
SC="$T/setupcfg"; mkdir -p "$SC"
printf '[Windows]\nFocusPolicy=ClickToFocus\nDelayFocusInterval=150\n' > "$SC/kwinrc"
printf '[KDE]\nAnimationDurationFactor=1\n' > "$SC/kdeglobals"
su() { out=$(printf "$1" | env PATH="$T/bin:$PATH" SETUP_CONFIG="$SC" SETUP_NO_RECONFIGURE=1 bash "$CLI" setup "${@:2}" 2>&1); rc=$?; }
su "" --check
exit_is "setup --check: exit 0" 0
has "setup --check: a differing setting is listed" "set?  FocusPolicy                  ClickToFocus -> FocusFollowsMouse"
has "setup --check: a matching one is ok" "ok    DelayFocusInterval"
grep -q "FocusPolicy=ClickToFocus" "$SC/kwinrc"; check "setup --check: changes nothing" $?
su "y\nn\n"
grep -q "FocusPolicy=FocusFollowsMouse" "$SC/kwinrc"; check "setup: a y changes that setting" $?
grep -q "AutoRaise=" "$SC/kwinrc"; [ $? -ne 0 ]; check "setup: an n leaves the next alone" $?
has "setup: counts what it changed" "kwin-canvas setup: 1 changed"
su "" 
grep -q "AutoRaise=" "$SC/kwinrc"; [ $? -ne 0 ]; check "setup: no answer (end of input) changes nothing" $?

# ---- plugin-hook ----
mkdir -p "$T/frepo/packaging" "$T/frepo/plugin" "$T/hooks" "$T/hooklib" "$T/hdest"
cp "$HERE/packaging/kwin-canvas-plugin.hook" "$HERE/packaging/kwin-canvas-rebuild-plugin.in" "$T/frepo/packaging/"
: > "$T/frepo/plugin/CMakeLists.txt"
printf '#!/bin/sh\nwhile [ "$1" != "--" ]; do shift; done; shift; exec "$@"\n' > "$T/bin/runuser"; chmod 755 "$T/bin/runuser"
ph() { out=$(env PATH="$T/bin:$PATH" DOCTOR_REPO="$T/frepo" HOOK_DIR="$T/hooks" HOOK_LIBDIR="$T/hooklib" DOCTOR_PLUGIN_DIR="$T/hdest" DOCTOR_KWIN_VERSION=6.8.0 FIX_SUDO=env bash "$CLI" plugin-hook "$@" 2>&1); rc=$?; }
ph install
exit_is "plugin-hook install: exit 0" 0
grep -q "^Target = kwin$" "$T/hooks/kwin-canvas-plugin.hook"; check "plugin-hook: the hook triggers on kwin" $?
grep -q "^Exec = $T/hooklib/rebuild-plugin$" "$T/hooks/kwin-canvas-plugin.hook"; check "plugin-hook: the hook runs the installed script" $?
grep -q "^REPO='$T/frepo'$" "$T/hooklib/rebuild-plugin"; check "plugin-hook: the script knows the checkout" $?
grep -q "^OWNER='$(id -un)'$" "$T/hooklib/rebuild-plugin"; check "plugin-hook: and builds as its owner" $?
[ -f "$T/hdest/kwin_canvas_passthrough.so" ]; check "plugin-hook: installing runs it once, so the plugin is current now" $?
has "plugin-hook: the run says it rebuilt" "the plugin is rebuilt for the new KWin"
rm -rf "$T/frepo/plugin"; out=$(env PATH="$T/bin:$PATH" "$T/hooklib/rebuild-plugin" 2>&1); rc=$?
exit_is "rebuild-plugin: no checkout never fails the transaction" 0
has "rebuild-plugin: and says so" "no checkout at"
mkdir -p "$T/frepo/plugin"; : > "$T/frepo/plugin/CMakeLists.txt"
ph remove
[ ! -e "$T/hooks/kwin-canvas-plugin.hook" ] && [ ! -e "$T/hooklib/rebuild-plugin" ]; check "plugin-hook remove: both files go" $?
ph bogus
exit_is "plugin-hook: an unknown verb exits 2" 2
rm -f "$T/bin/runuser"

# ---- perf --week ----
cat > "$T/week.log" <<'EOF'
2026-10-22T10:00:00-0700 host kwin_wayland[1]: kwin-canvas perf: first-paint ms=90
2026-10-22T10:00:01-0700 host kwin_wayland[1]: kwin-canvas perf: ticks n=50 p50=250 p95=250 max=718
2026-10-22T10:00:01-0700 host kwin_wayland[1]: kwin-canvas perf: built n=300 moving=79 weave=79
2026-10-23T10:00:00-0700 host kwin_wayland[1]: kwin-canvas perf: first-paint ms=40
2026-10-23T10:00:00-0700 host kwin_wayland[1]: kwin-canvas perf: first-paint ms=50
2026-10-23T10:00:00-0700 host kwin_wayland[1]: kwin-canvas perf: first-paint ms=60
2026-10-23T10:00:01-0700 host kwin_wayland[1]: kwin-canvas perf: ticks n=200 p50=16 p95=20 max=40
2026-10-23T10:00:01-0700 host kwin_wayland[1]: kwin-canvas perf: built n=30 moving=0
EOF
out=$(bash "$CLI" perf --week "$T/week.log" 2>&1); rc=$?
exit_is "perf --week: exit 0" 0
has "perf --week: a slow day shows its slow and rebuilding session" "2026-10-22        1            90 ms      1              1"
has "perf --week: a good day shows the median first paint" "2026-10-23        1            50 ms      0              0"
: > "$T/week-empty.log"
out=$(bash "$CLI" perf --week "$T/week-empty.log" 2>&1)
has "perf --week: nothing logged says so" "no perf lines in the last seven days"

# ---- perf: the late ticks ----
cat > "$T/stall.log" <<'EOF'
kwin-canvas perf: open
kwin-canvas perf: stall ms=120 cam=goal quiet=0 entries=5 ql=0 cpu=40 gpu=20 mem=50
kwin-canvas perf: stall ms=90 cam=- quiet=1 entries=5 ql=0 cpu=41 gpu=21 mem=50
kwin-canvas perf: ticks n=100 p50=16 p95=30 max=120
EOF
out=$(bash "$CLI" perf --from "$T/stall.log" 2>&1); rc=$?
exit_is "perf stall: exit 0" 0
has "perf stall: the stall's ms is summarised" "stall        ms"
has "perf stall: the late-tick list is headed" "late ticks (60 ms or more), 2 in all; the last 12:"
has "perf stall: a late tick is listed with its cause" "  stall ms=120 cam=goal quiet=0 entries=5 ql=0 cpu=40 gpu=20 mem=50"
head -3 "$T/stall.log" | sed -n '1p;4p' > "$T/nostall.log"
out=$(bash "$CLI" perf --from "$T/nostall.log" 2>&1)
lacks "perf stall: no list without a stall" "late ticks"

# ---- doctor: a chord KDE's own action holds over a Canvas action ----
# kglobalaccel gives a chord to the first action that asks; KWin's own actions register before
# the effect's. The action table in the CLI must name what main.qml registers.
while IFS='=' read -r action knob; do
    [ -n "$action" ] || continue
    grep -qF "name: \"$action\"" "$HERE/effect/contents/ui/main.qml"; check "action table: \"$action\" is a ShortcutHandler in main.qml" $?
    grep -qF "configuration.$knob" "$HERE/effect/contents/ui/main.qml"; check "action table: $knob is read by main.qml" $?
done <<<"$(sed -n '/^CANVAS_ACTIONS="/,/"$/p' "$CLI" | sed 's/^CANVAS_ACTIONS="//; s/"$//')"
write_held_shortcuts() { # KDE holds Meta+Alt+Left and both reverse chords; the canvas's walk is registered with none
    cat > "$CFG/kglobalshortcutsrc" <<'EOF'
[kwin]
Canvas Walk Left=none,none,Canvas: walk to the window to the left
Switch Window Left=Meta+Alt+Left,Meta+Alt+Left,Switch to Window to the Left
Walk Through Windows (Reverse)=Alt+Shift+Tab\tMeta+Shift+Tab,Alt+Shift+Tab\tMeta+Shift+Tab,Walk Through Windows (Reverse)
Canvas Switcher=Meta+Tab,none,Canvas: the switcher
EOF
}
write_held_shortcuts
doctor
exit_is "held: exit 1" 1
has "held: the registered action with none names its holder" 'FAIL  shortcuts  Canvas Walk Left wants Meta+Alt+Left, which "Switch to Window to the Left" (KWin) holds'
has "held: an action not yet registered (the effect predates it) is named too" 'FAIL  shortcuts  Canvas Switcher Alternate Reverse wants Alt+Shift+Tab, which "Walk Through Windows (Reverse)" (KWin) holds'
has "held: the other reverse chord too" 'Canvas Switcher Reverse wants Meta+Shift+Tab, which "Walk Through Windows (Reverse)"'
lacks "held: a chord the canvas holds itself is fine" "Canvas Switcher wants"
lacks "held: a chord nobody holds is fine" "Canvas Walk Right wants"
printf '[Effect-kwin-canvas]\nWalkLeftShortcut=Meta+Alt+Home\n' >> "$CFG/kwinrc"
doctor
lacks "held: kwinrc's own chord for the knob is what counts" "Canvas Walk Left wants"
write_kwinrc; write_shortcuts; write_clean_shortcuts
doctor
has "held: none held is OK" "OK    shortcuts  no key sequence is active on a Canvas action and another action, and no chord the canvas wants is held"

# ---- setup: taking a held chord over through kglobalaccel ----
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s/kga"\n' "$T" > "$T/bin/busctl"; chmod 755 "$T/bin/busctl"
mkdir -p "$SC" "$T/setupdata"; cp -r "$DATA/kwin" "$T/setupdata/"
cp "$CFG/kglobalshortcutsrc" "$SC/kglobalshortcutsrc"; write_held_shortcuts; mv "$CFG/kglobalshortcutsrc" "$SC/kglobalshortcutsrc"
printf '[Windows]\nFocusPolicy=FocusFollowsMouse\nDelayFocusInterval=150\nAutoRaise=true\nAutoRaiseInterval=300\nClickRaise=false\n[Effect-kwin-canvas]\nBorderActivate=1,3,5,7\nBorderZoom=fit\n[Plugins]\nzoomEnabled=false\n[org.kde.kdecoration2]\nlibrary=org.kde.kwin.aurorae\ntheme=kwin-canvas-decoration\n' > "$SC/kwinrc"
: > "$SC/kdeglobals"
sd() { out=$(printf "$1" | env PATH="$T/bin:$PATH" SETUP_CONFIG="$SC" SETUP_DATA="$T/setupdata" SETUP_NO_RECONFIGURE=1 bash "$CLI" setup "${@:2}" 2>&1); rc=$?; }
sd "" --check
has "setup --check: an absent key at KDE's default is ok (AnimationDurationFactor)" "ok    AnimationDurationFactor"
has "setup --check: a held chord is listed" 'take? "Switch to Window to the Left" holds Meta+Alt+Left, which Canvas Walk Left wants'
has "setup --check: a held chord counts as pending" "3 to change"
[ ! -e "$T/kga" ]; check "setup --check: kglobalaccel is not called" $?
# The held chords come in the action table's order: Switcher Reverse, Switcher Alternate Reverse, Walk Left.
sd "n\nn\ny\n"
exit_is "setup: taking a chord exits 0" 0
grep -qx -- '--user call org.kde.kglobalaccel /kglobalaccel org.kde.KGlobalAccel setForeignShortcutKeys asa(ai) 4 kwin Switch Window Left KWin Switch to Window to the Left 0' "$T/kga"; check "setup: KDE's action loses the chord (its only one)" $?
grep -qx -- '--user call org.kde.kglobalaccel /kglobalaccel org.kde.KGlobalAccel setForeignShortcutKeys asa(ai) 4 kwin Canvas Walk Left KWin Canvas Walk Left 1 1 419430418' "$T/kga"; check "setup: the registered Canvas action gets it as Qt's integer (Meta+Alt+Left)" $?
has "setup: says the action has it" "Canvas Walk Left has it now"
[ "$(grep -c . "$T/kga")" -eq 2 ]; check "setup: the two answered n touch nothing" $?
rm -f "$T/kga"; sd "y\nn\nn\n"
grep -qx -- '--user call org.kde.kglobalaccel /kglobalaccel org.kde.KGlobalAccel setForeignShortcutKeys asa(ai) 4 kwin Walk Through Windows (Reverse) KWin Walk Through Windows (Reverse) 1 1 184549377' "$T/kga"; check "setup: KDE's action keeps its other chord (Alt+Shift+Tab stays when Meta+Shift+Tab is taken)" $?
has "setup: an unregistered Canvas action takes it at the next login" "Canvas Switcher Reverse takes it at the next login"
rm -f "$T/kga" "$T/bin/busctl"

# ---- status, help, the debug channel ----
out=$(env PATH="$T/bin:$PATH" bash "$CLI" status 2>&1); rc=$?
exit_is "status: a reading exits 0" 0
has "status: says loaded and the plugin" "effect loaded: true; pass-through plugin: yes"
out=$(env PATH="$T/bin:$PATH" FAKE_LOADED=fail bash "$CLI" status 2>&1); rc=$?
exit_is "status: no answer from KWin exits 1" 1
has "status: and says so" "no session"
out=$(env PATH="$T/nodiff" "$BASH" "$CLI" help 2>&1); rc=$?
exit_is "help: needs no qdbus6" 0
has "help: prints the commands" "kwin-canvas doctor"
mkdir -p "$T/sendcfg"
out=$(env PATH="$T/bin:$PATH" XDG_CONFIG_HOME="$T/sendcfg" bash "$CLI" toggle 2>&1); rc=$?
exit_is "send: toggle exits 0" 0
grep -q '^DebugSeq=1$' "$T/sendcfg/kwinrc"; check "send: the sequence number is kept" $?
! grep -q '^DebugCommand=' "$T/sendcfg/kwinrc"; check "send: the command is cleared once sent (it ran again at every login)" $?

echo "cli: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
