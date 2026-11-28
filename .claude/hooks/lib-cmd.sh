#!/usr/bin/env bash
# Vendored unedited into each repo as .claude/hooks/lib-cmd.sh with lib-parse.sh and lib-git.sh
# (which it sources); every copy is byte-identical. Canonical copy: Hermes skill quality-bar,
# scripts/agent-hooks/ (with test-lib-cmd.sh). Change it there, run its tests, then re-vendor to
# every repo. Never edit a vendored copy.
#
# Shared helpers for .claude/hooks/guard-bash.sh. Sourced, never run. Bash 3.2 compatible (no
# associative arrays), POSIX awk (mawk and gawk).
#
# A speed bump against an agent's mistakes, not a sandbox. Out of scope by design: writing a
# script and then running it, python -c / node -e code (only its quoted strings are looked at),
# base64 | bash, crontab, and anything set outside the command. Branch protection is the control.
# What it cannot read literally it blocks: a program name that is a $variable, $( ), backtick,
# brace or ANSI-C escape, and commands nested more than 4 levels deep.
#
# guard_budget      guard_budget SECONDS, first thing in a guard: re-runs the guard in a child under
#                   a deadline. A timeout, crash or any exit other than 0/2 blocks (fail closed).
# guard_read_input  reads the hook JSON on stdin; sets GUARD_CMD and GUARD_CWD. Exits 0 when
#                   there is no command, exits 2 (blocks) when the JSON cannot be read.
# cmd_segments      stdin: a shell command line. One simple command per line, split on unquoted
#                   ; & && || | ( ) $( ) <( ) and backticks (also inside double quotes). Quotes are
#                   removed with their words kept whole (inner spaces/newlines encoded), so a
#                   commit message cannot trip a rule and a quoted program name cannot dodge one.
#                   Comments dropped; heredoc/here-string bodies and redirects carried as marked
#                   words for parse_seg. Marks words it cannot read literally (brace expansion,
#                   ANSI-C NUL/\u/\c) and segments whose assignments may not run (after && ||,
#                   in a pipeline, ( ), $( ), or in the background).
# all_segments      cmd_segments, plus (up to 4 levels deep) the commands inside bash -c, eval,
#                   heredocs or pipes fed to a shell, ssh remote commands, alias/trap/watch/
#                   find -exec/tmux/parallel strings, and quoted strings in python -c / node -e
#                   code. Substitutes $NAME / ${NAME} assigned unconditionally at top level earlier
#                   in the command; a conditional assignment, unset or read makes NAME unknown,
#                   so $NAME stays unexpanded (not literal). Follows cd, git config and GIT_DIR.
# parse_seg         sets SEG_ENV (NAME=value words), PROG (basename of the program after wrappers
#                   such as sudo/timeout/env/strace and runners such as bash/uv run/npx/python -m;
#                   "(opaque)" when it is not a literal word, "(too-deep)" past the depth limit),
#                   ARGS, SEG_OPAQUE (1: an argument is not literal, or xargs/parallel adds some),
#                   SEG_REDIR (output redirect targets), SEG_RIN (input redirects), SEG_STDIN,
#                   SEG_CWD (directory after a cd earlier in the command; "?" unknown), PAYLOADS.
# lc_unchecked      true (reason in LC_REASON) when PROG is "(opaque)" or "(too-deep)".
# has_arg           has_arg a b c: true when any ARGS element equals one of the words.
# lc_opt            lc_opt WORD --long MIN: WORD (before any =) abbreviates --long (argparse).
# lc_path           lc_path PATH: sets LC_PATH, absolute with /./ // .. resolved ("?/..." when the
#                   directory is unknown).
# lc_ssh_split      from ssh ARGS: LC_SSH_OPTS (-F -J -l -o -p), LC_SSH_DEST, LC_SSH_CMD.
# git_push_reason   protected-branch regex, cwd: prints why a `git push` hits a protected branch
#                   or auto-merges; returns 1 when PROG is not a push or the push is harmless.
# forge_reason      protected-branch regex, cwd: prints why a glab/gh/curl call merges an MR or
#                   runs a pipeline on a protected branch; returns 1 otherwise.

