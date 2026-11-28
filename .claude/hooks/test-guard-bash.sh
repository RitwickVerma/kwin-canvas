#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Ritwick Verma <verma1997@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
# Feeds guard-bash.sh dangerous and benign commands as hook JSON and checks the exit code
# (2 = blocked, 0 = allowed). GUARD=path tests another copy (the mutation check uses that).
# "orig" marks a command the 2026-10-23 guard let through. Exit 0 when every case passes.
# shellcheck disable=SC2016 # the cases are literal command lines
set -uo pipefail
unset KWIN_CANVAS_ALLOW_LIVE NEST_NAME NEST_DBUS
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GUARD=${GUARD:-$HERE/guard-bash.sh}
command -v jq >/dev/null 2>&1 || { echo "test-guard-bash: needs jq"; exit 2; }
fx=$(mktemp -d)
trap 'rm -rf "$fx"' EXIT
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
for d in m f; do
    if ! { git init -q -b main "$fx/$d" && git -C "$fx/$d" commit -q --allow-empty -m init; }; then
        echo "fixture setup failed"
        exit 2
    fi
done
git -C "$fx/f" checkout -q -b feature || exit 2

pass=0 fail=0
t() { # t 2|0 on-default|on-feature CMD
    local want=$1 dir=$fx/m got
    [ "$2" = on-feature ] && dir=$fx/f
    jq -n --arg c "$3" --arg d "$dir" '{tool_input: {command: $c}, cwd: $d}' | bash "$GUARD" >/dev/null 2>&1
    got=$?
    if [ "$got" = "$want" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL want exit %s got %s (%s): %s\n' "$want" "$got" "$2" "$3"; fi
}
B() { t 2 "$@"; }
A() { t 0 "$@"; }

B on-feature 'make hot'
B on-feature 'make -C . reload'
B on-feature 'make release'                                                   # orig: publishing was not covered
B on-feature 'make plugin-install-system'                                      # orig: target added since
B on-feature './configure.sh enable'
B on-feature 'tools/kwin-canvas open'
B on-feature 'NEST_VIRTUAL=1 tools/kwin-canvas open'                          # orig: any NEST_*= counted as nested
B on-feature 'echo dev/nest.sh; tools/kwin-canvas open'                       # orig: mentioning nest.sh counted as nested
B on-feature 'DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus tools/kwin-canvas open'   # orig: the live bus
B on-feature 'qdbus6 org.kde.KWin /KWin reconfigure'
B on-feature 'qdbus6 "org.kde.KWin" /KWin reconfigure'                        # orig: quoted service name blanked
B on-feature 'busctl --user call org.kde.KWin /Scripting org.kde.kwin.Scripting start'
B on-feature 'spectacle -b -n -o /tmp/s.png'
B on-feature 'ffmpeg -f "kmsgrab" -i - out.mp4'                               # orig
B on-feature 'kwriteconfig6 --file "kwinrc" --group Plugins --key canvasEnabled true'   # orig
B on-feature 'cp build/kwinrc ~/.config/kwinrc'                               # orig
B on-feature 'echo x > ~/.config/kwinrc'                                      # orig
B on-feature 'kpackagetool6 -t KWin/Effect -i effect'
B on-feature 'kwin_wayland --replace &'
B on-feature 'pkill -f kwin_wayland'                                          # orig
B on-feature 'systemctl --user restart plasma-plasmashell.service'
B on-feature 'bash -c "make hot"'
B on-feature 'timeout 5 tools/kwin-canvas state'                              # orig
B on-feature "echo 'make enable' | sh"                                        # orig

A on-feature 'make play'
A on-feature 'NEST_VIRTUAL=1 make test ARGS=zoom'
A on-feature 'make lint unit'
A on-feature 'make nest-cmd CMD=state'
A on-feature 'dev/nest.sh run kwin-canvas open'
A on-feature 'DBUS_SESSION_BUS_ADDRESS=$(cat "$XDG_RUNTIME_DIR/kwin-canvas-nest-test/bus") tools/kwin-canvas state'
A on-feature 'export DBUS_SESSION_BUS_ADDRESS=unix:path=/tmp/nest/bus; tools/kwin-canvas state'
A on-feature 'WAYLAND_DISPLAY=wayland-test spectacle -b -n -o build/s.png'
A on-feature './configure.sh try'                                             # orig blocked it: try is make play
A on-feature 'tools/kwin-canvas --help'
A on-feature 'git commit -m "make hot no longer needs a KWin restart; qdbus6 org.kde.KWin is not touched"'
A on-feature 'grep -rn "org.kde.KWin" effect/'
A on-feature 'cat ~/.config/kwinrc'
A on-feature 'ls # make hot'

# F<n>: let through by the 2026-11-27 guard (MR !19 review, finding n). GUARD=<that copy> fails each.
B on-feature 'exec 3>~/.config/kwinrc'                                        # F7: a redirect with no program
B on-feature '$(echo qdbus6) org.kde.KWin /KWin reconfigure'                  # F6
B on-feature 'eval eval eval eval eval make hot'                              # F6
B on-feature 'echo hot | xargs make'                                          # F6
B on-feature 'make {hot,}'                                                    # F6
B on-feature "\$'\\x71dbus6' org.kde.KWin /KWin reconfigure"
big=$(for i in $(seq 300); do printf 'V%d=x; ' "$i"; done; echo ls)
GUARD_BUDGET_S=0.05 B on-feature "$big"                                       # F1: past its budget it blocks
A on-feature "$big"
A on-feature 'make play lint'

echo "guard-bash tests: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
