# Architecture

## The model

Three coordinate spaces:

| Space | Meaning |
|---|---|
| canvas | the plane windows live on; unbounded |
| global | KWin's coordinate space across all outputs |
| screen | one output's local pixels; `global - output.geometry.topLeft` |

One camera and one target per activity. `view` is the canvas point the
camera puts at global (0,0), and `zoom` is its scale. `target(a)` is the
canvas point at global (0,0) when activity `a` is shown; its monitor frames
are drawn at `target(a) + output.geometry` for every output, so each activity
is a rigid group of frames in KDE's layout, placed anywhere on the plane.
While the canvas is closed, `view == target(current activity)`.

```
global = (canvas - view) * zoom
canvas = view + global / zoom
frame geometry = canvas - target(activity of the window)
```

A window's canvas position is its KWin geometry plus its own activity's
target. Activities never placed are laid out in a row beside the current one
on first open, which moves nothing. Virtual desktops stay ordinary KWin
desktops: the canvas shows the current desktop's windows across every
activity, and a desktop switch changes the set of windows, not the view.

A frame can be switched off from its tag. `HiddenFrames` lists
`activityId|outputName` keys; a hidden frame is not drawn, is not a snap
candidate, is left out of fit, and never claims a window when you step in. The
effect writes the key through its own `configuration` map and
`writeConfig()`, so the choice survives a restart.

At 1:1, `zoom` is 1 and a window at canvas `c` has KWin frame geometry
`c - view`. That is the whole trick. KWin's geometry *is* the canvas table,
offset by one vector. Windows beyond the screen are simply at off-screen
positions, which KWin allows and stops sending frame callbacks for.

The effect holds only `view` between activations. Everything else is
re-derived from live geometry each time the canvas opens.

## Lifecycle

Two places. A **location** is an activity's frame group at 1:1 with the
canvas closed. The **overworld** is the open canvas. One chord, Toggle
Canvas (`ToggleShortcut`, default `Meta+Ctrl+Alt+Space`), steps out of a
location into the overworld and back in.

**Closed (in a location).** The effect is not running. No transform, no
grab, no per-frame work, so games and fullscreen apps get KWin's native
path: direct scanout, no extra composition. Three things happen in this
state:

- `windowActivated` on a window that is not wholly on screen slides the
  desktop to it - the whole plane glides, the window ends centred in its
  placement area - and adjusts the view to match. The task manager becomes a
  way to travel, and every focus change does: the task manager, Alt-Tab, an
  application grabbing its own focus all fly to their window. A window
  hanging half off the screen counts as not visible: an intersection is not
  enough, a focused window must be wholly on screen. Focus that followed the
  mouse flies too: with focus following the mouse, resting the pointer on a
  window hanging over an edge brings the rest of it in, and that is the auto
  pan the maintainer uses most (a release that skipped hovers, 2026-11-03,
  was taken back two days later as broken). The last two activated windows
  are kept as `focusHistory`, the swap's pair.
- A pan chord or a touchpad swipe starts a slide (below).
- The Toggle chord steps out: the canvas opens.

**Slide.** A pan at 1:1. `slide(dx, dy)` opens the canvas *quiet*: `open(true)`
snapshots as usual but skips the opening view, and while `quiet` is set the
per-screen delegate is disabled for input and draws the ground, the frames
as bare wallpaper (no tint or outline at 1:1), and this activity's
thumbnails, with no tags, borders or toolbar. At zoom 1 that is
pixel-identical to the real screen when the Canvas Ground wallpaper is in
use. A `ParallelAnimation` moves `viewX`/`viewY` to `slideTo` over
`PanDuration` with an ease-out; a second slide while one runs adds to the
destination and restarts. A slide a screen or more long, measured in screens
(`Logic.isFarJump`: its width across, its height down, or both together on a
diagonal), flies instead: at 1:1
the content would cross several screens in a third of a second, every frame in
between a streak, and the jump read as a teleport (the owner's word, about the
map widget's clicks; the live log had slides of 12 000 to 16 000 px in 290 ms).
`flyGo` runs van Wijk and Nuij's zoom-pan path (`Logic.zoomPath`, the one web
maps and d3's `interpolateZoom` use) from the camera's view to the destination's:
the quiet scene eases out until both ends are in view (a cluster 15 000 px away
on a 4096 px screen, to about zoom 0.26), travels and lands at 1:1, in
`PanDuration` times 0.9 + 0.6 S (S the path's length; about 570 ms there,
never more than six slides, and never less than the slide it stands in for),
with an ease-out so it leaves at once. The path is planned with the screen made
square (its heights counted in its widths), so a jump of a screen's height down
eases out as far as one of its width across. A path that would need a wider view
than the overworld's zoom floor (`ZoomMin`) allows goes out to the floor, across
and back in, and its length keeps growing with the distance: held at the floor
on the free path, the camera raced to keep to it (a full screen a frame at
200 000 px). A new
destination mid-flight re-plans from the zoomed-out camera; a cancel, a drop or
a takeover puts the camera at 1:1 on the destination first (`stopFlight`), so
`endSlide` measures as it always has. Separate cameras keep the plain slide, and so do a
swipe (the fingers write the view) and the grasp's hold (its scene reads the zoom as its
own); a fly that a landing overtakes ends with it (`endSlide`), and an activation mid-flight
is aimed from where the fly is going, at 1:1 (`flyToWindow`), not from the zoomed-out camera.
A float keeps its screen spot and its 1:1 size through a fly, and the captions the overworld
shows below zoom 0.6 stay off in a slide. On arrival the entry targets are restored and
`shiftAll` moves this activity's windows by the distance travelled, while
the thumbnails still cover them, and the effect hides. A slide is
navigation: only the current activity's windows are drawn while quiet, and
no window changes activity, so what slides is what 1:1 shows before and
after. A slide that ends where it began cancels instead. Any action that
wants the real canvas while a slide runs (`toggle`, Home) finishes the slide
first. A pan chord while the canvas is open moves the camera by the same
step and nothing more. A slide never leaves the location; the Toggle chord
is the only way out.

**Pass-through** is the optional binary plugin under `plugin/`, a
`KWin::Plugin` that is also an `InputEventFilter`, and it is live whenever
the canvas is open (`Passthrough`, default on). The filter is installed at
the `Effects` weight, which KWin inserts after its global-shortcut filter
and ahead of its own effects filter, so the Toggle chord still fires and
the effect's QML scene sees only what the plugin lets through. The effect
probes it over D-Bus on open (`org.kde.KWin`, `/KWinCanvas`,
`org.kde.kwin.canvas.Passthrough`); when it answers, the effect publishes
the camera to it on every change (view, zoom, current activity, the targets
as JSON) and switches it on. The filter maps each pointer event to the
plane, finds the topmost window the canvas draws there, and if the window's
input surface takes the point, delivers the event to the Wayland seat with
the window's own input transformation, so the client sees the same surface
coordinates it would at 1:1. A press inside a window raises it and starts
an implicit grab until the buttons are up; a press on the ground leaves the
gesture to the effect, and so does a press of a button in `planeNavButtons`
(`setNavButtons`), wherever it lands — the window under it never sees it, and
the canvas's QML owns the whole gesture, which is what lets a held button be a
portal into the canvas. Over the ground the pointer leaves the surface and
events fall through, so the effect pans and zooms as before. Every key goes
to the focused window, Esc included; the canvas's own keys work only when
the plugin is absent. The thumbnail grips only ever see title bars and
edges, since the plugin has taken the client areas, and a drag there moves
the window on the plane; selection, the marquee and the arrange menu start
from the title bar. Stepping in writes every entry once from its plane
position.

The plugin also watches the canvas-modifier buttons (`setHoldButtons`):
a press of one is consumed before any window sees it and becomes a hold
candidate - outlast the threshold and it flips the effect's `canvasHold`
property, the route that opens the quiet grasp and commits on the release,
wherever the pointer is (over the desktop or over a window); release
sooner and the click is replayed to the window under the pointer, so a
window's own back button still works. A mask change under a held button
ends the hold.

**Plane input** is the route that replaces pass-through: an LD_PRELOAD shim
for stock kwin_wayland 6.7.5 (`dev/spike/preload`, a spike) moves KWin's
pointer chain into plane coordinates, the contract a KWin patch for #3 would
provide:

```
plane = (screen - o) / s      s = zoom      o = (target(current) - view) * zoom
```

A plane point is a frame position on the current activity, so every KWin
filter and every client sees the pointer where the window really is, and
clicks, focus, keys and client-side moves work unmodified. A
`QuickSceneEffect` cannot share input by itself: `startInternal()` grabs the
keyboard and starts mouse interception for as long as it runs
(`effect/quickeffect.cpp`), `EffectsHandler::pointerMotion`, `pointerButton`
and `pointerAxis` consume every event while any effect intercepts
(`effect/effecthandler.cpp`), `InputRedirection::findToplevel` finds no
window and `CursorImage` shows the effect's cursor while
`isMouseInterception()` is true (`input.cpp`, `pointer_input.cpp`), and
nothing of this is reachable from QML. So the shim decides in-process, and
the effect tells it what the canvas owns:

- The shim finds the effect with `EffectsHandler::findEffect("kwin-canvas")`
  (the QML root object is the `Effect`), sets its `planeInput`, and reads
  `planeLive`, `planeScale`, `planeOffsetX` and `planeOffsetY` on every
  use. `planeLive` is `planeInput && canvasOpen`; the offsets are bindings
  on `zoom`, `view`, the current activity and `revision`, so every camera
  and target change is published by the binding itself and closing clears
  it. The transform is identity unless the effect object exists, is active
  (running, with views, screen not locked) and is live, so an unloaded,
  closed or failed effect leaves KWin stock at the next event, and within
  a second without one. The pass-through plugin stands down while
  `planeInput` is set.
