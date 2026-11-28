# Installing kwin-canvas

For KDE Plasma 6 on Wayland. Tested on Plasma 6.8. Nothing is compiled
except the optional pass-through plugin: the effect, the ground wallpaper,
the three applets (toggle, decor glyphs, map) and the window decoration are
QML packages, and the CLI is a shell script.

## Try it without touching your desktop

From a checkout, a nested KWin opens as a window with the effect inside it:

```bash
git clone https://gitlab.com/ritwick7/kwin-canvas.git   # the fork; upstream is github.com/aaronsb/kwin-canvas
cd kwin-canvas
make deps      # lists anything missing and the pacman line to install it
make play      # nested KWin with five sample apps, canvas open
```

Inside that window: Ctrl+Alt+Space steps out to the overworld and back in,
Esc cancels, wheel over the ground zooms, drag the ground to pan, drag a
window's title bar to move it, double-click a title bar to enter that
window's location. `make nest-down` closes it.

## Install for real

### On Arch, from the AUR

Upstream's latest release is packaged on the AUR; this fork's additions are
not in it yet — install them from the checkout below.

```bash
yay -S kwin-canvas
```

The package puts the QML packages under `/usr/share` and the
`kwin-canvas` CLI in `/usr/bin`. Then enable the
effect as in step 3 below, or tick **Canvas** in Desktop Effects. After an
upgrade, log out and in once: KWin keeps the version it compiled at login.

### From the release tarballs

1. Download `kwin-canvas-0.4.0.kwineffect.tar.gz` from
   https://github.com/aaronsb/kwin-canvas/releases/latest — upstream's
   release, without this fork's additions. For those, install from the
   checkout instead.
   The wallpaper and applet tarballs are optional; see "The ground
   wallpaper" and "The panel applet" below.
2. Install the effect as a user package:

   ```bash
   kpackagetool6 --type KWin/Effect --install kwin-canvas-0.4.0.kwineffect.tar.gz
   ```

   To update later, replace `--install` with `--upgrade`.
3. Enable it: System Settings → Desktop Effects, search for **Canvas**, tick
   it, Apply. Or from a terminal:

   ```bash
   kwriteconfig6 --file kwinrc --group Plugins --key kwin-canvasEnabled true
   qdbus6 org.kde.KWin /Effects org.kde.kwin.Effects.loadEffect kwin-canvas
   ```

   The config line keeps it enabled across logins; the D-Bus call loads it
   into the running KWin. KWin's plain `reconfigure` does not load a newly
   enabled effect. Check with:

   ```bash
   qdbus6 org.kde.KWin /Effects org.kde.kwin.Effects.isEffectLoaded kwin-canvas
   ```

4. Press **Meta+Ctrl+Alt+Space**. The overworld opens at 1:1 over your
   windows; wheel over the ground to zoom out. Press **Esc** to close it
   again without changing anything.

### From a checkout

```bash
./configure.sh install    # the packages into ~/.local/share, the CLI into ~/.local/bin, then step 3
./configure.sh status     # what is installed, enabled and loaded
```

`configure.sh` is a short front for the Makefile: `make install enable` is
the same thing, and `make` alone lists every target.

### As a distro package

`make install-system DESTDIR=...` copies the six packages into
`/usr/share/kwin/effects`, `/usr/share/plasma/wallpapers`,
`/usr/share/plasma/plasmoids` (the three applets) and
`/usr/share/kwin/decorations` under that root, the same places
`kpackagetool6 --global` uses, and the CLI into `/usr/bin`, with no session
calls. `make dist` makes one tarball per package for `kpackagetool6` or the
KDE Store.
`make pkgbuild` writes `dist/PKGBUILD` for the AUR from
`packaging/PKGBUILD.in`, plus `dist/passthrough/PKGBUILD` for the plugin,
and `make aur` and `make aur-passthrough` publish them after `make release-publish`
has put the tag on GitHub. Users then enable the effect
in Desktop Effects or with step 3's D-Bus call. KWin keeps the version it
compiled at login, so an upgrade takes effect at the next login; the package
says so after installing.

### The pass-through plugin

Optional. With it, the open canvas is a live desktop: the pointer over a
window's client area and every key reach the real windows. On Arch:

```bash
yay -S kwin-canvas-passthrough
```

From a checkout, with KWin's headers, cmake and extra-cmake-modules installed:

