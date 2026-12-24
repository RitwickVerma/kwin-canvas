# SPDX-FileCopyrightText: 2026 Ritwick Verma <verma1997@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
# shellcheck source=../tests/lib.sh
scenario_desc="while a login brings windows back, an app the hand has just asked for (a press a moment before) opens in front of it and not at its old spot off the screen"
run_scenario() {
    source tests/lib.sh
    if ! have_input; then skip "fakeinput not built (make tools)"; return; fi
    c state >/dev/null
    if [ "$(sget mover)" != plugin ]; then skip "needs the pass-through plugin (make plugin)"; return; fi
    geom() { js "for (const w of workspace.windowList()) if (w.normalWindow && String(w.caption).indexOf('KCharSelect') >= 0) out(Math.round(w.frameGeometry.x) + ' ' + Math.round(w.frameGeometry.width))" | head -1; }
    all() { kwinjs "workspace.stackingOrder.forEach(function (x) { if (String(x.caption).indexOf('KCharSelect') >= 0) $1; });" "${2:-0.5}"; }
    launch() {
        local n; n=$(nwindows)
        run kcharselect >/dev/null 2>&1
        mapped $((n + 1)) || echo "232: kcharselect did not map in time" >&2
        sleep 2
    }
    arrange >/dev/null
    setcfg NewWindowsInView false
    launch
    all "x.frameGeometry = {x: $((WIDTH + 1500)), y: -900, width: x.frameGeometry.width, height: x.frameGeometry.height}"
    sleep 4
    all "x.closeWindow()" 1.5
    kwriteconfig6 --file "$CONF/kwinrc" --group Effect-kwin-canvas --key NewWindowsInView --delete
    nq org.kde.KWin /Effects org.kde.kwin.Effects.unloadEffect kwin-canvas >/dev/null 2>&1
    sleep 0.5
    nq org.kde.KWin /Effects org.kde.kwin.Effects.loadEffect kwin-canvas >/dev/null 2>&1
    local i; for i in $(seq 1 40); do c state; [ -n "$(sget visible)" ] && break; sleep 0.25; done
    assert_eq "a login is bringing windows back" "$(sget restoring)" 1
    input <<<"move 960 540
click" >/dev/null 2>&1
    sleep 0.3
    launch
    c state >/dev/null
    assert_eq "the window just asked for is not sent to its old spot" "$(sget restored)" 0
    local x w; read -r x w <<<"$(geom)"
    assert_near "it opens in the middle of the monitor" "$((x + w / 2))" $((WIDTH / 2)) 34
    all "x.closeWindow()" 1
    kwriteconfig6 --file "$CONF/kwinrc" --group Effect-kwin-canvas --key WindowSpots --delete
    rm -f "$CONF"/kcharselectrc
    c state >/dev/null
    arrange >/dev/null
}