- For each pointer event the shim asks `planeTakes(x, y, w)` with the
  screen point and the window KWin finds at the plane point. A press of a
  button in the effect's `planeNavButtons` (the PanHold buttons and the
  middle button) skips the question: it is the canvas's wherever it lands,
  client areas included, which is what makes a held button a portal into the
  canvas rather than something the window under it sees.
  The effect
  walks its scene with `childAt` from the view under the point: the pointer
  goes to the window only over a thumbnail's client area (an item with no
  handlers, `kwin-canvas-client`) with nothing of the canvas above it, when
  the thumbnail's window is on the current activity, sits where its entry
  says, and is the window KWin found there. Title bars, borders, the resize
  grips (6 screen px, over the client's edges), frames, tags, ground,
  toolbar and any open menu are the canvas's, as are windows of other
  activities, which KWin does not have on the plane. Where the canvas does
  not take the point, `isMouseInterception()` answers false and
  EffectsHandler passes the event on, so KWin's own chain routes it. A
  press latches the answer until every button is up. The effect sees every
  event it takes and every hover motion at screen positions, and
  `cursorScreen()` maps `Workspace.cursorPos` for the anchors that use it.
- Keyboard policy: `hasKeyboardGrab()` answers false while live, so every
  key goes to the focused window, Esc, Enter and Space included. The ways
  out are the Toggle chord (a global shortcut, which fires before any
  window sees the key), the toolbar's Enter and Cancel, and the hot corner.
  The canvas's own keys work only without the shim and the plugin. Touch
  stays the canvas's, at screen positions.
- KWin routes by real geometry, so while live a window of the current
  activity that moves on the canvas is written at once (`settle()`, after
  any revision): its entry takes the new frame position first and absorbs
  the write as no move, and a pending size from `requestSize()` is asked
  for again. Cancel puts every window it moved back (`unsettle()`); with
  `FramesCarryWindows` a frame drag moves the target and the windows
  together, so nothing is written and the transform follows. The
  pass-through plugin finds the window under the pointer the same way (its
  real frame plus its activity's target, `windowAt`), so `settle()` runs
  while it is live too: until 2026-12 a window dragged in the overview took
  the pointer at the bare spot it had left and not on its picture.
- KWin's pointer position is a plane point. When the transform changes the
  shim warps it so it keeps its screen position; the cursor item is drawn
  at the screen position (`WorkspaceScene::updateCursor`), and screen edges
  and hot corners test the screen position, with the edge push-back warp
  mapped back to the plane. The item's position is the hotspot, with the
  image at `-hotspot` inside it, and the hardware cursor plane is an
  `ItemTreeView` of the same item (`compositor.cpp`), so the software and
  hardware cursors both follow.
- The shim uses KWin's headers for types only and links Qt Core alone. It
  resolves every libkwin function and variable with `dlsym` after checking
  the process is `kwin_wayland` and libkwin's build-id, so a KWin upgrade
  leaves it inert instead of failing to load. It disarms at
  `aboutToQuit`, and a gesture's owner is latched again at every first
  press.
- The closed-state activation rule never runs while the transform is live
  (the canvas is open then), so it always sees geometry as drawn.
- With `KWIN_CANVAS_PRELOAD_FILE=1` (the spike harness only) the file
  `$XDG_RUNTIME_DIR/kwin-canvas-preload` supplies the transform whenever the
  effect's does not. With `KWIN_CANVAS_PRELOAD_ATTACH=0` the shim loads and
  arms but never attaches, and KWin stays stock.
- Application popups (menus, combo lists, tooltips) are drawn while the
  transform is live. In 6.7.5 a Wayland popup is an `XdgPopupWindow`:
  `popupWindow` and `transient` true, `transientFor` its parent (a submenu's
  parent is the menu), `managed` true, and no type flag (`popupMenu`,
  `dropdownMenu`, `comboBox` and `tooltip` are X11 window types, read from
  `_NET_WM_WINDOW_TYPE` for override-redirect windows). `appPopups` holds
  every popup on the current activity and desktop whose chain of parents
  ends at a window shown there, in stacking order, refreshed by `resync()`
  (which `windowAdded` and `windowRemoved` schedule, as does the one-second
  timer). Popups are not entries, so nothing settles, snaps, arranges or
  commits them. KWin places a popup relative to its parent's real geometry,
  which `settle()` keeps at the parent's plane position, so each popup is
  drawn from its own real geometry with the plane transform (`s`, `o`),
  above the windows and the frame tags and below the toolbar and the
  canvas's menus (`canvasMenus`). Its drawn area is an item named
  `kwin-canvas-popup`, where `planeTakes()` hands the pointer to KWin when
  KWin finds that popup there.
- KWin constrains an xdg popup to its parent's output placement area. The
  shim hooks `Workspace::clientArea(option, window)`, which
  `XdgPopupWindow::updateRelativePlacement()` asks for that area, and
  `XdgPositioner::placement(bounds)`, which receives it relative to the
  parent, and hands the positioner the area's image in the plane, so a menu
  opens beside its parent wherever the parent is on the plane and stays
  within what the output shows. Bounds that do not match the last area
  pass through.
- While an application popup holds a grab, a press the canvas would take
  goes on to KWin (`Window::hasPopupGrab()` over `Workspace::windows()`),
  whose popup filter, after the effects filter, dismisses the popup and
  consumes the press, as a press outside a menu does at 1:1. The wheel
  stays the canvas's.
- Without the shim no popup is drawn: with the pass-through plugin KWin
  places popups at the window's real position, which the canvas does not
  keep at the drawn one, and nothing routes a click to them.

`endSlide` writes each shown window once, from its entry's canvas position
and its activity's final target, because writing a geometry makes the entry
absorb the change as a delta; windows the canvas does not show are shifted
by the slide as under a commit.

`shiftAll` moves every managed window on the current activity, or on all
activities, whether shown or not: minimized windows and other desktops'
windows keep their place on the plane under a pan, as they do under a
commit.

A touchpad swipe drives the same machinery live: the first progress value
opens quiet and records the base view, each progress value places the view
at `base - direction * step * progress`, and activation or cancellation
becomes a slide to the full step or back to the base. The fingers move the
content, so the camera goes the other way. Four `SwipeGestureHandler`s are
instantiated for the configured finger count, and re-instantiated only when
that count changes.

**Open (the overworld).** `open()` sets `zoom = 1`, records `entryView` and a copy of the
targets, snapshots every canvas window of the current desktop, on every
activity, in stacking order into `entries[] = {window, activity, x, y, width,
height}` with `x = frame.x + target(activity).x` and so on, then moves the camera to the
configured opening view (`OpenZoom`, default `1`: the current viewport, so the
overworld looks like the desktop until you move; `fit` frames every window
and frame). The per-screen delegate draws the ground, the frames with their wallpaper, the tags, the toolbar, and one live `WindowThumbnail`
per entry at `(entry - view) * zoom - screen.topLeft`. Pan changes `view`.
Zoom changes `zoom` and `view` together so the canvas point under the anchor
stays put:

```
c     = view + anchor / zoom
zoom  = z
view  = c - anchor / zoom
```

Dragging a thumbnail edits the entry in canvas units. Nothing touches KWin
geometry while the canvas is open.

Dragging a frame's name tag or edge band changes that activity's target.
With `FramesCarryWindows` (default on) every entry on that activity moves by
the same delta, snapped as one with the frames, so the group travels the
plane as a unit and its windows keep their frame geometry at commit; off,
the frames move over the windows and the windows' frame geometry changes.
The camera is never involved in what gets applied.

**Enter (step in).** Every step in is a flight, not a cut: the camera springs
to the location's viewport at 1:1 and the commit happens on arrival, where the
thumbnails and the real windows already agree, so nothing on screen ever jumps
from the overworld into a location. The overworld's chrome (frame borders and
tint, tags, toolbar, help) fades on the way in; a drag, a wheel or another
camera move mid-flight takes the camera back and the step in is over - the
canvas stays open where the hand left it. With `SmoothZoom` off the step is
taken at once, as before, and the debug channel's `cancel` and `commit` stay
instant paths so a script measures the canvas. A close asked for while a
pointer gesture is in hand - the chord mid-drag, the modifier released before
the window - parks itself in `deferredClose` and runs the moment the buttons
come up (`sceneGestures` counts the views' pan and grip drags), so the canvas
never hands a still-held button to the desktop, where its motion would be a
native drag on whatever is under the pointer. The Toggle chord, Enter, or the toolbar's Enter
button enters the location under the screen centre: the frame under the
centre of the active screen names the activity, and that activity's target
is placed so the canvas point under the screen centre stays under it at
1:1, so the viewport is written where the camera is. A frame of another
activity requests the switch, and the write happens when KWin reports it;
the screen centre over no frame keeps the current activity. Then, for every entry, the activity whose frame overlaps the entry the
most wins: the window's `activities` list is set to that one if it differs
(a window on every activity stays on every activity), and
`frameGeometry = entry - target(that activity)`, with the entry taking the
new frame position first: a write in that shape is the entry's own
projection, not the user having moved the window, so it must never be read
back as a delta into the entry (the rule `settle()` states), or a second
commit after one of these writes — the chord, a stale click that lands
after the canvas hid, an activity switch — would find the entries shifted
by the first and write the window a delta off. An entry in no frame keeps
its activity. Windows not shown (minimized, hidden, other desktops) are
shifted by how much their activity's target moved, so they stay put on the
plane, and the targets the frames then sit relative to are snapshotted for
the next commit, so they are not shifted twice either. The camera is set to the current activity's target at zoom 1, the
ground offset is published, and the effect hides. `pick()` (double-click on
a window's title bar) enters that window's location: the activity whose
frame holds it, else the one it belongs to, with the target placed by
`FocusTarget`: `smart` (the default) keeps the window wholly in view and
picks, among the placements that do, the one that leaves the most window area
on screen — the offsets that keep it so are the ones that bring a neighbouring
window's edge onto the screen's, so `smartOffset()` evaluates those crossings
plus the corners and the centred placement, and a tie goes to the centred one,
which is what a window alone in view gets; `centre`
sets it to `window(centre) - screen(centre)`, so the window's centre comes
to the centre of the active screen — the frames, their windows and the
wallpaper slide together on screen, and nothing moves on the plane.
`window` sets it to `canvas(pointer) - pointer`, so the point clicked stays
under the pointer at 1:1, as a zoom-in there would, shifted the least it can
be when that would leave the window over an edge; `desktop` leaves the target
alone for a window inside a
frame and centres the active-screen frame on a window outside every frame,
which is what `centre` does for every window. A double-click on a frame
enters that location with its activity current. `cancel()` (Esc without the
plugin, the toolbar's Cancel) is the same flight in reverse: the camera
springs back to the entry view at 1:1, the chrome fades, and on arrival the
targets and `entryView` are restored and the effect hides without writing
anything - back to where you were, nothing moved, and never a jump.

**Activity switch in a location.** `currentActivityChanged` sets `view` to the new
activity's target and republishes the ground, so the wallpaper scrolls to
where that activity's viewport sits on the plane.

**Activities.** KWin's `Workspace` exposes `activities` (ids), a writable
`currentActivity`, and `activitiesChanged` for single additions and
removals; the bulk load from the activity manager after startup arrives with
no signal, so the effect re-reads the list on every open, change, and debug
command. Names are not in the scripting API: one `DBusCall` per id asks
`org.kde.ActivityManager` for `ActivityName`, and `AddActivity` and
`RemoveActivity` back the tag's plus and trash buttons. `AddActivity`
answers asynchronously with the id, so "new activity at a window" parks the
window until the reply, then places the target, moves the window, makes the
activity current and applies. Activating a window on another activity does
not switch KWin to it. With activities disabled the list is empty and one
unnamed activity stands in.

## Why the ground has to be drawn twice

The ground must scroll with the plane at 1:1 and scale with it when zoomed.
No layer-shell wallpaper can do the first, because the client that draws it
has no idea the plane exists. So the effect draws the ground while it is open,
and a Plasma wallpaper plugin draws the same ground while it is closed. Both
use `shared/Ground.qml` with the same inputs, so the switch at open and close
is pixel-identical.

The wallpaper needs `view`, and neither a KWin effect nor a wallpaper can
export D-Bus. The effect calls `org.kde.PlasmaShell.evaluateScript` with a
Plasma script that writes `OffsetX/OffsetY` into the wallpaper's config group
on every desktop containment. That is one config write per commit, and the
wallpaper QML reads `configuration.OffsetX` live.

The ground itself is procedural: grid octaves at `base * factor^k`, each fading
in as its screen spacing crosses 14px and fully drawn by 72px, so there is
always a legible spacing at any zoom. Coordinate labels at the intersections
of the coarser octaves make each region unique. The axes through canvas (0,0)
are the one landmark that never repeats. Alternatively a tile image, mipmapped
and scaled with the view.

## KWin API facts this rests on

Verified against the 6.7.5 source, in `src/`:

- A QML effect is a KPackage of type `KWin/Effect` with
  `X-Plasma-API: declarativescript`, loaded from
  `~/.local/share/kwin/effects/<id>/contents/ui/main.qml`
  (`effect/effectloader.cpp`). The root must be `SceneEffect` from
  `org.kde.kwin`.
- `SceneEffect.visible` starts and stops the effect. The delegate is
  instantiated once per screen with `SceneView.screen` attached
  (`scripting/scriptedquicksceneeffect.h`, `effect/quickeffect.h`).
- Pointer and wheel events are forwarded to the delegate's QML scene, so
  `DragHandler`, `WheelHandler`, `TapHandler` and `HoverHandler` work as
  normal. Keys arrive through `grabbedKeyboardEvent` and reach `Keys.onPressed`
  on the focused item.
- `Window.frameGeometry` is writable and calls `Window::moveResize`
  (`window.h`). A JS object with `x, y, width, height` converts to `RectF`
  (`scripting/scripting.cpp`). No clamping happens on that path.
  `checkWorkspacePosition` runs on desktop send, output layout change, and
  placement, so those are the moments off-screen windows can be pulled back.
  Measured in the nest (KWin 6.8.0) it also runs a moment after a window's
  activities are set, when a window of another activity is shown (the canvas
  opening or closing on it, its activity becoming current), and the rule it
  applies is to keep 100 px of the width on a monitor and the top inside
  `[0, screen height - 28]`: see *KWin pulls parked windows back inside*.
- That write is `MoveResizeMode::MoveResize` even at an unchanged size; only
  `Window::move` (C++, not reachable from a script) is `MoveResizeMode::Move`.
  Read in the 6.8.2 source (`xdgshellwindow.cpp`): every configure KWin sends
  keeps `moveResizeGeometry()` as its `bounds`, and when the client commits it
  `XdgToplevelWindow::handleRoleCommit` puts the frame at those bounds (through
  the configure's gravity). `XdgSurfaceWindow::moveResizeInternal` moves the
  queued configures' bounds along only for a Move. So a script's write at the
  same size moves the frame at once, and a client that then commits a configure
  sent before the write takes the window back to where it was: see *Frame
  authority*, the configure echo.
- `WindowThumbnail` takes `client` and `refOffscreenRendering()`s it, so
  windows that are off-screen or minimized still render live
  (`scripting/windowthumbnailitem.cpp`).
- The QML `Workspace` singleton is `DeclarativeScriptWorkspaceWrapper`. It has
  `stackingOrder`, `windows`, `activeWindow`, `cursorPos`, `activeScreen`,
  `virtualScreenGeometry`, `clientArea()`, and the `windowActivated` signal.
  It does **not** have `windowList()`; that exists only on the JS-script
  wrapper.
- `ShortcutHandler` registers a global shortcut; global shortcuts fire even
  while the effect holds the keyboard.
- Binary plugins (`plugin.h`) are `KWin::Plugin` subclasses from a
  `PluginFactory`, loaded from `kwin/plugins` for the exact KWin version in
  the factory's interface id. `InputEventFilter` (`input.h`) is exported with
  its weights (`InputFilterOrder`), and `installInputEventFilter` puts one in
  the chain. The seat (`wayland/seat.h`) takes `notifyPointerEnter` with a
  transformation matrix, `notifyPointerMotion`, `notifyPointerButton`,
  `notifyPointerAxis` and `notifyPointerFrame`; `Window::inputTransformation`
  is the global-to-surface matrix KWin itself uses, and
  `SurfaceInterface::mapToInputSurface` finds the subsurface that takes input
  at a point. `Workspace::activateWindow` raises and focuses. The scripting
  `Workspace` has no stacking-order signal; `windowActivated` serves.
- `SwipeGestureHandler` and `PinchGestureHandler` (`scripting/gesturehandler.h`)
  register touchpad or touchscreen gestures from QML: `direction`,
  `fingerCount`, `deviceType`, a live `progress` from 0 to 1, and `activated`
  and `cancelled` signals. Every gesture registered for a finger count and
  direction fires, KWin's own included, so a count KWin uses fires both.
  Pointer axis shortcuts (`Meta+wheel`) are registered from C++ only.
- `DBusCall` from `org.kde.kwin` makes an async call with `arguments` and
  `call()`.
- `org.kde.KWin /Effects reconfigureEffect <id>` reparses kwinrc and calls the
  effect's `reconfigure()`. The plain `/KWin reconfigure` does not reach
  effects.
- The QML engine caches components by URL. An edited `main.qml` does not load
  on `unloadEffect` + `loadEffect`; restart KWin.

## Layers

Back to front inside each screen's view: the plane's base, the backdrop, the
dim, the ground, the monitor frames, the windows in KWin's stacking order, the
frame tags, the HUD. A frame's interior
is a `DesktopBackground` item for its output, the current desktop and the
frame's activity, which is the real Plasma wallpaper. Plasmashell keeps one
desktop window per screen, on every activity, and swaps its containment on
an activity switch, so every frame shows the current activity's wallpaper;
the other activities' wallpapers appear only at 1:1 after switching. A faint
tint in the activity's colour sits over it so the frame reads as a sheet
even with no background window, as in the nest.

`DesktopBackground` with an empty `activity` crashes KWin 6.7 when activities
are disabled (null dereference in `updateWindow`), so the effect always
passes a non-empty activity.

**The backdrop** is the same wallpaper, continued past the desks: `Backdrop=wallpaper` (the
default) keeps the desktop's own wallpaper exact on the frames, and beyond them draws it once per
output as a full-view, screen-fixed layer, untouched (`deskBg` in ui.qml), with the ground grid
over it. At 1:1 the frame's interior is the real wallpaper, pixel for pixel, so a slide draws what
the screen was showing. The blur and dim it once had are gone; `BackdropBlur` and `BackdropDim` are
no longer read and stay declared so an old config loads (`93`). `Backdrop=grid` is the plane as it
was: no wallpaper, the ground's own background, the grid. The layer follows the screen, not the
plane, so a hotplug or an activity switch rebuilds nothing; `screensRev` still gates the frames
below.

## Keys

All keys come from config. The global chords are `ShortcutHandler` sequences
(`ToggleShortcut`, `HomeShortcut`, and `PanLeftShortcut`
through `PanDownShortcut`; the pan chords default to nothing because every
Meta+arrow chord is taken by KWin - Meta+Ctrl+arrows are the virtual desktop
switches). The keys the open canvas listens for are
comma-separated Qt key names (`KeyApply` = `Return,Enter` and so on), parsed
into key codes at load and on every reconfigure by looking up `Qt["Key_" +
name]`, and the legend is rendered from the same entries. A misspelt name is
logged and skipped. The in-canvas keys have defaults nothing else uses: WASD
(`KeyPanLeft` and friends) pan the camera one step, `KeyNext`/`KeyPrev`
(Tab and Shift+Tab) step the selection through the windows with the camera
following to keep the chosen window in view, and `KeyApply` with a window
selected enters it focused - the overview pattern, Tab to the window, Enter
to go to it - while a bare Enter enters the location under the screen centre
as it always has. Shift+Tab arrives as Tab with the shift modifier whatever
the platform does about Backtab, so both count as previous. All of them are
the canvas's only while it owns the keyboard: with the pass-through plugin
loaded every key goes to the focused window, as before.

## Arranging a selection

`arrange(mode, rows, cols)` acts on the selection, or on the window the menu
was opened on: horizontal and vertical lay windows out from the selection's
bounding-box corner with `ArrangeGap` between them, cascade steps them by 40,
and tile or grid split the bounding box into cells and command each window to
its cell through `requestSize`. The menu is a `PC3.Menu` opened at the pointer
by the `MouseContextMenu` gesture, the first gesture spec to carry a button.
Attached properties inside a `Connections` handler resolve against the
`Connections` object, so the handler reads the screen through the view.

## Snapping

Drags keep unsnapped positions (`dragRaw`, `targetRaw`) and snap the moving
set's bounding box as one, so a drag can always pull away. Candidates are
every other window and every activity's frames that are not hidden. Edges snap per axis, corners
only when both axes meet the same candidate, the grid rounds left and top to
`SnapGridSize`; the nearest within `SnapDistance` screen pixels wins. Resize
grips snap the edge being dragged through `snapEdge1D`. The three toggles
start from config on each open and live in the toolbar.

## Send to

`sendTo(activity)` translates each selected window by the difference between
its current frame's target and the destination's, so it keeps its place on
screen in the new activity. `sendTo(null)` parks the set's bounding box at the
nearest of a few spots around the union of all frames, the origin first.
Activity colours come from `palettes[Palette]`; okabe-ito, tol and ibm are
published colour-blind safe sets, mono is luminance only, and tag text
picks black or white by luminance.

## Navigating

`PanHold` (default `ForwardButton`, MB5) is the navigate button: held down, the
canvas is being navigated, and the button is a portal into it. The middle
button is one too, with nothing to configure, so a hold of either pans the
same way. The side buttons need both of their Qt names in the mask: KWin
delivers MB5 as `Qt::ExtraButton3` (its button table maps BTN_FORWARD, the
same code as BTN_EXTRA, to ExtraButton3 rather than ForwardButton) and MB4 as
`ExtraButton1` (which is `Qt::BackButton`), so `buttonsFor()` expands
ForwardButton and BackButton to both values - the mask the plane-input shim
and the pass-through plugin compare against has to name the buttons KWin
itself sees. A drag of the held button pans from anywhere on the screen, because
the pan handler sits on each screen's root item, so every press on that screen
is on its delivery path — over a control, which takes the same buttons and does
what the left button would have done with it (a window body moves the window, a
frame tag or edge moves its frames, a resize grip resizes), or over the ground,
which pans. The middle button is a pan everywhere. Over a window's client area
the app would otherwise have taken the press: with the plugin or the shim live,
a button in `planeNavButtons` never reaches it, which is what turns a held
button into a portal. The hold
itself is a `TapHandler` with no policy of its own: it takes
a passive grab for the configured buttons and the middle button, so it knows
the press the moment it lands and the release the moment it lifts, whether or
not the pointer ever moves. A pointer parked at a screen edge is the whole
gesture, so the edge pans with no drag at all. The Screen Edges handlers ask
for the same hold before they toggle the canvas, so a pointer pushed into a
corner on purpose pans instead of closing it.

`edgePanStep(sg, dt)` is one tick of the edge screen's own pan tick (a
`FrameAnimation` while the pan moves and a 16 ms `Timer` that starts it, paced
as the camera's motion tick is), running while a
button is held and the pointer is inside an edge band
`EdgePanMargin` screen pixels wide:
the depth in the band times `EdgePanSpeed` screen pixels per second, signed
like the drag it continues — content follows the pointer, so a pointer at the
right edge keeps the canvas moving right. A pointer off `sg` does nothing, so a
hold that walks onto another screen hands over to that screen's view. A window
in hand rides the pan — `edgeDrag()` adds the camera's own step to it, the
other way on the plane, so its screen position does not change and it keeps its
place under the pointer — which is how a window is carried past a screen edge
and into a frame that was never on screen. `EdgePan` turns the whole thing off,
and `EdgePanSpeed` 0 with it.

The wheel is not part of this: it zooms at the cursor, a notch up in and a
notch down out, with or without a button held. What the button does change is
the screen edges: `navHeld` on the effect (a count of the views being navigated
- a held button, a pan drag, or a drag a portal button is holding on a control)
stops a screen edge handler from toggling the canvas, since a pointer
pushed into a border to pan is not a push meant to leave.

A border push is navigation itself with `BorderSlide` on: the edge or corner
then pans the plane one step toward the pushed side instead of opening the
canvas - a slide at 1:1, a springing camera step in the open canvas - so the
borders are a route around the plane (the scrolling-desktop gesture of
PaperWM, Niri and the Hyprland scrollers) rather than a door in and out of
it. The chord, the toolbar and the panel button still open it, and a push
while a slide runs chains another step onto it. Off, a push opens and enters
as it always has.

The keyboard navigates the open canvas the same way, with defaults nothing
else uses: WASD pan the camera one step, Tab and Shift+Tab step the selection
through the windows, the camera following to keep the chosen window in view,
and Enter with a window selected steps into it focused, the
overview's Tab-then-Enter pattern on a canvas. Every one of them is the
canvas's only while it owns the keyboard; with the plugin loaded the keys go
to the focused window.

The pointer navigates too. A click on a window, and a hover that rests on one
for a moment, pans the camera the least that brings the window wholly into
view (`bringIntoView`, the Tab cycle's own helper): what the eye lands on is
what the screen shows. The hover pan waits out half of the pass-through's own pause
(`HoverDelay`) and glides gently, and it stands down while the
hand is navigating, so it never fights a drag, and it settles once the
window is visible, so it never oscillates.

The swap is a tour of the clusters: while the canvas modifier is held, a tap
of `SwapButton` (MB5) flies the camera to the next cluster's most recently
focused window and focuses it (`clusterTravel(1)`, the same step as `]`),
placed so the windows around it come into view, and releasing the modifier
opens the location there. The swap is a TapHandler on the screen root that
only the grasp acts on; elsewhere MB5 is the window's own back/forward button.

### Clusters

Windows that sit near each other on the plane are one cluster, computed live
from the entries. The gap that makes a cluster is dynamic: by default half
the pair's own scale - the average of the two windows' smaller sides - so a
cluster reads the same on a laptop and an ultrawide, and `ClusterGap` (a
fixed pixel gap) is the override. Links are transitive (single-linkage, a
union-find over the entries) and hysteretic: a pair joins within its gap and
stays until half again as far, so a window parked at the edge of the gap
cannot flicker in and out; across that band the cluster's cohesion - the
minimum over its links of the distance-to-gap ratio - fades the thread out,
so a cluster visibly dissolves as it is pulled apart instead of snapping
off. Nothing is stored and nothing persists: `recluster()` runs on every
revision, so a window dragged into range joins a cluster and one dragged
away leaves it, and the cluster travels with its windows. Every entry is in
some cluster; a lone window is a cluster of one, which is what makes the
tour below stop at every window.

The threads are the window graph (below) drawn: each window joined to its neighbour left,
right, above and below inside its cluster, from one window's facing side to the other's
(`Logic.walkEdges`, `Logic.edgeSegment`), never across its own windows, and woven through the
stack where another window crosses one. A 2x2 cluster has four threads, its sides, not the six of
every pair (the web before 2026-11 joined every pair centre to centre, 28 lines for eight windows,
showing nothing a hand could act on). The cluster the eye is on (the hovered window's, else the
selected one's, else the focused one's, else the last travel stop) is lit, near full strength, and
also shows its bridges: the steps its edge windows take out to the next clusters, dashed and
fainter. The rest are a faint constellation below half zoom, where the plane is the subject. A glass
badge floats over the active cluster's centroid - springing to it - naming its number and size.

### The window graph: walk and carry

The windows of the plane are a graph, and the keys move along it. **Walk** (`WalkLeftShortcut`
and its three siblings, Meta+Alt+arrows) moves the focus to the next window that way: inside the
window's own cluster first, and past the cluster's edge to the nearest window that way in another
cluster. The step is KWin's own directional choice (`Workspace::switchWindow`: the centres'
distance along the axis plus the offset across it plus the offset squared over the distance,
lowest wins), held to a 60 degree cone unless the candidate's span faces the window's
(`Logic.dirScore`), so a window below and to the side is not "below". Closed, the focus moves and
the activation's fly brings the window in with its cluster around it (with FollowActivation off the
walk asks the fly itself); in the open canvas the selection moves and the camera keeps it in view,
and Enter enters it. With nothing focused on the plane the first step takes the window nearest the
middle of the view. Meta+Alt+arrows were KWin's own *Switch to Window Left/Right/Above/Below*,
the same idea without clusters; the canvas takes them over and they must be unbound in KWin.

**Carry** (Meta+Alt+Shift+arrows) takes the focused window (the selected one, open) into the next
cluster that way, whatever lies inside its own cluster: the cluster of the nearest window that way
outside its own (`Logic.carryCluster`). It lands beside one of that cluster's windows, 24 px off
(less when the cluster's gap is smaller), clear of every window, near enough to join the cluster
and further than one and a half gaps from every other window so it joins no other, as near as can
be to the side it arrives from at the height it left (`Logic.carrySpot`). The camera follows it.
Carried straight back (the opposite direction, within five minutes) while nothing has moved onto
its old spot since (what overlapped it then may still), it lands on that exact spot, so a carry is
undone by its reverse; this is looked at before any cluster is, so a window that was alone, with no
cluster to come back to, comes back all the same. In the open canvas a selection of several windows
that holds the selected one is carried as one piece: its box finds the spot and each keeps its place
in the box. A maximized, tiled or fullscreen window is not carried. Open, the carry glides and is one
step of the overview's Ctrl+Z; closed, the window is written at its new spot through the target
`planeGraph` read it with (its own monitor's, under separate cameras) and the camera flies. A carry
or a walk with nowhere to go says so: a toast in the open canvas, Plasma's on-screen display on the
closed desktop (`notify`).

The pure half is in `logic.js` and unit-tested (`dirScore`, `dirStep`, `walkStep`, `walkEdges`,
`edgeSegment`, `carryCluster`, `carrySpot`); `planeGraph()` in `main.qml` builds the nodes (open,
the entries less the floated windows; closed, the current activity's windows at frame plus target,
clustered on the spot). Scenario `227` walks, carries and counts the threads with the real chords.

### The switcher

Alt+Tab (`SwitcherAltShortcut`, the cluster the eye is on) and Meta+Tab (`SwitcherShortcut`, the
whole plane) behave as a task switcher does. The windows are in the order they were last used (the
active window first, then by `focusAt`, then by the stacking order), fixed at the press so the order
does not shift under the hand. A **tap** flips to the window used last and opens nothing; a
**hold** past `SwitcherShowMs` (130 ms), or a second Tab, shows the canvas fitted to the cluster or
the plane with that window picked and brought into view; each Tab steps on, Shift+Tab (or the reverse
chords, `SwitcherReverseShortcut` and `SwitcherAltReverseShortcut`) steps back, the walk keys step
across the plane (a Tab after one resumes from the pool's head), and **letting the chord go enters
the pick at once**. Esc steps back out of the switcher: the overview and its camera as they were
(`switcherCamBefore`), or, for a switcher that opened the canvas, the location with nothing moved.
A cluster of one has nothing to step among, so the cluster switcher steps the whole plane then and
fits the world, as the plane switcher does. The mask the chord's end is read against holds the
modifiers of the forward and the reverse chord both, so a reverse bound with other modifiers ends
on its own.

The release is the hard part: KWin's global-shortcut filter takes the chord's key, and the scene
does not always see the modifier go up. Three paths, any of which ends the chord: the plugin's key
filter sees every key release and, while the effect's `switcherModMask` is set, bumps its `chordUp`
the moment the seat's modifiers no longer hold the chord's (`keyboardKey`); the effect polls the
plugin's `modifiers()` every 80 ms; and the scene's own key-up of Alt, Ctrl or Meta, when it comes.
Only the chord's own modifiers count (the mask leaves Shift out), so letting Shift go between
Shift+Tab steps does not enter. Without the plugin the release cannot be seen while nothing is
open: the switcher shows at once and enters `SwitcherSettleMs` after the last step (`chordBlind`,
set at the press when the plugin's QML helper is absent, and again should the `modifiers()` call
fail: KWin's `DBusCall` reports a missing object through `failed`, never through `finished`).

Before 2026-11 the release only armed a 450 ms beat and the poll restarted it on every answer while
the modifier was held; the poll kept answering after the release too, so the beat restarted forever
and Alt+Tab never entered (fixed in 4d76af3, replaced here). The pool walked the windows in the
cluster's thread order, so a quick Alt+Tab did not reach the window used last, and KWin's own
reverse chord (Alt+Shift+Tab) opened KWin's switcher over the canvas's. The canvas now owns both
reverse chords; KWin's *Walk Through Windows* and its reverse must be unbound. Scenario `228`
presses the real chords: a tap, a second tap, a hold with Tab and Shift+Tab, the release, Meta+Tab.

In game mode (a fullscreen window or a Steam game has the focus, `FullscreenPause`) the canvas
stands aside, but the chord is still the task switcher: with KWin's own unbound, a chord that
returned there left Alt+Tab doing nothing at all over a game or a fullscreen video until 2026-12.
The chord steps without a scene (`switcherHidden`) and the release flips to the pick; with no
plugin to see the release it flips at the press. A window that asks to stay out of task switchers
(`skipSwitcher`) is left out of the pool, and with the active window not in it (the desktop or a
panel has the focus) the first step back is the pool's last, as the first step on is its first
(`Logic.switcherIndex`; it was the second last). `211` taps Alt+Tab over a fullscreen window.

The bracket keys (`ClusterNextKey`, `ClusterPrevKey`; `[` and `]`) fly the
camera between clusters in reading order - the centroids sorted top to
bottom, then left to right - from the cluster the eye is on, and the travel's
destination becomes the anchor for the next step, so holding the key walks
the tour instead of ping-ponging back to whatever window happens to be
focused. The camera takes the spring like any other destination, and the
toast names the stop.

### Floating windows

A floating window is a pinned one, and "pinned" is one flag that KWin holds:
on all desktops. The title bar's own menu, the decoration's glyphs, the panel
applet, a window rule and the canvas all read and write it, so they cannot
disagree - a rule that puts a window on all desktops floats it on the canvas,
and the float button sets the same flag. Nothing is stored in the effect.
Keep above and keep below are separate flags (stacking, not float): the bar
and the applet draw their own buttons for them, and the float never sets or
clears them. The `PinnedWindows` knob is no longer read; it stays declared so
an old config still loads.

### A float steps aside for the focused window

A floated window that overlaps the focused window glides (200 ms) by the shortest move that
clears it by 12 px on its monitor's work area, and goes back to where it was once the focused
window leaves that spot free (`dodgeFloats`, `Logic.dodgeSpot`, `225`). It waits for the focus to settle,
450 ms after the last focus change (`dodgeTimer`), so a fly lands first and a pointer crossing
windows with focus following the mouse moves nothing; it runs only with the canvas closed, and
every close starts the clock again, since a slide or a commit moved the desk under the floats.
The floats are planned in turn, each against where the others will be,
so two never take the same spot and none goes home onto another; a spot clear of the other
floats (by 12 px too) beats a nearer one that is not, and when none is, the spot clear of the
focused window that hides the least of them. The search is exact, not a few fixed tries (it was
four straight slides and four corners until 2026-11-16, so a move that had to slide both ways went
the long way round): the spots a float may take are a union of boxes whose sides lie where one of
its edges meets an edge of the work area or of another window, flush or 12 px away, and the
nearest point of a box keeps the float's own x or y or sits on a side, so every crossing of those
lines (`Logic.spotLines`) is a candidate and the nearest clear one is the shortest move. When no
spot on the monitor clears the focused
window (the two do not fit side by side), the float takes the spot that leaves the most of
everything on show (`Logic.leastHiddenSpot`): the union of the focused window and every float is
theirs plus the float's area less what the float shares with them (`Logic.coveredArea`, an area two
of them share counted once), so the float goes where it shares the least, nearest its own spot
among equals. That search is exact too: the shared area is bilinear in the float's position
between the places where one of its edges meets one of theirs, so its least is on the same lines.
It moves only for a tenth of its own
area or more (`DODGE_MIN_GAIN`), so a focused window that leaves a sliver, or a maximized one,
moves nothing. A
focused float is the focus like any other window: the other floats step aside for it, and it
stays where the hand put it (until 2026-11-16 a float's focus moved nothing). A focus that is not
a free window of the plane (a launcher, a panel, the desktop, a maximized or tiled window) moves
nothing either way, so opening KRunner does not send the floats home and back. The glide is the canvas's own write (`setReal`), so the float's plane coordinate
follows it; a glide in flight lands before the next is planned or the canvas opens. `floatHome`
keeps the spot each float left, and forgets it when the float moves by any other hand (a resize
in place keeps it), stops floating, or the overview opens. The focused window's own new shape
without a focus change (the hand's move or resize ending, a maximize or its undo, a tile) starts
the clock too. `FloatDodge` turns it off.

### Frame authority

**The plane is the truth.** A window's plane coordinate belongs to the canvas; its real frame is
that coordinate seen through the camera's target (closed: plane = real + target). Two things may
change a plane coordinate: the hand (an interactive move or resize) and the canvas itself (a
landing, a commit, an undo). Any other change of a real frame is a projection somebody else
disturbed, and the canvas puts it back. That is the one rule; everything below is how it is
decided and what it costs.

**The somebody is KWin's reachability rule.** KWin keeps a window reachable and applies the rule
whenever it looks at a window again. Measured in a nest, by writing a frame and reading it back
(`frameGeometry` itself and a plain write are never clamped):

- *The rule:* a window with under 100 px of its width over a monitor goes to exactly 100 px (1840
  and 4000 on a 1920 px screen both ended at 1820; -400 for a 460 px window ended at -360); a top
  above the monitor goes to 0 and a top in the last 28 px to the height minus 28 (1060 ended at
  1052).
- *When it looks again:* a window's focus changes, gaining or losing (a write to an already active
  window and a plain raise move nothing; activating another window moves the old one 2 ms later);
  its activities are set (a few ms after the frame the commit wrote); its activity becomes the
  current one; the work area changes (a panel resized or recreated, a monitor re-plugged, the scale
  changed); and the canvas opening or closing, for the windows the scene shows (the other
  activities' in the nest; in the maintainer's log, windows of the only activity there is, 160 of 180
  big moves within 0.35 s of an open).

The canvas parks windows beyond every monitor on purpose, so each of those moved a window closer
and the move was taken for the window's own: scenario `112`'s Gwenview at plane x 4000 read 3980;
KCalc at y=-60 became 0 and one at x=sw+60 became sw-100 on a fly; three parked windows were
scattered by a scale change; Discord moved by 7075 px at an overview open.

**One classifier decides**, for each frame change that is not the canvas's own write (`frameChanged`,
and `syncEntry` against the frame the canvas knows, since the scene's handler can reach the entry
first). Adopt it when: a hand is on the window (`move`, `resize`), it is in a managed state (maximized,
tiled, fullscreen, minimized) or is chrome (dock, popup), the size changed, or it left a place that was
in reach. Revert it when the same size moved from a place out of reach to one in reach. Nothing else
about what came before is consulted: no focus, area, activity or open/close correlation.

The pure half lives in `logic.js` and is unit-tested: `inReach` (the rule as measured), `isPull`
(the shape of a pull: same size, moved, out of reach before and after the last layout change, in
reach now), `fightStep` (the chain of reverts below), and `noteLeftSpot` and `isEcho` (the
configure echo, below). `classifyFrame` adds what only the scene
knows: the canvas's own write, the window's state, FollowActivation.

Three edges, each deliberate:

- *Out of reach is judged against the monitors as they are and as they were before the last layout
  change* (`layoutBefore`, refreshed 1.5 s after a change). A window KWin rescues from a monitor that
  has just been unplugged is adopted, not sent back to where nothing shows it; a scale change removes
  no monitor, so its pulls are reverted.
- *A window that keeps moving right after it is put back is adopted* (`revertLog`): a rule or a script
  that forces a place insists, and the canvas does not fight it. Reverts chain when each follows the
  last within 500 ms, and the third move of a chain is adopted. A move later than that is a new cause
  (KWin looked at the window again at an open, a close, a focus), however soon after the last one, so a
  quick open, close and open of the canvas reverts all three of KWin's pulls.
- *With FollowActivation off the active window is adopted*: KDE brings the activated window in, as it
  does without the canvas.

**The decision this makes, and its price.** Because only the hand and the canvas move a window, a
script, a rule or an app that moves an out-of-reach window onto a monitor is undone, whoever it is. To
bring a window here, fly to it or drag it; moves between places on the screen are untouched. A tool
that relies on dragging far windows in by script will not get its way, and the Perf line `reverted`
says what was undone (the window's class and the milliseconds since the last open, close, focus
change, dock event and layout change).

**The other somebody: a configure sent before the canvas's own write.** KWin sends a client a
configure whenever the window's state changes (a focus change sends one to the window gaining the
focus and one to the window losing it) and keeps the window's place with it; when the client commits
it, KWin puts the window at that place. A script's frame write is a move-and-resize, which leaves the
configures already sent where they were (*KWin API facts*). A busy client, or one the open scene
covers, commits after a fly has landed, so the window went back by the slide's whole length, from one
place in reach to another, and was adopted: it drifted on the plane, a little more with every fly.
The maintainer's Perf log showed it as `slide dist=316` then `moved … dy=316` (and 632/632, 822/822),
each in the 32 ms the landed scene holds; once the canvas had closed the same adoption was silent.

So `setReal` moves a window at its own size through the plugin's `moveWindow` (`Window::move`), which
takes the queued configures along. Without it (no plugin, or one older than the effect) `setReal`
notes the spot each such write leaves (`noteLeftSpot`: the first spot of a burst of writes within
150 ms, at most eight, for 30 s, since a client parked off every monitor can commit late), and a
plain move back onto one of them is the echo, put back through the same fight chain (`isEcho`; the
Perf line `reverted … why=echo`). Two more things must hold, or a tiler writing a window back to
where it was would be mistaken for one: the window gained or lost the focus since the spot was
noted (a focus change is what sends the configure; `focusFlipAt`), and the hand did not let go of
the window within the last 300 ms (`handAt`, from `interactiveMoveResizeFinished`). The state line's
`mover=` says which path is in use (`plugin` or `frame`), and Perf's `moved` logs a closed canvas's
adoptions as well (open and closed each have a budget of 60 lines), so a drift shows wherever it
happens.

**What replaced what.** This section replaced three detectors that grew one after another and keyed
on a cause each (a work-area correlation, a focus change, an activity change or an open or close),
with their timers, maps and about twelve call sites. They missed whatever the next cause was: the
maintainer's overview opens fell between all three.

**Not known:** what makes KWin look at a window again at every open in the maintainer's session. A nest at
their layout (two stacked outputs at scale 1.25, focus follows the mouse, windows 7000 to 10000 px
away, scenario `205`) pulls only the window that gets focus. The classifier does not need to know.

Scenarios: `180` (a scale change; a script's move is undone; a move between places on the screen is
not), `181` (a real panel resize, `make test-panel`), `182` to `184` (the commit, open and close, the
activity switch), `204` (a fly to a window above or past the screen, from an activation or a hover), `226` (the
configure echo: KCalc's process stopped across a fly, gaining the focus and losing it), `206` (a pull right after an
open, in the overview and a fly), `207` (the edges above), `205` (a stress at the maintainer's layout).

### A fly leaves a floated window where it is

A slide or fly (the quiet glide at 1:1) leaves a floated window where it is on the screen:
`floatAnchor` holds the real spot each floated entry had when the slide opened, the
thumbnail draws it there, and the landing writes its plane coordinates as the destination
view plus that spot, so the window never moves. Without it the picture rode to the screen
edge as the plane slid away and the window landed there (a floated window at (100,120)
ended at (8,8) after a slide and at (1432,8) after a far fly, `178`). In the overview the
float is the edge-riding picture described below.

The float's semantics: the window's coordinates on the plane never change -
only the hand moves them, and a 1:1 KWin move is a move of the coordinates,
since the entry is read from the geometry at every snapshot. The picture is
what floats: a 16 ms tick (`floatPinned`) keeps a small physics state per
floating window - its screen-space picture position and velocity. While the
window's screen position lies inside the screen, the picture is the window,
exactly, at rest - the coordinates never move, under any camera or zoom -
carrying only the camera's own pan velocity (the zoom's contribution is
left out, so the physics scales with the zoom instead of exploding under
it). When the camera pushes the window partly off the screen, the picture
hits the edge: the carried velocity reflects once, damped, and a critically
damped spring settles the picture back against the edge, all in screen
pixels, so the bounce reads the same on the plane at any zoom. The
thumbnail draws at the picture, the entry stays put, and the commit writes
the entry - the coordinates are sacred. Move the camera back and the
picture is the window again at the same coordinates. `endSlide` takes the
new frame position first, as `commit` does, so the write the slide makes
absorbs as no move rather than as a drag the float must then correct.

## Motion

The camera is not a timeline. `viewX`, `viewY` and `zoom` are the state, a set
of velocities (`camVX`, `camVY`, `camVZoom`) is what moves them, and one tick
(`motionTick`) integrates them while anything is live (`camLive()`), so any
motion can be taken over mid-flight by a hand, a new destination or a commit
without a jolt and without a queue. The same tick steps the window glides
(`stepEntryAnims`) and the floats (`floatPinned`).

Two sources step it, paced on one clock by `Logic.tickPace`. While something
moves (`motionLive`), a `FrameAnimation` does: KWin's compositor installs its own
Qt animation driver and advances it once a composited frame
(`Compositor::composite`), so the frame animation, like the slides'
`NumberAnimation`s, runs at the display's rate. A 16 ms `Timer` starts a motion
and carries it when no frame comes: the first step of a gesture cannot wait for a
frame, because the wheel sets a goal, nothing on screen has moved, no frame is
drawn, and the spring would never start. The timer's step is what damages the
scene; the frames then keep coming, and while they do the timer steps nothing (it
waits a frame and a half, at least 20 ms, so a 60 Hz display's frames are never
doubled). Before, the timer alone stepped the camera, 60 times a second whatever
the display: on a 240 Hz monitor every position of a flight, a pan or a zoom was
held for four frames, while the slides beside them moved every frame. The clock
has whole milliseconds, so a frame about one frame interval after a frame steps
the smoothed interval (4.17 ms read as 4, 4, 4, 5 would step unevenly), with the
difference paid back so the stepped time keeps to the clock; a dropped frame
steps the time it took. `tickPace` is unit-tested (`tests/unit/logic.test.js`).

The step is the time that really passed, up to a tenth of a second, integrated
in sub-steps of at most 16 ms, since an explicit Euler spring is only stable for
a fraction of its period: under load the camera keeps real time instead of
running in slow motion. Two motions fall out of
that.

**A glide** is a pan the hand let go of: `camFling(dx, dy, ms)` from the pan
handler's own record of the drag takes the hand's average velocity in canvas
units a second - under 140 screen px/s, or a slow drag, is not a throw - caps
it at a screen and a half a second, and lets `PanFriction` (3/s) fade it. The
integral of that fade is a third of the flick's speed again in distance, which
is what makes a flick feel like it carries. The pan handler only calls it when
the last motion was within 120 ms of the release, so a drag that pauses before
letting go - the way a careful placement ends - lands exactly where it was put.

**A spring** is anything with a destination: a wheel notch, a fit, an edge
opening the canvas, `camGo(zoom, x, y, [gx, gy])`, and now the step in and the
cancel - they fly and land on it like everything else. A new goal during a
flight keeps the camera's speed (`camGo` carries `camVX`, `camVY`, `camVZoom`
across the retarget), so wheel notches and pan steps in a burst ride as one
motion instead of stopping dead at each, and a pan step during a step's flight
counts from where that one is going (`panKey`), so three quick presses travel
three steps. It is critically damped
(`k = w²`, `c = 2w`, `w = CamSpring` in 1/s, 14 by default, about a third of a
second) so it arrives as fast as it can without overshooting, the same easing
family KWin's own Overview uses but interruptible. A goal from rest starts with
no push: let go from rest the spring has its full acceleration and no speed, so
the first step is imperceptible and the flight builds into one glide (a push
snapped the first frame, which read as a cut). When a screen point is
pinned (`camAnchored`) the anchor owns the position - the canvas point under
the screen point when the zoom started stays under it, recomputed as
`anchor.x - gx / zoom` every step - and only the scale springs, which is what a
wheel at the cursor and a pinch both are; a pinch without that jumps. The wheel
compounds from the *goal* rather than from mid-step, so a burst of notches
rides as one motion. `SmoothZoom` off makes every camera move land at once,
which is what the scenarios measure the canvas with. A spring can carry an
arrival callback (`camOnArrive`): the step in and the cancel leave their
landing there, so the commit or the restore runs at the moment the camera
arrives, and any takeover - a drag, a wheel, a new goal - runs `camStop()`,
clears the callback and leaves the canvas open where the hand put it. While a
callback is held the overworld's chrome fades (`entering`), and it fades back
if the flight is interrupted.

**A dragged window's weight** is drawn and never measured. The entries, and so
the committed geometry, follow the pointer exactly; `noteDrag()` turns the
hand's velocity into an offset along the direction of travel (`dragLagX`/`Y`,
up to 26 screen px), a lean about the centre (`dragLean`, up to 2.2°) and a
lift, and Qt's `SpringAnimation` settles each when the hand stops, so the
picture trails and leans and then settles rather than following a curve. With
`WindowPhysics` off there is no weight at all: the velocity, the offset and the
lean are zero, so what the state reports is what the screen shows. Everything
is one per drag, not per window, which is what makes a group drag read as one
piece of paper.

**The perf trace** (`Perf` knob, off by default) writes the canvas's own
timings to the journal, one `console.log` line each, in exactly this shape:
`kwin-canvas perf: EVENT key=value key=value`. Every call site tests the
boolean before it reads a clock or keeps a number, so off costs one
boolean test per call site (idle CPU with it off measured within noise of
before); on, the tick spacing goes in a fixed 251-bin histogram, never a
growing list.

| Event | Keys | Meaning |
|---|---|---|
| `open` | none | `open()` ran (a quiet slide opens too) |
| `first-paint` | `ms` | `open()` to the first physics tick after it, the time the scene took to produce its first frame |
| `settle` | `ms`, `zoom` | `open()` until the camera is within 2% of its goal, once per open (at once when there is no goal) |
| `slide` | `dist`, `ms`, `arc` | a quiet slide: distance in px and wall-clock time from the animation's start to its landing; `arc`, only on a far fly, is the lowest zoom the camera eased out to |
| `hover-fetch` | `ms` | the rest that made the camera fetch a hovered window (the pointer's rest, which is the fetch's latency) |
| `ticks` | `n`, `p50`, `p95`, `max` | motion tick spacing in ms over the session (the display's frames while something moves, the 16 ms timer otherwise: a 240 Hz monitor reads `p50=4` in a flight), written when the canvas closes |
| `built` | `n`, `moving`, `frames`, `of`, and a count per kind (`thumb`, `web`, `badge`, `chip`, `weave`) | scene items created in the session, written when the canvas closes; `moving` counts those created while the camera or a drag was moving (a re-weave of the cluster web counts as `weave`), `frames` in how many of the session's `of` frames that happened. A rebuild on the frame path builds in most moving frames; a window that opens mid-flight builds its badge in one. Doctor and `perf --week` call it a rebuild at 5 frames and a tenth of the session's |
| `moved` | `win`, `cls`, `dx`, `dy`, `open`, `quiet`, `pinned`, `floats`, `since …` | a real window's position changed by something other than the canvas and was adopted into the plane (a move the classifier did not take for KWin's reachability rule or an echo: see *Frame authority*), open or closed; the first 60 of a session |
| `reverted` | `win`, `cls`, `dx`, `dy`, `why`, `open`, `quiet`, `since …` | something other than the hand or the canvas moved a window from out of reach to in reach (`why=revert`), or back onto a spot the canvas's own write had moved it from (`why=echo`, a late configure), and the canvas put it back (*Frame authority*); `since` is the milliseconds since the last open, close, focus change, dock event and layout change, `-` when none in five seconds |
| `landed` | `win`, `dx`, `dy` | a floated window took its picture's spot as its plane coordinates when the canvas was left |
| `stall` | `ms`, `cam`, `quiet`, `entries`, `ql`, `cpu`, `gpu`, `mem`, `vram` | a physics tick 60 ms or more late, with what the camera was doing (`goal`, `fling`, `-`) and the effect's last load readings (`vram` how full the GPU's memory is); at most 40 a session; `kwin-canvas perf` lists the last 12 with their times |

### What KWin does not do for a scene effect, and the plugin does

Three things a QML scene effect cannot reach, so the pass-through plugin does them over D-Bus:

- **View caching.** KWin destroys a QuickSceneEffect's scene views at every close and builds them
  at every open; `QuickSceneEffect::setViewCachingEnabled` keeps them alive but suspended, and it
  is not a QML property. `setViewCaching(bool)` finds the effect (`effects->findEffect`) and sets
  it; the effect asks at every reconfigure and, until it took, at every open (`cached=` on the state
  line). Measured in the nest: an overview's first paint 39 to 59 ms with it, 147 to 190 ms
  without. A scene that outlives the close keeps what a gesture left on the view, so `ui.qml`
  clears a held Space and takes the keyboard focus again at every open; the hover and drag
  counters are left alone, since their handlers outlive the close too and settle with the next
  pointer event (zeroing them under a still-hovered handler sent the count to -1 and made a
  held drag in a client area pan, `81-nav-hold`). Two more things the scene built fresh at every
  open and now has to follow itself: KWin's `DesktopBackground` picks its desktop window only when
  it is made or its output, desktop or activity changes, so `ui.qml` remakes it whenever a desktop
  window comes or goes (`desktopsRev`; after a plasmashell restart or a layout reload it drew the
  window that had gone, `128` after `117`); and a window delegate's frame handler follows the window
  only while the canvas is open, as `resync` does (closed, it judged the canvas's own 1:1 shift
  against the last open's entries as KWin's pull and put the window back, `30-commit`).
  A kept scene must also be idle: a thumbnail that has a window is work for KWin whether or not
  anything draws it. KWin draws the window into the thumbnail's texture again on every frame it
  changes (`WindowThumbnailSource`, on `preFrameRender`, per scene view and window) and sends a
  hidden or minimized one frame callbacks at the screen's rate so it keeps drawing
  (`Window::refOffscreenRendering`). So the scene's thumbnails have their window only while the
  canvas is up (the window picture not at bare either, where it is not drawn), and
  `DesktopBackground`, which picks its own window, is made only for a wallpaper the canvas draws
  through it: a video wallpaper was copied for every frame and every screen, open or closed. A
  thumbnail item keeps the last texture it was given, so a reopen shows that picture at once and
  the live one a frame later. `offscreen=` on the state line is the plugin's
  `offscreenWindows()`, the application windows KWin draws offscreen: 0 for a closed canvas
  (`220`) and at bare (`116`). `ViewCaching` turns view caching off.

  Idle is not free, though: a kept scene holds GPU memory, each view's swapchain (KWin's
  `OffscreenQuickView` keeps it while hidden) and every window's last picture. That costs nothing
  until something else wants the card, and a game filling it wedged the driver. So while a scene is
  kept, the effect reads the GPU's memory every 5 s through the plugin's `gpuMemory()` (one NVML
  call, in process), and at `VramReduced` it lets the scene go. `QuickSceneEffect` has no public
  call that drops cached views, but `setDelegate` drops them when the delegate changes, so
  `releaseScene` sets the delegate to null and back. The next open builds the scene as with
  `ViewCaching` off. `kept=` on the state line shows it (`220`). Without NVML, or with an older
  plugin, the scene is kept.
- **The pass-through filter while the canvas is closed.** The plugin's input filter sees every
  event of the session, a game's included. Closed, a motion publishes the chrome flag and clears a
  click candidate that turned into a drag, and stops there; only the hold, which opens the canvas
  from the closed desktop, takes the whole path. The idle clock runs only while the canvas has the
  input: `setActive` starts and stops it, and it fires once.
- **Rounded corners on the thumbnails.** `WindowThumbnailItem` renders the window's item straight
  through KWin's `ItemRenderer` into a texture, past the effects chain, so a window the Rounded
  Corners effect (kwin4_effect_shapecorners) shapes on the desktop is square on the canvas.
  `cornerStyle()` reads that effect's settings (`[Round-Corners]` in kwinrc, with its own defaults)
  and whether it is loaded; `Logic.cornerRadius` applies its rules (normal windows and dialogs,
  its exclusions and inclusions by class or the title's last part, no corners when maximized,
  tiled or fullscreen if it says so, active and inactive radii); `shaders/corners.frag` (a circle
  blended toward a power-4 superellipse by the squircle setting) draws the picture with the
  corners cut, straight from KWin's thumbnail texture. That texture is the window's
  `visibleGeometry`, the frame and its shadow, and where the frame sits in it is readable only
  from C++: the plugin puts a `CanvasSceneHelper` on KWin's QML engine (the context property
  `canvasPlugin`), whose `frameInTexture(window)` answers synchronously, and whose
  `frameWatch(window)` is a small per-window object whose `revision` changes on that window's
  `shadowChanged` or its item's `boundingRectChanged` (the item is looked for again on every map
  and frame change, since a Wayland window gets it when it first maps): one window's resize
  re-reads only its own picture's frame. It reads the
  window item's bounding rect in the item's own coordinates, where the frame sits at the origin,
  so a move changes nothing it answers: read as the item's rect in the scene, it lagged a move by
  one slot (the item takes the move in its own `frameGeometryChanged` slot, after the binding that
  asked), and every slide's landing, which moves every window, drew each picture shifted by the
  whole slide for its last frames (`222`). The thumbnail item stays in the scene at opacity 0, so
  KWin keeps handing it the window's frames, and the shader samples its texture through that
  frame. The canvas allocates nothing per window: the layer this replaced was a second texture of
  the window's full size in device pixels per window, drawn again on every zoom step. With a
  plugin older than the helper the picture still goes through that layer. The state line's
  `scenehelper=` says which. `ThumbnailCorners` turns it off. The outlines are not drawn.
