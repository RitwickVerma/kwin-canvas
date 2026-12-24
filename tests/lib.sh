#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Aaron Bockelie <aaronsb@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
# Test library for kwin-canvas. Sourced by tests/run.sh; scenarios are sourced
# after it and define run_scenario(). Reuses dev/nest.sh for everything that
# talks to the nested compositor.

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
export NEST_NAME=${NEST_NAME:-test}
# Offscreen: a nest that is a window on the live desktop slows to a crawl when
# that window is covered, and every timing in the scenarios goes with it.
export NEST_VIRTUAL=${NEST_VIRTUAL:-1}
# shellcheck source=../dev/nest.sh
source "$HERE/dev/nest.sh"
# nest.sh sets -e for its own use; a test runner must survive failing checks.
set +e

OUT=${TEST_OUT:-$HERE/build/test}
GOLDEN_DIR=$HERE/tests/golden
UPDATE_GOLDEN=${UPDATE_GOLDEN:-0}
TOLERANCE=${GOLDEN_TOLERANCE:-0.03}
# Kept when already set: many scenarios begin with `source tests/lib.sh`, and a
# plain reset here zeroed the runner's tallies at each of them, so the closing
# "== pass N fail M" counted only what ran after the last such scenario and the
# exit status (`[ "$FAIL" = 0 ]`) forgot every earlier failure. The full run
# that found it printed fail 0 above a FAIL line, and 266 passes for 653 ok lines.
PASS=${PASS:-0}; FAIL=${FAIL:-0}; SKIP=${SKIP:-0}
# An inherited value that is not a plain number would break the $((PASS + 1))
# arithmetic: anything but digits starts that tally at 0.
for _t in PASS FAIL SKIP; do
    case ${!_t:-} in ''|*[!0-9]*) printf -v "$_t" 0 ;; *) printf -v "$_t" %d "$((10#${!_t}))" ;; esac
done
unset _t
LAST_STATE=""
mkdir -p "$OUT"

# ---- driving the effect -----------------------------------------------------
# c "command": send a debug command, keep the state it printed. Read the state
# in this shell: sget reads $LAST_STATE, so `v=$(c state; sget visible)` in a
# subshell sees the parent's stale value, not the one just printed.
c() {
    LAST_STATE=$(cmd "$1")
}

# setcfg KEY VALUE: write an effect config key and reconfigure the effect, the
# way the settings page does (the harness's reconfigure is what re-reads the
# file, so a scenario can flip one knob without restarting the nest). The `--`
# is kwriteconfig6's end of options: a value that starts with a dash is a value,
# not a flag it should complain about.
setcfg() {
    kwriteconfig6 --file "$CONF/kwinrc" --group Effect-kwin-canvas --key "$1" -- "$2"
    c state >/dev/null
}

# kwinjs CODE [SETTLE]: run a KWin script in the nest, as a user's script or a
# tiler would act on a window (maximize, tile), and give it SETTLE seconds
# (0.8). The script finds windows by caption: FIND_KWRITE sets w to KWrite's.
FIND_KWRITE='var w = null; workspace.stackingOrder.forEach(function (x) { if (String(x.caption).indexOf("KWrite") >= 0) w = x; });'
kwinjs() {
    # Each call is its own script (a per-call name and file): a script still loaded from an
    # earlier call (a backgrounded one) cannot make this one's load fail silently, and a
    # failed load is said rather than passed over, since the caller's grep would then read the
    # previous call's line and compare two stale values.
    local f id name; KWINJS_SEQ=$((${KWINJS_SEQ:-0} + 1)); name="kwinjs$KWINJS_SEQ$$"; f="$OUT/$name.js"
    printf '%s\n' "$1" > "$f"
    id=$(nq org.kde.KWin /Scripting org.kde.kwin.Scripting.loadScript "$f" "$name" | tail -1)
    case "$id" in ''|*[!0-9]*|-*) echo "kwinjs: the script did not load (id '$id')" >&2; rm -f "$f"; return 1 ;; esac
    nq org.kde.KWin /Scripting/Script"$id" org.kde.kwin.Script.run >/dev/null
    sleep "${2:-0.8}"
    nq org.kde.KWin /Scripting org.kde.kwin.Scripting.unloadScript "$name" >/dev/null
    rm -f "$f"
}

