// SPDX-FileCopyrightText: 2026 Ritwick Verma <verma1997@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
// The canvas's pure logic, shared between the effect's QML and the unit
// tests: no QML types, no state, every function a function of its
// arguments. `node tests/unit/logic.test.js` exercises this file directly,
// which is the fast iteration loop; the nest scenarios then verify the
// wiring.

// The gap that joins two windows into one cluster. A configured ClusterGap
// is the fixed pixel gap; left at 0 the gap is half the pair's own scale -
// the average of the two windows' smaller sides - so a cluster reads the
// same on a laptop and an ultrawide.
function clusterGapFor(a, b, gapCfg) {
    const g0 = Number(gapCfg) || 0;
    if (g0 > 0) return g0;
    const sa = Math.min(a.width, a.height), sb = Math.min(b.width, b.height);
    return Math.max(24, (sa + sb) / 2 * 0.5);
}

// The closest distance between two window rectangles: the true gap a thread
// would have to bridge, whatever the diagonal.
function clusterDist(a, b) {
    const dx = Math.max(0, Math.max(a.x - (b.x + b.width), b.x - (a.x + a.width)));
    const dy = Math.max(0, Math.max(a.y - (b.y + b.height), b.y - (a.y + a.height)));
    return Math.sqrt(dx * dx + dy * dy);
}

// The whole clustering: rects are { x, y, width, height, id } in canvas
// pixels. prevOf maps id -> the previous cluster index (the hysteresis),
// ranks maps id -> the thread rank (the stable order). Returns
// { clusters: [{ cx, cy, n, ids, co }], clusterOf, ranks }.
function recluster(rects, prevOf, ranks, gapCfg) {
    const list = rects;
    const parent = [];
    for (let i = 0; i < list.length; ++i) parent.push(i);
    const edges = [];
    for (let i = 0; i < list.length; ++i) {
        for (let j = i + 1; j < list.length; ++j) {
            const d = clusterDist(list[i], list[j]);
            const gap = clusterGapFor(list[i], list[j], gapCfg);
            const samePrev = prevOf[list[i].id] !== undefined && prevOf[list[i].id] === prevOf[list[j].id];
            if (d <= gap || (samePrev && d <= gap * 1.5)) {
                let a = i, b = j;
                while (parent[a] !== a) { parent[a] = parent[parent[a]]; a = parent[a]; }
                while (parent[b] !== b) { parent[b] = parent[parent[b]]; b = parent[b]; }
                if (a !== b) { parent[a] = b; edges.push({ a: i, b: j, d: d, gap: gap }); }
            }
        }
    }
    const byRoot = {};
    for (let i = 0; i < list.length; ++i) {
        let r = i;
        while (parent[r] !== r) { parent[r] = parent[parent[r]]; r = parent[r]; }
        if (!byRoot[r]) byRoot[r] = [];
        byRoot[r].push(i);
    }
    let maxRank = -1;
    for (const id in ranks) if (ranks[id] > maxRank) maxRank = ranks[id];
    const out = [];
    const of = {};
    for (const r in byRoot) {
        const idxs = byRoot[r];
        let cx = 0, cy = 0;
        const ordered = [];
        for (let k = 0; k < idxs.length; ++k) {
            const e = list[idxs[k]];
            cx += e.x + e.width / 2;
            cy += e.y + e.height / 2;
            if (ranks[e.id] === undefined) ranks[e.id] = ++maxRank;
            ordered.push(e.id);
        }
        ordered.sort(function (p, q) { return ranks[p] - ranks[q]; });
        let co = 1;
        for (let k = 0; k < edges.length; ++k) {
            let rr = edges[k].a;
            while (parent[rr] !== rr) { parent[rr] = parent[parent[rr]]; rr = parent[rr]; }
            if (rr !== +r) continue;
            const ratio = edges[k].d / edges[k].gap;
            co = Math.min(co, Math.max(0, 1 - (ratio - 1) / 0.5));
        }
        const c = { cx: cx / idxs.length, cy: cy / idxs.length, n: idxs.length, ids: ordered, co: co };
        for (let k = 0; k < idxs.length; ++k) of[list[idxs[k]].id] = out.length;
        out.push(c);
    }
    return { clusters: out, clusterOf: of, ranks: ranks };
}

// The web's spans as drawing layers. A span only has to sit above the windows
// whose z is lower and below those whose z is higher, so every span between the
// same two windows of the stack can share one path: the span's z is replaced by
// the band it falls in (just above the highest window below it), and spans of the
// same band, lit state and cohesion become one layer with one SVG path. A dozen
// windows' web is then a dozen or so items instead of hundreds of one-line paths.
// windowZs: every window's z. A bridge (a step out of the cluster) is its own layer, drawn
// fainter. Returns [{ z, lit, co, bridge, d }], d an SVG path of
// "M x y L x y" segments, in plane coordinates.
function webLayers(spans, windowZs) {
    const zs = windowZs.slice().sort(function (a, b) { return a - b; });
    const band = function (z) {
        let lo = 0, hi = zs.length;
        while (lo < hi) { const m = (lo + hi) >> 1; if (zs[m] < z) lo = m + 1; else hi = m; }
        return lo === 0 ? (zs.length ? zs[0] - 0.5 : 0) : zs[lo - 1] + 0.5;
    };
    const byKey = {};
    const out = [];
    for (let i = 0; i < spans.length; ++i) {
        const sp = spans[i];
        const z = band(sp.z);
        const key = z + "|" + (sp.lit ? 1 : 0) + "|" + sp.co + "|" + (sp.bridge ? 1 : 0);
        let l = byKey[key];
        if (!l) { l = byKey[key] = { z: z, lit: !!sp.lit, co: sp.co, bridge: !!sp.bridge, d: "" }; out.push(l); }
        l.d += (l.d ? " " : "") + "M " + sp.x1.toFixed(1) + " " + sp.y1.toFixed(1) + " L " + sp.x2.toFixed(1) + " " + sp.y2.toFixed(1);
    }
    out.sort(function (a, b) { return a.z - b.z || (a.lit === b.lit ? 0 : a.lit ? 1 : -1) || a.co - b.co; });
    return out;
}

// The corner radius the Rounded Corners effect gives a window, so its thumbnail can wear the
// same: style is what the plugin reads from the effect's settings (cornerStyle), w the window's
// { cls, caption, normal, dialog, fullScreen, maximized, tiled, active }. 0 for none: the effect
// not loaded, a window it does not shape (not a normal window or a dialog unless included, or
// excluded - by its class or the last part of its title, case-insensitively, as the effect
// matches), or a fullscreen, maximized or tiled one when the effect skips those.
function cornerRadius(w, style) {
    if (!style || !style.on || !w) return 0;
    const cls = String(w.cls || "").toLowerCase();
    const parts = String(w.caption || "").split(/ [—–-] /);
    const tail = parts[parts.length - 1].toLowerCase();
    const hits = function (list) {
        for (let i = 0; list && i < list.length; ++i) {
            const k = String(list[i]).toLowerCase();
            if (k && (cls.indexOf(k) >= 0 || tail.indexOf(k) >= 0)) return true;
        }
        return false;
    };
    if (hits(style.exclusions)) return 0;
    if (!w.normal && !w.dialog && !hits(style.inclusions)) return 0;
    if (w.fullScreen && style.full) return 0;
    if (w.maximized && style.max) return 0;
    if (w.tiled && style.tile) return 0;
    const r = Number(w.active ? style.active : style.inactive);
    return r > 0 ? r : 0;
}

// ---- blur behind a thumbnail ---------------------------------------------
// Where the blur effect blurs behind a window, as rectangles [x, y, w, h] in its frame's
// coordinates, or []: style is the plugin's blurStyle(). Better Blur DX's force blur takes the
// whole frame of every window its list picks ("only" the classes listed, or "all-but" them), but
// never the desktop or a caption-less undecorated window of no known type, and menus and docks
// only when it says so (KWin's own windows, which it skips too, are never on the canvas); otherwise what the window asks for itself
// (style.regions, by internalId), cut to its frame. A class entry matches the window's class or
// name exactly, "$blank" an empty one, and "/.../" is a regular expression.
function blurClassHit(k, cls, name) {
    k = String(k);
    if (k.length >= 2 && k[0] === "/" && k[k.length - 1] === "/") {
        let re = null;
        try { re = new RegExp(k.slice(1, -1)); } catch (err) { return false; }
        return re.test(cls) || re.test(name);
    }
    if (k === "$blank") k = "";
    return k === cls || k === name;
}
function blurRects(w, style) {
    if (!style || !style.effect || !w || !(w.width > 0) || !(w.height > 0)) return [];
    if (style.force && !w.desktop && !w.untitledUnknown
        && (style.menus || !w.menu) && (style.docks || !w.dock)) {
        const cls = String(w.cls || ""), name = String(w.name || "");
        const hit = (style.classes || []).some(function (k) { return blurClassHit(k, cls, name); });
        if ((style.force === "only") === hit) return [[0, 0, w.width, w.height]];
    }
    const own = style.regions && style.regions[w.id];
    if (!own || !own.length) return [];
    const out = [];
    for (let i = 0; i < own.length; ++i) {
        const x0 = Math.max(0, own[i][0]), y0 = Math.max(0, own[i][1]);
        const x1 = Math.min(w.width, own[i][0] + own[i][2]), y1 = Math.min(w.height, own[i][1] + own[i][3]);
        if (x1 > x0 && y1 > y0) out.push([x0, y0, x1 - x0, y1 - y0]);
    }
    return out;
}