- **Blur behind the thumbnails.** The blur effect draws behind a translucent window as KWin
  composites it, and a thumbnail is rendered past it, so a translucent window showed the plane
  sharp behind it. `blurStyle()` says which blur effect is loaded (`better_blur_dx` or KWin's
  `blur`), its strength and noise, Better Blur DX's force blur (`BlurMatching` as `only` or
  `all-but`, its class list, menus and docks, corner radius), and the region each Wayland window
  asks for itself (`SurfaceInterface::blurRegion`, cut to the surface and moved into the frame's
  coordinates; an X11 window's property is not read). `Logic.blurRects` applies the rules. Each
  view blurs its wallpaper item once (a quarter-size `ShaderEffectSource` through a `MultiEffect`
  blur into a second one), and each blurred window draws a patch under its picture that samples
  that texture at the window's place on the screen (`shaders/blur.frag`, which also cuts the
  window's corners and adds the noise). One blur per screen and a quad per window, nothing redrawn
  while the camera moves over a still wallpaper. Another window behind a translucent one is not
  blurred: that is Better Blur DX's wallpaper mode exactly, and KWin's blur over the bare desk.
  The place leaves out a held window's lean and trail. The blurred wallpaper is built only while
  some window wears a patch (`anyBlurred`): KWin's stock blur is loaded by default, and over a
  video wallpaper the chain re-rendered on every video frame for no patch at all. Each window's
  rectangles are kept under its size, names and the blur effect's settings (`blurMemo`), so a
  drag compiles no class pattern, together with the same rectangles as fractions of that size
  (`Logic.blurParts`), which the scene places against the picture's own size: the rectangles
  and the size they are divided by are one reading. (Divided in the scene by a size read when
  the delegate got its entry, a resize made the patch spill past the window by the new size
  over the old, over the windows beside it; `223` checks.) `ThumbnailBlur` turns it off, and the fidelity ladder drops it
  with the corners (`ql` 2); the state line's `blur=` counts each window's rectangles.

`make shaders` compiles `effect/contents/shaders/*.frag` with qsb into the committed `.qsb`
files, and `make lint-shader` checks they match.

### The frame path

Nothing on the canvas may create scene items, or redo work that only the layout decides, because the
camera moved. Per frame only the camera's own numbers change (`viewX`, `viewY`, `zoom`) and the float's
`floatRev`; a Repeater model or a heavy computation that depends on them runs at the frame rate. That
is how a zoomed-out overview once ran at 650 ms a frame on the maintainer's desktop: the cluster web's
model depended on `floatRev`, so with one floated window every thread was re-woven and every one of its
hundreds of path items rebuilt on every frame.

The rules that follow from it:

- A Repeater's model is a count, and its delegates read their data by index from an array the effect
  publishes (`entries`, `threadData`, `clusters`). A new array with the same length updates the items
  in place; only a change of length creates or destroys them.
- Derived data is computed once by the effect, from an explicit list of triggers, coalesced to one
  computation per turn of the event loop (`scheduleWeave`), not by a binding in each view: a binding
  re-runs on whatever it happens to read, once per output.
- A computation publishes only when its result changed (`recluster` with `Logic.sameClustering`).
- Whatever the first frame needs is computed in `open()` before the scene is built (the clusters and
  the web), so nothing is built a turn later in mid-flight.
- Many small items that differ only in position become one item per layer (`Logic.webLayers`: the
  web's spans grouped by the stack band they sit in).
- A stroke's width follows the zoom in quarter octaves (`strokeZoom`), not continuously: every new
  width re-strokes a layer's whole path on the compositor's thread, and a zoom changed it every
  frame. The width drifts at most 9% between steps.

`208-frame-budget` holds this on a desk shaped like the maintainer's (two stacked outputs at scale 1.25,
eleven windows in clusters, two floated): a zoom-to-fit open, a slide and a window drag must create no
item while moving and keep their frames inside a budget. The nest renders in software, so its frame
limits catch a rebuild on the frame path, not the speed of a GPU; the `built ... moving=` count is exact
everywhere. On the real desktop `kwin-canvas doctor` reads the same Perf lines from the journal and
warns about sessions that rebuilt items in many frames while moving (see `built` above) or had a frame of 250 ms or more.

**Where an open's first 150 ms go.** `open()` itself takes about 1 ms; the
first physics tick comes 150 to 200 ms after it because `visible = true`
hands the main thread to KWin, which builds a new scene view per screen on
every open. Measured in the hidden nest (real GPU, 5 windows, `OpenZoom fit`,
marks at the start of `open()`, at the delegate `Loader`'s creation, at
`ui.qml`'s `onCompleted` and at the first tick, 5 to 8 opens each):
roughly 75 to 80 ms is KWin creating the `QQuickWindow` and its `QRhi` (the
log shows `Creating QRhi ... Created QRhi` once per open, before the
delegate exists); roughly 40 ms is instantiating `ui.qml`; roughly 35 to 40
ms is the first frame's sync and render before the timer gets the thread.
Cutting scene sections from `ui.qml` (hot-reloaded, so no restart) moved the
`ui.qml` share by 0 to 14 ms in total, with no single section above noise:
the windows, the ground, the minimap, the toolbar and the tags each cost a
few ms. The wallpaper query, the load pulse and the ground publish are
asynchronous D-Bus calls or run at the close (read from the code; they were
not cut out and timed).

The first open after a session starts is slower: 284, 338 and 310 ms in three
fresh hidden nests (the first `first-paint` line after KWin loaded the
effect, `Perf` on, real GPU, 5 windows; it is the test harness's open at 1:1,
not a user's, and three nests is a small sample; the six later opens in each
nest took 151 to 182 ms). What part of that is the QML compile and what a cold driver was not
separated.

**Pre-warm: tried once, not shipped.** A throwaway timer that set
`visible = true` 3 s after the effect loaded and `false` 400 ms later brought
the first open to 178, 172 and 178 ms in three fresh nests (later opens
unchanged, 148 to 190 ms), and the closed idle CPU of the nest's
`kwin_wayland` stayed within noise (0.10 to 0.20% against 0.00 to 0.20% at
HEAD, three 10 s reads each). So the first-open extra of about 130 ms can be
warmed from QML. It was not shipped, because what it costs on a desktop is
not known: it draws the full-screen scene for 400 ms at every effect load
(a flash at login or on a reload, or not; the hidden nest cannot say), it
shows the scene without `open()`'s state, and it was not looked at for input
grabs. It does not touch the per-open `QQuickWindow`/`QRhi` cost, which
every later open still pays. Keeping the effect started to avoid that cost
has not been tried: it is reasoned, from the `QuickSceneEffect` API
(it creates its views when it starts and drops them when it stops), that a
started effect draws the full-screen scene and would break direct scanout
all day, which is the cost the idle bob once had.

## Screen edges

`X-KWin-Border-Activate` in the metadata puts the effect into the Screen
Edges settings page, which writes the chosen edges into `BorderActivate` in
the effect's config group as ElectricBorder numbers (top is 0, clockwise to
top-left at 7, the same order as `ScreenEdgeHandler.Edge`). The effect
instantiates one `ScreenEdgeHandler` per number and toggles on activation.
`TouchBorderActivate` does the same for touch edges.

KWin arms a pointer edge only after two motion events inside it that are
`ElectricBorderDelay` (75 ms by default) apart, and only re-arms it once
`ElectricBorderCooldown` (350 ms) has passed, so a push that keeps going for
longer than that toggles twice - open, then into the location. The wait
between the two events has to fall inside that window: an event that arrives
later than the cooldown is the first event of a new attempt, not the
confirmation of the old one, which is why a pointer that glides into a corner
and stops on the pixel never fires at all - it leaves one event there. A
mouse that keeps pressing fires, because KWin warps the pointer
`ElectricBorderPushbackPixels` (1) inward on the first event and the next
step of the hand lands on the pixel again.

What a border owns is KWin's geometry, not the effect's. A corner is a
`TouchTarget` (8 px) square at the intersection of its two screen sides; an
edge is a `TouchTarget`-wide band along its side that stops `cornerOffset`
(40 px) short of either end. The two never overlap, so the pixel in the very
corner matches the corner and neither of the edges meeting there: with all
eight borders reserved a push into a corner is still one toggle, which is
what the scenario checks. The scenarios push in with two events on the
border's own pixel and then stop - `push_border` in `tests/lib.sh`, one
border at a time through `set_borders`.

An edge or corner opens the canvas around the screen that was pushed, not on
the desktop it was showing: `BorderZoom` (0.8 by default, `fit`, `1`, or any
zoom) goes to `open()` as the view spec in place of `OpenZoom`, and it is
anchored at *that screen's* centre. The anchor matters on more than one
output: at 1:1 on its frames the canvas point under the pushed screen's centre
is the target plus half that screen, and pinning it puts the camera a quarter
of that centre short of the frames - `-240,-135` on a single 1920x1080 output,
and a quarter of the pushed screen's own centre on any other, so `-720` in x
for the second output of two 1920-wide ones side by side. Because the chord
uses
the same anchor on the same output, the point the push left under the centre is
the point applying comes back to, and the viewport, the frames and every window
end where the push found them.

## Several outputs

Every activity has one frame, and the wallpaper haze one blur layer, per output, at that
output's place in Display Configuration, so the plane is the whole
arrangement. An activity's frame group is therefore as wide as the
arrangement, and the next activity's target stands a whole virtual screen
(plus `ActivityGap`) beyond it - two screens and a gap apart on two 1920x1080
outputs side by side. A hidden frame is a
(activity, output) pair: hidden on one output, the frame is still drawn and
still takes windows on the other, and the config records it as
`activity|screenName`.

Nothing the effect decides from "the current screen" uses
`Workspace.activeScreen`, which is the *focused window's* screen - wrong half
the time on two monitors. `actionScreen()` asks `screenAt()` for the screen
under the cursor and falls back to the active screen only when there is no
pointer: it is what a fit, a focus, an enter and a border open all use. The
pointer is also why a corner works on every output while an edge only works on
the arrangement's outer sides: KWin builds the four corner zones on every
screen (`ElectricBorderAllScreenCorner`), and no edge band in the middle of
the desktop.

A pointer a KVM switch (Deskflow, a network KVM, a remote session) drops onto
a border pixel is not a push. KWin wants two motion events on that pixel
between `ElectricBorderDelay` and `ElectricBorderCooldown`, so a single
placement - and the move away the user makes next - leaves one event there and
never arms the border. A fast traverse across a border is not a push either:
the two events have to be within `DISTANCE_RESET` (30 px) of each other, so a
pointer crossing at speed passes through. Both are what the KVM case needs, and
`kvm_drop_on_border` in `tests/lib.sh` is the placement the scenario replays.

## HUD

A Plasma toolbar (`org.kde.plasma.components`, Kirigami theme colours) on
one monitor: the one the pointer rests on (`chromeScr`, taken after the
pointer has rested 450 ms on it), the primary until then, which is the first
output in `Workspace.screenOrder`, the order plasmashell sets. `HudPosition` picks an
edge or corner, and `HudShape` the flow: one `GridLayout` whose flow, rows
and columns follow the shape, with the label spanning the square's width and
the separators hidden there. It shows the current activity and zoom, one swatch per activity, the camera
actions, Enter and Cancel, a help panel rendered from the binding config, and a menu that opens
the settings pages through `KCMLauncher.openSystemSettings`, as Overview does.

## The map widget

The corner lens lives only inside the open canvas; `applet-map` (**Canvas Map**) is the same map
as a Plasma widget, on the desktop or in a panel, with the canvas closed. It needs the plugin.

- **The effect is the one authority.** Where a window sits on the plane is the effect's mapping
  (its frame plus its activity's target, the separate cameras' parked spots), so the widget never
  repeats it. `mapPlane()` answers JSON: one camera rectangle per screen, the frames in palette
  order with their colour and a flag for the current activity's, and every window the canvas
  draws (`isCanvasWindow`, every activity) with its id, caption, plane rectangle, focus and
  whether it is on the current activity. Open, the windows are the live entries and the camera
  is the moving view; closed, they are the desk at rest (`planeSpot`, `makeEntry`'s mapping
  without its bookkeeping, since a read must change nothing). Version 2 (`v: 2`, `mapModel`)
  adds each window's app (for its icon), minimized windows (`isMapMinimized`, in no cluster;
  the widget shows them in a tray along the map's foot, not on the ground, so a far one cannot
  stretch the map), the keep-above, float and capture-exclusion flags, game mode,
  and the clusters: `Logic.mapClusters` runs the canvas's own `recluster` over the map's windows,
  reading the canvas's hysteresis and thread ranks without changing them, and numbers each
  cluster as the canvas's `#n` chips and digit keys do (a cluster the canvas holds keeps its
  number, an unseen one takes the lowest free number in reading order), with its name, box,
  window count, the window a click on it lands on (the most recently focused) and whether the
  focused window is in it.
