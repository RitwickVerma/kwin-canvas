#!/usr/bin/env node
// SPDX-FileCopyrightText: 2026 Ritwick Verma <verma1997@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
// Unit tests for the canvas's pure logic (effect/contents/ui/logic.js):
// the cluster gap, the clustering, and the float's physics. Run with
// `make unit`; a failing assertion exits non-zero with the case name.
"use strict";
const fs = require("fs");
const path = require("path");

const src = fs.readFileSync(path.join(__dirname, "..", "..", "effect", "contents", "ui", "logic.js"), "utf8");
// Every top-level function of logic.js, exported as found, so the census at the end can ask that
// each one is called by a test here (a hand-kept list once named two functions no test called).
const names = Array.from(src.matchAll(/^function ([A-Za-z0-9_]+)\(/gm), (m) => m[1]);
const L = new Function(src + "\nreturn { " + names.join(", ") + " };")();

let pass = 0, fail = 0;
function ok(name, cond) {
    if (cond) { pass++; }
    else { fail++; console.error("FAIL " + name); }
}
function near(a, b, eps) { return Math.abs(a - b) <= (eps === undefined ? 1e-9 : eps); }
function rect(id, x, y, w, h) { return { id: id, x: x, y: y, width: w, height: h }; }

// ---- the dynamic gap ----
ok("a configured gap is fixed", L.clusterGapFor(rect(1, 0, 0, 100, 100), rect(2, 0, 0, 100, 100), 160) === 160);
ok("the dynamic gap is half the pair's scale",
    L.clusterGapFor(rect(1, 0, 0, 480, 420), rect(2, 0, 0, 500, 400), 0) === 205);
ok("the dynamic gap reads the same scaled up",
    L.clusterGapFor(rect(1, 0, 0, 1500, 900), rect(2, 0, 0, 1700, 900), 0) === 450);

// ---- the same clustering, published once ----
{
    const desk = [rect(1, 0, 0, 400, 300), rect(2, 420, 0, 400, 300), rect(3, 5000, 0, 400, 300)];
    const a = L.recluster(desk, {}, {}, 0);
    const b = L.recluster(desk, a.clusterOf, Object.assign({}, a.ranks), 0);
    ok("an unchanged desk clusters the same", L.sameClustering(a, b));
    const moved = [rect(1, 0, 0, 400, 300), rect(2, 440, 0, 400, 300), rect(3, 5000, 0, 400, 300)];
    const c = L.recluster(moved, a.clusterOf, Object.assign({}, a.ranks), 0);
    ok("a moved window changes the centroid, so the clustering differs", !L.sameClustering(a, c));
    const apart = [rect(1, 0, 0, 400, 300), rect(2, 3000, 0, 400, 300), rect(3, 5000, 0, 400, 300)];
    const d = L.recluster(apart, {}, {}, 0);
    ok("a window leaving its cluster differs", !L.sameClustering(a, d));
    ok("nothing is never the same", !L.sameClustering(a, null));
}

// ---- the web's layers ----
{
    const zs = [1000, 1001, 1002, 2000];
    const sp = function (x1, z, lit, co) { return { x1: x1, y1: 0, x2: x1 + 10, y2: 0, z: z, lit: lit, co: co }; };
    const ls = L.webLayers([sp(0, 1000.2, false, 1), sp(20, 1000.7, false, 1), sp(40, 1001.5, false, 1), sp(60, 1000.3, true, 1)], zs);
    ok("spans between the same two windows share a layer", ls.filter(function (l) { return !l.lit && l.z === 1000.5; }).length === 1
        && ls.find(function (l) { return !l.lit && l.z === 1000.5; }).d === "M 0.0 0.0 L 10.0 0.0 M 20.0 0.0 L 30.0 0.0");
    ok("a span above the next window gets the next band", ls.some(function (l) { return l.z === 1001.5; }));
    ok("lit spans keep their own layer", ls.some(function (l) { return l.lit && l.z === 1000.5; }));
    ok("four spans make three layers", ls.length === 3);
    ok("layers come in z order", ls.every(function (l, i) { return i === 0 || ls[i - 1].z <= l.z; }));
    ok("a span under every window sits below the lowest", L.webLayers([sp(0, 900, false, 1)], zs)[0].z === 999.5);
    ok("no spans, no layers", L.webLayers([], zs).length === 0);
}

// ---- the search ----
{
    const items = [
        { id: 1, text: "Downloads — Dolphin org.kde.dolphin" },
        { id: 2, text: "kwin-canvas : main.qml — Kate org.kde.kate" },
        { id: 3, text: "Ritwick Verma, software engineer — Brave brave-browser" },
        { id: 4, text: "~/Projects/kwin-canvas — Konsole org.kde.konsole" }
    ];
    const f = function (q) { return JSON.stringify(L.searchFilter(items, q)); };
    ok("nothing typed matches nothing", f("") === "[]" && f("   ") === "[]");
    ok("a class matches", f("dolphin") === "[1]");
    ok("case does not matter", f("BRAVE") === "[3]");
    ok("every word must match, in any order", f("canvas konsole") === "[4]" && f("konsole canvas") === "[4]");
    ok("a word start ranks first", f("ka") === "[2]");
    ok("an inner hit still matches", f("ownl") === "[1]");
    ok("ties keep the stack order", f("kwin") === "[2,4]");
    ok("nothing found is empty", f("gimp") === "[]");
}

// ---- the frame authority ----
{
    const mon = [{ x: 0, y: 0, width: 1920, height: 1080 }];
    const R = function (x, y, w, h) { return { x: x, y: y, width: w || 460, height: h || 420 }; };
    ok("100 px over the monitor is in reach", L.inReach(R(1820, 300), mon));
    ok("80 px over it is not", !L.inReach(R(1840, 300), mon));
    ok("a window narrower than 100 px wholly over it is", L.inReach(R(1840, 300, 80, 200), mon));
    ok("a top edge above the monitor is not", !L.inReach(R(300, -60), mon));
    ok("a top edge in the last 28 px is not", !L.inReach(R(300, 1060), mon));
    ok("one at 28 px above the bottom is", L.inReach(R(300, 1052), mon));
    ok("KWin's pull from far away is a pull (4000 -> 1820, the d112 case)", L.isPull(R(4000, 300), R(1820, 300), mon, mon));
    ok("a window wholly past the right edge brought to 100 px over is a pull", L.isPull(R(1980, 300), R(1820, 300), mon, mon));
    ok("a window wholly above the screen brought to the top is a pull", L.isPull(R(300, -500), R(300, 0), mon, mon));
    ok("from 80 px over to 100 px over is a pull", L.isPull(R(1840, 300), R(1820, 300), mon, mon));
    ok("a top edge brought to the top is a pull", L.isPull(R(300, -60), R(300, 0), mon, mon));
    ok("a window with its top above the screen shows on it", L.onAMonitor(R(300, -60), mon));
    ok("a window wholly above the screen does not", !L.onAMonitor(R(300, -500), mon));
    ok("one pixel showing is showing", L.onAMonitor(R(1919, 300), mon));
    ok("a window touching the edge from outside is not showing", !L.onAMonitor(R(1920, 300), mon));
    ok("a move between two places on the screen is not", !L.isPull(R(100, 120), R(700, 400), mon, mon));
    ok("a move out of reach is not", !L.isPull(R(100, 120), R(5000, 120), mon, mon));
    ok("a resize is not", !L.isPull(R(4000, 300), R(1820, 300, 500, 420), mon, mon));
    ok("a sub-pixel snap is not", !L.isPull(R(4000, 300), R(4000.4, 300), mon, mon));
    const two = [{ x: 0, y: 0, width: 1920, height: 1080 }, { x: 1920, y: 0, width: 1920, height: 1080 }];
    ok("a rescue from a monitor that went away is not (it was in reach before)", !L.isPull(R(2220, 200), R(300, 200), mon, two));
    let st = L.fightStep(null, 1000, 500);
    ok("the first revert is allowed", st.allow);
    st = L.fightStep(st.chain, 1200, 500);
    ok("a second within the window is allowed", st.allow);
    st = L.fightStep(st.chain, 1400, 500);
    ok("the third running is the window insisting: adopted", !st.allow);
    st = L.fightStep(st.chain, 2000, 500);
    ok("a move after a pause starts a new chain", st.allow);
    const c0 = { n: 1, at: 1000 }; L.fightStep(c0, 1100, 500);
    ok("the step does not change the chain it was given", c0.n === 1 && c0.at === 1000);
}

// ---- the configure echo: a window back on a spot the canvas's own write moved it from ----
{
    const R = (x, y, w, h) => ({ x, y, width: w || 480, height: h || 420 });
    let rec = L.noteLeftSpot(null, R(300, -60), 1000, 150, 8, 30000);
    ok("the first write notes the spot it left", rec.spots.length === 1 && rec.spots[0].y === -60);
    ok("a commit taking the window back there is an echo", L.isEcho(rec, R(300, 40), R(300, -60), 1300, 30000));
    ok("a fractional snap of that spot is one too", L.isEcho(rec, R(300, 40), R(300.4, -59.6), 1300, 30000));
    ok("a move elsewhere is not", !L.isEcho(rec, R(300, 40), R(300, 200), 1300, 30000));
    ok("a resize onto the spot is not", !L.isEcho(rec, R(300, 40, 600, 500), R(300, -60), 1300, 30000));
    ok("the spot at another size is not", !L.isEcho(rec, R(300, 40, 600), R(300, -60, 600), 1300, 30000));
    ok("no move is not", !L.isEcho(rec, R(300, -60), R(300, -60), 1300, 30000));
    ok("a spot older than the limit is not", !L.isEcho(rec, R(300, 40), R(300, -60), 40000, 30000));
    ok("no record is not", !L.isEcho(null, R(300, 40), R(300, -60), 1300, 30000));
    // An animation writes every frame: its first spot stands for the burst.
    let a = L.noteLeftSpot(null, R(0, 0), 1000, 150, 8, 30000);
    for (let t = 1016; t <= 1200; t += 16) a = L.noteLeftSpot(a, R(t - 1000, 0), t, 150, 8, 30000);
    ok("a burst of writes keeps the spot it started from", a.spots.length === 1 && a.spots[0].x === 0);
    a = L.noteLeftSpot(a, R(500, 0), 1500, 150, 8, 30000);
    ok("a write after a pause notes its own", a.spots.length === 2 && a.spots[1].x === 500);
    let c = null;
    for (let i = 0; i < 12; ++i) c = L.noteLeftSpot(c, R(i * 10, 0), 1000 + i * 1000, 150, 8, 30000);
    ok("at most eight spots, newest kept", c.spots.length === 8 && c.spots[0].x === 40 && c.spots[7].x === 110);
    c = L.noteLeftSpot(c, R(999, 0), 60000, 150, 8, 30000);
    ok("old spots go", c.spots.length === 1 && c.spots[0].x === 999);
    const r0 = L.noteLeftSpot(null, R(1, 1), 1000, 150, 8, 30000); L.noteLeftSpot(r0, R(2, 2), 2000, 150, 8, 30000);
    ok("noting does not change the record it was given", r0.spots.length === 1 && r0.last === 1000);
}

// ---- game mode: the windows the canvas stands aside for ----
ok("a fullscreen window is a game's", L.isGameWindow({ fullScreen: true, cls: "mpv" }));
ok("a Steam game in borderless mode is a game's", L.isGameWindow({ fullScreen: false, cls: "steam_app_1422450" }));
ok("Steam's own window is not", !L.isGameWindow({ fullScreen: false, cls: "steam" }));
ok("a maximized editor is not", !L.isGameWindow({ fullScreen: false, cls: "com.microsoft.VSCode" }));
ok("a class that only starts like one is not", !L.isGameWindow({ fullScreen: false, cls: "steam_app_helper" }));
ok("no window is not", !L.isGameWindow(null));

// ---- a float steps aside for the focused window ----
{
    const area = { x: 0, y: 0, width: 1920, height: 1040 };
    const r = function (x, y, w, h) { return { x: x, y: y, width: w, height: h }; };
    ok("a float clear of the focused window stays", L.dodgeSpot(r(1500, 100, 300, 200), r(100, 100, 600, 400), area, [], 12) === null);
    ok("no focused window, no dodge", L.dodgeSpot(r(1500, 100, 300, 200), null, area, [], 12) === null);
    const s1 = L.dodgeSpot(r(600, 150, 300, 200), r(100, 100, 600, 400), area, [], 12);
    ok("a float over the focused window's right edge steps right, just past it", s1 && s1.x === 712 && s1.y === 150);
    const s2 = L.dodgeSpot(r(150, 150, 300, 200), r(100, 100, 600, 400), area, [], 12);
    ok("one inside its left end goes down, the nearer way out", s2 && s2.x === 150 && s2.y === 512);
    const s3 = L.dodgeSpot(r(1600, 100, 300, 200), r(1300, 0, 620, 1040), area, [], 12);
    ok("against the screen's right edge it goes left of the focused window", s3 && s3.x === 988 && s3.y === 100);
    ok("a maximized focused window leaves nowhere: it stays", L.dodgeSpot(r(600, 150, 300, 200), r(0, 0, 1920, 1040), area, [], 12) === null);
    const s4 = L.dodgeSpot(r(600, 150, 300, 200), r(100, 100, 600, 400), area, [r(700, 100, 400, 300)], 12);
    ok("a spot under another float loses to a clear one", s4 && !(s4.x < 1100 && s4.x + 300 > 700 && s4.y < 400 && s4.y + 200 > 100));
    ok("rects that share area meet", L.rectsMeet(r(0, 0, 100, 100), r(50, 50, 100, 100)));
    ok("rects that only touch do not", !L.rectsMeet(r(0, 0, 100, 100), r(100, 0, 100, 100)));
    ok("a null rect meets nothing", !L.rectsMeet(r(0, 0, 100, 100), null));
    ok("a rect inside the area is inside", L.rectInside(r(10, 10, 100, 100), area));
    ok("one past its edge is not", !L.rectInside(r(1900, 10, 100, 100), area));
    ok("a rect meets a list when it meets one of it", L.meetsAny(r(0, 0, 100, 100), [r(500, 500, 10, 10), r(50, 50, 10, 10)]));
    ok("and not when it meets none", !L.meetsAny(r(0, 0, 100, 100), [r(500, 500, 10, 10)]) && !L.meetsAny(r(0, 0, 100, 100), null));
    const s5 = L.dodgeSpot(r(600, 900, 300, 200), r(100, 100, 600, 1000), area, [], 12);
    ok("the held axis is pulled into the work area", s5 && s5.y + 200 <= 1040 && s5.x === 712);
    // The shortest move, not one of a few fixed ones: the slide right is taken by another float, so
    // the old search went down (362 px); right of the focused window and just under that float is
    // nearer (285 px).
    const m1 = L.dodgeSpot(r(600, 150, 300, 200), r(100, 100, 600, 400), area, [r(712, 100, 400, 300)], 12);
    ok("the nearest clear spot may slide both ways", m1 && m1.x === 712 && m1.y === 412);
    const m3 = L.dodgeSpot(r(1300, 300, 300, 200), r(1000, 50, 400, 900), area, [r(1412, 0, 300, 290)], 12);
    ok("past a float that holds the near spot, the next nearest", m3 && m3.x === 1412 && m3.y === 302);
    // Against a scan of the whole work area every 4 px: on 80 random desks (a fixed seed), the spot
    // is clear of the focused window, inside the area, and no scanned clear spot is nearer.
    {
        let seed = 7;
        const rnd = function (n) { seed = (seed * 1103515245 + 12345) % 2147483648; return Math.floor(seed / 2147483648 * n); };
        const grown = function (o, g) { return r(o.x - g, o.y - g, o.width + 2 * g, o.height + 2 * g); };
        let good = 0, cases = 0;
        for (let t = 0; t < 80; ++t) {
            const fw = 200 + rnd(500), fh = 150 + rnd(400);
            const fo = r(rnd(1920 - fw), rnd(1040 - fh), fw, fh);
            const fc = r(rnd(1500), rnd(800), 300 + rnd(900), 200 + rnd(600));
            if (!L.rectsMeet(fo, fc)) continue;
            const sp = L.dodgeSpot(fo, fc, area, [], 12);
            if (!sp || sp.partial) continue;
            cases++;
            const at = r(sp.x, sp.y, fw, fh);
            const d = Math.hypot(sp.x - fo.x, sp.y - fo.y);
            let nearer = false;
            for (let x = 0; x <= 1920 - fw && !nearer; x += 4) {
                for (let y = 0; y <= 1040 - fh; y += 4) {
                    if (!L.rectsMeet(r(x, y, fw, fh), grown(fc, 12)) && Math.hypot(x - fo.x, y - fo.y) < d - 1e-6) { nearer = true; break; }
                }
            }
            if (L.rectInside(at, area) && !L.rectsMeet(at, grown(fc, 12)) && !nearer) good++;
        }
        ok("on random desks no clear spot is nearer than the one taken (" + good + " of " + cases + ")", cases >= 20 && good === cases);
    }
    const lines = L.spotLines(r(100, 100, 300, 200), area, [r(500, 400, 200, 100)], 12);
    ok("the lines: the area's ends, the float's own place, and flush and gap-away edges",
       [0, 1620, 100, 188, 200, 488, 500, 700, 712, 400, 412].every(function (x) { return lines.xs.indexOf(x) >= 0; })
       && [0, 840, 100, 188, 200, 388, 400, 500, 512, 300, 312].every(function (y) { return lines.ys.indexOf(y) >= 0; })
       && lines.xs.every(function (x) { return x >= 0 && x <= 1620; }));
    // No room beside a large focused window (200 px free left, 320 right, 100 above, 140 below a
    // 500x400 float): the float takes the spot that hides the least, the corner of the widest gaps.
    const big = r(200, 100, 1400, 800);
    const p1 = L.dodgeSpot(r(800, 300, 500, 400), big, area, [], 12);
    ok("no room to clear it: the float takes the least hidden spot", p1 && p1.partial === true && p1.x === 1420 && p1.y === 640);
    ok("which hides only what the gaps cannot hold", L.coveredArea(r(1420, 640, 500, 400), [big]) === 180 * 260);
    const p2 = L.dodgeSpot(r(800, 300, 500, 400), big, area, [r(1420, 640, 500, 400)], 12);
    ok("another float's area counts as the focused window's does: the next best corner",
       p2 && p2.partial === true && p2.x === 1420 && p2.y === 0);
    ok("a focused window that leaves only a sliver moves nothing (under a tenth of the float)",
       L.dodgeSpot(r(800, 300, 500, 400), r(0, 0, 1900, 1040), area, [], 12) === null);
    ok("an area two rects share is hidden once", L.coveredArea(r(0, 0, 100, 100), [r(0, 0, 60, 100), r(40, 0, 60, 100)]) === 10000);
    ok("nothing over it hides nothing", L.coveredArea(r(0, 0, 100, 100), [r(200, 0, 50, 50), null]) === 0);
    const p3 = L.leastHiddenSpot(r(50, 500, 2000, 100), area, [r(0, 0, 1920, 300)], 0);
    ok("a float wider than the area sits at its left edge, its row kept", p3 && p3.x === 0 && p3.y === 500);
    const p4 = L.leastHiddenSpot(r(700, 200, 300, 200), area, [r(600, 100, 600, 400)], 0);
    ok("among spots that hide nothing, the nearest", p4 && p4.x === 700 && p4.y === 500);
}

// ---- the corner radius a thumbnail wears ----
{
    const style = { on: true, active: 16, inactive: 28, squircle: 0.2, tile: true, max: true, full: true, exclusions: ["VSCode"], inclusions: [] };
    const W = function (o) { return Object.assign({ cls: "org.kde.konsole", caption: "~ : zsh — Konsole", normal: true, dialog: false, fullScreen: false, maximized: false, tiled: false, active: false }, o); };
    ok("an inactive window wears the inactive radius", L.cornerRadius(W({}), style) === 28);
    ok("the active one the active radius", L.cornerRadius(W({ active: true }), style) === 16);
    ok("an excluded class wears none", L.cornerRadius(W({ cls: "com.microsoft.VSCode" }), style) === 0);
    ok("nor one excluded by its title's last part", L.cornerRadius(W({ cls: "electron", caption: "main.qml - vscode" }), style) === 0);
    ok("a maximized window wears none when the effect skips them", L.cornerRadius(W({ maximized: true }), style) === 0);
    ok("but does when it does not", L.cornerRadius(W({ maximized: true }), Object.assign({}, style, { max: false })) === 28);
    ok("nor a fullscreen one, nor a tiled one", L.cornerRadius(W({ fullScreen: true }), style) === 0 && L.cornerRadius(W({ tiled: true }), style) === 0);
    ok("a dialog wears it", L.cornerRadius(W({ normal: false, dialog: true }), style) === 28);
    ok("a utility window does not, unless included", L.cornerRadius(W({ normal: false, cls: "lyrics" }), style) === 0
        && L.cornerRadius(W({ normal: false, cls: "lyrics" }), Object.assign({}, style, { inclusions: ["Lyrics"] })) === 28);
    ok("the effect not loaded is none", L.cornerRadius(W({}), Object.assign({}, style, { on: false })) === 0);
    ok("no style is none", L.cornerRadius(W({}), null) === 0);
}

// ---- where the blur effect blurs behind a thumbnail ----
{
    const W = function (o) { return Object.assign({ id: "{a}", cls: "org.kde.konsole", name: "konsole", width: 800, height: 500 }, o); };
    const bbdx = { effect: "better_blur_dx", strength: 9, noise: 2, radius: 16, force: "all-but", classes: [], menus: true, docks: true, regions: {} };
    const same = function (a, b) { return JSON.stringify(a) === JSON.stringify(b); };
    ok("an empty all-but list blurs every window's whole frame", same(L.blurRects(W({}), bbdx), [[0, 0, 800, 500]]));
    // The patches as fractions of the window they were made for: a whole frame is the whole
    // picture at any size, so a resize cannot make it spill past the window.
    ok("blurParts: a whole frame is the whole picture", same(L.blurParts([[0, 0, 800, 500]], 800, 500), [[0, 0, 1, 1]]));
    ok("blurParts: a region is its share of the window", same(L.blurParts([[200, 100, 400, 250]], 800, 500), [[0.25, 0.2, 0.5, 0.5]]));
    ok("blurParts: no rects, no parts; a zero size divides by one", L.blurParts([], 800, 500).length === 0 && L.blurParts(null, 0, 0).length === 0
        && same(L.blurParts([[0, 0, 4, 2]], 0, 0), [[0, 0, 4, 2]]));
    ok("but never the desktop", L.blurRects(W({ desktop: true }), bbdx).length === 0);
    ok("nor a caption-less undecorated window of no known type", L.blurRects(W({ untitledUnknown: true }), bbdx).length === 0);
    const only = Object.assign({}, bbdx, { force: "only", classes: ["org.kde.konsole"], menus: false });
    ok("an only list blurs the class listed", L.blurRects(W({}), only).length === 1);
    ok("and not another", L.blurRects(W({ cls: "org.kde.dolphin", name: "dolphin" }), only).length === 0);
    ok("an entry matches the name too", L.blurRects(W({ cls: "x" }), Object.assign({}, only, { classes: ["konsole"] })).length === 1);
    ok("exactly, not a part of it", L.blurRects(W({}), Object.assign({}, only, { classes: ["kde"] })).length === 0);
    ok("a /regex/ entry searches the class", L.blurRects(W({}), Object.assign({}, only, { classes: ["/kde\\.kon/"] })).length === 1);
    ok("a malformed regex matches nothing", L.blurRects(W({}), Object.assign({}, only, { classes: ["/(/"] })).length === 0);
    ok("$blank is the empty class", L.blurRects(W({ cls: "", name: "" }), Object.assign({}, only, { classes: ["$blank"] })).length === 1);
    ok("an all-but list skips its classes", L.blurRects(W({}), Object.assign({}, bbdx, { classes: ["konsole"] })).length === 0);
    ok("menus only when it says so", L.blurRects(W({ menu: true, cls: "org.kde.konsole" }), only).length === 0
        && L.blurRects(W({ menu: true }), Object.assign({}, only, { menus: true })).length === 1);
    const asked = { effect: "blur", strength: 15, noise: 5, regions: { "{a}": [[-4, 30, 900, 200], [10, 600, 20, 20]] } };
    ok("KWin's blur: what the window asks for, cut to its frame", same(L.blurRects(W({}), asked), [[0, 30, 800, 200]]));
    ok("nothing for a window that asks for none", L.blurRects(W({ id: "{b}" }), asked).length === 0);
    ok("a forced window outside the list keeps its own ask", same(L.blurRects(W({ cls: "x", name: "x" }), Object.assign({}, only, { regions: asked.regions })), [[0, 30, 800, 200]]));
    ok("no blur effect is none", L.blurRects(W({}), { effect: "" }).length === 0 && L.blurRects(W({}), null).length === 0);
}

// ---- the distance ----
ok("touching windows are zero apart", L.clusterDist(rect(1, 0, 0, 100, 100), rect(2, 100, 0, 100, 100)) === 0);
ok("a diagonal gap is its true distance", near(L.clusterDist(rect(1, 0, 0, 100, 100), rect(2, 300, 400, 100, 100)), Math.sqrt(130000), 0.01));
ok("an overlap is zero apart", L.clusterDist(rect(1, 0, 0, 200, 200), rect(2, 100, 100, 200, 200)) === 0);

// ---- the user's ultrawide arrangement: one work group, not three ----
{
    const desk = [
        rect("konsole", 8699, -2654, 1455, 687),
        rect("spotify", 7780, -3572, 1492, 918),
        rect("dolphin", 2013, -1171, 1306, 557),
        rect("brave", 322, -728, 1938, 978),
        rect("opencode", 2461, -306, 2637, 861)
    ];
    const r = L.recluster(desk, {}, {}, 0);
    ok("the work group and the far pair are two clusters, not three", r.clusters.length === 2);
    ok("the far pair is its own cluster",
        r.clusters.some(c => c.ids.indexOf("konsole") >= 0 && c.ids.indexOf("spotify") >= 0 && c.n === 2));
    ok("the work group holds the other three",
        r.clusters.some(c => c.n === 3 && c.ids.indexOf("brave") >= 0 && c.ids.indexOf("dolphin") >= 0 && c.ids.indexOf("opencode") >= 0));
    ok("every window is in a cluster", Object.keys(r.clusterOf).length === 5);
}

// ---- the hysteresis: a pair stays past the gap, parts past half again ----
{
    const pair = [rect("a", 0, 0, 100, 100), rect("b", 400, 0, 100, 100)];
    const first = L.recluster(pair, {}, {}, 0);   // the gap 50: 300 apart, separate
    ok("far windows start separate", first.clusters.length === 2);
    // joined in a previous pass, the same distance (300) is inside the leave
    // band (50 * 1.5 = 75? no - 300 > 75, so it must part). A pair that was
    // one cluster stays one until the gap times 1.5: with the dynamic gap 50
    // the leave is 75, so these stay parted.
    const again = L.recluster(pair, first.clusterOf, first.ranks, 0);
    ok("a parted pair stays parted", again.clusters.length === 2);
    // near windows that were one cluster stay one past the join gap
    const nearPair = [rect("a", 0, 0, 100, 100), rect("b", 110, 0, 100, 100)];
    const joined = L.recluster(nearPair, {}, {}, 0);
    ok("near windows join", joined.clusters.length === 1);
    const stretched = [rect("a", 0, 0, 100, 100), rect("b", 130, 0, 100, 100)];
    const kept = L.recluster(stretched, joined.clusterOf, joined.ranks, 0);
    ok("a joined pair survives to half again as far", kept.clusters.length === 1);
}

// ---- the cohesion fades across the band ----
{
    const joined = L.recluster([rect("a", 0, 0, 100, 100), rect("b", 110, 0, 100, 100)], {}, {}, 0);
    ok("a tight cluster is fully cohesive", joined.clusters[0].co === 1);
    // 60 apart: the gap is 50, the leave band runs to 75 - inside the band
    // the cluster holds but its cohesion has begun to fade.
    const stretched = L.recluster([rect("a", 0, 0, 100, 100), rect("b", 160, 0, 100, 100)], joined.clusterOf, joined.ranks, 0);
    ok("a stretched cluster holds in the band", stretched.clusters.length === 1);
    ok("and its cohesion fades", stretched.clusters[0].co > 0 && stretched.clusters[0].co < 1);
}

// ---- the thread order is stable across recomputes ----
{
    const desk = [rect("a", 0, 0, 100, 100), rect("b", 110, 0, 100, 100), rect("c", 220, 0, 100, 100)];
    const first = L.recluster(desk, {}, {}, 0);
    const order1 = first.clusters[0].ids.join(",");
    // move a window without changing the membership; the order must not flip
    const desk2 = [rect("a", 0, 0, 100, 100), rect("b", 115, 40, 100, 100), rect("c", 220, 0, 100, 100)];
    const second = L.recluster(desk2, first.clusterOf, first.ranks, 0);
    ok("the thread order does not re-route", second.clusters[0].ids.join(",") === order1);
}

// ---- the float rests while inside ----
{
    const f = { x: 500, y: 300, vx: 0, vy: 0, wasInX: true, wasInY: true };
    const n = L.floatStep(f, 500, 300, 500, 300, 8, 1900, 8, 1050, 0, 0, false, 1 / 60);
    ok("at rest the picture is the window", n.x === 500 && n.y === 300);
    ok("and it carries only the camera's velocity", n.vx === 0);
    const n2 = L.floatStep(f, 400, 300, 400, 300, 8, 1900, 8, 1050, -6000, 0, false, 1 / 60);
    ok("a moving camera is carried as velocity, capped at a hard flick", n2.vx === -2400 && n2.x === 400);
    const n3 = L.floatStep({ x: 100, y: 0, vx: 0, vy: 0, wasInX: true, wasInY: true }, 400, 300, 400, 300, 8, 1900, 8, 1050, -90000, 0, false, 1 / 60);
    ok("a jump of the camera is not read as a speed beyond it", n3.vx === -2400);
}

// ---- the float bounces off the edge and settles back against it ----
{
    const f = { x: 100, y: 300, vx: -6000, vy: 0, wasInX: true, wasInY: true };
    const hit = L.floatStep(f, 4, 300, 8, 300, 8, 1900, 8, 1050, -6000, 0, false, 1 / 60);
    ok("the edge reflects the carried velocity inward", hit.vx > 0);
    ok("and the picture stays inside", hit.x >= 8);
    let settled = hit;
    for (let i = 0; i < 240; ++i) settled = L.floatStep(settled, 4, 300, 8, 300, 8, 1900, 8, 1050, 0, 0, false, 1 / 60);
    ok("the picture settles against the edge", near(settled.x, 8, 0.5));
    ok("and the spring comes to rest", Math.abs(settled.vx) < 0.1);
}

// ---- a teleported camera never flings the picture off the screen ----
{
    let f = { x: 100, y: 300, vx: 0, vy: 0, wasInX: true, wasInY: true };
    f = L.floatStep(f, 4100, 300, 1900, 300, 8, 1900, 8, 1050, 90000, 0, false, 1 / 60);
    let worst = 0;
    for (let i = 0; i < 300; ++i) { f = L.floatStep(f, 4100, 300, 1900, 300, 8, 1900, 8, 1050, 0, 0, false, 1 / 60); worst = Math.max(worst, f.x - 1900, 8 - f.x); }
    ok("the picture stays within a hair of its bounds", worst <= 121);
    ok("and ends at the edge", near(f.x, 1900, 0.5));
}

// ---- the least pan: the margin, and the margin-free fullscreen ----
{
    const g = { x: 0, y: 0, width: 1920, height: 1080 };
    ok("a half-off window pans to the margin",
        L.smartPan({ x: 1700, y: 0, width: 480, height: 420 }, g, 0, 0, 1, 24).dx === 1700 + 480 - (1920 - 24));
    ok("a fully-in window does not move",
        L.smartPan({ x: 100, y: 100, width: 480, height: 420 }, g, 0, 0, 1, 24).dx === 0);
    const fs = L.smartPan({ x: 416, y: 0, width: 1920, height: 1080 }, g, -416, 0, 1, 24);
    ok("a fullscreen-sized window aligns margin-free", fs.dx === 416 + 416);
    ok("a screen-sized window aligns to the screen's edge, not the margin", L.smartPan({ x: 24, y: 0, width: 1920, height: 1080 }, g, 0, 0, 1, 24).dx === 24);
}

// ---- a picture already out of bounds is brought in by the spring, not thrown ----
{
    // A window let go past the edge by a big grab: the bounds are 8..812, the
    // picture sits at 1900 (the hand's last spot).
    let f = { x: 1900, y: 300, vx: 0, vy: 0, wasInX: false, wasInY: true };
    const first = L.floatStep(f, 1900, 300, 812, 300, 8, 812, 8, 1050, 0, 0, false, 1 / 60);
    ok("a picture let go far out does not jump in one frame", Math.abs(first.x - 1900) < 20);
    let worst = 0, prev = first.x, monotone = true;
    for (let i = 0; i < 360; ++i) {
        f = L.floatStep(f, 1900, 300, 812, 300, 8, 812, 8, 1050, 0, 0, false, 1 / 60);
        worst = Math.max(worst, f.x);
        if (f.x > prev + 1e-9) monotone = false;
        prev = f.x;
    }
    ok("and never goes further out than it was let go", worst <= 1900);
    ok("it comes in without bouncing back out", monotone);
    ok("and settles on the bound", near(f.x, 812, 0.5));
    // A window that grew while its picture rode the edge: the bounds close in
    // from 1432 to 812 and the coordinates are further right still.
    const g = L.floatStep({ x: 1432, y: 300, vx: 0, vy: 0, wasInX: false, wasInY: true }, 1600, 300, 812, 300, 8, 812, 8, 1050, 0, 0, false, 1 / 60);
    ok("a picture whose bounds closed in glides, it does not jump", Math.abs(g.x - 1432) < 20);
}

// ---- a late tick is split into steps the spring is stable in ----
{
    const start = () => ({ x: 1432, y: 300, vx: 0, vy: 0, wasInX: false, wasInY: true });
    // One 0.5 s step of the bare spring is unstable: it flings the picture to
    // the far side of the screen instead of towards the bound at 812.
    const bare = L.floatStep(start(), 1600, 300, 812, 300, 8, 1900, 8, 1050, 0, 0, false, 0.5);
    ok("a single half-second step is not stable", bare.x < 812);
    const split = L.floatAdvance(start(), 1600, 300, 812, 300, 8, 1900, 8, 1050, 0, 0, false, 0.5);
    ok("the same half second split into frames glides in from the near side", split.x > 812 && split.x < 1432);
    // Twelve frames of 1/60 s and one advance of 0.2 s land together.
    let a = start();
    for (let i = 0; i < 12; ++i) a = L.floatStep(a, 1600, 300, 812, 300, 8, 1900, 8, 1050, 0, 0, false, 1 / 60);
    const b = L.floatAdvance(start(), 1600, 300, 812, 300, 8, 1900, 8, 1050, 0, 0, false, 0.2);
    ok("an advance of 0.2 s is twelve frames", near(a.x, b.x, 0.5) && near(a.vx, b.vx, 5));
    ok("a zero span is one harmless step", near(L.floatAdvance(start(), 1600, 300, 812, 300, 8, 1900, 8, 1050, 0, 0, false, 0).x, 1432, 1e-9));
}

// ---- the push at every zoom: bounded, finite, settles ----
{
    // A 480x420 window at zoom z, the camera pushing it 700 px past the right
    // bound at 8000 plane px/s and stopping; the frames jitter between 8 and
    // 40 ms the way a loaded compositor's do.
    for (const z of [0.25, 0.5, 0.75, 1]) {
        const w = 480 * z, br = 1920 - w - 8, bl = 8;
        const cam = 8000 * z;              // screen px/s, before the float's own cap
        const x0 = 900 * z, pushFor = (br + 700 - x0) / cam;
        const f = { x: x0, y: 300, vx: 0, vy: 0, wasInX: true, wasInY: true };
        let x = x0, t = 0, worst = 0, finite = true, seed = 1;
        const rnd = () => (seed = (seed * 1103515245 + 12345) % 2147483648) / 2147483648;
        while (t < 6) {
            const dt = 0.008 + rnd() * 0.032;
            const pushing = t < pushFor;
            if (pushing) x += cam * dt;
            const cx = Math.max(bl, Math.min(br, x));
            L.floatAdvance(f, x, 300, cx, 300, bl, br, 8, 1050, pushing ? -cam : 0, 0, false, dt);
            if (!isFinite(f.x) || !isFinite(f.vx)) finite = false;
            worst = Math.max(worst, f.x - br);
            t += dt;
        }
        ok("zoom " + z + ": the push stays finite", finite);
        ok("zoom " + z + ": the bounce stays within the pad past the bound", worst <= 121);
        ok("zoom " + z + ": the picture settles on the bound", near(f.x, br, 0.5));
    }
}

// ---- the hand owns a dragged float ----
{
    const f = { x: 8, y: 300, vx: 100, vy: 0, wasInX: false, wasInY: true };
    const n = L.floatStep(f, 500, 300, 500, 300, 8, 1900, 8, 1050, 0, 0, true, 1 / 60);
    ok("a drag moves the picture with the hand", n.x === 500 && n.vx === 0);
}

// ---- the plane transform ---------------------------------------------------
{
    const c = L.canvasOf(960, 540, 0, 0, 1);
    ok("canvasOf is the identity at 1:1 on the origin", c.x === 960 && c.y === 540);
}
{
    // The invariant that bit the pass-through: a global point on a second
    // output maps with the same formula as its screen-local twin on the
    // first, plus the output's origin over the zoom - the visual transform
    // and its inverse cancel, so input and picture cannot drift apart.
    const x1 = 1920, z = 0.5, vx = -960, vy = -540;
    const a = L.canvasOf(x1 + 700, 400, vx, vy, z);
    const b = L.canvasOf(700, 400, vx, vy, z);
    ok("a second output's origin cancels in canvasOf", near(a.x - b.x, x1 / z) && near(a.y - b.y, 0));
}
{
    // Zooming around an anchor keeps the canvas point under the anchor.
    const ax = 960, ay = 540, vx = 100, vy = -40, z0 = 1, z1 = 0.4;
    const c = L.canvasOf(ax, ay, vx, vy, z0);
    const v = L.zoomView(c, ax, ay, z1);
    const again = L.canvasOf(ax, ay, v.x, v.y, z1);
    ok("the zoom keeps the anchor's canvas point", near(again.x, c.x) && near(again.y, c.y));
}
{
    // A box twice the screen fits at half the screen minus the pads, and
    // the view centres the box on the screen's own centre.
    const g = { x: 0, y: 0, width: 1920, height: 1080 };
    const f = L.fitBox(0, 0, 3840, 2160, g, 80, 0.1);
    ok("a 2x box fits at the binding zoom minus pads",
       near(f.zoom, Math.min((1920 - 160) / 3840, (1080 - 160) / 2160)));
    ok("and the view centres it", near(f.viewX, 1920 - 960 / f.zoom) && near(f.viewY, 1080 - 540 / f.zoom));
}
{
    const g = { x: 0, y: 0, width: 1920, height: 1080 };
    const f = L.fitBox(10, 10, 100, 80, g, 80, 0.1);
    ok("a small box clamps to 1:1", f.zoom === 1.0);
}

// ---- the seam: where a shared mouse parks its pointer ----
{
    const lone = [{ x: 0, y: 0, width: 1920, height: 1080 }];
    ok("a lone screen's edges are all seam", L.seamPoint(lone, 3, 3, 6));
    ok("its far edges too", L.seamPoint(lone, 1917, 1077, 6));
    ok("its interior is not", !L.seamPoint(lone, 100, 100, 6));
    ok("and just past the band is not", !L.seamPoint(lone, 7, 7, 6));
    const pair = [{ x: 0, y: 0, width: 1920, height: 1080 }, { x: 1920, y: 0, width: 1920, height: 1080 }];
    ok("an inner edge between two screens is not a seam", !L.seamPoint(pair, 1919, 500, 6));
    ok("nor is the point just across it", !L.seamPoint(pair, 1921, 500, 6));
    ok("the outer edges of two screens are", L.seamPoint(pair, 3, 500, 6));
    ok("and the far outer edge", L.seamPoint(pair, 3837, 500, 6));
    const stacked = [{ x: 0, y: 0, width: 1920, height: 1080 }, { x: 0, y: 1080, width: 1920, height: 1080 }];
    ok("a stacked pair's shared edge is inner", !L.seamPoint(stacked, 500, 1079, 6));
    ok("a stacked pair's outer top is seam", L.seamPoint(stacked, 500, 3, 6));
    ok("and its outer bottom", L.seamPoint(stacked, 500, 2157, 6));
    // An L-shaped layout: the point is near the left screen's top edge, but
    // near the right screen's left edge - the first screen that contains it
    // is the left one, whose top edge has no neighbour across it.
    const el = [{ x: 0, y: 0, width: 1920, height: 1080 }, { x: 1920, y: 300, width: 1000, height: 780 }];
    ok("an L's protruding outer edge is seam", L.seamPoint(el, 3, 500, 6));
    ok("an L's shared stretch is inner", !L.seamPoint(el, 1919, 900, 6));
    ok("off-layout points are not the desk's business", !L.seamPoint(pair, -10, 500, 6));
}

// ---- the threads travel the depth between their windows ----
{
    // A bare thread: one span, and its z is the mix of the endpoints' z,
    // a hair under the midpoint.
    const spans = L.threadSpans(0, 0, 100, 0, 1000, 1004, []);
    ok("an uncovered thread is one span", spans.length === 1);
    ok("its z is the endpoints' mix", near(spans[0].z, 1002 - 0.001));
}
{
    // A window covering the middle of the thread cuts it into three: the
    // stretch inside the window keeps the thread's own depth there, and the
    // cut points are exactly the window's edges.
    const spans = L.threadSpans(0, 0, 100, 0, 1000, 1004, [{ x: 40, y: -5, w: 20, h: 10 }]);
    ok("a covering window cuts the thread into three spans", spans.length === 3);
    ok("the first span ends at the window's near edge", near(spans[0].x2, 40) && near(spans[0].y2, 0));
    ok("the middle span is the stretch inside the window", near(spans[1].x1, 40) && near(spans[1].x2, 60));
    ok("the last span begins at the far edge", near(spans[2].x1, 60) && near(spans[2].x2, 100));
    // The middle span sits at the thread's depth at t=0.5: 1002 - the hair.
    ok("the covered span keeps the thread's own depth", near(spans[1].z, 1002 - 0.001));
    ok("the z runs along the thread", spans[0].z < spans[1].z && spans[1].z < spans[2].z);
}
{
    // The tuck at the attach: a window one step above the endpoint covers
    // the first stretch, and the thread there sits beneath it - the case a
    // window overlapping another, with the thread meeting the lower one
    // under the higher.
    const spans = L.threadSpans(0, 0, 100, 0, 1000, 1002, [{ x: -5, y: -5, w: 30, h: 10 }]);
    ok("the covered stretch sits beneath the covering window", spans[0].z < 1001);
}
{
    // A window that misses the thread changes nothing.
    const spans = L.threadSpans(0, 0, 100, 0, 1000, 1004, [{ x: 10, y: 20, w: 20, h: 10 }]);
    ok("a window off the thread leaves it whole", spans.length === 1);
}
{
    // A window that swallows the whole thread still leaves spans - all of
    // them beneath the window's z when it sits above the thread's depth.
    const spans = L.threadSpans(0, 0, 100, 0, 1000, 1002, [{ x: -10, y: -10, w: 130, h: 20 }]);
    ok("a window covering the whole thread keeps spans to draw", spans.length === 1);
    ok("and the whole thread sits beneath it", spans[0].z < 1001);
}
{
    // The crossing test itself: inside, crossing, past the end, and a miss.
    const inT = L.segRectT(0, 0, 100, 0, 40, -5, 20, 10);
    ok("a crossing segment clips to the rect", inT !== null && near(inT[0], 0.4) && near(inT[1], 0.6));
    ok("a segment wholly inside spans the rect", (function () { const t = L.segRectT(0, 0, 100, 0, -5, -5, 120, 10); return t !== null && near(t[0], 0) && near(t[1], 1); })());
    ok("a segment that stops inside is clipped at 1", (function () { const t = L.segRectT(0, 0, 50, 0, 0, -5, 100, 10); return t !== null && near(t[0], 0) && near(t[1], 1); })());
    ok("a parallel miss is null", L.segRectT(0, 0, 100, 0, 0, 10, 100, 10) === null);
    ok("a side miss is null", L.segRectT(0, 0, 100, 0, 200, 0, 50, 10) === null);
    ok("a reversed segment clips the same stretch", (function () { const t = L.segRectT(100, 0, 0, 0, 40, -5, 20, 10); return t !== null && near(t[0], 0.4) && near(t[1], 0.6); })());
}

{
    // The fidelity ladder: full below the reduced threshold, then one rung
    // per threshold, bare at the top, and a bad reading reads idle.
    ok("an idle reading wears everything", L.qualityFor(0, 60, 80, 95) === 0);
    ok("a middling reading sheds the web's extras", L.qualityFor(60, 60, 80, 95) === 1);
    ok("a busy reading goes minimal", L.qualityFor(80, 60, 80, 95) === 2);
    ok("a pegged machine gets rectangles", L.qualityFor(95, 60, 80, 95) === 3);
    ok("the thresholds are exact at the edge", L.qualityFor(79.9, 60, 80, 95) === 1);
    ok("a missing reading counts as idle", L.qualityFor(undefined, 60, 80, 95) === 0);
    ok("a non-finite reading counts as idle", L.qualityFor(NaN, 60, 80, 95) === 0);
    ok("a zero threshold degrades at once", L.qualityFor(0, 0, 0, 0) === 3);
    ok("and every rung is reachable by thresholds alone", (function () {
        return L.qualityFor(0, 0, 100, 100) === 1 && L.qualityFor(0, 100, 0, 100) === 2 && L.qualityFor(0, 100, 100, 0) === 3;
    })());

    // One reading's step: load waits for two readings either way, the card's memory
    // steps down at once, and an open's first reading replaces the open's guess.
    const step = (s, target, wall, first) => L.ladderStep(s, target, wall, first);
    const same = (a, b) => a.ql === b.ql && a.hot === b.hot && a.quiet === b.quiet;
    ok("a load spike waits for a second reading", same(step({ ql: 0, hot: 0, quiet: 0 }, 3, 0, false), { ql: 0, hot: 1, quiet: 0 }));
    ok("a second busy reading steps down", same(step({ ql: 0, hot: 1, quiet: 0 }, 3, 0, false), { ql: 3, hot: 0, quiet: 0 }));
    ok("a full card steps down at its first reading", same(step({ ql: 0, hot: 0, quiet: 0 }, 3, 3, false), { ql: 3, hot: 0, quiet: 0 }));
    ok("a fuller card steps further at once, and the load past it still waits", same(step({ ql: 1, hot: 1, quiet: 0 }, 3, 2, false), { ql: 2, hot: 1, quiet: 0 }));
    ok("a freed card waits for two calm readings to climb", same(step({ ql: 3, hot: 0, quiet: 0 }, 0, 0, false), { ql: 3, hot: 0, quiet: 1 }));
    ok("and climbs on the second", same(step({ ql: 3, hot: 0, quiet: 1 }, 0, 0, false), { ql: 0, hot: 0, quiet: 0 }));
    ok("an open's first reading replaces a stale bare guess", same(step({ ql: 3, hot: 0, quiet: 0 }, 0, 0, true), { ql: 0, hot: 0, quiet: 0 }));
    ok("an open's first reading keeps a load spike waiting", same(step({ ql: 3, hot: 0, quiet: 0 }, 2, 0, true), { ql: 0, hot: 1, quiet: 0 }));
    ok("an open's first reading confirms a full card", same(step({ ql: 3, hot: 0, quiet: 0 }, 3, 3, true), { ql: 3, hot: 0, quiet: 0 }));
    ok("a missing state reads as full and calm", same(step(null, 0, 0, false), { ql: 0, hot: 0, quiet: 0 }));

    // The tidy pack: reading order (top to bottom, then left to right),
    // left-to-right rows, the gap between items and between rows, and the
    // wrap at the row's width.
    ok("tidy fits one row", (function () {
        const out = L.tidyRows([{ x: 300, y: 200, width: 100, height: 50 }, { x: 100, y: 300, width: 80, height: 40 }], { gap: 16, origin: { x: 0, y: 0 }, maxWidth: 1000 });
        return near(out[0].x, 0) && near(out[0].y, 0) && near(out[1].x, 116) && near(out[1].y, 0);
    })());
    ok("tidy sorts by y then x", (function () {
        const out = L.tidyRows([{ x: 900, y: 10, width: 50, height: 50 }, { x: 0, y: 500, width: 50, height: 50 }, { x: 500, y: 10, width: 50, height: 50 }], { gap: 0, origin: { x: 0, y: 0 }, maxWidth: 1000 });
        return near(out[0].x, 0) && near(out[1].x, 50) && near(out[2].x, 100) && near(out[0].y, 0) && near(out[2].y, 0);
    })());
    ok("tidy wraps at the row width", (function () {
        const out = L.tidyRows([{ x: 0, y: 0, width: 100, height: 20 }, { x: 0, y: 0, width: 60, height: 30 }], { gap: 10, origin: { x: 0, y: 0 }, maxWidth: 120 });
        return near(out[0].x, 0) && near(out[0].y, 0) && near(out[1].x, 0) && near(out[1].y, 30);
    })());
    ok("tidy keeps its rows together at an origin above the plane's 0", (function () {
        const out = L.tidyRows([{ x: 0, y: 0, width: 100, height: 200 }, { x: 0, y: 0, width: 100, height: 200 }], { gap: 32, origin: { x: -5000, y: -3000 }, maxWidth: 150 });
        return near(out[0].y, -3000) && near(out[1].y, -3000 + 200 + 32) && near(out[1].x, -5000);
    })());
    ok("tidy never wraps the first item of a row", (function () {
        const out = L.tidyRows([{ x: 0, y: 0, width: 200, height: 20 }, { x: 0, y: 0, width: 50, height: 20 }], { gap: 10, origin: { x: 5, y: 5 }, maxWidth: 150 });
        return near(out[0].x, 5) && near(out[0].y, 5) && near(out[1].x, 5) && near(out[1].y, 35);
    })());
    ok("tidy respects the origin and the row gap", (function () {
        const out = L.tidyRows([{ x: 0, y: 0, width: 40, height: 10 }, { x: 0, y: 0, width: 40, height: 10 }, { x: 0, y: 0, width: 40, height: 10 }], { gap: 8, origin: { x: 2, y: 3 }, maxWidth: 90 });
        return near(out[0].x, 2) && near(out[0].y, 3) && near(out[1].x, 50) && near(out[1].y, 3) && near(out[2].x, 2) && near(out[2].y, 21);
    })());
    const g1920 = { x: 0, y: 0, width: 1920, height: 1080 };
    ok("the neighbourhood pan is the smart pan with no neighbours", (function () {
        const d = L.smartPanNeighbourhood({ x: 4000, y: 300, width: 460, height: 420 }, [], g1920, 0, 0, 1, 24);
        return near(d.dx, 2564) && near(d.dy, 0);
    })());
    ok("a neighbour just off the screen pulls the pan over to include it", (function () {
        const d = L.smartPanNeighbourhood({ x: 4000, y: 300, width: 460, height: 420 },
            [{ x: 4500, y: 300, width: 700, height: 360 }], g1920, 0, 0, 1, 24);
        return near(d.dx, 3278) && near(d.dy, 0);
    })());
    ok("an already-visible neighbour keeps the least pan", (function () {
        const d = L.smartPanNeighbourhood({ x: 4000, y: 300, width: 460, height: 420 },
            [{ x: 4000, y: 800, width: 700, height: 360 }], g1920, 0, 0, 1, 24);
        return near(d.dx, 2564) && near(d.dy, 0);
    })());
    ok("two neighbours on the same side: the pan takes the nearest edge that shows both", (function () {
        const d = L.smartPanNeighbourhood({ x: 4000, y: 300, width: 460, height: 420 },
            [{ x: 4500, y: 300, width: 700, height: 360 }, { x: 5300, y: 300, width: 400, height: 300 }], g1920, 0, 0, 1, 24);
        return d.dx > 2580 && d.dx < 4000 && near(d.dy, 0);
    })());
    ok("an oversized focused window keeps the edge alignment", (function () {
        const d = L.smartPanNeighbourhood({ x: 24, y: 0, width: 1920, height: 1080 },
            [{ x: 3000, y: 0, width: 400, height: 300 }], g1920, 0, 0, 1, 24);
        return near(d.dx, 24) && near(d.dy, 0);
    })());
    ok("a window beyond the radius never competes", (function () {
        const d = L.smartPanNeighbourhood({ x: 4000, y: 300, width: 460, height: 420 },
            [{ x: 100, y: 120, width: 480, height: 420 }], g1920, 0, 0, 1, 24);
        return near(d.dx, 2564) && near(d.dy, 0);
    })());
}

// ---- the window graph: the walk, the threads, the carry ----
{
    const N = (id, x, y, w, h) => ({ id, x, y, width: w || 400, height: h || 300 });
    // A 2x2 grid (one cluster) and a lone window far to the right (another).
    const A = N("A", 0, 0), B = N("B", 420, 0), C = N("C", 0, 320), D = N("D", 420, 320), E = N("E", 2000, 0);
    const nodes = [A, B, C, D, E];
    const of = { A: 0, B: 0, C: 0, D: 0, E: 1 };
    const step = (id, d) => { const s = L.walkStep(id, nodes, of, d); return s ? s.id + (s.cross ? "*" : "") : "-"; };
    ok("right from A is B", step("A", "right") === "B");
    ok("down from A is C", step("A", "down") === "C");
    ok("left from D is C, up from D is B", step("D", "left") === "C" && step("D", "up") === "B");
    ok("past the cluster's edge the walk crosses to the next cluster", step("B", "right") === "E*");
    ok("and back again lands on the window facing it", step("E", "left") === "B*");
    ok("nothing that way is no step", step("A", "left") === "-" && step("A", "up") === "-");
    ok("inside the cluster comes first, however near the other cluster", step("A", "right") === "B");
    // The cone: a window down and to the right, facing nothing of the window, is not below it.
    const F = N("F", 0, 0, 200, 200), G = N("G", 600, 260, 200, 200);
    ok("a window 66 degrees off the axis is not that way", L.dirScore(F, G, "down") === Infinity);
    ok("but it is to the right (24 degrees)", L.dirScore(F, G, "right") < Infinity);
    const T = N("T", 300, 150, 200, 900);
    ok("a tall window whose span meets the window's counts at any angle", L.dirScore(F, T, "right") < Infinity);
    ok("straight ahead beats nearer but off to the side",
        L.dirStep(N("S", 0, 0, 100, 100), [N("p", 300, 0, 100, 100), N("q", 200, 140, 100, 100)], "right").id === "p");
    // The threads: the grid's four sides, no diagonals; the lit cluster's bridges.
    const key = (e) => [e.a, e.b].sort().join("-") + (e.bridge ? "~" : "");
    const unlit = L.walkEdges(nodes, of, -1).map(key).sort().join(" ");
    ok("the grid's threads are its four sides: " + unlit, unlit === "A-B A-C B-D C-D");
    const lit = L.walkEdges(nodes, of, 0).map(key).sort().join(" ");
    ok("the lit cluster adds its bridges out: " + lit, lit === "A-B A-C B-D B-E~ C-D D-E~");
    const lit1 = L.walkEdges(nodes, of, 1).map(key).sort().join(" ");
    ok("a lone lit window bridges to the window facing it: " + lit1, lit1 === "A-B A-C B-D B-E~ C-D");
    const seg = L.edgeSegment(A, B);
    ok("a thread joins facing sides", seg && seg.x1 === 400 && seg.x2 === 420 && seg.y1 === 150 && seg.y2 === 150);
    ok("windows that meet draw no thread", L.edgeSegment(N("m", 0, 0), N("n", 300, 0)) === null);
    // The carry: the cluster it goes into, and where it lands.
    ok("a carry right from B goes into E's cluster", L.carryCluster("B", nodes, of, "right") === 1);
    ok("from A too: the carry skips its own cluster's windows", L.carryCluster("A", nodes, of, "right") === 1);
    ok("a carry with nothing that way goes nowhere", L.carryCluster("A", nodes, of, "up") === -1);
    const spot = L.carrySpot(B, [E], [A, C, D], "right", 0);
    ok("it lands on the near side of the cluster, in its row: " + JSON.stringify(spot), spot && spot.x === 1576 && spot.y === 0);
    // The near side taken by another cluster's window: it lands elsewhere around the cluster.
    const blocker = N("X", 1300, -200, 200, 700);
    const spot2 = L.carrySpot(B, [E], [A, C, D, blocker], "right", 0);
    ok("a near side too close to another window lands elsewhere: " + JSON.stringify(spot2),
        spot2 && !(spot2.x === 1576 && spot2.y === 0) && L.clusterDist({ x: spot2.x, y: spot2.y, width: 400, height: 300 }, blocker) > 225);
    ok("it never lands on a window", spot2 && L.clusterDist({ x: spot2.x, y: spot2.y, width: 400, height: 300 }, E) >= 8);
    ok("no cluster, no spot", L.carrySpot(B, [], [], "right", 0) === null);
    const up = L.carrySpot(N("w", 0, 2000), [N("t", 0, 0)], [], "up", 0);
    ok("carried up it lands below the cluster, in its column: " + JSON.stringify(up), up && up.x === 0 && up.y === 324);
}

// ---- the box around a set of rects (boundsOf) ----
{
    const b = L.boundsOf([rect(1, 100, 200, 300, 100), rect(2, 50, 400, 100, 100)]);
    ok("boundsOf: the box spans every rect", b.x === 50 && b.y === 200 && b.width === 350 && b.height === 300);
    const one = L.boundsOf([rect(1, 7, 8, 9, 10)]);
    ok("boundsOf: one rect is its own box", one.x === 7 && one.y === 8 && one.width === 9 && one.height === 10);
    const none = L.boundsOf([]);
    ok("boundsOf: no rects is a zero box", none.width === 0 && none.height === 0);
}

// ---- where a window may sit on a screen (fitRange) ----
{
    const g = { x: 0, y: 0, width: 1920, height: 1080 };
    const r = L.fitRange(400, 300, g, 24);
    ok("fitRange: the window's top-left may run from the margin to the far edge less the margin",
        r.x0 === 24 && r.x1 === 1496 && r.y0 === 24 && r.y1 === 756 && r.fits);
    ok("fitRange: the centred spot is the middle", r.cx === 760 && r.cy === 390);
    const big = L.fitRange(2000, 300, g, 24);
    ok("fitRange: a window wider than the screen does not fit", !big.fits && big.x1 < big.x0);
    ok("fitRange: a window exactly the screen's size fits at no margin", L.fitRange(1920, 1080, g, 0).fits);
}

// ---- a screen edge that is a seam to another monitor (seamNeighbour) ----
{
    const left = { x: 0, y: 0, width: 1920, height: 1080 }, right = { x: 1920, y: 0, width: 1920, height: 1080 };
    const below = { x: 0, y: 1080, width: 1920, height: 1080 };
    ok("seamNeighbour: the right edge of the left monitor meets the right monitor", L.seamNeighbour([left, right], left, "x", 1920));
    ok("seamNeighbour: the left edge of the left monitor meets nothing", !L.seamNeighbour([left, right], left, "x", 0));
    ok("seamNeighbour: the bottom edge meets a monitor stacked below", L.seamNeighbour([left, below], left, "y", 1080));
    ok("seamNeighbour: a monitor that only touches at a corner is no neighbour",
        !L.seamNeighbour([left, { x: 1920, y: 1080, width: 1920, height: 1080 }], left, "x", 1920));
    ok("seamNeighbour: alone, no edge is a seam", !L.seamNeighbour([left], left, "y", 1080));
}

// ---- the blur list's entries (blurClassHit: a class, a caption, /a regex/, $blank) ----
{
    ok("blurClassHit: a plain entry matches the class", L.blurClassHit("konsole", "konsole", "Shell"));
    ok("blurClassHit: or the caption", L.blurClassHit("Shell", "konsole", "Shell"));
    ok("blurClassHit: and nothing else", !L.blurClassHit("dolphin", "konsole", "Shell"));
    ok("blurClassHit: a /regex/ matches either", L.blurClassHit("/^kons/", "konsole", "Shell") && L.blurClassHit("/ell$/", "konsole", "Shell"));
    ok("blurClassHit: a broken regex matches nothing", !L.blurClassHit("/[/", "konsole", "[" ));
    ok("blurClassHit: $blank matches an empty class", L.blurClassHit("$blank", "", "x") && !L.blurClassHit("$blank", "konsole", "x"));
}

// ---- the far fly's zoom-pan path (zoomPath) ----
{
    const W = 4096;
    const far = L.zoomPath({ cx: 0, cy: 0, w: W }, { cx: 15000, cy: 0, w: W });
    const a = far.at(0), b = far.at(1), mid = far.at(0.5);
    ok("zoomPath: it starts where the camera is", near(a.cx, 0, 1e-6) && near(a.w, W, 1e-6));
    ok("zoomPath: it ends at the destination, at 1:1", near(b.cx, 15000, 1e-6) && near(b.w, W, 1e-6));
    ok("zoomPath: a far fly eases out until both ends are in view", mid.w > 15000 && mid.w < 4 * 15000);
    ok("zoomPath: halfway along the path is halfway across", near(mid.cx, 7500, 1));
    let forward = true, wider = true;
    for (let u = 0.05; u <= 1.0001; u += 0.05) {
        if (!(far.at(u).cx >= far.at(u - 0.05).cx - 1e-9)) forward = false;
        if (!(far.at(u).w >= W - 1e-6)) wider = false;
    }
    ok("zoomPath: the centre never turns back", forward);
    ok("zoomPath: the camera never zooms in past 1:1 on the way", wider);
    ok("zoomPath: the path is longer the farther it goes",
        L.zoomPath({ cx: 0, cy: 0, w: W }, { cx: 50000, cy: 0, w: W }).S > far.S && far.S > L.zoomPath({ cx: 0, cy: 0, w: W }, { cx: 2000, cy: 0, w: W }).S);
    const diag = L.zoomPath({ cx: 100, cy: 200, w: W }, { cx: 100 + 9000, cy: 200 + 12000, w: W }).at(0.5);
    ok("zoomPath: a diagonal fly keeps its line", near((diag.cx - 100) / (diag.cy - 200), 9000 / 12000, 1e-6));
    // From a camera already zoomed out (a new destination mid-flight): it lands at 1:1 all the same.
    const turn = L.zoomPath({ cx: 3000, cy: 0, w: 3 * W }, { cx: -8000, cy: 500, w: W });
    ok("zoomPath: a fly turned mid-way lands at 1:1", near(turn.at(1).w, W, 1e-6) && near(turn.at(1).cx, -8000, 1e-6));
    const still = L.zoomPath({ cx: 5, cy: 5, w: 2 * W }, { cx: 5, cy: 5, w: W });
    ok("zoomPath: the same place is a pure zoom", near(still.at(0.5).w, Math.SQRT2 * W, 1e-6) && near(still.at(1).w, W, 1e-6));
    ok("zoomPath: nowhere to go is no path", L.zoomPath({ cx: 1, cy: 1, w: W }, { cx: 1, cy: 1, w: W }).S === 0);
}

// ---- which slides fly (isFarJump) ----
{
    ok("isFarJump: half a screen slides", !L.isFarJump(2000, 0, 4096, 1152));
    ok("isFarJump: a screen's width across flies", L.isFarJump(-4096, 0, 4096, 1152));
    ok("isFarJump: a screen's height down flies", L.isFarJump(0, 1200, 4096, 1152));
    ok("isFarJump: no move does not", !L.isFarJump(0, 0, 4096, 1152));
    ok("isFarJump: a diagonal of most of a screen each way flies", L.isFarJump(0.95 * 1920, 0.95 * 1080, 1920, 1080));
    ok("isFarJump: a short diagonal slides", !L.isFarJump(0.5 * 1920, 0.5 * 1080, 1920, 1080));
}

// ---- the fly held at the zoom floor (zoomPath's maxW) ----
{
    const W = 1920;
    const a = { cx: 0, cy: 0, w: W }, b = { cx: 200000, cy: 0, w: W };
    const free = L.zoomPath(a, b);
    const held = L.zoomPath(a, b, W / 0.05);
    ok("zoomPath: a path that needs a wider view than the floor allows is capped", held.capped === true && !free.capped);
    let widest = 0, ends = true;
    for (let k = 0; k <= 400; ++k) widest = Math.max(widest, held.at(k / 400).w);
    ok("zoomPath: the capped path never goes wider than the floor allows", widest <= W / 0.05 + 1e-6);
    ends = near(held.at(0).w, W, 1e-6) && near(held.at(0).cx, 0, 1e-6) && near(held.at(1).cx, 200000, 1e-9) && held.at(1).w === W;
    ok("zoomPath: the capped path starts and lands on the two views", ends);
    let cont = true;
    for (let k = 1; k <= 400; ++k) {
        const p = held.at((k - 1) / 400), q = held.at(k / 400);
        if (Math.abs(q.cx - p.cx) > 200000 / 400 * 3 || Math.abs(Math.log(q.w / p.w)) > 0.2) cont = false;
    }
    ok("zoomPath: the capped path is continuous", cont);
    ok("zoomPath: held at the floor, a farther fly is a longer path", L.zoomPath(a, { cx: 400000, cy: 0, w: W }, W / 0.05).S > held.S + 1);
    ok("zoomPath: a path within the floor is not capped", !L.zoomPath(a, { cx: 6000, cy: 0, w: W }, W / 0.05).capped);
}

// ---- the motion tick's pace (tickPace) ----
{
    // A 240 Hz display read through a whole-millisecond clock: the frames come every 4.1667 ms
    // and are read as 4 or 5 ms apart.
    const T = 1000 / 240, t0 = 50000;
    let st = null, stepped = 0, minDt = Infinity, maxDt = 0, timerSteps = 0;
    for (let k = 0; k <= 480; ++k) {
        const now = Math.floor(t0 + k * T);
        const p = L.tickPace(st, now, true);
        st = p.st;
        if (k > 0) stepped += p.dt * 1000;
        if (k > 24) { minDt = Math.min(minDt, p.dt * 1000); maxDt = Math.max(maxDt, p.dt * 1000); }
        // The timer fires on its own 16 ms beat in between: it never steps while the frames come.
        if (k % 4 === 2) { const q = L.tickPace(st, now + 1, false); if (!q.skip) timerSteps++; else st = q.st; }
    }
    const wall = Math.floor(t0 + 480 * T) - Math.floor(t0);
    ok("tickPace: a 240 Hz frame steps a frame's time, evenly (" + minDt.toFixed(3) + " to " + maxDt.toFixed(3) + " ms)",
        minDt > T - 0.3 && maxDt < T + 0.3);
    ok("tickPace: the stepped time keeps to the clock (" + stepped.toFixed(2) + " of " + wall + " ms)", Math.abs(stepped - wall) <= 5);
    ok("tickPace: the timer steps nothing while the frames come", timerSteps === 0);

    // The frames stop (the motion moved nothing yet, or the compositor paused): the timer carries.
    const last = st.at;
    ok("tickPace: the timer waits out a frame and a half, at least 20 ms", L.tickPace(st, last + 15, false).skip);
    const carried = L.tickPace(st, last + 24, false);
    ok("tickPace: then steps the time since the last frame", !carried.skip && near(carried.dt, 0.024, 1e-9));
    // The first frame after the timer's step steps from that step, not from the frame before it:
    // the stretch the timer stepped is not stepped twice.
    const after = L.tickPace(carried.st, last + 28, true);
    ok("tickPace: a frame after the timer steps only the time since it", near(after.dt, 0.004, 1e-9));

    // A dropped frame steps what it took; a pause is clamped to a tenth of a second.
    const dropped = L.tickPace(st, last + 8, true);
    ok("tickPace: a dropped frame steps the time it took", near(dropped.dt, 0.008, 1e-9));
    ok("tickPace: a long pause steps at most 100 ms", near(L.tickPace(st, last + 5000, true).dt, 0.1, 1e-9));

    // No frames at all (the FrameAnimation never runs): the timer alone, as before.
    let ts = null, sum = 0, skips = 0;
    for (let k = 0; k <= 60; ++k) {
        const q = L.tickPace(ts, 1000 + k * 16, false);
        if (q.skip) skips++;
        ts = q.st;
        if (k > 0) sum += q.dt * 1000;
    }
    ok("tickPace: the timer alone steps every beat, its whole time", skips === 0 && near(sum, 960, 1e-6));
    ok("tickPace: the first step of all steps nothing", L.tickPace(null, 1234, true).dt === 0 && L.tickPace(null, 1234, false).dt === 0);

    // A 60 Hz display: the frames are 16.7 ms apart, and the timer's 16 ms beat never doubles them.
    let s60 = null, doubled = 0;
    for (let k = 0; k <= 120; ++k) {
        const now = Math.floor(9000 + k * 1000 / 60);
        s60 = L.tickPace(s60, now, true).st;
        const q = L.tickPace(s60, now + 15, false);
        if (!q.skip) doubled++;
    }
    ok("tickPace: at 60 Hz the timer never steps between two frames", doubled === 0);
}

// ---- the map widget's clusters (mapClusters) ----
{
    const desk = [rect("a", 0, 0, 400, 300), rect("b", 420, 0, 400, 300), rect("c", 5000, 0, 400, 300), rect("d", 0, 4000, 400, 300)];
    const fresh = L.mapClusters(desk, {}, {}, 0, []);
    ok("mapClusters: three clusters", fresh.clusters.length === 3);
    ok("mapClusters: unseen clusters are numbered in the clustering's order",
        fresh.of.a === 1 && fresh.of.b === 1 && fresh.of.c === 2 && fresh.of.d === 3);
    // The canvas's chips follow its clustering's order (the entries' stacking order), not reading
    // order: closed, the map numbers the clusters as the next open will.
    const stacked = L.mapClusters([rect("d", 0, 4000, 400, 300), rect("c", 5000, 0, 400, 300)], {}, {}, 0, null);
    const canvasOrder = L.recluster([rect("d", 0, 4000, 400, 300), rect("c", 5000, 0, 400, 300)], {}, {}, 0);
    ok("mapClusters: closed, the numbers are the next open's chips",
        stacked.of.d === canvasOrder.clusterOf.d + 1 && stacked.of.c === canvasOrder.clusterOf.c + 1);
    const one = fresh.clusters[0];
    ok("mapClusters: a cluster's box spans its windows", one.x === 0 && one.y === 0 && one.w === 820 && one.h === 300);
    ok("mapClusters: the box carries no centroid", one.cx === undefined && one.cy === undefined);
    // The canvas holds the far-right cluster as its first and the pair as its third: the map keeps
    // both numbers, and the cluster the canvas has not seen takes the free 2.
    const live = [{ ids: ["c"] }, { ids: ["zz"] }, { ids: ["b", "a"] }];
    const kept = L.mapClusters(desk, {}, {}, 0, live);
    ok("mapClusters: a cluster the canvas holds keeps the canvas's number", kept.of.c === 1 && kept.of.a === 3);
    ok("mapClusters: an unseen cluster takes the lowest free number", kept.of.d === 2);
    ok("mapClusters: the clusters come in number order", kept.clusters.map(function (c) { return c.n; }).join() === "1,2,3");
    const ranks = { a: 0 };
    L.mapClusters(desk, {}, ranks, 0, []);
    ok("mapClusters: the canvas's ranks are read, not changed", Object.keys(ranks).length === 1);
    ok("mapClusters: nothing to draw, no clusters", L.mapClusters([], {}, {}, 0, null).clusters.length === 0);
}

// ---- the spot book: a starting app's window goes back to where it was (spotMatch, spotTrim) ----
{
    // Only an app's own top-level window has a spot: a dialog, a utility, a splash, a window over
    // another and a game are placed by KWin or themselves.
    const top = { normal: true, dialog: false, utility: false, splash: false, transient: false, modal: false, fullScreen: false, cls: "org.kde.dolphin" };
    const kind = function (o) { return L.spotKind(Object.assign({}, top, o)); };
    ok("spotKind: an app's top-level window has a spot", kind({}) === true);
    ok("spotKind: a dialog has none (a widget's settings, a password prompt)", kind({ dialog: true }) === false);
    ok("spotKind: a window over another has none (a portal's file chooser)", kind({ transient: true }) === false);
    ok("spotKind: a modal window has none", kind({ modal: true }) === false);
    ok("spotKind: a utility or a splash has none", kind({ utility: true }) === false && kind({ splash: true }) === false);
    ok("spotKind: a Steam game has none, windowed too", kind({ cls: "steam_app_1422450" }) === false);
    ok("spotKind: a fullscreen window has none", kind({ fullScreen: true }) === false);
    ok("spotKind: a window that is not normal has none", kind({ normal: false }) === false && L.spotKind(null) === false);

    const S = function (c, x, y, w, h, a, t) { return { c: c, x: x, y: y, w: w, h: h, a: a, t: t }; };
    const recs = [S("Home — Dolphin", 100, 200, 1200, 700, "A", 50), S("Trash — Dolphin", 9000, -400, 900, 600, "A", 90),
                  S("Music — Dolphin", -3000, 800, 1200, 700, "B", 70)];
    ok("spotMatch: the same caption wins over a newer record",
        L.spotMatch(recs, { c: "Home — Dolphin", w: 900, h: 600, a: "A" }, []) === 0);
    ok("spotMatch: the same size wins when no caption matches",
        L.spotMatch(recs, { c: "Downloads — Dolphin", w: 1204, h: 696, a: "B" }, []) === 2);
    ok("spotMatch: the same activity breaks the tie between two sizes alike",
        L.spotMatch(recs, { c: "Downloads — Dolphin", w: 1200, h: 700, a: "A" }, []) === 0);
    ok("spotMatch: among equals the latest wins",
        L.spotMatch(recs, { c: "x", w: 1200, h: 700, a: "C" }, []) === 2);
    ok("spotMatch: several records and neither the caption nor the size says which: none",
        L.spotMatch(recs, { c: "x", w: 10, h: 10, a: "A" }, []) === -1);
    ok("spotMatch: a record a window owns is taken",
        L.spotMatch(recs, { c: "Home — Dolphin", w: 1200, h: 700, a: "A" }, [recs[0]]) === 2);
    ok("spotMatch: every record taken, nothing", L.spotMatch(recs, { c: "Home — Dolphin", w: 1, h: 1, a: "A" }, recs) === -1);
    ok("spotMatch: no records, nothing", L.spotMatch([], { c: "a", w: 1, h: 1, a: "A" }, []) === -1 && L.spotMatch(undefined, { c: "a", w: 1, h: 1 }, null) === -1);

    const many = [];
    for (let i = 0; i < 12; ++i) many.push(S("w" + i, i, i, 100, 100, "A", i));
    const book = { app: many, old: [S("o", 0, 0, 1, 1, "A", 1)], gone: [S("g", NaN, 0, 1, 1, "A", 5)] };
    const t1 = L.spotTrim(book, [many[0], many[1]], 8, 10);
    ok("spotTrim: an app keeps at most perApp records", t1.app.length === 8);
    ok("spotTrim: the owned records stay however old", t1.app.indexOf(many[0]) >= 0 && t1.app.indexOf(many[1]) >= 0);
    ok("spotTrim: the rest by recency", t1.app.indexOf(many[11]) >= 0 && t1.app.indexOf(many[2]) < 0);
    ok("spotTrim: the same record objects, not copies", t1.app[0] === many[0]);
    ok("spotTrim: a record with no spot is dropped, and an app left empty with it", t1.gone === undefined);
    ok("spotTrim: the book itself is not changed", book.app.length === 12);
    const apps = {};
    for (let i = 0; i < 5; ++i) apps["a" + i] = [S("w", 0, 0, 1, 1, "A", i * 10)];
    const t2 = L.spotTrim(apps, [apps.a0[0]], 8, 3);
    ok("spotTrim: past maxApps the oldest apps with nothing open go",
        Object.keys(t2).sort().join() === "a0,a3,a4");

    // A browser's popups, a record each, pushed its main window's record out of the eight (the
    // owner's book, 2026-12-03: Brave's eight were a new tab, three picture-in-pictures, two sign-in
    // popups at one spot and two callback popups). A record that repeats a newer or an owned one
    // goes first.
    ok("spotSame: one caption, size, activity and spot is one record",
        L.spotSame(S("Sign in", -20555, 3367, 610, 764, "A", 2), S("Sign in", -20540, 3390, 604, 770, "A", 1)) === true);
    ok("spotSame: another spot is another record",
        L.spotSame(S("Sign in", -20555, 3367, 610, 764, "A", 2), S("Sign in", -22297, 3592, 610, 764, "A", 1)) === false);
    ok("spotSame: another activity or size is another record",
        L.spotSame(S("k", 0, 0, 600, 400, "A", 2), S("k", 0, 0, 600, 400, "B", 1)) === false
        && L.spotSame(S("k", 0, 0, 600, 400, "A", 2), S("k", 0, 0, 640, 400, "A", 1)) === false);
    ok("spotSame: nothing is the same as nothing", L.spotSame(null, S("k", 0, 0, 1, 1, "A", 1)) === false);
    const main = S("Tabs - Brave", -24000, 2400, 2111, 998, "A", 10);
    const brave = [main];
    for (let i = 0; i < 4; ++i) brave.push(S("Sign in - Brave", -20555, 3367, 610, 764, "A", 20 + i));
    for (let i = 0; i < 4; ++i) brave.push(S("Picture in picture", -20353, 3367 + i * 5, 409, 230, "A", 30 + i));
    const t3 = L.spotTrim({ brave: brave }, [], 8, 10);
    ok("spotTrim: repeats of a popup are one record, and the main window's stays",
        t3.brave.length === 3 && t3.brave.indexOf(main) >= 0);
    ok("spotTrim: the newest of the repeats is the one kept",
        t3.brave.indexOf(brave[4]) >= 0 && t3.brave.indexOf(brave[8]) >= 0 && t3.brave.indexOf(brave[1]) < 0);
    const open = S("Picture in picture", -20353, 3367, 409, 230, "A", 1);
    const t4 = L.spotTrim({ brave: [open, S("Picture in picture", -20350, 3370, 409, 230, "A", 99)] }, [open], 8, 10);
    ok("spotTrim: a closed window's record where an open one of its kind stands goes",
        t4.brave.length === 1 && t4.brave[0] === open);

    // The hold on a window the book put back at a login (Remember Window Positions moves it again
    // a second later, and a browser's ~26 s later).
    const F = function (x, y, w, h) { return { x: x, y: y, width: w, height: h }; };
    const h0 = { until: 45000, n: 0 };
    const s1 = L.holdStep(h0, F(-3000, 200, 800, 600), F(400, 300, 800, 600), 1000, 6);
    ok("holdStep: a move by another restorer is put back", s1.put === true && s1.hold.n === 1 && s1.hold.until === 45000);
    ok("holdStep: off the screen to off the screen too (KWin's rule never does that)",
        L.holdStep(h0, F(-3000, 200, 800, 600), F(-9000, 900, 800, 600), 1000, 6).put === true);
    ok("holdStep: a move with a new size: the place is put back (the size is the app's)",
        L.holdStep(h0, F(-3000, 200, 800, 600), F(400, 300, 1200, 700), 1000, 6).put === true);
    const s2 = L.holdStep(h0, F(-3000, 200, 800, 600), F(-3000, 200, 1200, 700), 1000, 6);
    ok("holdStep: a resize in place is the app's own, and the hold stays", s2.put === false && s2.hold === h0);
    const s3 = L.holdStep(h0, F(-3000, 200, 800, 600), F(400, 300, 800, 600), 45001, 6);
    ok("holdStep: once over, a move is the window's", s3.put === false && s3.hold === null);
    const s4 = L.holdStep({ until: 45000, n: 6 }, F(-3000, 200, 800, 600), F(400, 300, 800, 600), 1000, 6);
    ok("holdStep: something that never gives way wins after cap put-backs", s4.put === false && s4.hold === null);
    ok("holdStep: no hold, nothing put back", L.holdStep(null, F(0, 0, 1, 1), F(5, 5, 1, 1), 0, 6).put === false);

    // The switcher's pick.
    const area1 = { x: 0, y: 40, width: 2560, height: 1400 };
    const fs = function (w, h, taken) { const p = L.frontSpot({ width: w, height: h }, area1, taken, 32); return p.x + "," + p.y; };
    ok("frontSpot: the middle of the area", fs(800, 600, []) === "880,440");
    ok("frontSpot: stepped off a window that sits there", fs(800, 600, [{ x: 880, y: 440 }]) === "912,472");
    ok("frontSpot: and off the one stepped before it", fs(800, 600, [{ x: 880, y: 440 }, { x: 912, y: 472 }]) === "944,504");
    ok("frontSpot: larger than the area starts at its corner", fs(3000, 2000, []) === "0,40");
    ok("frontSpot: never stepped out of the area", fs(2550, 1390, [{ x: 5, y: 45 }]) === "5,45");
    const bk = { a: [{ t: 1000, o: 1 }, { t: 2000 }], b: [{ t: 100000 }, { t: 90000 }], c: [null] };
    const ls = L.lastSessionSpots(bk, 30000);
    ok("lastSessionSpots: open at a reset, and closed with the logout; not one closed earlier",
        ls.length === 3 && ls.indexOf(bk.a[0]) >= 0 && ls.indexOf(bk.a[1]) < 0 && ls.indexOf(bk.b[1]) >= 0);
    ok("lastSessionSpots: an empty book", L.lastSessionSpots(undefined, 1).length === 0);
    ok("spotMatch: one record is taken whatever it says", L.spotMatch([{ c: "a", w: 9, h: 9, a: "A", t: 1 }], { c: "b", w: 500, h: 500, a: "B" }, []) === 0);
    ok("switcherIndex: active first, one step is the window used before it", L.switcherIndex(3, true, 1) === 1);
    ok("switcherIndex: active first, one step back is the oldest", L.switcherIndex(3, true, -1) === 2);
    ok("switcherIndex: active first, steps wrap", L.switcherIndex(3, true, 4) === 1 && L.switcherIndex(3, true, -4) === 2);
    ok("switcherIndex: no active window, one step is the pool's first", L.switcherIndex(3, false, 1) === 0);
    ok("switcherIndex: no active window, one step back is the pool's last (was its second last)", L.switcherIndex(3, false, -1) === 2);
    ok("switcherIndex: no active window, two windows: forward and back differ", L.switcherIndex(2, false, 1) === 0 && L.switcherIndex(2, false, -1) === 1);
    ok("switcherIndex: an empty pool", L.switcherIndex(0, true, 1) === -1);

    // What ends a hold instead of meeting it.
    const mon = [F(0, 0, 2560, 1440)], area = [F(0, 40, 2560, 1400)];
    ok("holdYields: a restorer's move off the screen is held",
        L.holdYields(F(300, 200, 800, 600), F(-3000, 200, 800, 600), mon, null, area) === false);
    ok("holdYields: a restorer's move with a new size is held",
        L.holdYields(F(300, 200, 800, 600), F(500, 300, 1200, 700), mon, null, area) === false);
    ok("holdYields: a maximize (the area's rect, before KWin flips the flag) ends it",
        L.holdYields(F(300, 200, 800, 600), F(0, 40, 2560, 1400), mon, null, area) === true);
    ok("holdYields: a vertical maximize ends it",
        L.holdYields(F(300, 200, 800, 600), F(300, 40, 800, 1400), mon, null, area) === true);
    ok("holdYields: a horizontal maximize ends it",
        L.holdYields(F(300, 200, 800, 600), F(0, 200, 2560, 600), mon, null, area) === true);
    ok("holdYields: a fullscreen (the monitor's rect) ends it",
        L.holdYields(F(300, 200, 800, 600), F(0, 0, 2560, 1440), mon, null, area) === true);
    ok("holdYields: a window already the area's width moved without a resize is held",
        L.holdYields(F(0, 200, 2560, 600), F(-3000, 200, 2560, 600), mon, null, area) === false);
    ok("holdYields: KWin rescuing a window from a monitor that went ends it",
        L.holdYields(F(2900, 200, 800, 600), F(300, 200, 800, 600), mon, [F(0, 0, 2560, 1440), F(2560, 0, 1920, 1080)], area) === true);
    ok("holdYields: a move from a spot out of reach before too is held",
        L.holdYields(F(9000, 200, 800, 600), F(300, 200, 800, 600), mon, [F(0, 0, 2560, 1440), F(2560, 0, 1920, 1080)], area) === false);
}

// ---- the census: every function of logic.js is called by a test above ----
{
    const self = fs.readFileSync(__filename, "utf8");
    for (const n of names) ok("logic.js: " + n + " has a unit test that calls it", self.indexOf("L." + n + "(") >= 0);
}

console.log("== unit pass " + pass + "  fail " + fail);
process.exit(fail === 0 ? 0 : 1);