// The blur's patches as fractions of the window, [x, y, w, h] in 0..1, from rects made for a
// window of width x height. The scene draws a fraction against the picture's own size, so the
// rects and the size they are divided by must be one reading: divided by a size read at
// another moment, a resize made the patch spill past the window by the new size over the old.
function blurParts(rects, width, height) {
    const w = Math.max(1, Number(width) || 0), h = Math.max(1, Number(height) || 0);
    return (rects || []).map(function (r) { return [r[0] / w, r[1] / h, r[2] / w, r[3] / h]; });
}

// ---- the switcher ------------------------------------------------------------
// The index the switcher's steps land on in a pool of n windows ordered by last use. With the
// active window first (activeFirst), one step is the window used before it; without it (the
// desktop or a panel has the focus) the first step forward is the pool's first and the first step
// back its last, as a task switcher's. steps may be negative and larger than n.
function switcherIndex(n, activeFirst, steps) {
    if (n <= 0) return -1;
    const k = activeFirst ? steps : steps > 0 ? steps - 1 : steps;
    return ((k % n) + n) % n;
}

// ---- frame authority: the pure half -----------------------------------------
// KWin keeps a window reachable: at least 100 px of its width (or all of a narrower window) over
// a monitor, and its top edge from the monitor's top down to 28 px above its bottom (measured on
// KWin 6.8). r and the monitors are { x, y, width, height }.
function inReach(r, monitors) {
    for (let i = 0; i < monitors.length; ++i) {
        const o = monitors[i];
        const across = Math.min(r.x + r.width, o.x + o.width) - Math.max(r.x, o.x);
        if (across >= Math.min(100, r.width) && r.y >= o.y && r.y <= o.y + o.height - 28) return true;
    }
    return false;
}

// Whether a window is a game the canvas stands aside for: a fullscreen window, or a Steam game's
// window (Steam gives every game the class steam_app_<id>) however it runs. A game in borderless
// mode is maximized, not fullscreen, and kept the mouse's side buttons the canvas's.
function isGameWindow(w) {
    if (!w) return false;
    return w.fullScreen === true || /^steam_app_\d+$/.test(String(w.cls || ""));
}

// Whether two rects share any area; a null one meets nothing.
function rectsMeet(a, b) {
    return !!a && !!b && a.x < b.x + b.width && a.x + a.width > b.x && a.y < b.y + b.height && a.y + a.height > b.y;
}

// Whether r lies wholly inside area.
function rectInside(r, area) {
    return r.x >= area.x && r.y >= area.y && r.x + r.width <= area.x + area.width && r.y + r.height <= area.y + area.height;
}

// Whether r meets any rect of the list.
function meetsAny(r, list) {
    for (let i = 0; list && i < list.length; ++i) if (rectsMeet(r, list[i])) return true;
    return false;
}

// Whether any of r shows on one of the monitors.
function onAMonitor(r, monitors) {
    return meetsAny(r, monitors);
}

// Where a floated window steps to so the focused window shows whole, by the shortest move that
// does it: the nearest spot inside the work area clear of the focused window by gap, and of the
// other floats by gap too when any such spot exists; failing that, the spot clear of the focused
// window that hides the least of the other floats, nearest among equals. When no spot clears the
// focused window (the two do not fit side by side on the monitor), the float takes the spot that
// leaves the most of everything on show (leastHiddenSpot: the focused window and every float
// counted alike, nearest among equals), marked partial; null when it does not overlap the focused
// window, or no spot shows enough more than where it is (a maximized focused window). Exact: the
// spots a float may take are a union of boxes whose sides lie where one of its edges meets an
// edge of the area or of another window (by gap), and the nearest point of a box keeps the float's
// own x or y or sits on a side, so the candidates are those lines crossed (spotLines). Every rect
// is {x, y, width, height}.
function dodgeSpot(f, focus, area, others, gap) {
    if (!focus || !rectsMeet(f, focus)) return null;
    const g = gap || 0;
    const fl = others || [];
    const grow = function (o) { return { x: o.x - g, y: o.y - g, width: o.width + 2 * g, height: o.height + 2 * g }; };
    const focusG = grow(focus), othersG = fl.map(grow);
    const lines = spotLines(f, area, [focus].concat(fl), g);
    let clear = null, beside = null;
    for (let i = 0; i < lines.xs.length; ++i) {
        for (let j = 0; j < lines.ys.length; ++j) {
            const r = { x: lines.xs[i], y: lines.ys[j], width: f.width, height: f.height };
            if (rectsMeet(r, focusG)) continue;
            const d = Math.hypot(r.x - f.x, r.y - f.y);
            if (!meetsAny(r, othersG)) {
                if (!clear || d < clear.d) clear = { x: r.x, y: r.y, d: d };
            } else {
                const h = coveredArea(r, fl);
                if (!beside || h < beside.h - 0.5 || (h <= beside.h + 0.5 && d < beside.d)) beside = { x: r.x, y: r.y, h: h, d: d };
            }
        }
    }
    const best = clear || beside;
    if (best) return { x: Math.round(best.x), y: Math.round(best.y) };
    return leastHiddenSpot(f, area, [focus].concat(fl), DODGE_MIN_GAIN * f.width * f.height);
}
// The places a float f may stop on, as x and y lines: the area's two ends (a float wider or taller
// than the area at its left or top edge), f's own x and y pulled into the area, and for every rect
// the places where one of f's edges meets one of its edges, flush or gap away. Inside the area's
// range, without repeats.
function spotLines(f, area, rects, gap) {
    const loX = area.x, hiX = Math.max(area.x, area.x + area.width - f.width);
    const loY = area.y, hiY = Math.max(area.y, area.y + area.height - f.height);
    const xs = new Set([loX, hiX, Math.max(loX, Math.min(f.x, hiX))]);
    const ys = new Set([loY, hiY, Math.max(loY, Math.min(f.y, hiY))]);
    const gs = gap ? [0, gap] : [0];
    for (let i = 0; rects && i < rects.length; ++i) {
        const o = rects[i];
        if (!o) continue;
        for (const g of gs) {
            for (const x of [o.x - g - f.width, o.x - g, o.x + o.width + g, o.x + o.width + g - f.width]) if (x >= loX && x <= hiX) xs.add(x);
            for (const y of [o.y - g - f.height, o.y - g, o.y + o.height + g, o.y + o.height + g - f.height]) if (y >= loY && y <= hiY) ys.add(y);
        }
    }
    return { xs: Array.from(xs), ys: Array.from(ys) };
}
// The least a partial dodge must win, as a share of the float's own area: a step for less (a
// focused window that leaves a sliver free) moves the float for nothing the eye would notice.
const DODGE_MIN_GAIN = 0.1;

// How much of r the union of rects covers: the rects clipped to r, measured on the grid of their
// own edges, so an area two of them share counts once.
function coveredArea(r, rects) {
    const clip = [];
    for (let i = 0; rects && i < rects.length; ++i) {
        const o = rects[i];
        if (!o) continue;
        const x0 = Math.max(r.x, o.x), x1 = Math.min(r.x + r.width, o.x + o.width);
        const y0 = Math.max(r.y, o.y), y1 = Math.min(r.y + r.height, o.y + o.height);
        if (x1 > x0 && y1 > y0) clip.push([x0, y0, x1, y1]);
    }
    if (clip.length === 0) return 0;
    if (clip.length === 1) return (clip[0][2] - clip[0][0]) * (clip[0][3] - clip[0][1]);
    const xs = [], ys = [];
    for (let i = 0; i < clip.length; ++i) { xs.push(clip[i][0], clip[i][2]); ys.push(clip[i][1], clip[i][3]); }
    const num = function (a, b) { return a - b; };
    xs.sort(num); ys.sort(num);
    let area = 0;
    for (let i = 0; i + 1 < xs.length; ++i) {
        if (xs[i + 1] === xs[i]) continue;
        const cx = (xs[i] + xs[i + 1]) / 2;
        for (let j = 0; j + 1 < ys.length; ++j) {
            if (ys[j + 1] === ys[j]) continue;
            const cy = (ys[j] + ys[j + 1]) / 2;
            for (let k = 0; k < clip.length; ++k) {
                const c = clip[k];
                if (c[0] <= cx && cx < c[2] && c[1] <= cy && cy < c[3]) { area += (xs[i + 1] - xs[i]) * (ys[j + 1] - ys[j]); break; }
            }
        }
    }
    return area;
}