- **The plugin relays.** `CanvasMap` (`plugin/map.cpp`) is `/KWinCanvas/Map`,
  `org.kde.kwin.canvas.Map`: `read()` calls `mapPlane` in process, `go(x, y)` and `focus(id)` call
  `mapGo` and `mapFocus`, and `act(verb, json)` calls `mapAct`, the one entry for every other action
  (`move`, `bring`, `minimize`, `above`, `close`, `cluster`, `go` with a screen), so a new action
  needs no new plugin. The four are called by name (`QMetaObject::invokeMethod`), which matches a
  QML function by its parameter count: a parameter added to one makes the plugin's call find
  nothing, silently (`224` caught it once). It answers "" when done or what went wrong, which the
  widget shows. A dropped window's `move` writes the real window through the target its plane spot
  is read with (as the closed carry does), so its spot is exactly where it was dropped: a drop
  within a screen of where it was glides there (`glideReal`, the float dodge's glide), a farther one
  is written at once, since the window is leaving the screen and a glide across screens would be a
  streak; open, its entry glides there as an undo step. What it adds is `changed()`. The effect
  notices a window's move only while the canvas is open, so the map watches KWin's windows itself
  (geometry, minimized, hidden, desktops, activities, caption, added, removed, activated, stacking,
  desktop, outputs) and the effect's camera, entries and activity (the `viewX`, `viewY`, `zoom`,
  `revision`, `screensRev`, `visible`, `quiet` and `currentActivity` notify signals), and says
  changed at most once per 100 ms: the first change starts the clock and the rest of a burst rides
  it, so a drag still updates ten times a second. It watches only while someone wants the signal:
  each widget holds the map with a token of its own (`hold`) from its creation and lets go
  (`release`) as it is removed, and the plugin lets go of every token of a bus connection that goes
  (plasmashell quit or crashed; `QDBusServiceWatcher`). A read without a hold (a script, `qdbus`,
  the scenarios) keeps it watching for a minute after that read. With no holder and no recent read
  it disconnects everything, so a session without the widget, or after it, pays nothing (`224`).