# thread_mid AX AY AW AH BX BY BW BH: the middle of the thread between two windows, which runs
# along the centre line from where it leaves the first rect to where it enters the second
# (Logic.edgeSegment). Prints "x y" in plane px; a pair whose centres lie inside each other has
# no thread and prints nothing.
thread_mid() {
    awk -v ax="$1" -v ay="$2" -v aw="$3" -v ah="$4" -v bx="$5" -v by="$6" -v bw="$7" -v bh="$8" 'BEGIN {
        x1 = ax + aw / 2; y1 = ay + ah / 2; x2 = bx + bw / 2; y2 = by + bh / 2
        t0 = -1; t1 = -1
        for (i = 0; i <= 400; i++) {
            t = i / 400; px = x1 + (x2 - x1) * t; py = y1 + (y2 - y1) * t
            ina = (px >= ax && px <= ax + aw && py >= ay && py <= ay + ah)
            inb = (px >= bx && px <= bx + bw && py >= by && py <= by + bh)
            if (t0 < 0 && !ina) t0 = t
            if (t0 >= 0 && t1 < 0 && inb) t1 = t
        }
        if (t0 < 0 || t1 < 0 || t1 - t0 < 0.001) exit
        t = (t0 + t1) / 2
        printf "%d %d\n", x1 + (x2 - x1) * t, y1 + (y2 - y1) * t
    }'
}