// The spot inside area where the least of f is hidden by, or hides, the rects (the focused window
// and the other floats): the most of all of them on show, since the union's area is theirs plus
// f's less what f shares with them. Nearest f's own spot among equals; null when the best hides
// less than minGain less than f's own spot does. Exact: the shared area is bilinear in (x, y)
// between the places where one of f's edges meets one of theirs, so its least is at one of those
// places (or on f's own row or column, the nearest point of a flat stretch): spotLines.
function leastHiddenSpot(f, area, rects, minGain) {
    const lines = spotLines(f, area, rects, 0), xs = lines.xs, ys = lines.ys;
    const here = coveredArea(f, rects);
    let best = null, bestHidden = Infinity, bestDist = Infinity;
    for (let i = 0; i < xs.length; ++i) {
        for (let j = 0; j < ys.length; ++j) {
            const r = { x: xs[i], y: ys[j], width: f.width, height: f.height };
            const hidden = coveredArea(r, rects);
            const dist = Math.hypot(r.x - f.x, r.y - f.y);
            if (hidden < bestHidden - 0.5 || (hidden <= bestHidden + 0.5 && dist < bestDist)) {
                best = r; bestHidden = hidden; bestDist = dist;
            }
        }
    }
    if (!best || here - bestHidden < (minGain || 0)) return null;
    return { x: Math.round(best.x), y: Math.round(best.y), partial: true };
}

// Whether a frame change has the shape of KWin's reachability rule, the only move of a window's
// frame the canvas undoes: the same size (within a pixel), moved by a pixel or more, from a place
// out of reach of the monitors as they are and as they were before the last layout change (a
// window rescued from a monitor that went away is KWin's to place), to one in reach of the
// monitors as they are.
function isPull(was, now, monitorsNow, monitorsBefore) {
    if (Math.abs(now.width - was.width) > 1 || Math.abs(now.height - was.height) > 1) return false;
    if (Math.abs(now.x - was.x) < 1 && Math.abs(now.y - was.y) < 1) return false;
    if (inReach(was, monitorsNow) || inReach(was, monitorsBefore || [])) return false;
    return inReach(now, monitorsNow);
}

// The fight detector's step for one window. chain: { n, at } or null, the window's reverts so
// far; now in ms. A revert within fightMs of the last one continues the chain; the third move of
// a chain is the window insisting (a rule or a script) and is adopted. Returns the chain to keep
// and whether this move may be reverted.
function fightStep(chain, now, fightMs) {
    const c = !chain || now - chain.at > fightMs ? { n: 0, at: now } : { n: chain.n, at: chain.at };
    c.at = now;
    const allow = c.n < 2;
    c.n++;
    return { chain: c, allow: allow };
}

// The configure echo, caught when the plugin cannot move a window as a move. KWin sends each
// configure with the place the window has then, and puts the window there when the client commits
// it; a script's frame write leaves the configures already sent alone. A busy client that commits
// one after the canvas moved it (a focus change's, under a slide) takes the window back to where
// the canvas moved it from. The canvas notes those spots per window. rec: { spots: [{ x, y,
// width, height, at }], last } or null; g: the frame a write moves the window away from, at time
// t. A write within burstMs of the last continues its burst (an animation's frames), and the
// burst's first spot stands for it. At most cap spots, none older than maxAge ms.
function noteLeftSpot(rec, g, t, burstMs, cap, maxAge) {
    const spots = rec ? rec.spots.filter(function (s) { return t - s.at <= maxAge; }) : [];
    if (!rec || t - rec.last > burstMs) spots.push({ x: g.x, y: g.y, width: g.width, height: g.height, at: t });
    while (spots.length > cap) spots.shift();
    return { spots: spots, last: t };
}

// Whether a plain move from `was` to `now` at time t lands back on one of rec's spots, within a
// pixel and at the same size: a configure sent before the canvas's write, committed after it.
function isEcho(rec, was, now, t, maxAge) {
    if (!rec || !was || !now) return false;
    if (Math.abs(now.width - was.width) > 1 || Math.abs(now.height - was.height) > 1) return false;
    if (Math.abs(now.x - was.x) < 1 && Math.abs(now.y - was.y) < 1) return false;
    for (let i = 0; i < rec.spots.length; ++i) {
        const s = rec.spots[i];
        if (t - s.at <= maxAge && Math.abs(s.x - now.x) < 1 && Math.abs(s.y - now.y) < 1
            && Math.abs(s.width - now.width) < 1 && Math.abs(s.height - now.height) < 1) return true;
    }
    return false;
}

// ---- the spot book: where an app's windows were, across sessions ----
// A book maps an app's key (its desktop file, else its class) to a list of records { c (the
// caption), x, y (the plane spot), w, h (the size), a (the activity), t (ms, when it last changed) }.

// Whether a window is one the book keeps: an app's own top-level window. A dialog, a utility, a
// splash, or a window over another (transient, modal) belongs where its owner is, which is where
// KWin puts it; an app made of nothing but such windows (a settings dialog of a widget, a password
// prompt, a portal's file chooser) started afresh each time it appeared and went back to wherever
// the last one had been, the desk sliding after it. A game places itself. w is { normal, dialog,
// utility, splash, transient, modal, fullScreen, cls }.
function spotKind(w) {
    if (!w || !w.normal) return false;
    if (w.dialog || w.utility || w.splash || w.transient || w.modal) return false;
    return !isGameWindow({ fullScreen: w.fullScreen, cls: w.cls });
}

// The record a starting app's new window goes back to: the index in recs, or -1 when every record
// is taken (by a window open now, the `taken` list of records). The same caption counts most, then
// the same size (within 8 px: a client rounds its size by its own scale), then the same activity;
// among equals the latest wins. A new window that shares none of them still takes the latest
// spot: an app that opens one window at a time comes back where its last window was.
function spotMatch(recs, cand, taken) {
    let best = -1, bestScore = -1, bestT = -Infinity, free = 0;
    for (let i = 0; i < (recs || []).length; ++i) {
        const r = recs[i];
        if (!r || (taken && taken.indexOf(r) >= 0)) continue;
        let s = 0;
        if (cand.c && r.c === cand.c) s += 4;
        if (Math.abs(r.w - cand.w) <= 8 && Math.abs(r.h - cand.h) <= 8) s += 2;
        if (cand.a && r.a === cand.a) s += 1;
        const t = Number(r.t) || 0;
        if (s > bestScore || (s === bestScore && t > bestT)) { best = i; bestScore = s; bestT = t; }
        ++free;
    }
    // Neither the caption nor the size says which: with one record there is nothing to confuse it
    // with, with several any pick is a guess, and a guess is a window at a random place.
    return bestScore < 2 && free > 1 ? -1 : best;
}

// The records of the windows open when the last session ended, as a list: those still marked open
// (o: a reset or a crash closed nothing) and those closed within graceMs of the book's last word
// (a logout closes every window in its last seconds). A window closed earlier in the day is not
// among them: its spot is history, not a place to put anything back.
function lastSessionSpots(book, graceMs) {
    const all = [];
    let newest = 0;
    for (const k in (book || {})) {
        (book[k] || []).forEach(function (r) {
            if (!r) return;
            all.push(r);
            newest = Math.max(newest, Number(r.t) || 0);
        });
    }
    return all.filter(function (r) { return !!r.o || (Number(r.t) || 0) >= newest - graceMs; });
}

// Where a new window opens: the middle of area (the monitor under the pointer less its panels),
// stepped down and right while its corner would sit on another window's, so a second window does
// not hide the first. One larger than the area starts at the area's corner, its title bar in
// reach. taken: the frames of the windows there. All { x, y, width, height }.
function frontSpot(size, area, taken, step) {
    const maxX = area.x + Math.max(0, area.width - size.width), maxY = area.y + Math.max(0, area.height - size.height);
    let x = Math.round(area.x + Math.max(0, (area.width - size.width) / 2));
    let y = Math.round(area.y + Math.max(0, (area.height - size.height) / 2));
    const on = function () {
        return (taken || []).some(function (r) { return Math.abs(r.x - x) < step / 2 && Math.abs(r.y - y) < step / 2; });
    };
    for (let i = 0; i < 8 && on() && x + step <= maxX && y + step <= maxY; ++i) { x += step; y += step; }
    return { x: x, y: y };
}