- **The widget reads on the signal.** It uses Plasma's own D-Bus module
  (`org.kde.plasma.workspace.dbus`): `SessionBus.asyncCall` for the calls and a `SignalWatcher`
  whose `dbuschanged` handler reads again, one read in flight at a time. No polling and no process
  per read; only while the plugin or the effect is missing does it try again, every 10 s. A call
  with arguments needs the whole list as one tuple signature, `(dd)` for `go`: the module encodes
  the arguments against it, and `dd` sends the call with none.
- **The clicks.** A click on a sheet is `mapFocus`: open, the canvas steps into the window as a
  click on its picture would; closed, the desk slides it into view (`flyToWindow`, whatever
  `FollowActivation` says, since the click asked for exactly that) before the focus moves, so
  `onWindowActivated` does not fly it a second time; on another activity the activity switches
  and the window takes the focus there (`pendingFocus`). A click on the ground is `mapGo`: the
  plane point comes to the middle of the screen the pointer is on, by `camGo` when open and by
  the closed slide (`slideTo`) otherwise.
- **Every cluster reads.** The plane is vast and mostly empty, and a map drawn to scale shrinks
  clusters thousands of pixels apart to specks. `applet-map/contents/code/layout.js` (pure,
  `tests/unit/maplayout.test.js`) keeps what matters to scale and squeezes the rest: along each
  axis the spans the windows and the screens cover keep their length, an empty gap up to the cap
  (two thirds of the median window) keeps its length too, and a longer one is drawn
  `cap * (1 + ln(gap / cap))` long. A far cluster comes close and stays farther than a near one,
  the order along each axis never changes, and the mapping is piecewise linear and strictly
  increasing, so a click or a drop has an exact plane point (`from`). A dashed fold marks each
  squeezed gap; the to-scale toggle turns it off.