```bash
make plugin                              # build/plugin/bin/kwin/plugins/kwin_canvas_passthrough.so
sudo make plugin-install-system          # into /usr/lib/qt6/plugins/kwin/plugins
make plugin-status                       # built, installed, and whether the running KWin answers
```

KWin loads binary plugins at login and only when they were built for the running KWin version, so log out and in after installing, and rebuild the package after a KWin upgrade. The canvas asks the plugin over D-Bus each time it opens; when there is no answer, the open canvas is a navigation view and its own keys, Esc included, work. Nothing else changes.

## First use

There are two places to be. A **location** is your desktop as it is now: an
activity's screens at 1:1, the canvas closed, stock Plasma. The
**overworld** is the open canvas: every window live on the plane, each
activity as a group of monitor frames with its wallpaper inside.

- **Meta+Ctrl+Alt+Space** steps out to the overworld. It opens at 1:1 on
  your current viewport, so nothing looks different until you move; wheel
  over the ground to zoom out, drag the ground to pan. Nothing moves until
  you step in.
- **Meta+Ctrl+Alt+Space** again, or **Enter**, steps in: you enter the
  location under the screen centre. Every window goes where you put it on
  the plane, and the frames decide what each screen shows in each activity.
  If the screen centre is over another activity's frame, you switch to that
  activity. With one activity there is one group of frames; add more from a
  frame tag's plus button or in System Settings → Activities.
- **Esc** goes back to where you were and leaves every window where it was.
  With the pass-through plugin loaded, keys belong to the focused window,
  Esc included; use the chord, the toolbar's **Cancel**, or the CLI.
- Windows you drag outside every frame are off-screen in every location.
  Step out again to find them, or activate them from the task manager and
  the plane pans to them.
- **Fallback from a terminal**, even a virtual terminal (Ctrl+Alt+F3):
  `kwin-canvas exit` steps into the location under the screen centre and
  `kwin-canvas cancel` goes back; `kwin-canvas status` says whether the
  effect is loaded and the plugin answers.
- **The panel applet**: add the **Canvas** widget to a panel for a button
  that steps out and back in.
- **Toggle from a script**: `kwin-canvas toggle` steps out or in from
  anything that can run a command, a key daemon or a launcher included.

The toolbar at the top of the primary display has the same actions (**Enter**
and **Cancel** among them), a help button listing every control, and a
settings menu.

## Make it yours

All of it is reassignable in System Settings:

| What | Where |
|---|---|
| Meta+Ctrl+Alt+Space and the other chords | Shortcuts → KWin, the entries starting with "Canvas" |
| A hot corner or edge that opens it | Screen Edges → pick **Canvas** for a corner |
| Keys inside the canvas, mouse gestures, opening view, toolbar position and shape | Desktop Effects → Canvas → configure |

Every setting applies when you press Apply. The global chords are the
defaults the effect registers once: rebind them under Shortcuts → KWin, and
know that KDE registers its own actions first, so a chord KDE already holds
(Alt+Tab, Meta+Alt+arrows) never reaches the canvas until KDE's action is
unbound - `kwin-canvas setup` offers to take each such chord over, and
`kwin-canvas doctor` names them. A new `main.qml` (an update from the
checkout) is loaded at the next login, nothing sooner.

## Start in the overworld at login

Two ways, pick one:

1. The **AutoActivate** effect setting (Desktop Effects → Canvas →
   configure, or `kwriteconfig6 --file kwinrc --group Effect-kwin-canvas
   --key AutoActivate true`) opens the canvas as soon as the effect loads.
   That is at login, and also the moment the effect is turned on in a live
   session.
2. An autostart entry that runs the CLI. Save this as
   `~/.config/autostart/kwin-canvas.desktop`:

   ```ini
   [Desktop Entry]
   Type=Application
   Name=Canvas overworld
   Comment=Step out to the kwin-canvas overworld at login
   Exec=kwin-canvas open
   Icon=view-grid
   X-KDE-autostart-after=panel
   OnlyShowIn=KDE;
   ```

   Autostart entries can run before KWin has loaded the effect, so
   `kwin-canvas open` polls for the effect every half second for up to ten
   seconds and sends the command once it is there. The CLI must be on PATH:
   `/usr/bin` from the package, `~/.local/bin` from `make install`.

## The ground wallpaper