// The hold on a window the book put back at a login, for one frame change the canvas did not write.
// Another restorer runs after the canvas's: Remember Window Positions moves a window once more a
// second after it appears, and a browser's windows about 26 s after (its login boost: 24 tries of a
// second), each to the screen spot it kept as the app closed, which on the plane is elsewhere. The
// move is neither KWin's rule nor a hand, so it was adopted and the login's spot lost. hold:
// { until (ms), n (put-backs so far) } or null; was, now: the frames; t: ms; cap: the put-backs
// before it gives way (a rule that forces a place never stops). A resize in place is the app's own.
// Returns { hold: the hold to keep, null once it is over; put: whether to put the window back }.
function holdStep(hold, was, now, t, cap) {
    if (!hold || !was || !now || t > hold.until) return { hold: null, put: false };
    if (Math.abs(now.x - was.x) < 1 && Math.abs(now.y - was.y) < 1) return { hold: hold, put: false };
    if (hold.n >= cap) return { hold: null, put: false };
    return { hold: Object.assign({}, hold, { n: hold.n + 1 }), put: true };
}

// Whether a move of a held window ends the hold instead of being put back: KWin rescuing it from a
// monitor that went (in reach of the layout before, not of this one), or a resize that fills one of
// the areas (the window's maximize area) or a monitor across or down from its edge - a maximize or
// a fullscreen, whose geometry KWin applies before it flips the flag. monitorsBefore may be null.
function holdYields(was, now, monitorsNow, monitorsBefore, areas) {
    if (!was || !now) return false;
    if (!inReach(was, monitorsNow) && inReach(was, monitorsBefore || [])) return true;
    if (Math.abs(now.width - was.width) <= 1 && Math.abs(now.height - was.height) <= 1) return false;
    const all = (areas || []).concat(monitorsNow);
    for (let i = 0; i < all.length; ++i) {
        const a = all[i];
        if (Math.abs(now.x - a.x) <= 1 && Math.abs(now.width - a.width) <= 1) return true;
        if (Math.abs(now.y - a.y) <= 1 && Math.abs(now.height - a.height) <= 1) return true;
    }
    return false;
}

// Whether two records say the same thing: the same caption, size (within 8 px) and activity, at
// the same spot (within 32 px). A sign-in popup shown twice, or a window closed where an open one of
// the same kind stands.
function spotSame(p, q) {
    return !!p && !!q && p.c === q.c && p.a === q.a && Math.abs(p.w - q.w) <= 8 && Math.abs(p.h - q.h) <= 8
        && Math.abs(p.x - q.x) <= 32 && Math.abs(p.y - q.y) <= 32;
}

// The book cut to its bounds, as a new book holding the same record objects (the windows that own
// them keep writing into them). Per app, the owned records (windows open now) are all kept and the
// rest by recency up to perApp in all, less those that repeat a newer or an owned one (spotSame):
// a browser's popups, each a record of its own, had pushed its main window's record out of the
// eight. Past maxApps apps, the apps with no window open and the oldest last change go first.
function spotTrim(book, owned, perApp, maxApps) {
    const own = owned || [];
    const newest = function (list) { let t = 0; for (let i = 0; i < list.length; ++i) t = Math.max(t, Number(list[i].t) || 0); return t; };
    const keys = Object.keys(book || {});
    const kept = {};
    const live = {};
    for (let k = 0; k < keys.length; ++k) {
        const list = (book[keys[k]] || []).filter(function (r) { return r && Number.isFinite(r.x) && Number.isFinite(r.y); });
        const mine = list.filter(function (r) { return own.indexOf(r) >= 0; });
        const rest = [];
        list.filter(function (r) { return own.indexOf(r) < 0; })
            .sort(function (p, q) { return (Number(q.t) || 0) - (Number(p.t) || 0); })
            .forEach(function (r) {
                const seen = mine.concat(rest);
                for (let i = 0; i < seen.length; ++i) if (spotSame(seen[i], r)) return;
                rest.push(r);
            });
        const out = mine.concat(rest.slice(0, Math.max(0, perApp - mine.length)));
        if (!out.length) continue;
        kept[keys[k]] = out;
        live[keys[k]] = mine.length > 0;
    }
    const order = Object.keys(kept).sort(function (p, q) {
        if (live[p] !== live[q]) return live[p] ? -1 : 1;
        return newest(kept[q]) - newest(kept[p]);
    });
    const out = {};
    for (let i = 0; i < order.length; ++i) {
        if (i >= maxApps && !live[order[i]]) continue;
        out[order[i]] = kept[order[i]];
    }
    return out;
}

// ---- the window graph: what the walk keys follow and the threads draw ----
// The nodes are the windows of the plane as { id, x, y, width, height } in plane pixels;
// clusterOf maps id -> cluster index (recluster's). The four directions are "left", "right",
// "up" and "down".

// How far window c lies from window f towards dir: KWin's own directional choice
// (Workspace::switchWindow), the centres' distance along the axis plus the offset across it plus
// the offset squared over the distance, so a window straight ahead beats a nearer one off to the
// side. Infinity when c is not ahead: its centre is not past f's along the axis, or it is more than
// 60 degrees off the axis and its span across the axis does not meet f's (a window below and to
// the right is not "right" of a window it does not face).
function dirScore(f, c, dir) {
    const fx = f.x + f.width / 2, fy = f.y + f.height / 2;
    const cx = c.x + c.width / 2, cy = c.y + c.height / 2;
    let d, o, spans;
    if (dir === "left" || dir === "right") {
        d = dir === "left" ? fx - cx : cx - fx;
        o = Math.abs(cy - fy);
        spans = c.y < f.y + f.height && c.y + c.height > f.y;
    } else {
        d = dir === "up" ? fy - cy : cy - fy;
        o = Math.abs(cx - fx);
        spans = c.x < f.x + f.width && c.x + c.width > f.x;
    }
    if (!(d > 0.5)) return Infinity;
    if (!spans && o > d * 1.7321) return Infinity;
    return d + o + o * o / d;
}

// The window the walk reaches from f among cands (f itself skipped), or null.
function dirStep(f, cands, dir) {
    let best = null, bestScore = Infinity;
    for (let i = 0; i < cands.length; ++i) {
        const c = cands[i];
        if (c.id === f.id) continue;
        const s = dirScore(f, c, dir);
        if (s < bestScore) { bestScore = s; best = c; }
    }
    return best;
}

// One step of the walk from window fromId: the next window of its own cluster towards dir, and
// past the cluster's edge the nearest window towards dir in another cluster. Returns
// { id, cross } (cross: it left the cluster) or null when nothing lies that way.
function walkStep(fromId, nodes, clusterOf, dir) {
    let f = null;
    for (let i = 0; i < nodes.length; ++i) if (nodes[i].id === fromId) { f = nodes[i]; break; }
    if (!f) return null;
    const ci = clusterOf[fromId];
    const own = [], rest = [];
    for (let i = 0; i < nodes.length; ++i) {
        const n = nodes[i];
        if (n.id === fromId) continue;
        (ci !== undefined && clusterOf[n.id] === ci ? own : rest).push(n);
    }
    const inside = dirStep(f, own, dir);
    if (inside) return { id: inside.id, cross: false };
    const out = dirStep(f, rest, dir);
    return out ? { id: out.id, cross: true } : null;
}

// The graph's edges: every step the walk can take inside a cluster (each window to its in-cluster
// neighbour in each direction, a pair once), and, from the windows of cluster `lit`, the bridges:
// a step that leaves the cluster. Returns [{ a, b, bridge }].
function walkEdges(nodes, clusterOf, lit) {
    const dirs = ["left", "right", "up", "down"];
    const seen = {};
    const out = [];
    const byCluster = {};
    for (let i = 0; i < nodes.length; ++i) {
        const k = clusterOf[nodes[i].id];
        // A window not clustered yet (it opened a moment ago) is nobody's neighbour until it is.
        if (k === undefined) continue;
        if (!byCluster[k]) byCluster[k] = [];
        byCluster[k].push(nodes[i]);
    }
    for (let i = 0; i < nodes.length; ++i) {
        const f = nodes[i];
        const ci = clusterOf[f.id];
        const own = byCluster[ci] || [];
        for (let d = 0; d < dirs.length; ++d) {
            let to = dirStep(f, own, dirs[d]);
            let bridge = false;
            if (!to) {
                if (ci === undefined || ci !== lit) continue;
                const rest = nodes.filter(function (n) { return clusterOf[n.id] !== ci; });
                to = dirStep(f, rest, dirs[d]);
                bridge = true;
                if (!to) continue;
            }
            const key = f.id < to.id ? f.id + "|" + to.id : to.id + "|" + f.id;
            if (seen[key] !== undefined) {
                // A pair the walk links both ways is an edge, not a bridge, whichever side saw it first.
                if (!bridge) out[seen[key]].bridge = false;
                continue;
            }
            seen[key] = out.length;
            out.push({ a: f.id, b: to.id, bridge: bridge });
        }
    }
    return out;
}

