#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Ritwick Verma <verma1997@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
# PreToolUse(Bash) guard for kwin-canvas. AGENTS.md rule 1: never test in the live session.
# Reads the hook JSON on stdin, exits 2 (stderr goes to Claude) when a command would drive,
# install into, reload or capture the user's live KWin/Plasma session, or publish a release.
# Allowed: everything that stays in the nested KWin (make test/play/demo/golden/nest-*,
# dev/nest.sh, or a command whose DBUS_SESSION_BUS_ADDRESS / WAYLAND_DISPLAY points at a nest).
# A check that times out or fails blocks too. A speed bump against mistakes, not a sandbox:
# writing a script and running it, python -c code and base64 | bash go past it.
# Escape hatch for the user, not the agent: start Claude with KWIN_CANVAS_ALLOW_LIVE=1.
# Tests: bash .claude/hooks/test-guard-bash.sh
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=SCRIPTDIR/lib-cmd.sh
source "$HERE/lib-cmd.sh"
guard_budget "${GUARD_BUDGET_S:-8}"
guard_read_input
[ "${KWIN_CANVAS_ALLOW_LIVE:-}" = 1 ] && exit 0
cd "$GUARD_CWD" 2>/dev/null || true

block() {
    {
        echo "BLOCKED (kwin-canvas AGENTS.md rule 1, never test in the live session): $1"
        echo "  command segment: $2"
        echo "  Use the nested KWin instead: make play | make nest-cmd CMD=state | make nest-shot | NEST_VIRTUAL=1 make test ARGS=NAME | make nest-reload."
        echo "  If the user asked for the live session in this message, they can start Claude with KWIN_CANVAS_ALLOW_LIVE=1."
    } >&2
    exit 2
}

# Claude itself was started inside a nest: everything it runs talks to that nest.
session_nested=0
[ -n "${NEST_NAME:-}${NEST_DBUS:-}" ] && session_nested=1

# A bus or display that is the nest's, not the live session's (/run/user/UID/bus, wayland-0).
nest_env() {
    case "$1" in
    DBUS_SESSION_BUS_ADDRESS=*)
        [[ ${1#*=} =~ ^unix:path=/run/user/[0-9]+/bus$ ]] && return 1
        [ -n "${1#*=}" ]
        ;;
    WAYLAND_DISPLAY=*)
        [[ ${1#*=} =~ ^(wayland-[0-9]+|/run/user/[0-9]+/wayland-[0-9]+)?$ ]] && return 1
        return 0
        ;;
    *) return 1 ;;
    esac
}

live_make='install|uninstall|install-system|uninstall-system|plugin-install-system|reload|hot|enable|disable|status|plugin-status|deps-install'
publish_make='release|aur|aur-passthrough'
live_files='\.config/(kwinrc|kglobalshortcutsrc|plasma-org\.kde[^ ]*)|\.local/share/(kwin|plasma)/|\.local/bin/kwin-canvas'

while IFS= read -r seg; do
    [ -n "$seg" ] || continue
    parse_seg "$seg"
    nested=$session_nested
    for e in "${SEG_ENV[@]+"${SEG_ENV[@]}"}"; do
        if nest_env "$e"; then
            nested=1
            [ -z "$PROG" ] && session_nested=1 # export DBUS_SESSION_BUS_ADDRESS=<the nest's bus>
        fi
    done
    # before the program check: `exec 3>~/.config/kwinrc` has no program
    for f in "${SEG_REDIR[@]+"${SEG_REDIR[@]}"}"; do
        [[ $f =~ $live_files ]] && block "a redirect writes the live KWin/Plasma configuration or packages" "$seg"
    done
    [ -n "$PROG" ] || continue
    lc_unchecked && block "$LC_REASON" "$seg"
    case "$PROG" in
    make | just)
        [ "$SEG_OPAQUE" = 1 ] && block "$PROG targets that are not literal words (a \$variable, brace, xargs) cannot be checked" "$seg"
        for a in "${ARGS[@]+"${ARGS[@]}"}"; do
            [[ $a =~ ^($live_make)$ ]] && block "make $a touches the live session" "$seg"
            [[ $a =~ ^($publish_make)$ ]] && block "make $a publishes a release; the owner does that" "$seg"
        done
        ;;
    configure.sh)
        has_arg install uninstall enable disable status exit && block "configure.sh touches the live session" "$seg"
        ;;
    kwin-canvas)
        [ "$nested" = 1 ] || has_arg --help -h help --version || block "the kwin-canvas CLI drives the live session's debug channel" "$seg"
        ;;
    spectacle | grim | grimshot | slurp | wf-recorder | wl-screenrec | gpu-screen-recorder | kooha | obs | scrot | maim | flameshot | xwd)
        [ "$nested" = 1 ] || block "$PROG captures the live desktop" "$seg"
        ;;
    import)
        has_arg -window && { [ "$nested" = 1 ] || block "import -window captures the live desktop" "$seg"; }
        ;;
    ffmpeg | gst-launch-1.0 | gst-launch)
        if printf '%s' "$seg" | grep -qE 'x11grab|kmsgrab|pipewire|wayland|gdigrab'; then
            [ "$nested" = 1 ] || block "$PROG is recording the live desktop" "$seg"
        fi
        ;;
    qdbus | qdbus6 | qdbus-qt6 | qdbus-qt5 | gdbus | dbus-send | busctl)
        if printf '%s' "$seg" | grep -qE 'org\.kde\.(KWin|plasmashell|kglobalaccel)'; then
            [ "$nested" = 1 ] || block "$PROG talks to the live KWin/plasmashell bus" "$seg"
        fi
        ;;
    kwriteconfig5 | kwriteconfig6)
        if printf '%s' "$seg" | grep -qE 'kwinrc|kglobalshortcutsrc|plasma-org\.kde'; then
            [ "$nested" = 1 ] || block "$PROG edits the live KWin/Plasma configuration" "$seg"
        fi
        ;;
    cp | mv | ln | rm | tee | sed | install | rsync)
        printf '%s' "${ARGS[*]+"${ARGS[*]}"}" | grep -qE "$live_files" && block "$PROG writes the live KWin/Plasma configuration or packages" "$seg"
        ;;
    kpackagetool5 | kpackagetool6)
        has_arg --install -i --upgrade -u --remove -r && block "kpackagetool changes the live user packages" "$seg"
        ;;
    kwin_wayland | kwin_wayland_wrapper | kwin_x11 | plasmashell)
        has_arg --replace && block "$PROG --replace restarts the live session shell" "$seg"
        ;;
    kquitapp | kquitapp5 | kquitapp6)
        block "kquitapp stops a live session process" "$seg"
        ;;
    pkill | killall)
        printf '%s' "${ARGS[*]+"${ARGS[*]}"}" | grep -qE 'kwin|plasmashell' && block "$PROG would hit the live KWin/plasmashell too" "$seg"
        ;;
    systemctl)
        if has_arg restart stop start reload kill try-restart reload-or-restart && printf '%s' "$seg" | grep -qE 'plasma|kwin'; then
            block "systemctl would restart the live Plasma/KWin session" "$seg"
        fi
        ;;
    esac
done < <(printf '%s\n' "$GUARD_CMD" | all_segments)
exit 0