- **The widget.** `MapView.qml` draws, bottom to top, the folds, the activities' frames, each
  cluster's tinted card, the windows (`WindowSheet.qml`: glass with the app's icon from Plasma's
  task manager model, `AppIcons.qml`, whose window ids are KWin's own), the screens' frames, and
  the clusters' labels; the label under the pointer is frosted glass (the drawn layers under it,
  blurred through a `ShaderEffectSource` and `MultiEffect`), and the focused window and its
  cluster glow (`RectangularShadow`). The windows and clusters are `ListModel`s synced by id and number, so a
  reading (up to ten a second during a drag) updates delegates in place. The hand: a click on a
  window is `focus`, on the ground `go`, on a label `act cluster`; a drag of a window is `act
  move` at the plane point under the pointer minus the grab offset; a drag of a screen's frame
  is `go` to its new centre; a middle click is `act bring`; a right click is a menu (go, bring,
  minimize or restore, keep above, close); the wheel zooms the map about the pointer, and a
  zoomed map pans by dragging the ground. The search field filters by caption and app, the
  arrows walk the windows on the drawn map (`stepTowards`), Enter goes, and a digit with an
  empty search goes to that cluster, as on the canvas.
- **Live pictures.** `Preview.qml` asks KWin for a window's screencast by its id
  (`ScreencastingRequest`, KWin's `findWindow(QUuid)`) and draws the PipeWire stream, as
  Plasma's task manager does for its previews. A stream costs, so the biggest dozen windows get
  one, only while the panel's popup is open or the pointer is on the desktop's map, never in
  game mode, never for a window hidden from capture (`nocap`) or minimized. `Preview.qml` and
  `AppIcons.qml` are loaded through `Loader`s, so a system without KPipeWire or the task manager
  module loses the pictures or the icons, not the widget.
- **The two forms.** In a panel the compact form is a pager by default: a button per cluster
  with its number and its windows' icons, the focused window's cluster lit, a click going there,
  the wheel stepping through them, and a map button opening the full map (the setting "A small
  map" brings back the compressed map at the panel's thickness). On the desktop the full map is
  the widget, on translucent glass by default. Another activity's windows are fainter: they are
  on the plane but not on the desk the screen shows.

Scenario `224` pins the reading against the effect's state, the lazy signal, `go` and `focus`,
version 2's clusters and flags, `act`'s move, minimize, cluster and errors, the capture flag,
and the widget itself in the nest's plasmashell (it draws, a click on it moves the desk, and the
plasmashell log carries no QML error from it).

## Known limits

- **Frames are not editable.** They are the outputs in KDE's display
  arrangement, read from `Workspace.screens`; changing that layout is
  Display Configuration's job and the frames follow.
- **Frames share one wallpaper.** Plasmashell has one desktop window per
  screen, so every frame shows the current activity's wallpaper.
- **Activity changes are asynchronous.** Adding, removing or switching goes
  through the activity manager; the canvas follows when KWin reports it.

- **No interaction in the overworld** without the plugin or the shim: the
  canvas is then a navigation view. With either the overworld is
  interactive, pointer and keys, and Esc belongs to the focused window. With
  the plugin a window's popups are not drawn: they open at the window's
  real position, off screen if the window is. Under the shim they are
  drawn, from their real geometry; a popup of a window on another activity
  or desktop never opens, since KWin does not show that window.
- **Output changes.** Hotplug or resolution change runs
  `checkWorkspacePosition` on every window and may pull far-off windows
  toward the new layout. The effect re-derives from geometry so nothing is
  lost, but positions can shift.
- **X11 windows** have 16-bit coordinates. Beyond about ±32k canvas pixels
  they cannot be placed.
- **Persistence.** The camera (`ViewX`, `ViewY`) and the windows' plane spots (the spot book,
  below) survive a restart; the per-monitor cameras of separate cameras do not, and start at the
  merged camera. A window that opens before the effect has loaded is not put back.