// An edge as drawn: the line between the two windows' centres, cut to the stretch outside both,
// so a thread joins facing sides and never crosses its own windows. null when the windows meet.
function edgeSegment(a, b) {
    const x1 = a.x + a.width / 2, y1 = a.y + a.height / 2;
    const x2 = b.x + b.width / 2, y2 = b.y + b.height / 2;
    const ta = segRectT(x1, y1, x2, y2, a.x, a.y, a.width, a.height);
    const tb = segRectT(x1, y1, x2, y2, b.x, b.y, b.width, b.height);
    const t0 = ta ? ta[1] : 0, t1 = tb ? tb[0] : 1;
    if (t1 - t0 < 1e-3) return null;
    return { x1: x1 + (x2 - x1) * t0, y1: y1 + (y2 - y1) * t0, x2: x1 + (x2 - x1) * t1, y2: y1 + (y2 - y1) * t1 };
}

// The box around a set of rects: { x, y, width, height }, or a zero box for none.
function boundsOf(rects) {
    if (!rects || !rects.length) return { x: 0, y: 0, width: 0, height: 0 };
    let l = Infinity, t = Infinity, r = -Infinity, b = -Infinity;
    for (let i = 0; i < rects.length; ++i) {
        const m = rects[i];
        l = Math.min(l, m.x); t = Math.min(t, m.y);
        r = Math.max(r, m.x + m.width); b = Math.max(b, m.y + m.height);
    }
    return { x: l, y: t, width: r - l, height: b - t };
}

// The fly between two views far apart: van Wijk and Nuij's smooth zoom-pan path ("Smooth and
// efficient zooming and panning", 2003), the one d3's interpolateZoom and web maps use. A pan at 1:1
// across several screens moves the content faster than the eye can follow - every in-between frame
// is a streak, and the jump reads as a teleport - so the camera eases out until both ends are in
// view, travels, and eases back in. A view is its centre and its width on the plane, { cx, cy, w }.
// Returns { S, at(u) }: S is the path's length (rho = sqrt 2, the paper's recommended trade between
// zooming and panning), and at(u), u in [0, 1], the view u of the way along it. maxW, when given,
// is the widest view the camera may take: a path that would need a wider one goes out to it,
// across and back in instead (capped: true).
function zoomPath(a, b, maxW) {
    const rho = Math.SQRT2;
    const ux0 = a.cx, uy0 = a.cy, w0 = a.w, w1 = b.w;
    const dx = b.cx - ux0, dy = b.cy - uy0, d2 = dx * dx + dy * dy;
    const cosh = function (x) { return (Math.exp(x) + Math.exp(-x)) / 2; };
    const sinh = function (x) { return (Math.exp(x) - Math.exp(-x)) / 2; };
    const tanh = function (x) { const e = Math.exp(2 * x); return (e - 1) / (e + 1); };
    if (d2 < 1e-12) {
        // The same place: a pure zoom, evenly in the logarithm.
        const k = Math.log(w1 / w0);
        return { S: Math.abs(k) / rho, at: function (u) { return { cx: ux0 + u * dx, cy: uy0 + u * dy, w: w0 * Math.exp(u * k) }; } };
    }
    const d1 = Math.sqrt(d2);
    const b0 = (w1 * w1 - w0 * w0 + 4 * d2) / (2 * w0 * 2 * d1);
    const b1 = (w1 * w1 - w0 * w0 - 4 * d2) / (2 * w1 * 2 * d1);
    const r0 = Math.log(Math.sqrt(b0 * b0 + 1) - b0);
    const r1 = Math.log(Math.sqrt(b1 * b1 + 1) - b1);
    const S = (r1 - r0) / rho;
    const c0 = cosh(r0);
    // The widest view on the way: where cosh(rho s + r0) is least, or an end.
    const sPeak = -r0 / rho;
    const wPeak = sPeak > 0 && sPeak < S ? w0 * c0 : Math.max(w0, w1);
    if (maxW > 0 && wPeak > maxW) {
        // The camera cannot ease out that far (the overworld's zoom floor): out to the widest view it
        // may take, across at that width, and back in. Measured the same way (a zoom by e is
        // 1/rho long, a pan of one view's width is 1), so the duration keeps growing with the
        // distance instead of the camera, held at the floor, racing to keep to the path.
        const top = Math.max(maxW, w0, w1);
        const L1 = Math.log(top / w0) / rho, L2 = d1 / top, L3 = Math.log(top / w1) / rho;
        const S2 = L1 + L2 + L3;
        return {
            S: S2,
            capped: true,
            at: function (u) {
                if (u >= 1) return { cx: b.cx, cy: b.cy, w: w1 };
                const s = Math.max(0, u) * S2;
                if (s < L1) return { cx: ux0, cy: uy0, w: w0 * Math.exp(rho * s) };
                if (s < L1 + L2) { const k = (s - L1) / L2; return { cx: ux0 + k * dx, cy: uy0 + k * dy, w: top }; }
                return { cx: b.cx, cy: b.cy, w: top * Math.exp(-rho * (s - L1 - L2)) };
            }
        };
    }
    return {
        S: S,
        at: function (u) {
            if (u >= 1) return { cx: b.cx, cy: b.cy, w: w1 };
            const s = u * S;
            const k = w0 / (2 * d1) * (c0 * tanh(rho * s + r0) - sinh(r0));
            return { cx: ux0 + k * dx, cy: uy0 + k * dy, w: w0 * c0 / cosh(rho * s + r0) };
        }
    };
}

// A slide of (dx, dy) that is a screen or more long, measured in screens (a screen's width across,
// its height down, or the two together on a diagonal): the far fly's case. Little or nothing of
// the start is left on the screen (w x h), and at 1:1 the eye would see a teleport.
function isFarJump(dx, dy, w, h) {
    return Math.hypot(dx / Math.max(1, w), dy / Math.max(1, h)) >= 1;
}

// The motion tick's pace. The open canvas steps its camera, its glides and its floats from two
// sources: the frames KWin composites (a FrameAnimation, which the compositor's own animation
// driver advances once a frame, 240 times a second on a 240 Hz monitor) and a 16 ms timer. The
// frames give the motion the display's own rate; the timer starts it (a motion that has moved
// nothing yet has damaged nothing, and no frame comes until something has) and carries it if the
// frames stop. One clock, the caller's milliseconds, measures both, so a stretch of time is
// stepped once, whichever source steps it.
//
// st: the state the last call returned (null at first); now: milliseconds; fromFrame: a frame
// asks, not the timer. Returns { skip, dt, raw, st }: skip when the timer has nothing to do (the
// frames are stepping), dt the seconds to step, raw the milliseconds since the last step, st the
// state for the next call.
//
// A frame about one frame interval after a frame steps exactly the smoothed interval: the clock
// has whole milliseconds, and a 4.17 ms frame read as 4, 4, 4, 5 would step the motion unevenly.
// What the even step leaves out is kept as a debt and paid back up to a quarter of a millisecond a
// frame, so the stepped time never drifts from the clock. A frame later than that (one dropped)
// steps the time it really took.
function tickPace(st, now, fromFrame) {
    const s = st || { at: 0, frameAt: 0, frameMs: 0, debt: 0, fromFrame: false };
    const raw = s.at > 0 ? Math.max(0, now - s.at) : 0;
    if (!fromFrame) {
        // The frames are coming: they step, and the timer waits (a frame and a half, never less
        // than 20 ms, so a 60 Hz display's frames are never doubled by the timer's).
        if (s.frameAt > 0 && now - s.frameAt < Math.max(20, 1.5 * s.frameMs)) return { skip: true, dt: 0, raw: raw, st: s };
        return { skip: false, dt: Math.min(raw, 100) / 1000, raw: raw,
                 st: { at: now, frameAt: s.frameAt, frameMs: s.frameMs, debt: 0, fromFrame: false } };
    }
    let frameMs = s.frameMs, ms = raw, debt = 0;
    if (s.fromFrame && raw > 0) {
        // The display's interval, from frame to frame only; a long gap is a pause, not a frame.
        if (raw < 50) frameMs = frameMs > 0 ? frameMs * 0.9 + raw * 0.1 : raw;
        if (frameMs > 0 && Math.abs(raw - frameMs) <= 1.5) {
            ms = frameMs + Math.max(-0.25, Math.min(0.25, s.debt));
            debt = Math.max(-5, Math.min(5, s.debt + raw - ms));
        }
    }
    return { skip: false, dt: Math.min(ms, 100) / 1000, raw: raw,
             st: { at: now, frameAt: now, frameMs: frameMs, debt: debt, fromFrame: true } };
}