# shellcheck disable=SC2034 # LC_REASON, LC_SSH_* and the SEG_* results are read by the guards
LC_US=$'\037'  # a space or tab inside a quoted word
LC_NL=$'\036'  # a newline inside a quoted word
LC_IN=$'\035'  # word prefix: literal stdin (quoted heredoc, here-string)
LC_INX=$'\032' # word prefix: expanding heredoc body ($( ) in it runs)
LC_RD=$'\033'  # word prefix: output redirect target
LC_PI=$'\034'  # first word: stdin comes from a pipe
LC_OP=$'\031'  # word prefix: not a literal word (brace expansion, ANSI-C NUL/\u/\c)
LC_DL=$'\027'  # a literal $ (single-quoted or escaped), not an expansion
LC_RI=$'\026'  # word prefix: input redirect (<) source
LC_CD=$'\023'  # word: the segment may not run, or runs in a subshell
LC_MT=$'\030'  # word prefix: directory the segment runs in (all_segments)
LC_GC=$'\025'  # word prefix: git config KEY=VALUE set earlier in the command (all_segments)
LC_GD=$'\024'  # word prefix: GIT_DIR set earlier in the command (all_segments)
LC_VN=()
LC_VV=()
LC_VK=()
LC_GCFG=()
LC_CWD=""
LC_GITDIR=""
LC_LIBDIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=SCRIPTDIR/lib-parse.sh
source "$LC_LIBDIR/lib-parse.sh"
# shellcheck source=SCRIPTDIR/lib-git.sh
source "$LC_LIBDIR/lib-git.sh"

guard_budget() {
    [ -n "${LC_IN_BUDGET:-}" ] && return 0
    command -v timeout >/dev/null 2>&1 || return 0
    local input rc
    input=$(cat)
    printf '%s' "$input" | LC_IN_BUDGET=1 timeout -k 1 "$1" bash "$0"
    rc=$?
    case "$rc" in
    0 | 2) exit "$rc" ;;
    124 | 137) echo "guard-bash: the command is too complex to check within $1 s; split it into smaller commands" >&2 ;;
    *) echo "guard-bash: the check failed (exit $rc), so the command is blocked" >&2 ;;
    esac
    exit 2
}

guard_read_input() {
    local input
    input=$(cat)
    if command -v jq >/dev/null 2>&1; then
        GUARD_CMD=$(printf '%s' "$input" | jq -r '.tool_input.command // empty' 2>/dev/null) ||
            { echo "guard-bash: hook input is not JSON, command not checked" >&2; exit 2; }
        GUARD_CWD=$(printf '%s' "$input" | jq -r '.cwd // empty' 2>/dev/null)
    elif command -v python3 >/dev/null 2>&1; then
        GUARD_CMD=$(printf '%s' "$input" | python3 -c 'import json,sys; print((json.load(sys.stdin).get("tool_input") or {}).get("command") or "")' 2>/dev/null) ||
            { echo "guard-bash: hook input is not JSON, command not checked" >&2; exit 2; }
        GUARD_CWD=$(printf '%s' "$input" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("cwd") or "")' 2>/dev/null)
    else
        echo "guard-bash: neither jq nor python3 is installed, so the command cannot be checked; install jq" >&2
        exit 2
    fi
    [ -n "$GUARD_CMD" ] || exit 0
    [ -n "$GUARD_CWD" ] || GUARD_CWD=$(pwd)
}