# sget zoom|viewx|viewy|visible|activity|entries|popups|nactivities  -> value from the last state line
sget() {
    local line; line=$(head -1 <<<"$LAST_STATE")
    case $1 in
        zoom)    sed -n 's/.*zoom=\([0-9.]*\).*/\1/p' <<<"$line" ;;
        viewx)   sed -n 's/.*view=(\([-0-9.]*\),.*/\1/p' <<<"$line" ;;
        viewy)   sed -n 's/.*view=([-0-9.]*,\([-0-9.]*\)).*/\1/p' <<<"$line" ;;
        visible) sed -n 's/.*visible=\([a-z]*\).*/\1/p' <<<"$line" ;;
        activity) sed -n 's/.*activity=\(.*\) entries=.*/\1/p' <<<"$line" ;;
        entries) sed -n 's/.*entries=\([0-9]*\).*/\1/p' <<<"$line" ;;
        popups)  sed -n 's/.* popups=\([0-9]*\).*/\1/p' <<<"$line" ;;
        menus)   sed -n 's/.* menus=\([0-9]*\).*/\1/p' <<<"$line" ;;
        nav)     sed -n 's/.* nav=\([a-z-]*\).*/\1/p' <<<"$line" ;;
        screens)  sed -n 's/.* screens=\([0-9]*\).*/\1/p' <<<"$line" ;;
        backdrop) sed -n 's/.* backdrop=\([0-9]*\).*/\1/p' <<<"$line" ;;
        cam)      sed -n 's/.* cam=\([a-z-]*\).*/\1/p' <<<"$line" ;;
        clusters) sed -n 's/.* clusters=\([0-9]*\).*/\1/p' <<<"$line" ;;
        cluster)  sed -n 's/.* cluster=#\([0-9]*\).*/\1/p' <<<"$line" ;;
        draglag)  sed -n 's/.* draglag=\([0-9]*\).*/\1/p' <<<"$line" ;;
        lean)     sed -n 's/.* lean=\([-0-9.]*\).*/\1/p' <<<"$line" ;;
        seam)     sed -n 's/.* seam=\([0-9]*\).*/\1/p' <<<"$line" ;;
        moves)    sed -n 's/.* moves=\([0-9]*\).*/\1/p' <<<"$line" ;;
        dragraw)  sed -n 's/.* dragraw=\([0-9]*\).*/\1/p' <<<"$line" ;;
        undo)     sed -n 's/.* undo=\([0-9]*\).*/\1/p' <<<"$line" ;;
        snaps)    sed -n 's/.* snaps=\([0-9]*\).*/\1/p' <<<"$line" ;;
        throw)    sed -n 's/.* throw=\([-0-9,]*\).*/\1/p' <<<"$line" ;;
        bookmarks) sed -n 's/.* bookmarks=\([0-9]*\).*/\1/p' <<<"$line" ;;
        spots)    sed -n 's/.* spots=\([0-9]*\).*/\1/p' <<<"$line" ;;
        restored) sed -n 's/.* restored=\([0-9]*\).*/\1/p' <<<"$line" ;;
        restoring) sed -n 's/.* restoring=\([0-9]*\).*/\1/p' <<<"$line" ;;
        front)    sed -n 's/.* front=\([0-9]*\).*/\1/p' <<<"$line" ;;
        frontheld) sed -n 's/.* frontheld=\([0-9]*\).*/\1/p' <<<"$line" ;;
        held)     sed -n 's/.* held=\([0-9]*\).*/\1/p' <<<"$line" ;;
        deskwin) sed -n 's/.* deskwin=\([0-9]*\).*/\1/p' <<<"$line" ;;
        map)      sed -n 's/.* map=\([a-z-]*\).*/\1/p' <<<"$line" ;;
        ql)       sed -n 's/.* ql=\([0-9]*\).*/\1/p' <<<"$line" ;;
        cpu)      sed -n 's/.* cpu=\([0-9]*\).*/\1/p' <<<"$line" ;;
        gpu)      sed -n 's/.* gpu=\(-\?[0-9]*\).*/\1/p' <<<"$line" ;;
        mem)      sed -n 's/.* mem=\([0-9]*\).*/\1/p' <<<"$line" ;;
        vram)     sed -n 's/.* vram=\([0-9]*\).*/\1/p' <<<"$line" ;;
        offscreen) sed -n 's/.* offscreen=\([0-9]*\).*/\1/p' <<<"$line" ;;
        mover)    sed -n 's/.* mover=\([a-z]*\).*/\1/p' <<<"$line" ;;
        graph)    sed -n 's/.* graph=\([-0-9/]*\).*/\1/p' <<<"$line" ;;
        switcher) sed -n 's/.* switcher=\([a-z-]*\).*/\1/p' <<<"$line" ;;
        kept)     sed -n 's/.* kept=\([0-9]*\).*/\1/p' <<<"$line" ;;
        top)      sed -n 's/.* top=\(.*\) active=.*$/\1/p' <<<"$line" ;;
        active)   sed -n 's/.* active=\(.*\)$/\1/p' <<<"$line" ;;
        nactivities) grep -c '^  {' <<<"$LAST_STATE" ;;
    esac
}

# screenrect INDEX -> "X Y W H" of an output, from the state's screen lines.
screenrect() {
    awk -v i="$1" '$1 == "screen[" i "]" { split($3, a, /[x+]/); printf "%d %d %d %d", a[3], a[4], a[1], a[2] }' <<<"$LAST_STATE"
}

# screenname INDEX -> that output's name, as KWin reports it (the name a hidden
# frame is recorded under).
screenname() {
    awk -v i="$1" '$1 == "screen[" i "]" { print $2 }' <<<"$LAST_STATE"
}

# eget CAPTION_SUBSTR x|y|w|h|fx|fy|activity|index  -> field of the matching entry
eget() {
    local line; line=$(grep -a "^  \[[0-9]*\] .*$1" <<<"$LAST_STATE" | head -1)
    [ -n "$line" ] || { echo ""; return; }
    case $2 in
        index)   sed -n 's/^  \[\([0-9]*\)\].*/\1/p' <<<"$line" ;;
        x)       sed -n 's/.*canvas=(\([-0-9.]*\),.*/\1/p' <<<"$line" ;;
        y)       sed -n 's/.*canvas=([-0-9.]*,\([-0-9.]*\) .*/\1/p' <<<"$line" ;;
        w)       sed -n 's/.*canvas=([-0-9.]*,[-0-9.]* \([0-9.]*\)x.*/\1/p' <<<"$line" ;;
        h)       sed -n 's/.*canvas=([-0-9.]*,[-0-9.]* [0-9.]*x\([0-9.]*\)).*/\1/p' <<<"$line" ;;
        fx)      sed -n 's/.*frame=(\([-0-9.]*\),.*/\1/p' <<<"$line" ;;
        fy)      sed -n 's/.*frame=([-0-9.]*,\([-0-9.]*\)).*/\1/p' <<<"$line" ;;
        z)       sed -n 's/.* z=\([0-9]*\).*/\1/p' <<<"$line" ;;
        activity) sed -n 's/.*activity=\(.*\)$/\1/p' <<<"$line" ;;
    esac
}