// The map widget's clusters: the canvas's own clustering (recluster, reading the canvas's hysteresis
// and thread ranks without changing them) over the windows the map draws, numbered the way the
// canvas's "#n" chips and digit keys number them. A cluster the canvas holds now (the same windows)
// keeps the canvas's number; a cluster it has not seen takes the lowest free number, in the order
// the clustering itself gives (the order the canvas's next recluster over the same windows gives,
// which is what its chips will read). nodes: [{ id, x, y, width, height }], in the canvas's entry
// order (the stacking order); live: the canvas's clusters ([{ ids }], index + 1 is the number)
// while it is open, null when its clusters are the last open's. Returns { clusters: [{ n, ids, x,
// y, w, h }] by number, of: id -> number }.
function mapClusters(nodes, prevOf, ranks, gapCfg, live) {
    const r = recluster(nodes, prevOf || {}, Object.assign({}, ranks || {}), gapCfg);
    const byId = {};
    for (let i = 0; i < nodes.length; ++i) byId[nodes[i].id] = nodes[i];
    const key = function (ids) { return ids.map(String).sort().join(","); };
    const liveN = {};
    const lv = live || [];
    for (let i = 0; i < lv.length; ++i) if (lv[i] && lv[i].ids && lv[i].ids.length) liveN[key(lv[i].ids)] = i + 1;
    const used = {}, out = [], fresh = [];
    for (let i = 0; i < r.clusters.length; ++i) {
        const c = r.clusters[i];
        const b = boundsOf(c.ids.map(function (id) { return byId[id]; }));
        const item = { n: 0, ids: c.ids.map(String), x: b.x, y: b.y, w: b.width, h: b.height };
        const n = liveN[key(c.ids)];
        if (n && !used[n]) { item.n = n; used[n] = true; } else fresh.push(item);
        out.push(item);
    }
    let next = 1;
    for (let i = 0; i < fresh.length; ++i) {
        while (used[next]) next++;
        fresh[i].n = next;
        used[next] = true;
    }
    out.sort(function (p, q) { return p.n - q.n; });
    const of = {};
    for (let i = 0; i < out.length; ++i) for (let k = 0; k < out[i].ids.length; ++k) of[out[i].ids[k]] = out[i].n;
    return { clusters: out, of: of };
}

// The cluster a carry takes window fromId into: the cluster of the nearest window towards dir that
// is not in its own cluster, or -1.
function carryCluster(fromId, nodes, clusterOf, dir) {
    let f = null;
    for (let i = 0; i < nodes.length; ++i) if (nodes[i].id === fromId) { f = nodes[i]; break; }
    if (!f) return -1;
    const ci = clusterOf[fromId];
    const rest = nodes.filter(function (n) { return n.id !== fromId && (ci === undefined || clusterOf[n.id] !== ci); });
    const to = dirStep(f, rest, dir);
    return to && clusterOf[to.id] !== undefined ? clusterOf[to.id] : -1;
}

// Where a carried window lands in the cluster it is carried into: beside one of the cluster's
// windows (members), clear of every window, near enough to join the cluster and far enough from
// every other window (others; the carried window's old spot is not among them) not to join theirs,
// as near as can be to the cluster's side it arrives from, at the height (or across the width) it
// left. w: the window's rect before the carry. Returns { x, y } or null when there is no room.
function carrySpot(w, members, others, dir, gapCfg) {
    if (!members.length) return null;
    let l = Infinity, t = Infinity, r = -Infinity, b = -Infinity;
    for (let i = 0; i < members.length; ++i) {
        const m = members[i];
        l = Math.min(l, m.x); t = Math.min(t, m.y);
        r = Math.max(r, m.x + m.width); b = Math.max(b, m.y + m.height);
    }
    const W = w.width, H = w.height;
    const wcx = w.x + W / 2, wcy = w.y + H / 2;
    // The point the window arrives at: the middle of the cluster's near side, held to the row (or
    // column) the window left.
    const ax = dir === "right" ? l : dir === "left" ? r : Math.max(l, Math.min(r, wcx));
    const ay = dir === "down" ? t : dir === "up" ? b : Math.max(t, Math.min(b, wcy));
    const cands = [];
    for (let i = 0; i < members.length; ++i) {
        const m = members[i];
        const pad = Math.min(24, clusterGapFor(w, m, gapCfg) * 0.5);
        const ys = [m.y, m.y + m.height - H, m.y + (m.height - H) / 2, wcy - H / 2];
        const xs = [m.x, m.x + m.width - W, m.x + (m.width - W) / 2, wcx - W / 2];
        for (let k = 0; k < ys.length; ++k) {
            cands.push({ x: m.x - pad - W, y: ys[k] });
            cands.push({ x: m.x + m.width + pad, y: ys[k] });
        }
        for (let k = 0; k < xs.length; ++k) {
            cands.push({ x: xs[k], y: m.y - pad - H });
            cands.push({ x: xs[k], y: m.y + m.height + pad });
        }
    }
    let best = null, bestD = Infinity;
    for (let i = 0; i < cands.length; ++i) {
        const c = { x: Math.round(cands[i].x), y: Math.round(cands[i].y), width: W, height: H };
        let ok = false;
        for (let k = 0; k < members.length && !ok; ++k) {
            if (clusterDist(c, members[k]) <= clusterGapFor(c, members[k], gapCfg)) ok = true;
        }
        if (!ok) continue;
        for (let k = 0; k < members.length && ok; ++k) {
            if (clusterDist(c, members[k]) < 8) ok = false;
        }
        for (let k = 0; k < others.length && ok; ++k) {
            if (clusterDist(c, others[k]) <= clusterGapFor(c, others[k], gapCfg) * 1.5 + 1) ok = false;
        }
        if (!ok) continue;
        const d = Math.hypot(c.x + W / 2 - ax, c.y + H / 2 - ay);
        if (d < bestD) { bestD = d; best = { x: c.x, y: c.y }; }
    }
    return best;
}

// The search's matches. items: [{ id, text }], text what a window answers to (its
// title, its class, its desktop file); query: what was typed. Every word of the query
// must appear in the text, case-insensitively, in any order. Returns the ids, best
// first: a word that starts a word of the text beats one found inside a word, and an
// earlier first hit beats a later one; ties keep the items' order.
function searchFilter(items, query) {
    const words = String(query || "").toLowerCase().split(/\s+/).filter(function (w) { return w.length > 0; });
    if (words.length === 0) return [];
    const out = [];
    for (let i = 0; i < items.length; ++i) {
        const t = String(items[i].text || "").toLowerCase();
        let score = 0, first = Infinity, ok = true;
        for (let k = 0; k < words.length; ++k) {
            const at = t.indexOf(words[k]);
            if (at < 0) { ok = false; break; }
            const starts = at === 0 || /[^a-z0-9]/.test(t.charAt(at - 1));
            score += starts ? 2 : 1;
            first = Math.min(first, at);
        }
        if (ok) out.push({ id: items[i].id, score: score, first: first, order: i });
    }
    out.sort(function (a, b) { return b.score - a.score || a.first - b.first || a.order - b.order; });
    return out.map(function (h) { return h.id; });
}

// Whether two recluster results describe the same clustering: the same
// clusters (members, order, centroids, size, cohesion), the same window to
// cluster map and the same thread ranks. The effect publishes a result only
// when it differs, because everything bound to the clusters (the web, the
// badges, the chips) re-evaluates on every publish, and the clustering runs
// on every layout and configuration change, mostly to the same answer.
function sameClustering(a, b) {
    if (!a || !b) return false;
    return JSON.stringify(a.clusters) === JSON.stringify(b.clusters)
        && JSON.stringify(a.clusterOf) === JSON.stringify(b.clusterOf)
        && JSON.stringify(a.ranks) === JSON.stringify(b.ranks);
}