cmd_segments() {
    LC_ALL=C awk '
    function enc(w) { gsub(/[ \t]/, US, w); gsub(/\n/, NL, w); return w }
    function addc(ch) { word = word ch; inword = 1 }
    function addq(ch) { if (ch == "$") ch = DL; word = word ch; inword = 1 }
    function ansi(v) { if (v > 127 || (v < 32 && v != 9 && v != 10)) wop = 1; else addq(sprintf("%c", v)) } # NUL, controls, non-ASCII
    function newseg() {
        nseg++; cur = nseg; words[cur] = ""; redir[cur] = ""; stdn[cur] = ""; piped[cur] = 0
        cond[cur] = (chain || depth > 0 || subsh > 0)
    }
    function flushword(  w) {
        if (!inword) return
        if (brace == 3 && word !~ /^[A-Za-z_][A-Za-z0-9_]*=/) wop = 1
        w = enc(word)
        if (wop) w = OP w
        if (rnext == 1) redir[cur] = redir[cur] " " RD w
        else if (rnext == 2) redir[cur] = redir[cur] " " RI w
        else if (hnext) stdn[cur] = stdn[cur] " " IN w
        else words[cur] = words[cur] " " w
        rnext = 0; hnext = 0; word = ""; inword = 0; wop = 0; brace = 0
    }
    function endseg(pipe) { flushword(); rnext = 0; hnext = 0; newseg(); if (pipe) { piped[cur] = 1; cond[cur] = 1 } }
    function fdword() { if (inword && word ~ /^[0-9]+$/) { word = ""; inword = 0 } }
    function push(cl, sm) {
        depth++; sw[depth] = word; si[depth] = inword; smd[depth] = sm; sc[depth] = cur
        srn[depth] = rnext; shn[depth] = hnext; closer[depth] = cl; pd[depth] = 0
        word = ""; inword = 0; rnext = 0; hnext = 0; mode = 0; wop = 0; brace = 0; newseg()
    }
    function pop() {
        flushword(); cur = sc[depth]; word = sw[depth] "$"; inword = 1; mode = smd[depth]
        rnext = srn[depth]; hnext = shn[depth]; depth--
    }
    function digval(s, base,   v, k) {
        v = 0
        for (k = 1; k <= length(s); k++) v = v * base + index("0123456789abcdef", tolower(substr(s, k, 1))) - 1
        return v
    }
    function hdstart(j,   ch, d, q, t) {
        t = 0; d = ""; q = 0
        if (substr(src, j, 1) == "-") { t = 1; j++ }
        while (substr(src, j, 1) == " " || substr(src, j, 1) == "\t") j++
        while (j <= n) {
            ch = substr(src, j, 1)
            if (ch == "\047") {
                q = 1; j++
                while (j <= n && substr(src, j, 1) != "\047") { d = d substr(src, j, 1); j++ }
                j++; continue
            }
            if (ch == "\"") {
                q = 1; j++
                while (j <= n && substr(src, j, 1) != "\"") {
                    if (substr(src, j, 1) == "\\") j++
                    d = d substr(src, j, 1); j++
                }
                j++; continue
            }
            if (ch == "\\") { q = 1; d = d substr(src, j + 1, 1); j += 2; continue }
            if (ch == " " || ch == "\t" || ch == "\n" || index(";&|<>()", ch)) break
            d = d ch; j++
        }
        np++; hd[np] = d; ht[np] = t; hs[np] = cur; hq[np] = q
        return j
    }
    function hdbodies(i,   pos, p, s, line, t, bs, be) {
        pos = i + 1
        for (p = 1; p <= np; p++) {
            bs = pos; be = pos
            while (pos <= n) {
                s = pos
                while (pos <= n && substr(src, pos, 1) != "\n") pos++
                line = substr(src, s, pos - s); pos++
                t = line
                if (ht[p]) sub(/^\t+/, "", t)
                if (t == hd[p]) break
                be = pos
            }
            stdn[hs[p]] = stdn[hs[p]] " " (hq[p] ? IN : INX) enc(substr(src, bs, be - bs))
        }
        np = 0
        return pos - 1
    }
    BEGIN {
        US = "\037"; NL = "\036"; IN = "\035"; INX = "\032"; RD = "\033"; PI = "\034"
        OP = "\031"; DL = "\027"; RI = "\026"; CD = "\023"; RS = "\001"
    }
    { src = (NR > 1) ? src "?" $0 : $0 }
    END {
        gsub(/[\001-\010\013\014\016-\037]/, "?", src)
        n = length(src); nseg = 0; depth = 0; chain = 0; subsh = 0; newseg(); mode = 0; np = 0; i = 1
        while (i <= n) {
            c = substr(src, i, 1); d = substr(src, i + 1, 1)
            if (mode == 1) { if (c == "\047") mode = 0; else addq(c); i++; continue }
            if (mode == 3) {
                if (c == "\047") { mode = 0; i++; continue }
                if (c != "\\") { addq(c); i++; continue }
                if (d == "n") { addq("\n"); i += 2; continue }
                if (d == "t") { addq("\t"); i += 2; continue }
                if (index("abefrvE", d)) { wop = 1; i += 2; continue }
                if (d == "c") { wop = 1; i += 3; continue }
                if (d == "x" || d == "u" || d == "U") {
                    h = ""; k = i + 2; mx = (d == "x") ? 2 : (d == "u") ? 4 : 8
                    while (length(h) < mx && index("0123456789abcdefABCDEF", substr(src, k, 1))) { h = h substr(src, k, 1); k++ }
                    if (h != "") { ansi(digval(h, 16)); i = k; continue }
                }
                if (index("01234567", d)) {
                    h = ""; k = i + 1
                    while (length(h) < 3 && index("01234567", substr(src, k, 1))) { h = h substr(src, k, 1); k++ }
                    ansi(digval(h, 8)); i = k; continue
                }
                if (index("\\\047\"?", d)) { addq(d); i += 2; continue }
                addq("\\"); addq(d); i += 2; continue
            }
            if (mode == 2) {
                if (c == "\"") { mode = 0; i++; continue }
                if (c == "\\") {
                    if (d == "\n") { i += 2; continue }
                    if (index("$`\"\\", d)) { addq(d); i += 2; continue }
                    addc(c); i++; continue
                }
                if (c == "$" && d == "(") { push(")", 2); i += 2; continue }
                if (c == "`") { push("`", 2); i++; continue }
                addc(c); i++; continue
            }
            if (c == " " || c == "\t") { flushword(); i++; continue }
            if (c == "\n") {
                flushword()
                if (np > 0) i = hdbodies(i)
                chain = 0; endseg(0); i++; continue
            }
            if (c == "#" && !inword) { while (i <= n && substr(src, i, 1) != "\n") i++; continue }
            if (c == "\\") { if (d != "\n" && d != "") addq(d); i += 2; continue }
            if (c == "\047") { mode = 1; inword = 1; i++; continue }
            if (c == "\"") { mode = 2; inword = 1; i++; continue }
            if (c == "$" && d == "\047") { mode = 3; inword = 1; i += 2; continue }
            if (c == "$" && d == "\"") { i++; continue }
            if (c == "$" && d == "(") { push(")", 0); i += 2; continue }
            if (c == "`") { if (depth > 0 && closer[depth] == "`") pop(); else push("`", 0); i++; continue }
            if (c == ";") { chain = 0; endseg(0); i++; continue }
            if (c == "&") {
                if (d == "&") { chain = 1; endseg(0); i += 2; continue }
                if (d == ">") { flushword(); i++; continue }
                cond[cur] = 1; chain = 0; endseg(0); i++; continue
            }
            if (c == "|") {
                if (d == "|") { chain = 1; endseg(0); i += 2; continue }
                if (d == "&") i++
                cond[cur] = 1; endseg(1); i++; continue
            }
            if (c == "(") { if (depth > 0) pd[depth]++; subsh++; endseg(0); i++; continue }
            if (c == ")") {
                if (depth > 0 && closer[depth] == ")" && pd[depth] == 0) pop()
                else { if (depth > 0 && pd[depth] > 0) pd[depth]--; if (subsh > 0) subsh--; endseg(0) }
                i++; continue
            }
            if (c == "<") {
                if (substr(src, i, 3) == "<<<") { fdword(); flushword(); hnext = 1; i += 3; continue }
                if (d == "<") { fdword(); flushword(); i = hdstart(i + 2); continue }
                if (d == "(") { push(")", 0); i += 2; continue }
                fdword(); flushword(); rnext = 2; i++
                if (d == "&" || d == ">") { rnext = 1; i++ }
                continue
            }
            if (c == ">") {
                if (d == "(") { push(")", 0); i += 2; continue }
                fdword(); flushword(); rnext = 1; i++; if (d == ">" || d == "&" || d == "|") i++
                continue
            }
            if (c == "{" && substr(word, length(word), 1) != "$") { if (brace == 0) brace = 1 }
            else if (brace == 1 && (c == "," || (c == "." && d == "."))) brace = 2
            else if (brace == 2 && c == "}") brace = 3
            addc(c); i++
        }
        flushword()
        for (s = 1; s <= nseg; s++) {
            line = words[s] redir[s] stdn[s]
            sub(/^ +/, "", line)
            if (line == "") continue
            if (cond[s]) line = CD " " line
            if (piped[s]) line = PI " " line
            print line
        }
    }'
}