- **Stock Zoom effect** binds Meta+wheel. Disable it or rebind.
- **Untested live in part.** The `evaluateScript` handoff has been rendered in
  isolation but not yet driven inside a live plasmashell; the ground wallpaper
  has since run live (a live switch rendered its ground on the desktop).

## States KWin keeps in screen coordinates

Maximized, tiled and fullscreen windows have a restore rectangle that KWin keeps
in screen coordinates and a script can neither read nor write. The canvas moves
the real windows when the view slides, so the rectangle goes stale: measured in
the nest, a window un-maximized after a slide of (300,200) came back at its old
screen spot, 300 and 200 px from where the plane had it. The plane is the truth.
`trackFree` keeps each free window's plane spot, sampled once its geometry has
settled (120 ms; KWin changes the geometry before it flips the flag, so sampling
on the change itself would take the maximized rectangle for the free spot);
`noteReturnedFree` holds the sampler when the flag clears and `restoreToPlane`
puts the window at that plane spot under the view as it now is, 150 ms later,
once KWin has applied its own restore. Closed canvas only: an open canvas absorbs
a window's own geometry changes into the plane. Scenario `146` pins maximize, a
KWin tile and fullscreen (maximize and the tile fail with the watchers off). KZones writes plain geometry and a
zone number, so it takes the same path, but it is not installed in the nest.