// One step of the float's physics. f is { x, y, vx, vy, wasInX, wasInY }
// (screen px), (tx, ty) the window's screen spot, (cx, cy) the clamped
// spot, (bl, br, bt, bb) the screen bounds the picture is kept inside,
// cameraVX/VY the camera's own screen velocity, dragging whether the hand
// owns the window, dt the step in seconds. Mutates and returns f.
function floatStep(f, tx, ty, cx, cy, bl, br, bt, bb, cameraVX, cameraVY, dragging, dt) {
    // A camera that jumps (a teleport, a dragged-out minimap, a bookmark with
    // the spring off) reads as a velocity of tens of thousands of px/s, and a
    // bounce of that flings the picture clear across the screen and beyond.
    // The carried speed is capped at what a hard flick reaches.
    const vmax = 2400;
    cameraVX = Math.max(-vmax, Math.min(vmax, cameraVX));
    cameraVY = Math.max(-vmax, Math.min(vmax, cameraVY));
    if (dragging) {
        f.x = tx; f.y = ty; f.vx = 0; f.vy = 0;
        f.wasInX = cx === tx; f.wasInY = cy === ty;
        return f;
    }
    if (cx === tx && cy === ty) {
        f.vx = cameraVX; f.vy = cameraVY;
        f.x = tx; f.y = ty;
        f.wasInX = true; f.wasInY = true;
        return f;
    }
    if (f.wasInX && tx !== cx) {
        if (tx < cx) { f.x = bl; f.vx = Math.abs(f.vx) * 0.45; }
        else { f.x = br; f.vx = -Math.abs(f.vx) * 0.45; }
        f.wasInX = false;
    }
    if (f.wasInY && ty !== cy) {
        if (ty < cy) { f.y = bt; f.vy = Math.abs(f.vy) * 0.45; }
        else { f.y = bb; f.vy = -Math.abs(f.vy) * 0.45; }
        f.wasInY = false;
    }
    const w0 = 7, c0 = 14;
    const px = f.x, py = f.y;
    f.vx += (-w0 * w0 * (f.x - cx) - c0 * f.vx) * dt;
    f.vy += (-w0 * w0 * (f.y - cy) - c0 * f.vy) * dt;
    f.x += f.vx * dt;
    f.y += f.vy * dt;
    // The bounce may overshoot the edge a little, never leave the screen's
    // neighbourhood: the picture is always findable. The bound only stops
    // the picture going further out than it was: a picture let go beyond it
    // (a window dragged past the edge by a big grab, or one that grew so its
    // bounds closed in) is already out, and clamping it would throw it back
    // in one frame instead of letting the spring bring it.
    const pad = 120;
    f.x = Math.max(Math.min(bl - pad, px), Math.min(Math.max(br + pad, px), f.x));
    f.y = Math.max(Math.min(bt - pad, py), Math.min(Math.max(bb + pad, py), f.y));
    return f;
}

// The float's tick over a span of time. The spring is only stable in steps
// of a frame or less, so a late tick is split into steps of at most maxStep
// seconds and not stretched into one: a half-second step diverges.
const floatMaxStep = 0.0167;
function floatAdvance(f, tx, ty, cx, cy, bl, br, bt, bb, cameraVX, cameraVY, dragging, dt) {
    const n = Math.max(1, Math.ceil(dt / floatMaxStep));
    for (let k = 0; k < n; ++k) floatStep(f, tx, ty, cx, cy, bl, br, bt, bb, cameraVX, cameraVY, dragging, dt / n);
    return f;
}

// The screen offsets a window's top-left can take, for a window w x h on a
// screen g with a margin: the range that keeps it wholly inside, and the
// centred offset. fits is false when the window is too large either way.
function fitRange(w, h, g, margin) {
    const x0 = margin, x1 = g.width - w - margin;
    const y0 = margin, y1 = g.height - h - margin;
    return { x0: x0, x1: x1, y0: y0, y1: y1,
             cx: Math.round((g.width - w) / 2), cy: Math.round((g.height - h) / 2),
             fits: x1 >= x0 && y1 >= y0 };
}

// The least camera pan (canvas px) that keeps `rect` wholly inside the
// screen `g` at the view (viewX, viewY) and zoom, with a margin. A rect
// larger than the screen is left- and top-aligned, margin-free - the
// window fills the screen, so a margin would push it visibly off-centre.
function smartPan(rect, g, viewX, viewY, zoom, pad) {
    const padC = (pad === undefined ? 24 : pad) / zoom;
    const sl = viewX + g.x / zoom, st = viewY + g.y / zoom;
    const sw = g.width / zoom, sh = g.height / zoom;
    let dx = 0, dy = 0;
    if (rect.width <= sw - 2 * padC) {
        if (rect.x < sl + padC) dx = rect.x - (sl + padC);
        else if (rect.x + rect.width > sl + sw - padC) dx = rect.x + rect.width - (sl + sw - padC);
    } else if (rect.x !== sl) dx = rect.x - sl;
    if (rect.height <= sh - 2 * padC) {
        if (rect.y < st + padC) dy = rect.y - (st + padC);
        else if (rect.y + rect.height > st + sh - padC) dy = rect.y + rect.height - (st + sh - padC);
    } else if (rect.y !== st) dy = rect.y - st;
    return { dx: dx, dy: dy };
}

// The neighbourhood-aware smart pan: the focused rect wholly inside the
// padded screen (smartPan's own rule), then, among the pans that keep it
// there, the one that brings the most neighbours at least partially on
// screen, then the least displacement among the ties. The candidates are
// the midpoints between the neighbours' edge breakpoints: a neighbour's
// visibility only changes at its edges, so a midpoint sits safely inside
// its interval and the sweep cannot miss a jump.
function smartPanNeighbourhood(rect, others, g, viewX, viewY, zoom, pad) {
    const padC = (pad === undefined ? 24 : pad) / zoom;
    const sl = viewX + g.x / zoom, st = viewY + g.y / zoom;
    const sw = g.width / zoom, sh = g.height / zoom;
    let xMin = -Infinity, xMax = Infinity;
    let yMin = -Infinity, yMax = Infinity;
    if (rect.width <= sw - 2 * padC) {
        xMax = rect.x - (sl + padC);
        xMin = rect.x + rect.width - (sl + sw - padC);
    } else { xMin = rect.x - sl; xMax = xMin; }
    if (rect.height <= sh - 2 * padC) {
        yMax = rect.y - (st + padC);
        yMin = rect.y + rect.height - (st + sh - padC);
    } else { yMin = rect.y - st; yMax = yMin; }
    // The base: the least displacement (smartPan's own pick).
    let dx = Math.max(xMin, Math.min(0, xMax));
    let dy = Math.max(yMin, Math.min(0, yMax));
    if (dx === 0 && dy === 0) return { dx: dx, dy: dy }; // already in view: the neighbourhood stays put, a rest under the pointer is sacred
    if (!others || others.length === 0) return { dx: dx, dy: dy };
    // The neighbourhood is local: only the windows within a screen's own
    // scale of the focused one may pull the camera. A window across the
    // plane never competes - the pan stays around the window it lands on.
    const radius = Math.max(sw, sh);
    const cx = rect.x + rect.width / 2, cy = rect.y + rect.height / 2;
    const near = [];
    for (let i = 0; i < others.length; ++i) {
        const w = others[i];
        const dxc = w.x + w.width / 2 - cx, dyc = w.y + w.height / 2 - cy;
        if (Math.hypot(dxc, dyc) <= radius) near.push(w);
    }
    others = near;
    if (others.length === 0) return { dx: dx, dy: dy };
    // A neighbour counts once any part of it is on screen: partial
    // visibility is the whole point of the pull, and an edge exactly
    // grazing the screen counts for nothing.
    function xIn(w, d) { return d > w.x - sl - sw && d < w.x + w.width - sl; }
    function yIn(w, d) { return d > w.y - st - sh && d < w.y + w.height - st; }
    function count(dxx, dyy) {
        let n = 0;
        for (let i = 0; i < others.length; ++i) {
            if (xIn(others[i], dxx) && yIn(others[i], dyy)) n++;
        }
        return n;
    }
    function sweep(cur, fixed, lo, hi, xAxis) {
        const pts = [lo, hi];
        for (let i = 0; i < others.length; ++i) {
            const w = others[i];
            const a = xAxis ? w.x - sl - sw : w.y - st - sh;
            const b = xAxis ? w.x + w.width - sl : w.y + w.height - st;
            if (a > lo && a < hi) pts.push(a);
            if (b > lo && b < hi) pts.push(b);
        }
        pts.sort(function (p, q) { return p - q; });
        // The smart placement: a pan that keeps strictly more of the
        // neighbourhood on screen wins, and among those the LEAST
        // displacement - the camera moves as little as it can, so the
        // most of the other windows stay in view. Nothing strictly
        // better: the base stands (the least move, the rest under the
        // pointer sacred).
        const baseN = xAxis ? count(cur, fixed) : count(fixed, cur);
        let best = cur;
        let bestN = baseN;
        let bestD = Math.abs(cur);
        for (let i = 0; i + 1 < pts.length; ++i) {
            const mid = (pts[i] + pts[i + 1]) / 2;
            const n = xAxis ? count(mid, fixed) : count(fixed, mid);
            const d = Math.abs(mid);
            if (n > bestN || (n === bestN && d < bestD)) { bestN = n; bestD = d; best = mid; }
        }
        return bestN > baseN ? best : cur;
    }
    for (let pass = 0; pass < 2; ++pass) {
        dx = sweep(dx, dy, xMin, xMax, true);
        dy = sweep(dy, dx, yMin, yMax, false);
    }
    return { dx: dx, dy: dy };
}

// The canvas point under a global screen position: the inverse of the
// plane transform. The screen's own origin lives inside the global
// position, so one formula serves every output - a pointer on a second
// monitor maps the same way, no per-screen term.
function canvasOf(gx, gy, viewX, viewY, zoom) {
    return { x: viewX + gx / zoom, y: viewY + gy / zoom };
}