Optional. `kwin-canvas-ground` is a wallpaper plugin that draws the canvas
grid at 1:1 and scrolls it as you pan, so the desktop itself shows where you
are on the plane. Install it and pick **Canvas Ground** in Desktop Settings:

```bash
kpackagetool6 --type Plasma/Wallpaper --install kwin-canvas-ground-0.4.0.tar.gz
```

Without it, your normal wallpaper stays, and the frames in the canvas show
it.

## The panel applet

Optional. `kwin-canvas-toggle` is a Plasma applet: one panel button that
fires the Toggle Canvas chord, so a click steps out to the overworld and
another steps back in. Install it and add **Canvas** to a panel from Add
Widgets:

```bash
kpackagetool6 --type Plasma/Applet --install kwin-canvas-toggle-0.4.0.tar.gz
```

It invokes the chord by name through kglobalaccel, so it follows a
rebinding in System Settings. Two more applets come with it: **Canvas
Decor** (`org.kde.kwin.canvas.decor`) shows the focused window's glyphs in
the panel in the decoration's language, and **Canvas Map** is below. The
**Canvas** window decoration (`kwin-canvas-decoration`, Window Decorations
in System Settings) is the same five glyphs as a title bar.

## The map widget

Optional, and it needs the pass-through plugin. **Canvas Map**
(`org.kde.kwin.canvas.map`) is the canvas's map as a widget: every cluster
and window, the activities' frames and where the screen is on the plane,
live, with the canvas closed. The empty ground between clusters is drawn
squeezed, so every cluster is legible however far apart they sit (a toggle
draws it to scale). Add it to the desktop or to a panel from Add Widgets.

- **In a panel** it is a button per cluster, numbered as the canvas's digit
  keys number them, with its windows' icons; a click goes there, the wheel
  steps through them, and the map button opens the full map.
- **On the map**, a click on a window goes to it, a drag moves it on the
  plane (into another cluster too), a middle click brings it here, and a
  right click offers minimize, keep above and close; minimized windows sit
  in a tray along the map's foot. A click on a cluster's
  label goes to the cluster, a click on the ground brings that spot to the
  middle of the screen, a drag of the screen's frame moves the desk, and the
  wheel zooms the map. Typing searches; the arrows and Enter go.
- **Live pictures** of the windows show while the map is open (a screencast
  each, needing `kpipewire`), never while a game has the focus and never for
  a window hidden from capture. The widget's settings turn them off.

Without the plugin it says so instead of drawing. An action that needs a
newer plugin than the one KWin loaded says so too (`kwin-canvas fix-plugin`,
then log in again).

## Known limits

The short list: the monitor frames reproduce KDE's display arrangement and
never change it; every frame shows the current activity's wallpaper; without
the pass-through plugin the overworld is a navigation view; X11 windows
cannot be placed beyond about ±32k pixels. The full list, kept with the
model, is [architecture.md → Known limits](architecture.md#known-limits).

## Turn it off or remove it

Untick **Canvas** in Desktop Effects to turn it off. To remove everything
`make install` put in place, `./configure.sh uninstall` from the checkout
(it names the two root-owned parts it cannot remove); the same by hand:

```bash
kwriteconfig6 --file kwinrc --group Plugins --key kwin-canvasEnabled false
qdbus6 org.kde.KWin /Effects org.kde.kwin.Effects.unloadEffect kwin-canvas
kpackagetool6 --type KWin/Effect --remove kwin-canvas
kpackagetool6 --type Plasma/Wallpaper --remove kwin-canvas-ground
kpackagetool6 --type Plasma/Applet --remove org.kde.kwin.canvas.toggle
kpackagetool6 --type Plasma/Applet --remove org.kde.kwin.canvas.decor
kpackagetool6 --type Plasma/Applet --remove org.kde.kwin.canvas.map
rm -rf ~/.local/share/kwin/decorations/kwin-canvas-decoration   # pick another decoration first
rm -f ~/.local/bin/kwin-canvas ~/.config/autostart/kwin-canvas-plugincheck.desktop
kwin-canvas plugin-hook remove       # only if you installed the pacman hook; before the CLI goes
sudo rm /usr/lib/qt6/plugins/kwin/plugins/kwin_canvas_passthrough.so   # the plugin, if installed
```

Windows that were off-screen when you disabled it stay off-screen. Bring
them back with the task manager, or Meta+drag them from the edge.