# tget INDEX x|y|name|hidden  -> an activity target from the last state block
tget() {
    local line; line=$(grep -a "^  {$1}" <<<"$LAST_STATE" | head -1)
    case $2 in
        x) sed -n 's/.*target=(\([-0-9.]*\),.*/\1/p' <<<"$line" ;;
        y) sed -n 's/.*target=([-0-9.]*,\([-0-9.]*\)).*/\1/p' <<<"$line" ;;
        name) sed -n 's/^  {[0-9]*} \(.*\) target=.*/\1/p' <<<"$line" ;;
        hidden) sed -n 's/.*hidden=\(.*\)$/\1/p' <<<"$line" ;;
    esac
}

# ---- assertions -------------------------------------------------------------
ok()   { PASS=$((PASS + 1)); echo "    ok   $1"; }
fail() { FAIL=$((FAIL + 1)); echo "    FAIL $1"; }
skip() { SKIP=$((SKIP + 1)); echo "    skip $1"; }

assert_eq() {   # name actual expected
    if [ "$2" = "$3" ]; then ok "$1 = $3"; else fail "$1: expected '$3', got '$2'"; fi
}
assert_near() { # name actual expected [tolerance]
    local tol=${4:-1}
    if [ -z "$2" ]; then fail "$1: no value"; return; fi
    if awk -v a="$2" -v e="$3" -v t="$tol" 'BEGIN{d=a-e; if (d<0) d=-d; exit !(d<=t)}'; then
        ok "$1 = $2 (~$3)"
    else
        fail "$1: expected ~$3 (±$tol), got $2"
    fi
}
assert_true() { # name shell-test-args...
    local name=$1; shift
    if test "$@"; then ok "$name"; else fail "$name"; fi
}

# ---- screenshots ------------------------------------------------------------
# snap NAME: screenshot the nest; with UPDATE_GOLDEN=1 store it as the golden,
# otherwise compare against the golden (RMSE, normalized) within TOLERANCE.
snap() {
    local name=$1 file=$OUT/$1.png golden=$GOLDEN_DIR/$1.png
    sleep "${SNAP_SETTLE:-0.4}"
    shot "$file" >/dev/null
    [ -s "$file" ] || { fail "snap $name: screenshot failed"; return; }
    if [ "$UPDATE_GOLDEN" = 1 ]; then
        mkdir -p "$GOLDEN_DIR"; cp "$file" "$golden" || { fail "snap $name: cannot write $golden"; return; }; ok "golden $name updated"; return
    fi
    [ -f "$golden" ] || { skip "snap $name: no golden (make golden)"; return; }
    local metric
    # compare exits 1 whenever the images differ at all; the number is what matters.
    metric=$( { magick compare -metric RMSE "$golden" "$file" "$OUT/$name.diff.png" 2>&1 || true; } | sed -n 's/.*(\([0-9.e-]*\)).*/\1/p')
    if [ -z "$metric" ]; then fail "snap $name: compare failed"; return; fi
    if awk -v m="$metric" -v t="$TOLERANCE" 'BEGIN{exit !(m<=t)}'; then
        ok "snap $name (rmse $metric)"; rm -f "$OUT/$name.diff.png"
    else
        fail "snap $name: rmse $metric > $TOLERANCE, diff at $OUT/$name.diff.png"
    fi
}