// The view that zooms to z with the canvas point `c` under the anchor
// (a global screen position) staying put: setZoom's pure half. The view
// is the canvas coordinate of the layout origin at that zoom.
function zoomView(c, anchorX, anchorY, z) {
    return { x: c.x - anchorX / z, y: c.y - anchorY / z };
}

// The zoom that fits the box (l, t, r, b) into the screen g with a pad
// margin, and the view that centres the box: zoomExtents' pure half.
function fitBox(l, t, r, b, g, pad, zoomMin) {
    const z = Math.max(zoomMin, Math.min(1.0, Math.min((g.width - 2 * pad) / (r - l), (g.height - 2 * pad) / (b - t))));
    const cx = (l + r) / 2 - (g.x + g.width / 2) / z;
    const cy = (t + b) / 2 - (g.y + g.height / 2) / z;
    return { zoom: z, viewX: cx, viewY: cy };
}

// The seam: the outer few pixels of the desk. A tool that shares the mouse
// with another machine (deskflow, synergy) parks the pointer on the screen
// border it hands the mouse over across, and there it sits - a pointer the
// desk itself put there, not the hand. A hover that reads the parked pointer
// would glow and pan to whatever window the seam touches. seamPoint says
// whether a point lies in that band: within `margin` of a screen's edge, but
// only an edge with no other screen across it - the border between two local
// screens is a place a living hand rests, the desk's outer border is where a
// shared mouse parks.
function seamPoint(screens, x, y, margin) {
    for (let i = 0; i < screens.length; ++i) {
        const s = screens[i];
        if (x < s.x || x >= s.x + s.width || y < s.y || y >= s.y + s.height) continue;
        if (x - s.x < margin && !seamNeighbour(screens, s, "x", s.x)) return true;
        if (s.x + s.width - x < margin && !seamNeighbour(screens, s, "x", s.x + s.width)) return true;
        if (y - s.y < margin && !seamNeighbour(screens, s, "y", s.y)) return true;
        if (s.y + s.height - y < margin && !seamNeighbour(screens, s, "y", s.y + s.height)) return true;
        return false;
    }
    return false;
}

// Does another screen's edge run flush along this screen's edge at `at`?
// Flush along the whole span the two share: an edge is inner only where a
// neighbour actually abuts it, so an L-shaped layout keeps its outer corners.
function seamNeighbour(screens, s, axis, at) {
    for (let i = 0; i < screens.length; ++i) {
        const r = screens[i];
        if (r === s) continue;
        if (axis === "x") {
            if ((at === r.x || at === r.x + r.width) && r.y < s.y + s.height && s.y < r.y + r.height) return true;
        } else if ((at === r.y || at === r.y + r.height) && r.x < s.x + s.width && s.x < r.x + r.width) {
            return true;
        }
    }
    return false;
}

// The stretch of a segment that lies inside a rectangle, as the fraction
// pair [t0, t1] of the segment, or null when they never meet. Liang-Barsky:
// four half-planes, each clips a parameter range, and the intersection of
// the ranges is the visible stretch.
function segRectT(x1, y1, x2, y2, rx, ry, rw, rh) {
    const dx = x2 - x1, dy = y2 - y1;
    let t0 = 0, t1 = 1;
    const halfPlanes = [
        [-dx, x1 - rx],          // left of the rect
        [dx, rx + rw - x1],      // right
        [-dy, y1 - ry],          // top
        [dy, ry + rh - y1]       // bottom
    ];
    for (let i = 0; i < 4; ++i) {
        const p = halfPlanes[i][0], q = halfPlanes[i][1];
        if (p === 0) {
            if (q < 0) return null;   // parallel and outside
        } else {
            const t = q / p;
            if (p < 0) {
                if (t > t1) return null;
                if (t > t0) t0 = t;
            } else {
                if (t < t0) return null;
                if (t < t1) t1 = t;
            }
        }
    }
    if (t0 >= t1) return null;
    return [t0, t1];
}

// A cluster thread is a line THROUGH the stack, not a flat sticker: at any
// point along it its z is the linear mix of its two windows' z, so a window
// occludes exactly the stretch where the window's z is above the thread's
// there. The thread is cut at every window crossing and each stretch is
// returned with its own z, so the view's sibling ordering does the weaving
// - over the lower, under the higher, and ducking under any window that
// covers a middle stretch. rects are { x, y, w, h } in the endpoints'
// coordinates; zA and zB are the endpoints' z.
function threadSpans(x1, y1, x2, y2, zA, zB, rects) {
    const ts = [0, 1];
    for (let i = 0; i < rects.length; ++i) {
        const r = rects[i];
        const t = segRectT(x1, y1, x2, y2, r.x, r.y, r.w, r.h);
        if (t) ts.push(t[0], t[1]);
    }
    ts.sort(function (a, b) { return a - b; });
    const out = [];
    for (let i = 0; i < ts.length - 1; ++i) {
        const t0 = ts[i], t1 = ts[i + 1];
        if (t1 - t0 < 1e-6) continue;
        const tm = (t0 + t1) / 2;
        // The hair below the mix: an exact tie with a window's z would
        // leave the order to the delegates' creation order, so the thread
        // always sits a hair under the window whose depth it shares.
        out.push({
            x1: x1 + (x2 - x1) * t0, y1: y1 + (y2 - y1) * t0,
            x2: x1 + (x2 - x1) * t1, y2: y1 + (y2 - y1) * t1,
            z: zA + (zB - zA) * tm - 0.001
        });
    }
    return out;
}

// The fidelity ladder: how much eye candy the canvas may run at a given
// system load. 0 is everything; 3 is the bare minimum (plain rectangles,
// no web, no shadows). A non-finite or missing reading counts as idle, so a
// broken probe can never strip a quiet desktop of its looks.
function qualityFor(busy, reduced, minimal, bare) {
    const b = Number.isFinite(Number(busy)) ? Number(busy) : 0;
    if (b >= bare) return 3;
    if (b >= minimal) return 2;
    if (b >= reduced) return 1;
    return 0;
}

// One reading's step on the fidelity ladder. state is { ql, hot, quiet }: the rung and the
// count of busy or calm readings in a row. target is the rung the worst channel asks for;
// wall is the rung the GPU's memory alone asks for (never above target).
// CPU, GPU and RAM load are rates: a launch spike must not flash the canvas down, nor one
// calm breath flash it up, so a step either way waits for two readings in a row.
// The card's memory is a level, and the canvas's own textures are what tip a full card
// over while a game holds the rest (2026-11-16: 14 of an evening's 42 bursts of NVIDIA
// driver faults began within ten seconds of an open, four times chance). So the memory's
// rung applies at once on the way down. On the way up it waits for two calm readings like the rest, so the canvas's own
// textures cannot make it flutter at a threshold.
// first marks an open's first reading: the open started at the last reading's wall, a
// guess, and the reading replaces it in either direction, so a card freed since can never
// leave the canvas bare.
function ladderStep(state, target, wall, first) {
    let ql = Number(state && state.ql) || 0;
    let hot = Number(state && state.hot) || 0;
    let quiet = Number(state && state.quiet) || 0;
    if (first || wall > ql) {
        ql = wall;
        hot = 0;
        quiet = 0;
    }
    if (target > ql) {
        quiet = 0;
        if (++hot >= 2) { ql = target; hot = 0; }
    } else if (target < ql) {
        hot = 0;
        if (++quiet >= 2) { ql = target; quiet = 0; }
    } else {
        hot = 0;
        quiet = 0;
    }
    return { ql: ql, hot: hot, quiet: quiet };
}

// The tidy pack: windows (sorted top to bottom, then left to right) laid
// into left-to-right rows from the origin, wrapping when the next item
// would run past the row's width. The gap applies between items and
// between rows. Returns an array of { x, y } aligned with the sorted
// order; the caller owns the mapping back to its entries.
function tidyRows(list, opts) {
    const gap = Number.isFinite(Number(opts.gap)) ? Number(opts.gap) : 0;
    const ox = Number.isFinite(Number(opts.origin.x)) ? Number(opts.origin.x) : 0;
    const oy = Number.isFinite(Number(opts.origin.y)) ? Number(opts.origin.y) : 0;
    const maxW = Number.isFinite(Number(opts.maxWidth)) ? Number(opts.maxWidth) : Infinity;
    const items = list.slice().sort(function (a, b) {
        return (a.y - b.y) || (a.x - b.x);
    });
    const out = [];
    // A row's bottom starts at its own top: the origin can be anywhere on the plane, above y 0 too.
    let x = ox, y = oy, rowBottom = oy, first = true;
    for (let i = 0; i < items.length; ++i) {
        const it = items[i];
        if (!first && x + it.width > ox + maxW) {
            x = ox;
            y = rowBottom + gap;
            rowBottom = y;
        }
        out.push({ x: x, y: y });
        x += it.width + gap;
        rowBottom = Math.max(rowBottom, y + it.height);
        first = false;
    }
    return out;
}

