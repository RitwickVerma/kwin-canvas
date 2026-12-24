# SPDX-FileCopyrightText: 2026 Ritwick Verma <verma1997@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
# shellcheck source=../tests/lib.sh
scenario_desc="a new window opens in the middle of the monitor under the pointer and is held there against a restorer that moves it as it opens or a second later, two do not cover each other, and the hand's move is its own; a new window that a script puts back at a spot off every monitor as it opens (Remember Window Positions does this with a spot from another day) is brought to the middle of the monitor under the pointer, and NewWindowsInView off leaves the far one far"

# The real frame of the window titled $1: "x y w".
frame_of() {
    kwinjs "workspace.stackingOrder.forEach(function (x) { if (String(x.caption).indexOf(\"$1\") >= 0) print(\"NWF \" + Math.round(x.frameGeometry.x) + \" \" + Math.round(x.frameGeometry.y) + \" \" + Math.round(x.frameGeometry.width)); });" 0.3
    grep -a "NWF " "$STATE/kwin.log" | tail -1 | sed 's/.*NWF //'
}
# A script that sends every new window whose title holds $1 to (9000, 400) the moment it appears.
# It stays loaded for 4 s (kwinjs unloads a script after its settle time), in the background
# while the window is launched; the caller waits it out before the next kwinjs.
park_on_open() {
    kwinjs "workspace.windowAdded.connect(function (w) { var go = function () { if (String(w.caption).indexOf(\"$1\") >= 0 && w.frameGeometry.x < 5000) w.frameGeometry = {x: 9000, y: 400, width: w.frameGeometry.width, height: w.frameGeometry.height}; }; go(); w.captionChanged.connect(go); });" 4 &
    sleep 0.6
}

run_scenario() {
    source tests/lib.sh
    arrange >/dev/null
    setcfg Verbose true
    c state >/dev/null
    if have_input; then input <<<"move 960 540" >/dev/null 2>&1; fi
    local x y w

    c state >/dev/null
    local front0; front0=$(sget front) # the fixtures were put in front too
    park_on_open "FarAway"
    run konsole --separate --nofork -p tabtitle=FarAway -e sleep 300 >/dev/null
    wait; sleep 0.5
    read -r x y w <<<"$(frame_of FarAway)"
    echo "# FarAway at $x,$y width $w"
    assert_true "the far new window was brought onto the screen (x=$x)" "${x:-9000}" -lt 1920
    assert_true "and onto it whole" "${x:-0}" -ge 0
    c state >/dev/null
    assert_eq "the canvas did it" "$(sget front)" $((front0 + 1))

    run konsole --separate --nofork -p tabtitle=OnScreen -e sleep 300 >/dev/null
    sleep 2.0
    local x0; read -r x0 _ _ <<<"$(frame_of OnScreen)"
    sleep 1.5
    local x1; read -r x1 _ _ <<<"$(frame_of OnScreen)"
    assert_eq "a new window stays where it opened" "$x1" "$x0"
    local y0 w0; read -r x0 y0 w0 <<<"$(frame_of OnScreen)"
    assert_near "in the middle of the monitor (two windows step 32 px off each other)" "$((x0 + w0 / 2))" $((WIDTH / 2)) 34
    read -r x1 y w <<<"$(frame_of FarAway)"
    assert_true "and not right over the last new one ($x1,$y and $x0,$y0)" "$x1,$y" != "$x0,$y0"
    # Half onto a monitor, a second after it opened: what Remember Window Positions does, and what
    # the rescue of windows wholly off the screen let pass.
    kwinjs 'workspace.stackingOrder.forEach(function (x) { if (String(x.caption).indexOf("OnScreen") >= 0) x.frameGeometry = {x: -300, y: 700, width: x.frameGeometry.width, height: x.frameGeometry.height}; });' 0.5
    read -r x1 y _ <<<"$(frame_of OnScreen)"
    assert_eq "a restorer's move of a new window is put back" "$x1,$y" "$x0,$y0"
    c state >/dev/null
    assert_true "and counted" "$(sget frontheld)" -ge 1
    # The user maximizes and restores it: the hold is over.
    kwinjs 'workspace.stackingOrder.forEach(function (x) { if (String(x.caption).indexOf("OnScreen") >= 0) x.setMaximize(true, true); });' 1
    kwinjs 'workspace.stackingOrder.forEach(function (x) { if (String(x.caption).indexOf("OnScreen") >= 0) x.setMaximize(false, false); });' 1.2
    kwinjs 'workspace.stackingOrder.forEach(function (x) { if (String(x.caption).indexOf("OnScreen") >= 0) x.frameGeometry = {x: 40, y: 60, width: x.frameGeometry.width, height: x.frameGeometry.height}; });' 0.5
    read -r x1 y _ <<<"$(frame_of OnScreen)"
    assert_eq "once the user had it, a move is its own" "$x1,$y" "40,60"

    # The canvas's own resize of a window that just opened: a client commits a new size late, and the
    # hold took that for a restorer's move and put the window back (2026-12-24).
    run konsole --separate --nofork -p tabtitle=JustOpened -e sleep 300 >/dev/null
    sleep 1.5
    c state >/dev/null
    local held0; held0=$(sget frontheld)
    c open; sleep 0.8
    c "placeby JustOpened 200 150 700 500"; sleep 0.8
    c commit; sleep 1.0
    read -r x1 y w <<<"$(frame_of JustOpened)"
    assert_eq "a window arranged in the overview right after it opened stays there" "$x1,$y,$w" "200,150,700"
    c state >/dev/null
    assert_eq "and the hold did not fight the canvas" "$(sget frontheld)" "$held0"

    setcfg NewWindowsInView false
    park_on_open "StaysFar"
    run konsole --separate --nofork -p tabtitle=StaysFar -e sleep 300 >/dev/null
    wait; sleep 0.5
    read -r x _ _ <<<"$(frame_of StaysFar)"
    assert_eq "NewWindowsInView off leaves it far" "$x" 9000

    kwinjs 'workspace.stackingOrder.forEach(function (x) { var c = String(x.caption); if (c.indexOf("FarAway") >= 0 || c.indexOf("OnScreen") >= 0 || c.indexOf("JustOpened") >= 0 || c.indexOf("StaysFar") >= 0) x.closeWindow(); });' 1.0
    kwriteconfig6 --file "$CONF/kwinrc" --group Effect-kwin-canvas --key NewWindowsInView --delete
    kwriteconfig6 --file "$CONF/kwinrc" --group Effect-kwin-canvas --key Verbose --delete
    c state >/dev/null
    arrange >/dev/null
}