# assert_same NAME A B [MAX]: the two shots taken by snap differ by at most MAX
# (0.003) of normalized RMSE - for a setting that must change nothing on screen.
assert_same() {
    local name=$1 a=$OUT/$2.png b=$OUT/$3.png max=${4:-0.003}
    if [ ! -s "$a" ] || [ ! -s "$b" ]; then fail "$name: a shot is missing"; return; fi
    local metric
    metric=$( { magick compare -metric RMSE "$a" "$b" "$OUT/$name.diff.png" 2>&1 || true; } | sed -n 's/.*(\([0-9.e-]*\)).*/\1/p')
    if [ -z "$metric" ]; then fail "$name: compare failed"; return; fi
    if awk -v m="$metric" -v t="$max" 'BEGIN{exit !(m <= t)}'; then
        ok "$name (rmse $metric)"; rm -f "$OUT/$name.diff.png"
    else
        fail "$name: rmse $metric > $max, the two shots differ"
    fi
}

# assert_differs NAME A B [MIN]: the two shots taken by snap differ by at least
# MIN (0.01) of normalized RMSE - for what a setting has to change on screen,
# where a golden would only pin one of the two.
assert_differs() {
    local name=$1 a=$OUT/$2.png b=$OUT/$3.png min=${4:-0.01}
    if [ ! -s "$a" ] || [ ! -s "$b" ]; then fail "$name: a shot is missing"; return; fi
    local metric
    metric=$( { magick compare -metric RMSE "$a" "$b" "$OUT/$name.diff.png" 2>&1 || true; } | sed -n 's/.*(\([0-9.e-]*\)).*/\1/p')
    if [ -z "$metric" ]; then fail "$name: compare failed"; return; fi
    if awk -v m="$metric" -v t="$min" 'BEGIN{exit !(m >= t)}'; then
        ok "$name (rmse $metric)"; rm -f "$OUT/$name.diff.png"
    else
        fail "$name: rmse $metric < $min, the two shots are the same"
    fi
}

# Open and put the camera at 1:1 on the current activity's frames, whatever OpenZoom is.
open_1to1() { c open; c home; c state >/dev/null; sleep 0.3; }
# The trailing c state is the drain: the debug channel replays through the
# config watcher, whose delivery can lag under load - the last command must
# be a harmless state read, so a late replay can never fire a stale "home"
# into the middle of a hold (the 103 class).

# ---- screen borders ---------------------------------------------------------
# Which borders the effect reserves, the key the Screen Edges settings page
# writes. The effect only re-reads it on a reconfigure, so a reload through c
# is what makes a new list take effect: the Instantiator then builds one
# ScreenEdgeHandler per number.
set_borders() {
    setcfg BorderActivate "$1"
}

# Push the pointer into border N of the screen rect X Y W H the way a hand
# does, and the way KWin wants it: the first event lands on the border's own
# pixel and the second one, ElectricBorderDelay (75 ms) later, lands on it
# again - which the outward move does, because KWin warps the pointer
# ElectricBorderPushbackPixels (1) inward after the first event, so the
# relative push clamps back onto the pixel. The window between the two events
# is that delay to ElectricBorderCooldown (350 ms): later than that and KWin
# takes the event for the start of a new attempt, which is why a smooth glide
# that stops on the pixel never fires (it leaves one event there), while a
# mouse that keeps pressing does. Border numbers are ElectricBorder: 0 top,
# clockwise, 7 top left, the same order as ScreenEdgeHandler.Edge.
#
# The rect matters on a multi-output desktop: KWin reserves an edge only on the
# outer sides of the arrangement, but puts the four corner zones on *every*
# screen (ElectricBorderAllScreenCorner), so a corner can be pushed on any
# output and an edge only on the side that ends the desktop.
push_border_on() {
    local b=$1 x0=$2 y0=$3 w=$4 h=$5
    local x y dx dy
    case $b in
        0) x=$((x0 + w / 2)); y=$y0;             dx=0;   dy=-20 ;;
        1) x=$((x0 + w - 1)); y=$y0;             dx=20;  dy=-20 ;;
        2) x=$((x0 + w - 1)); y=$((y0 + h / 2)); dx=20;  dy=0 ;;
        3) x=$((x0 + w - 1)); y=$((y0 + h - 1)); dx=20;  dy=20 ;;
        4) x=$((x0 + w / 2)); y=$((y0 + h - 1)); dx=0;   dy=20 ;;
        5) x=$x0;             y=$((y0 + h - 1)); dx=-20; dy=20 ;;
        6) x=$x0;             y=$((y0 + h / 2)); dx=-20; dy=0 ;;
        7) x=$x0;             y=$y0;             dx=-20; dy=-20 ;;
        *) echo "no such border: $b" >&2; return 1 ;;
    esac
    # A corner's pixel is its own. An edge is TouchTarget (8 px) wide and stops
    # cornerOffset (40 px) short of each corner, so the midpoints are safely on
    # the strip whatever the corner zones do.
    input move "$x" "$y"
    sleep 0.15
    input rel "$dx" "$dy"
}
push_border() { push_border_on "$1" 0 0 "$WIDTH" "$HEIGHT"; }