The flags are read as KWin 6 has them: `maximizeMode`, `tile`, `fullScreen`. Until 2026-12
`isPlaneWindow` and `spotWorthy` read `maximizedHorizontally` and `maximizedVertically`, which are
KDecoration's names and undefined on a KWin window, so a maximized window counted as a free one
there (the frame authority reverted KWin's moves of it, the spot book recorded and restored its
maximized rectangle). Fullscreen's flip was not watched (`fullScreenChanged`), so a video left
fullscreen after a slide came back at its old screen spot. And the effect watched the windows
before it read the saved view (`ViewX`): every spot sampled at load was off by that view, so
after a reload a window maximized and restored without a move between went that far away; the
view is read first now and every activity's target laid out before the windows are watched.

## Bookmarks

Nine saved views, slot 1 to 9. Ctrl+digit in the open canvas stores where the
camera is looking - or, in a flight, where it is going - and how far out;
Alt+digit flies back with `camGo` on the same spring as every other flight
(`bookmarkSet`, `bookmarkGo`). Bare digits stay the cluster jump.

The global actions `Canvas Bookmark N` and `Canvas Save Bookmark N` (no default
chord, System Settings > Shortcuts > KWin) do the same open, and work closed:
`bookmarkSetAnywhere` keeps the desk as it is, the target of the screen the pointer
is on at zoom 1, and `bookmarkGoAnywhere` goes the way the map widget's click on the
ground does (`mapGo`): a slide at 1:1 that puts the bookmark's middle at the middle
of the pointer's screen, and the far fly when that is wholly off the screen. A
bookmark saved zoomed out is gone to at 1:1 about its middle. The debug verbs
`bookmark set N` / `bookmark go N` take the same path. The slots are JSON in the hidden `Bookmarks`
knob, loaded at startup, so they survive a restart; `state` reports `bookmarks=`
(how many are held). Scenario `145` pins the flight, an empty slot, the config
write, the real keys and the closed save, slide, fly and zoomed-out landing.

## Where windows were: the spot book

A login, a reboot or an app's restart opens its windows where KWin, a script (Remember Window
Positions) or the app puts them, and all three put them on the screen: none of them knows the plane.
Remember Window Positions keeps real coordinates as an app closes, which is the screen spot it was
closed at, and nothing at all for the windows a logout or a reboot takes down. So after a login
the layout lay piled on one monitor, every cluster gone: the maintainer's report, 2026-11-16.

**The book.** `WindowSpots` holds, per app (`appKey`: the desktop file, else the class), up to eight
records `{ c caption, x, y (the plane spot), w, h, a activity, t }`, for at most 48 apps (the
oldest with no window open go first; `Logic.spotTrim`). Each window open now owns one record and
writes into it (`spotOwner`, `spotNote`): a few seconds after the first frame change of a burst
(`spotTimer`, from `frameChanged`), and once more as the window closes (`spotRelease`, written at
once, since a logout takes the effect down with the windows). What is written is the plane spot:
`planeSpot` closed, the entry open, nothing mid-slide (the real frames trail the camera there), and
nothing for a window a hand holds or KWin keeps in screen coordinates (maximized, tiled,
fullscreen); a minimized window keeps its spot. A snapshot that changed nothing writes nothing.

**Which windows.** Only an app's own top-level windows have spots (`Logic.spotKind`): not a
dialog, a utility, a splash, a window over another (transient, modal), nor a game (`isGameWindow`:
fullscreen, or a Steam game's class). KWin puts a dialog over its owner, and a game places itself.
An app made of nothing but such windows (a widget's settings dialog, a password prompt, a portal's
file chooser) otherwise starts afresh each time it shows one, and went back to wherever the last
one had been.

**Putting back, at a login only.** An app *starts* when a window of it appears and no other window
of it is open; the windows that follow within 15 s are part of the start (a browser restoring five
windows). A starting app's windows are put back only while a login brings the apps back: the first
90 s after the effect loads (`spotLoginMs`; the owner's last four logins brought their apps back 7
to 84 s after KWin started), judged as each window appears (`restoreSpot`, run by the new-window
clock 900 ms later, so after Remember Window Positions has moved it). A running app's next window
is a new one, and so is one the hand has just asked for: a press of a button, or a launcher or
menu taking the keys, in the 10 s before it (`deskTouchedAt`; scenario `232`). Only the last
session's windows are candidates (`Logic.lastSessionSpots`): a record carries `o` while its window
is open, so a reset leaves the mark behind, and a logout's closes all fall in the book's last 30 s.
Of those not owned by an open window, `Logic.spotMatch` takes the same caption first, then the same
size (within 8 px), then the same activity, the latest among equals. When neither caption nor size
matches it takes an app's only record, and none out of several: until 2026-12-23 it took the
latest of any age, a popup's included, and the window went off the screen to a spot never its own.
The record is projected like every plane spot (`projectEntry`, so separate cameras park it when no
frame holds it). A window put back off the screen stays there and the camera stays where it was
left: the layout comes back around it. A starting app's spot comes before its home, and a window
put back is not then centred by `NewWindowsInView`. The canvas open at the start, a maximized or
tiled window and a float are left as they open.

**Held there.** Another restorer runs after the canvas's. Remember Window Positions moves a
one-window app's window once more a second after it appears (a backup try, its `restoreTimer` at
1000 ms; the canvas's restore runs at 900 ms), and
a browser's windows about 26 s after (its "perfect list" apps get 12 tries of a second, doubled by
its login boost, then a fallback 2 s later), each to the screen spot it kept as the app last
closed. On the plane that is somewhere else, and the move is neither a hand nor KWin's rule, so
`classifyFrame` adopted it and the login's layout came apart again (the owner, 2026-12-03:
"the window position remember is thoroughly broken"; the session before had ended in a hard reset,
so the script's spots were older still). A window put back is held for `spotHoldMs` (45 s):
`Logic.holdStep` puts back any move of its place the canvas did not write, onto the screen or off
it, with a new size too (the size is the app's), up to `spotHoldCap` (6) times, so a rule that
forces a place still wins. A hand on the window or a state KWin keeps (maximized, tiled,
fullscreen, minimized) is the user taking it, and ends the hold at its next frame change; a flip
of the maximized, tiled or fullscreen flag ends it at once (`stateFlipped`). Two moves end it
rather than meet it (`Logic.holdYields`): a frame that fills the window's maximize area or a
monitor across or down from its edge (KWin applies a maximize's geometry before it flips the flag,
so the hold put the maximized size back at the held spot), and KWin rescuing the window from a
monitor that went. With `FollowActivation` off, KDE pulling the activated window in ends it too
(`classifyFrame`). A KWin pull is put back as ever but not counted as another restorer's.
`state` counts the held moves (`held=`), and once the holds are over (`spotLoginMs` + `spotHoldMs` after the effect loads) the
effect writes one journal line whatever the Perf knob, "kwin-canvas spots: a login put back N
windows, held M moves by another restorer (app M), book K spots", which `doctor`'s `spots` line
repeats.

**What the book keeps.** A float (`onAllDesktops`) writes no record: it rides the screen and is
never put back, so its record could only stand in for another of the app's windows at a spot that
was never theirs. A record's `t` is when its window was last seen, as it closes too, moved or not:
a window that stood still all day kept its morning `t`, and the trim took it for the app's oldest
record. And the trim drops a record that repeats a newer or an owned one (`Logic.spotSame`: the
same caption, size and activity within 32 px): the owner's Brave held eight records of which seven
were popups, two sign-in windows at one spot among them.

**A new window opens in front of you.** Everything else is placed by one rule
(`NewWindowsInView`, `placeInFront`): the middle of the monitor under the pointer, less its panels,
stepped 32 px off a window whose corner is there (`Logic.frontSpot`). It is written as the window
is added, before its first paint, then again 900 ms later if the window has taken another size, and
held like a login's window for 16 s (30 s in the first two and a half minutes, the script's login
boost), at most three times, so a shortcut that moves a window gets through on its insisting; the
hold ends when the overview opens, where the hand decides, and when the canvas itself sizes the
window (the client commits a size late, and that read as somebody else's move: the hold undid the
canvas's own arranging, up to three times a window). KZones putting the window in a zone ends it
too (it sets `zone` on the window before it writes the frame). The
state's `front=` counts the windows and `frontheld=` the moves put back. Left alone: a dialog or
any window over another, a game, a maximized, tiled or fullscreen window, a float, an app with a
home, another activity's window, and one that appears under a held button (a torn-off tab is in the
hand). In the open overview only the old rescue runs. Before 2026-12-23 KWin's placement stood and
only a window wholly off every monitor was brought in, so one that Remember Window Positions put
half on a monitor or on the other one stayed: the owner's journal has Brave moved by -1320,1019
3 ms after it opened, "random places instead of in front of me every single time". Scenario `212`.
The first build put a restarted
app's window back at any time and slid the desk after it when it was off the screen; on
2026-11-19 the owner asked why new windows opened at random places: a widget's settings dialog,
an app of one window, had gone back to where the last one stood and taken the desk 2615 px away
907 ms after it appeared (the new-window clock).

**The camera.** A plane spot means nothing without the camera that maps it to the screen, and
`ViewX`/`ViewY` were written only by the overview's commit: a slide, a fly, a bookmark or the map's
go on the closed desktop moved the camera without writing it, so a login came back at the last
overview's camera with every window shifted by the slides since (scenario `231` read the camera
going back from (4273, -224) to (0, 0) across a reload). `endSlide` now writes it too
(`persistView`, two seconds after the last landing, since a held pan key lands many times a second,
and after the canvas closes when it opened in between).

`RestoreSpots` (on) turns the putting back and the writing off; the nest seeds it off, as it does the
motion knobs, so a scenario never finds windows where an earlier one left them. `state` reports
`spots=` (records held), `restored=` (windows put back this session), `held=` (their moves put back) and `restoring=` (1 while a
login's apps may be put back). Scenario `231`: a parked window's spot in the book, the effect
reloaded as at a login (the camera as the closed desk left it, the window put back and not flown
to), the window held there against a script's moves (off the screen to off it, onto it, three
running, and with a new size) and let go once it was maximized and back, a running app's second
window left alone, a dialog given no spot, the knob off, once the login is over an app opened again
on the screen, not at its spot, with the desk where it was, and the login's journal line.

## Next

- Snap `zoom` to 1 with a short animation on the plain `commit` paths that
  still skip the flight (the debug command, a stale click's second commit).
- Drawing limits: a drawn sheet boundary that only grows, and `ZoomMin` from
  it rather than a constant.
- Auto-pan when dragging a window to the screen edge at 1:1. The move is
  KWin's; the effect can watch `Window.move` and shift the plane on a timer.
- Cluster gestures beyond the badge: dragging the web's lines to move the
  cluster conflicts with the windows' own drags in Qt's handler
  arbitration (the badge is the reliable handle), so the web drag stays
  out until the arbitration can be scoped to the gaps.
- Float at 1:1 beyond the slide: a floating window kept on screen during
  KWin's own window-move animations, and a home the pin returns to across
  sessions.
- A distance-proportional slide duration read the run-order invariants
  wrong; the fixed PanDuration stands until the slide's timing can change
  without the chained steps depending on it.