# Replace $NAME and ${NAME} known from earlier in this command (word-split, as an unquoted
# expansion would be). Unknown names stay as they are. Sets LC_OUT; linear, no subshell.
_lc_subst() {
    local line=$1 out p name k
    local -a parts=()
    IFS='$' read -r -a parts <<<"$line"
    out=${parts[0]:-}
    for ((k = 1; k < ${#parts[@]}; k++)); do
        p=${parts[$k]}
        name=""
        if [[ $p =~ ^\{([A-Za-z_][A-Za-z0-9_]*)\} ]]; then
            name=${BASH_REMATCH[1]}
            if _lc_getvar "$name"; then out+=$LC_VAL${p:$((${#name} + 2))}; continue; fi
        elif [[ $p =~ ^[A-Za-z_][A-Za-z0-9_]* ]]; then
            name=${BASH_REMATCH[0]}
            if _lc_getvar "$name"; then out+=$LC_VAL${p:${#name}}; continue; fi
        fi
        out+="\$$p"
    done
    [[ $line == *'$' ]] && out+='$'
    LC_OUT=$out
}

# _lc_getvar NAME: true with the value in LC_VAL when NAME is known (the last assignment wins).
_lc_getvar() {
    local k
    for ((k = ${#LC_VN[@]} - 1; k >= 0; k--)); do
        if [ "${LC_VN[$k]}" = "$1" ]; then
            [ "${LC_VK[$k]}" = 1 ] || return 1
            LC_VAL=${LC_VV[$k]}
            return 0
        fi
    done
    return 1
}

# _lc_setvar NAME VALUE KNOWN(1|0)
_lc_setvar() {
    LC_VN+=("$1")
    LC_VV+=("${2//$'\n'/ }")
    LC_VK+=("$3")
    if [ "$1" = GIT_DIR ]; then
        # shellcheck disable=SC2016 # an unknown GIT_DIR stays an unexpanded \$GIT_DIR
        if [ "$3" = 1 ]; then LC_GITDIR=$2; else LC_GITDIR='$GIT_DIR'; fi
    fi
}

# Quoted string literals in python -c / node -e code: each one, and the strings of each list
# literal joined (subprocess.run(["git", "push", ...]) becomes "git push ...").
_lc_code_payloads() {
    local code=$1 s all lst
    while IFS= read -r s; do
        PAYLOADS+=("${s:1:${#s}-2}")
    done < <(printf '%s' "$code" | grep -oE "'[^']*'|\"[^\"]*\"")
    while IFS= read -r lst; do
        all=""
        while IFS= read -r s; do all+="${s:1:${#s}-2} "; done < <(printf '%s' "$lst" | grep -oE "'[^']*'|\"[^\"]*\"")
        [ -n "$all" ] && PAYLOADS+=("$all")
    done < <(printf '%s' "$code" | grep -oE '\[[^][]*\]')
    return 0
}

all_segments() {
    LC_VN=()
    LC_VV=()
    LC_VK=()
    LC_GCFG=()
    LC_CWD=""
    LC_GITDIR=""
    local v
    for v in HOME USER TMPDIR CLAUDE_PROJECT_DIR; do
        [ -n "${!v:-}" ] && _lc_setvar "$v" "${!v}" 1
    done
    _lc_setvar PWD "$PWD" 1
    _lc_walk "$(cat)" 0
}

_lc_walk() {
    local line e p w g name prev_payload="" depth=$2 cond nest=0 meta k
    local -a pl prev_files=()
    while IFS= read -r line; do
        case "$line" in *'$'*) _lc_subst "$line"; line=$LC_OUT ;; esac
        meta=""
        [ -n "$LC_CWD" ] && meta+="$LC_MT${LC_CWD// /$LC_US} "
        for g in "${LC_GCFG[@]+"${LC_GCFG[@]}"}"; do meta+="$LC_GC${g// /$LC_US} "; done
        [ -n "$LC_GITDIR" ] && meta+="$LC_GD${LC_GITDIR// /$LC_US} "
        printf '%s\n' "$meta$line"
        parse_seg "$line"
        cond=$SEG_COND
        { [ "$nest" -gt 0 ] || [ "$depth" -gt 0 ]; } && cond=1
        nest=$((nest + SEG_KWOPEN - SEG_KWCLOSE))
        if [ -z "$PROG" ]; then
            for e in "${SEG_ENV[@]+"${SEG_ENV[@]}"}"; do
                if [ "$cond" = 1 ]; then _lc_setvar "${e%%=*}" "" 0; else _lc_setvar "${e%%=*}" "${e#*=}" 1; fi
            done
        fi
        case "$PROG" in
        for | select | case) nest=$((nest + 1)) ;;
        fi | 'done' | 'esac') [ "$nest" -gt 0 ] && nest=$((nest - 1)) ;;
        esac
        case "$PROG" in
        unset | read | mapfile | readarray | getopts | let | for | select | printf | declare | typeset | local | export)
            for w in "${ARGS[@]+"${ARGS[@]}"}"; do
                name=${w%%=*}
                [[ $name =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] && _lc_setvar "$name" "" 0
            done
            ;;
        cd | pushd)
            w=""
            for e in "${ARGS[@]+"${ARGS[@]}"}"; do case "$e" in -*) ;; *) w=$e; break ;; esac; done
            [ -n "$w" ] || w=$HOME
            if [ "$cond" = 1 ] || [ "$SEG_OPAQUE" = 1 ] || [ "$w" = - ]; then
                LC_CWD="?"
            else
                lc_path "$w"
                LC_CWD=$LC_PATH
                case "$LC_CWD" in "?"*) LC_CWD="?" ;; esac
            fi
            if [ "$LC_CWD" = "?" ]; then _lc_setvar PWD "" 0; else _lc_setvar PWD "$LC_CWD" 1; fi
            ;;
        popd) LC_CWD="?"; _lc_setvar PWD "" 0 ;;
        git)
            k=0
            while [ "$k" -lt "${#ARGS[@]}" ]; do
                case "${ARGS[$k]}" in
                -C | -c | --git-dir | --work-tree | --namespace) k=$((k + 2)) ;;
                -*) k=$((k + 1)) ;;
                *) break ;;
                esac
            done
            if [ "${ARGS[$k]:-}" = config ]; then
                local -a cp=()
                k=$((k + 1))
                while [ "$k" -lt "${#ARGS[@]}" ]; do
                    case "${ARGS[$k]}" in
                    -f | --file | --type | --blob | --default | --comment) k=$((k + 1)) ;;
                    --get* | --unset* | -l | --list | --remove-section | --rename-section | -e | --edit) cp=(); break ;;
                    -*) ;;
                    set) [ "${#cp[@]}" -eq 0 ] || cp+=(set) ;;
                    *) cp+=("${ARGS[$k]}") ;;
                    esac
                    k=$((k + 1))
                done
                [ "${#cp[@]}" -ge 2 ] && LC_GCFG+=("${cp[0]}=${cp[*]:1}")
            fi
            ;;
        esac
        pl=("${PAYLOADS[@]+"${PAYLOADS[@]}"}")
        if [ "$PROG" = "(shell-stdin)" ] && [ -z "$SEG_STDIN" ] && [ "$SEG_PIPED" = 1 ] && [ -n "$prev_payload" ]; then
            pl+=("$prev_payload")
        fi
        # cat FILE | bash / python3 -: the file is the script that runs
        if [ "$SEG_PIPED" = 1 ] && { [ "$PROG" = "(shell-stdin)" ] || [ "$PROG" = "(python-stdin)" ]; }; then
            for w in "${prev_files[@]+"${prev_files[@]}"}"; do printf '%s\n' "${w// /$LC_US}"; done
        fi
        if [ "$SEG_STDIN_EXPANDS" = 1 ]; then
            while IFS= read -r p; do pl+=("${p:2:${#p}-3}"); done < <(printf '%s' "$SEG_STDIN" | grep -oE '\$\([^()]*\)')
            # shellcheck disable=SC2016 # a literal backtick pattern
            while IFS= read -r p; do pl+=("${p:1:${#p}-2}"); done < <(printf '%s' "$SEG_STDIN" | grep -oE '`[^`]*`')
        fi
        prev_payload=""
        prev_files=()
        case "$PROG" in
        echo | printf) prev_payload=${ARGS[*]+"${ARGS[*]}"} prev_payload=${prev_payload//\\n/$'\n'} ;;
        cat)
            [ -n "$SEG_STDIN" ] && prev_payload=$SEG_STDIN
            for w in "${ARGS[@]+"${ARGS[@]}"}"; do case "$w" in -*) ;; *) prev_files+=("$w") ;; esac; done
            ;;
        *) [ -n "$SEG_STDIN" ] && prev_payload=$SEG_STDIN ;;
        esac
        for p in "${pl[@]+"${pl[@]}"}"; do
            [ -n "$p" ] || continue
            if [ "$depth" -lt 4 ]; then _lc_walk "$p" $((depth + 1)); else printf '(too-deep)\n'; fi
        done
    done < <(printf '%s\n' "$1" | cmd_segments)
}