# A pointer placed on a border pixel and then taken away, the way a KVM switch
# (Deskflow, a network KVM, a remote session) drops a pointer onto this machine
# and the user then moves it: KWin wants two motion events on the pixel inside
# ElectricBorderDelay..Cooldown, and one is not an attempt. Returns after the
# move away, so a scenario can read the state.
kvm_drop_on_border() {
    local b=$1 x y
    case $b in
        0) x=$((WIDTH / 2)); y=0 ;;
        7) x=0; y=0 ;;
        6) x=0; y=$((HEIGHT / 2)) ;;
        4) x=$((WIDTH / 2)); y=$((HEIGHT - 1)) ;;
    esac
    input move "$x" "$y"
    sleep 0.5
    input move $((WIDTH / 2)) $((HEIGHT / 2))
}

# ---- fixture layout ---------------------------------------------------------
# A fixed arrangement of the fixture windows in canvas units. Everything
# assumes the current activity's target is (0,0), which resetview guarantees.
declare -A LAYOUT=(
    [KCalc]="100 120 480 420"
    [sample.txt]="640 120 700 520"
    [Konsole]="100 600 620 420"
    [Dolphin]="780 680 700 360"
    [Gwenview]="1400 120 460 420"
)
arrange() {
    local cap
    c cancel >/dev/null 2>&1 || true
    c resetview
    open_1to1
    # Twice: placeby sizes through the user-resize path, which snaps an edge to a neighbour still
    # standing at its old place (12 px); the second pass places against neighbours already moved,
    # so the layout comes out exact whatever the windows were doing before.
    for cap in "${!LAYOUT[@]}"; do c "placeby $cap ${LAYOUT[$cap]}"; done
    for cap in "${!LAYOUT[@]}"; do c "placeby $cap ${LAYOUT[$cap]}"; done
    sleep 0.6
    c commit
    # Deterministic screenshots: a fixed focus chain and stacking order (the
    # fixtures' launch order, KCalc on top), so the active window (shadow,
    # decoration) is always KCalc, the window KWin falls back to when KCalc
    # leaves the activity is always Gwenview, and overlaps stack the same,
    # whatever order the fixtures came up in; and the pointer parked where
    # it hovers nothing.
    for cap in sample.txt Konsole Dolphin Gwenview KCalc; do c "activate $cap"; done
    have_input && input move 1915 1075
    sleep 0.3
}

have_input() { [ -x "$HERE/build/tools/fakeinput" ]; }

# ---- a floated window's picture ---------------------------------------------
# The picture is where the eye sees the window: its canvas spot in view
# coordinates plus the float's offset from it, which the state line carries.
# float_picture [CAPTION]: "x y w h" in screen px (KCalc by default).
float_picture() {
    c state >/dev/null
    # The state prints a negative offset as "+-N"; awk reads that as 0.
    local line; line=$(grep -a "${1:-KCalc} canvas=" <<<"$LAST_STATE" | head -1 | sed 's/+-/-/g; s/+\([0-9]\)/\1/g')
    awk -v L="$line" -v vx="$(sget viewx)" -v vy="$(sget viewy)" -v z="$(sget zoom)" 'BEGIN{
        match(L, /canvas=\(-?[0-9.]+,-?[0-9.]+ [0-9]+x[0-9]+\)/); s = substr(L, RSTART + 8, RLENGTH - 9);
        split(s, a, /[, x]/); cx = a[1]; cy = a[2]; w = a[3]; h = a[4];
        fx = 0; fy = 0;
        if (match(L, /float=\([+-]?[0-9.-]+,[+-]?[0-9.-]+\)/)) { f = substr(L, RSTART + 7, RLENGTH - 8); split(f, b, ","); fx = b[1] + 0; fy = b[2] + 0 }
        printf "%.1f %.1f %.1f %.1f", (cx - vx) * z + fx, (cy - vy) * z + fy, w * z, h * z }'
}
# float_inside [CAPTION]: "yes" when the picture is wholly inside the 1920x1080 screen.
float_inside() {
    local px py pw ph
    read -r px py pw ph <<<"$(float_picture "$@")"
    awk -v x="$px" -v y="$py" -v w="$pw" -v h="$ph" 'BEGIN{print (x >= -1 && y >= -1 && x + w <= 1921 && y + h <= 1081) ? "yes" : "no " x " " y " " w " " h}'
}
# float_frame [CAPTION]: "x y w h", the real window's frame as KWin has it.
float_frame() {
    local cap=${1:-KCalc}
    kwinjs 'var w = null; workspace.stackingOrder.forEach(function (x) { if (String(x.caption).indexOf("'"$cap"'") >= 0) w = x; }); var g = w.frameGeometry; print("FLOATFRAME " + Math.round(g.x) + " " + Math.round(g.y) + " " + Math.round(g.width) + " " + Math.round(g.height));' 0.6
    grep -a "FLOATFRAME" "$STATE/kwin.log" | tail -1 | sed 's/.*FLOATFRAME //'
}

# clock_box FILE: the panel clock in a screenshot of the nest, as "top WxH+X+Y" or "bottom
# WxH+X+Y" (X across the screen, Y within the panel's strip), or nothing. Plasma says where the
# panel is and where its digital clock sits along it; the clock's bright pixels in that span give
# its box. (Guessed from the bright pixels of a whole strip, the top strip won whenever the
# desktop showed a bright icon there - the folder view shows the owner's own ~/Desktop, and a
# .desktop file there made 117 and 86 click the icon, 2026-11-15 - and the bottom strip's box ran
# from the task bar's icons to the clock, its middle on the empty task bar.)
clock_box() {
    local info edge cx cw box w h
    info=$(nq org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell.evaluateScript "
        const p = panels()[0];
        const c = p ? p.widgets('org.kde.plasma.digitalclock')[0] : null;
        if (c) print('CLOCK ' + p.location + ' ' + Math.round(c.geometry.x) + ' ' + Math.round(c.geometry.width));" 2>/dev/null \
        | sed -n 's/.*CLOCK \([a-z]*\) \([0-9]*\) \([0-9]*\).*/\1 \2 \3/p')
    read -r edge cx cw <<<"$info"
    [ -n "$cw" ] && [ "$cw" -gt 0 ] || return 0
    case $edge in
        top) box=$(magick "$1" -crop "${cw}x40+${cx}+0" +repage -colorspace gray -threshold 80% -format "%@" info: 2>/dev/null) ;;
        bottom) box=$(magick "$1" -crop "${cw}x32+${cx}+1048" +repage -colorspace gray -threshold 80% -format "%@" info: 2>/dev/null) ;;
        *) return 0 ;;
    esac
    w=$(cut -dx -f1 <<<"$box"); h=$(cut -dx -f2 <<<"$box" | cut -d+ -f1)
    [ -n "$w" ] && [ "$w" != 0 ] && [ "$h" != 0 ] || return 0
    # The box is local to the crop: its x goes back across the screen.
    local bx by
    bx=$(cut -d+ -f2 <<<"$box"); by=$(cut -d+ -f3 <<<"$box")
    printf '%s %sx%s+%s+%s\n' "$edge" "$w" "$h" "$((cx + bx))" "$by"
}
