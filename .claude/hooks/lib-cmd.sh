#!/usr/bin/env bash
# Vendored unedited into each repo as .claude/hooks/lib-cmd.sh; every copy is byte-identical.
# Canonical copy: Hermes skill quality-bar, scripts/agent-hooks/lib-cmd.sh (with test-lib-cmd.sh).
# Change it there, run its tests, then re-vendor to every repo. Never edit a vendored copy.
#
# Shared helpers for .claude/hooks/guard-bash.sh. Sourced, never run. A speed bump against an
# agent's mistakes, not a sandbox: a script file, python, or a variable set outside the command
# goes straight past it. Bash 3.2 compatible (no associative arrays), POSIX awk (mawk and gawk).
#
# guard_read_input  reads the hook JSON on stdin; sets GUARD_CMD and GUARD_CWD. Exits 0 when
#                   there is no command, exits 2 (blocks) when the JSON cannot be read.
# cmd_segments      stdin: a shell command line. One simple command per line, split on unquoted
#                   ; & && || | ( ) $( ) and backticks (also inside double quotes). Quotes are
#                   removed with their words kept whole (inner spaces/newlines encoded), so a
#                   commit message cannot trip a rule and a quoted program name cannot dodge one.
#                   Comments dropped; heredoc/here-string bodies and redirects carried as marked
#                   words for parse_seg.
# all_segments      cmd_segments, plus (up to 4 levels deep) the commands inside bash -c, eval,
#                   heredocs or pipes fed to a shell, ssh remote commands, alias/trap/watch/
#                   find -exec/tmux strings, and quoted strings in python -c / node -e code.
#                   Substitutes $NAME / ${NAME} assigned earlier in the same command.
# parse_seg         sets SEG_ENV (NAME=value words), PROG (basename of the program after
#                   wrappers such as sudo/timeout/env and runners such as bash/uv run/npx/
#                   python -m), ARGS, SEG_REDIR (redirect targets), SEG_STDIN, PAYLOADS.
# has_arg           has_arg a b c: true when any ARGS element equals one of the words.
# git_push_reason   protected-branch regex, cwd: prints why a `git push` hits a protected branch;
#                   returns 1 when PROG is not a push or the push is harmless.
# forge_reason      protected-branch regex, cwd: prints why a glab/gh/curl call merges an MR or
#                   runs a pipeline on a protected branch; returns 1 otherwise.

LC_US=$'\037'  # a space or tab inside a quoted word
LC_NL=$'\036'  # a newline inside a quoted word
LC_IN=$'\035'  # word prefix: literal stdin (quoted heredoc, here-string)
LC_INX=$'\032' # word prefix: expanding heredoc body ($( ) in it runs)
LC_RD=$'\033'  # word prefix: redirect target
LC_PI=$'\034'  # first word: stdin comes from a pipe
LC_VN=()
LC_VV=()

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
    awk '
    function enc(w) { gsub(/[ \t]/, US, w); gsub(/\n/, NL, w); return w }
    function addc(ch) { word = word ch; inword = 1 }
    function newseg() { nseg++; cur = nseg; words[cur] = ""; redir[cur] = ""; stdn[cur] = ""; piped[cur] = 0 }
    function flushword(  w) {
        if (!inword) return
        w = enc(word)
        if (rnext) { redir[cur] = redir[cur] " " RD w; rnext = 0 }
        else if (hnext) { stdn[cur] = stdn[cur] " " IN w; hnext = 0 }
        else words[cur] = words[cur] " " w
        word = ""; inword = 0
    }
    function endseg(pipe) { flushword(); rnext = 0; hnext = 0; newseg(); if (pipe) piped[cur] = 1 }
    function fdword() { if (inword && word ~ /^[0-9]+$/) { word = ""; inword = 0 } }
    function push(cl, sm) {
        depth++; sw[depth] = word; si[depth] = inword; smd[depth] = sm; sc[depth] = cur
        srn[depth] = rnext; shn[depth] = hnext; closer[depth] = cl; pd[depth] = 0
        word = ""; inword = 0; rnext = 0; hnext = 0; mode = 0; newseg()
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
            if (ch == " " || ch == "\t" || ch == "\n" || index(";&|<>()", ch)) break
            if (ch == "\047" || ch == "\"" || ch == "\\") q = 1
            else d = d ch
            j++
        }
        np++; hd[np] = d; ht[np] = t; hs[np] = cur; hq[np] = q
        return j
    }
    function hdbodies(i,   pos, p, e, line, t, body) {
        pos = i + 1
        for (p = 1; p <= np; p++) {
            body = ""
            while (pos <= n) {
                e = index(substr(src, pos), "\n")
                if (e == 0) { line = substr(src, pos); pos = n + 1 }
                else { line = substr(src, pos, e - 1); pos = pos + e }
                t = line
                if (ht[p]) sub(/^\t+/, "", t)
                if (t == hd[p]) break
                body = body line "\n"
            }
            stdn[hs[p]] = stdn[hs[p]] " " (hq[p] ? IN : INX) enc(body)
        }
        np = 0
        return pos - 1
    }
    BEGIN { US = "\037"; NL = "\036"; IN = "\035"; INX = "\032"; RD = "\033"; PI = "\034" }
    { src = src $0 "\n" }
    END {
        n = length(src); nseg = 0; newseg(); mode = 0; depth = 0; np = 0; i = 1
        while (i <= n) {
            c = substr(src, i, 1); d = substr(src, i + 1, 1)
            if (mode == 1) { if (c == "\047") mode = 0; else addc(c); i++; continue }
            if (mode == 3) {
                if (c == "\047") { mode = 0; i++; continue }
                if (c != "\\") { addc(c); i++; continue }
                if (d == "n") { addc("\n"); i += 2; continue }
                if (d == "t") { addc("\t"); i += 2; continue }
                if (d == "x") {
                    h = ""; k = i + 2
                    while (length(h) < 2 && index("0123456789abcdefABCDEF", substr(src, k, 1))) { h = h substr(src, k, 1); k++ }
                    if (h != "") { addc(sprintf("%c", digval(h, 16))); i = k; continue }
                }
                if (index("01234567", d)) {
                    h = ""; k = i + 1
                    while (length(h) < 3 && index("01234567", substr(src, k, 1))) { h = h substr(src, k, 1); k++ }
                    addc(sprintf("%c", digval(h, 8))); i = k; continue
                }
                addc(d); i += 2; continue
            }
            if (mode == 2) {
                if (c == "\"") { mode = 0; i++; continue }
                if (c == "\\") {
                    if (d == "\n") { i += 2; continue }
                    if (index("$`\"\\", d)) { addc(d); i += 2; continue }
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
                endseg(0); i++; continue
            }
            if (c == "#" && !inword) { while (i <= n && substr(src, i, 1) != "\n") i++; continue }
            if (c == "\\") { if (d != "\n" && d != "") addc(d); i += 2; continue }
            if (c == "\047") { mode = 1; inword = 1; i++; continue }
            if (c == "\"") { mode = 2; inword = 1; i++; continue }
            if (c == "$" && d == "\047") { mode = 3; inword = 1; i += 2; continue }
            if (c == "$" && d == "\"") { i++; continue }
            if (c == "$" && d == "(") { push(")", 0); i += 2; continue }
            if (c == "`") { if (depth > 0 && closer[depth] == "`") pop(); else push("`", 0); i++; continue }
            if (c == ";") { endseg(0); i++; continue }
            if (c == "&") {
                if (d == "&") { endseg(0); i += 2; continue }
                if (d == ">") { flushword(); i++; continue }
                endseg(0); i++; continue
            }
            if (c == "|") {
                if (d == "|") { endseg(0); i += 2; continue }
                if (d == "&") i++
                endseg(1); i++; continue
            }
            if (c == "(") { if (depth > 0) pd[depth]++; endseg(0); i++; continue }
            if (c == ")") {
                if (depth > 0 && closer[depth] == ")" && pd[depth] == 0) pop()
                else { if (depth > 0 && pd[depth] > 0) pd[depth]--; endseg(0) }
                i++; continue
            }
            if (c == "<") {
                if (substr(src, i, 3) == "<<<") { fdword(); flushword(); hnext = 1; i += 3; continue }
                if (d == "<") { fdword(); flushword(); i = hdstart(i + 2); continue }
                if (d == "(") { endseg(0); i++; continue }
                fdword(); flushword(); rnext = 1; i++; if (d == "&" || d == ">") i++
                continue
            }
            if (c == ">") {
                if (d == "(") { endseg(0); i++; continue }
                fdword(); flushword(); rnext = 1; i++; if (d == ">" || d == "&" || d == "|") i++
                continue
            }
            addc(c); i++
        }
        flushword()
        for (s = 1; s <= nseg; s++) {
            line = words[s] redir[s] stdn[s]
            sub(/^ +/, "", line)
            if (line == "") continue
            if (piped[s]) line = PI " " line
            print line
        }
    }'
}

# Replace $NAME and ${NAME} with values assigned earlier in this command (word-split, as an
# unquoted expansion would be).
_lc_subst() {
    local line=$1 k name val guard
    for ((k = 0; k < ${#LC_VN[@]}; k++)); do
        name=${LC_VN[$k]}
        val=${LC_VV[$k]//$'\n'/ }
        line=${line//"\${$name}"/$val}
        guard=0
        while [[ $line =~ ^(.*)\$${name}([^A-Za-z0-9_].*)?$ ]] && [ "$guard" -lt 20 ]; do
            line="${BASH_REMATCH[1]}$val${BASH_REMATCH[2]}"
            guard=$((guard + 1))
        done
    done
    printf '%s' "$line"
}

_lc_setvar() {
    local k
    for ((k = 0; k < ${#LC_VN[@]}; k++)); do
        [ "${LC_VN[$k]}" = "$1" ] && { LC_VV[k]=$2; return; }
    done
    LC_VN+=("$1")
    LC_VV+=("$2")
}

# Quoted string literals in python -c / node -e code: each one, then all of them joined
# (subprocess.run(["git", "push", ...]) becomes "git push ...").
_lc_code_payloads() {
    local code=$1 s all=""
    while IFS= read -r s; do
        s=${s:1:${#s}-2}
        PAYLOADS+=("$s")
        all+="$s "
    done < <(printf '%s' "$code" | grep -oE "'[^']*'|\"[^\"]*\"")
    [ -n "$all" ] && PAYLOADS+=("$all")
    return 0
}

all_segments() {
    LC_VN=()
    LC_VV=()
    _lc_walk "$(cat)" 0
}

_lc_walk() {
    local line e p prev_payload="" depth=$2
    local -a pl
    while IFS= read -r line; do
        [ "${#LC_VN[@]}" -gt 0 ] && line=$(_lc_subst "$line")
        printf '%s\n' "$line"
        parse_seg "$line"
        if [ -z "$PROG" ]; then
            for e in "${SEG_ENV[@]+"${SEG_ENV[@]}"}"; do _lc_setvar "${e%%=*}" "${e#*=}"; done
        fi
        pl=("${PAYLOADS[@]+"${PAYLOADS[@]}"}")
        if [ "$PROG" = "(shell-stdin)" ] && [ -z "$SEG_STDIN" ] && [ "$SEG_PIPED" = 1 ] && [ -n "$prev_payload" ]; then
            pl+=("$prev_payload")
        fi
        if [ "$SEG_STDIN_EXPANDS" = 1 ]; then
            while IFS= read -r p; do pl+=("${p:2:${#p}-3}"); done < <(printf '%s' "$SEG_STDIN" | grep -oE '\$\([^()]*\)')
            # shellcheck disable=SC2016 # a literal backtick pattern
            while IFS= read -r p; do pl+=("${p:1:${#p}-2}"); done < <(printf '%s' "$SEG_STDIN" | grep -oE '`[^`]*`')
        fi
        prev_payload=""
        case "$PROG" in
        echo | printf) prev_payload=${ARGS[*]+"${ARGS[*]}"} prev_payload=${prev_payload//\\n/$'\n'} ;;
        *) [ -n "$SEG_STDIN" ] && prev_payload=$SEG_STDIN ;;
        esac
        if [ "$depth" -lt 4 ]; then
            for p in "${pl[@]+"${pl[@]}"}"; do
                [ -n "$p" ] && _lc_walk "$p" $((depth + 1))
            done
        fi
    done < <(printf '%s\n' "$1" | cmd_segments)
}

# Option of wrapper $1 that takes the next word as its value.
_lc_wrap_value() {
    case "$1:$2" in
    sudo:-u | sudo:-g | sudo:-C | sudo:-D | sudo:-h | sudo:-p | sudo:-U | sudo:-r | sudo:-t | sudo:-T | sudo:-R | \
        doas:-u | doas:-C | env:-u | env:--unset | env:-C | env:--chdir | nice:-n | nice:--adjustment | \
        ionice:-c | ionice:-n | ionice:-p | timeout:-s | timeout:--signal | timeout:-k | timeout:--kill-after | \
        xargs:-I | xargs:-n | xargs:-P | xargs:-d | xargs:-a | xargs:-E | xargs:-L | xargs:-s | \
        stdbuf:-i | stdbuf:-o | stdbuf:-e | taskset:-c | flock:-w | flock:-E | flock:--timeout | \
        systemd-run:-p | systemd-run:--property | systemd-run:-u | systemd-run:--unit | systemd-run:-E | \
        systemd-run:--setenv | systemd-run:-M | systemd-run:--machine | systemd-run:--slice | systemd-run:--uid | \
        systemd-run:--gid | systemd-run:-D | systemd-run:--working-directory | screen:-S | screen:-c | screen:-T | \
        screen:-p | su:-s | su:--shell | su:-g | su:-G | runuser:-u | runuser:-g | runuser:-G | runuser:-s | \
        exec:-a | script:-E | script:-I | script:-O | script:-T | script:-B | watch:-n | watch:--interval | \
        watch:-d | coproc:*) return 0 ;;
    esac
    return 1
}

# Positional word a wrapper consumes before the command: timeout's duration, chrt's priority,
# taskset's mask, flock's lock file, su/runuser's user, script's log file.
_lc_wrap_positional() {
    case "$1" in
    timeout) [[ $2 =~ ^[0-9.]+[smhd]?$ ]] ;;
    chrt | nice) [[ $2 =~ ^-?[0-9]+$ ]] ;;
    taskset) [[ $2 =~ ^(0x)?[0-9a-fA-F,-]+$ ]] ;;
    flock | su | runuser | script) [ "$3" = 0 ] ;;
    *) return 1 ;;
    esac
}

parse_seg() {
    SEG_ENV=()
    PROG=""
    ARGS=()
    SEG_REDIR=()
    SEG_STDIN=""
    SEG_STDIN_EXPANDS=0
    SEG_PIPED=0
    PAYLOADS=()
    local -a raw=() t=()
    local w
    read -r -a raw <<<"$1"
    for w in "${raw[@]+"${raw[@]}"}"; do
        w=${w//$LC_US/ }
        w=${w//$LC_NL/$'\n'}
        case "$w" in
        "$LC_PI") SEG_PIPED=1 ;;
        "$LC_IN"*) SEG_STDIN+=${w#?} ;;
        "$LC_INX"*) SEG_STDIN+=${w#?} SEG_STDIN_EXPANDS=1 ;;
        "$LC_RD"*) SEG_REDIR+=("${w#?}") ;;
        *) t+=("$w") ;;
        esac
    done
    local i=0 wrap="" wpos=0
    while [ "$i" -lt "${#t[@]}" ]; do
        w=${t[$i]}
        if [ -n "$wrap" ]; then
            case "$w" in
            --)
                wrap=""
                i=$((i + 1))
                continue
                ;;
            -S | --split-string)
                [ "$wrap" = env ] && PAYLOADS+=("${t[$((i + 1))]:-}")
                i=$((i + 2))
                continue
                ;;
            -c | --command)
                case "$wrap" in su | runuser | script | flock) PAYLOADS+=("${t[$((i + 1))]:-}"); i=$((i + 2)); continue ;; esac
                ;;
            esac
            case "$w" in
            -* | +*)
                if _lc_wrap_value "$wrap" "$w"; then i=$((i + 2)); else i=$((i + 1)); fi
                continue
                ;;
            esac
            if _lc_wrap_positional "$wrap" "$w" "$wpos"; then
                wpos=$((wpos + 1))
                i=$((i + 1))
                continue
            fi
            wrap=""
        fi
        case "$w" in
        [A-Za-z_]*=*)
            [[ $w =~ ^[A-Za-z_][A-Za-z0-9_]*= ]] || break
            SEG_ENV+=("$w")
            ;;
        sudo | doas | env | nice | ionice | nohup | setsid | stdbuf | timeout | time | command | builtin | exec | \
            xargs | chrt | taskset | flock | unbuffer | systemd-run | rtk | proxy | screen | chronic | caffeinate | \
            export | declare | typeset | local | readonly | coproc | su | runuser | script | kstart | kstart5 | kstart6)
            wrap=$w
            wpos=0
            ;;
        if | then | do | else | elif | while | until | '!' | '{' | '}' | function) ;;
        *) break ;;
        esac
        i=$((i + 1))
    done
    local -a r=("${t[@]:$i}")
    # `bash -n FILE`, `python -m py_compile FILE`: a syntax check, not a run of FILE
    case "${r[0]:-}" in
    bash | sh | zsh | dash | */bash | */sh)
        if [ "${r[1]:-}" = -n ]; then PROG="(syntax-check)"; return 0; fi
        ;;
    python | python3 | */python | */python3)
        local x
        for x in "${r[@]:1}"; do [ "$x" = py_compile ] && { PROG="(syntax-check)"; return 0; }; done
        ;;
    esac
    while [ "${#r[@]}" -gt 0 ]; do
        w=${r[0]##*/}
        case "$w" in
        bash | sh | zsh | dash | ksh | mksh | ash | fish | busybox)
            r=("${r[@]:1}")
            while [ "${#r[@]}" -gt 0 ]; do
                case "${r[0]}" in
                --) r=("${r[@]:1}"); break ;;
                -o | +o | -O | +O | --rcfile | --init-file) r=("${r[@]:2}") ;;
                --*) r=("${r[@]:1}") ;;
                -*c* | +*c*)
                    PAYLOADS+=("${r[1]:-}")
                    PROG="(shell -c)"
                    ARGS=("${r[@]:2}")
                    return 0
                    ;;
                -* | +*) r=("${r[@]:1}") ;;
                *) break ;;
                esac
            done
            if [ "${#r[@]}" -eq 0 ]; then
                [ -n "$SEG_STDIN" ] && PAYLOADS+=("$SEG_STDIN")
                PROG="(shell-stdin)"
                return 0
            fi
            [ "$w" = busybox ] && continue
            break
            ;;
        python | python2 | python3 | python3.* | pypy | pypy3)
            r=("${r[@]:1}")
            while [ "${#r[@]}" -gt 0 ]; do
                case "${r[0]}" in
                -c) _lc_code_payloads "${r[1]:-}"; PROG="(python -c)"; ARGS=("${r[@]:2}"); return 0 ;;
                -m) r=("${r[@]:1}"); break ;;
                -W | -X) r=("${r[@]:2}") ;;
                -*) r=("${r[@]:1}") ;;
                *) break ;;
                esac
            done
            break
            ;;
        node | nodejs | deno | bun | tsx | ts-node)
            r=("${r[@]:1}")
            while [ "${#r[@]}" -gt 0 ]; do
                case "${r[0]}" in
                -e | --eval | -p | --print) _lc_code_payloads "${r[1]:-}"; PROG="(node -e)"; ARGS=("${r[@]:2}"); return 0 ;;
                -r | --require | --import | --loader | --env-file) r=("${r[@]:2}") ;;
                -*) r=("${r[@]:1}") ;;
                *) break ;;
                esac
            done
            ;;
        npm | pnpm | yarn)
            case "${r[1]:-}" in exec | x | dlx) r=("${r[@]:2}") ;; *) break ;; esac
            ;;
        npx | bunx | pnpx | uv | uvx | poetry | pipx | pdm | hatch | rye | run | tool | source | .)
            r=("${r[@]:1}")
            ;;
        *) break ;;
        esac
        # options of the runner just skipped
        while [ "${#r[@]}" -gt 0 ]; do
            case "${r[0]}" in
            -c | --call) PAYLOADS+=("${r[1]:-}"); PROG="(npx -c)"; return 0 ;;
            --with | --with-editable | --with-requirements | --env-file | --python | -p | --project | --directory | \
                --package | --extra | --group | --index | --index-url | --extra-index-url | --from | --spec | -e) r=("${r[@]:2}") ;;
            -*) r=("${r[@]:1}") ;;
            *) break ;;
            esac
        done
    done
    [ "${#r[@]}" -gt 0 ] || return 0
    PROG=${r[0]##*/}
    case "$PROG" in ?*@*) PROG=${PROG%%@*} ;; esac # npx wrangler@4 -> wrangler
    if [[ $PROG == *[*?[]* ]]; then
        local g=""
        read -r g < <(compgen -G "${r[0]}" 2>/dev/null)
        [ -n "$g" ] && PROG=${g##*/}
    fi
    ARGS=("${r[@]:1}")
    case "$PROG" in
    eval) PAYLOADS+=("${ARGS[*]+"${ARGS[*]}"}") ;;
    trap) [ "${ARGS[0]:-}" != -p ] && [ "${ARGS[0]:-}" != -l ] && PAYLOADS+=("${ARGS[0]:-}") ;;
    alias)
        for w in "${ARGS[@]+"${ARGS[@]}"}"; do
            case "$w" in *=*) PAYLOADS+=("${w#*=}") ;; esac
        done
        ;;
    watch)
        local -a wa=("${ARGS[@]+"${ARGS[@]}"}")
        while [ "${#wa[@]}" -gt 0 ]; do
            case "${wa[0]}" in -n | --interval | -d) wa=("${wa[@]:2}") ;; -*) wa=("${wa[@]:1}") ;; *) break ;; esac
        done
        PAYLOADS+=("${wa[*]+"${wa[*]}"}")
        ;;
    at | batch) [ -n "$SEG_STDIN" ] && PAYLOADS+=("$SEG_STDIN"); PROG="(shell-stdin)" ;;
    ssh)
        local -a sa=("${ARGS[@]+"${ARGS[@]}"}")
        while [ "${#sa[@]}" -gt 0 ]; do
            case "${sa[0]}" in
            -[bcDEeFIiJLlmOoPpQRSWw]) sa=("${sa[@]:2}") ;;
            -*) sa=("${sa[@]:1}") ;;
            *) break ;;
            esac
        done
        [ "${#sa[@]}" -gt 1 ] && PAYLOADS+=("${sa[*]:1}")
        ;;
    find)
        local cmd="" on=0
        for w in "${ARGS[@]+"${ARGS[@]}"}"; do
            case "$w" in
            -exec | -execdir | -ok | -okdir) on=1; cmd="" ;;
            ';' | +) [ "$on" = 1 ] && PAYLOADS+=("$cmd"); on=0 ;;
            *) [ "$on" = 1 ] && cmd+="$w " ;;
            esac
        done
        ;;
    tmux)
        local -a ta=("${ARGS[@]+"${ARGS[@]}"}") tw=()
        while [ "${#ta[@]}" -gt 0 ]; do
            case "${ta[0]}" in
            -[stncxyeFlpLf]) ta=("${ta[@]:2}") ;;
            -*) ta=("${ta[@]:1}") ;;
            *) tw+=("${ta[0]}"); ta=("${ta[@]:1}") ;;
            esac
        done
        [ "${#tw[@]}" -gt 1 ] && PAYLOADS+=("${tw[*]:1}")
        ;;
    esac
    return 0
}

has_arg() {
    local a w
    for a in "${ARGS[@]+"${ARGS[@]}"}"; do
        for w in "$@"; do [ "$a" = "$w" ] && return 0; done
    done
    return 1
}

git_push_reason() {
    local protected_re="$1" cwd="${2:-.}"
    [ "$PROG" = git ] || return 1
    local -a a=("${ARGS[@]+"${ARGS[@]}"}") gitc=(-C "$cwd") cfg=()
    local i=0 sub="" w
    while [ "$i" -lt "${#a[@]}" ]; do
        w=${a[$i]}
        case "$w" in
        -C) gitc+=(-C "${a[$((i + 1))]:-.}"); i=$((i + 2)) ;;
        -c) cfg+=("${a[$((i + 1))]:-}"); i=$((i + 2)) ;;
        --git-dir | --work-tree) gitc+=("$w=${a[$((i + 1))]:-}"); i=$((i + 2)) ;;
        --namespace | --config-env) i=$((i + 2)) ;;
        --git-dir=* | --work-tree=*) gitc+=("$w"); i=$((i + 1)) ;;
        -*) i=$((i + 1)) ;;
        *)
            sub=$w
            break
            ;;
        esac
    done
    local -a rest=("${a[@]:$((i + 1))}")
    local c al=""
    if [ -n "$sub" ] && [ "$sub" != push ] && [ "$sub" != send-pack ]; then
        for c in "${cfg[@]+"${cfg[@]}"}"; do
            case "$c" in "alias.$sub="*) al=${c#*=} ;; esac
        done
        [ -n "$al" ] || al=$(git "${gitc[@]}" config --get "alias.$sub" 2>/dev/null || true)
        case "$al" in
        '') ;;
        '!'*)
            if [[ $al =~ (^|[^A-Za-z0-9_-])push([^A-Za-z0-9_-]|$) ]]; then
                echo "git alias '$sub' runs a shell command that pushes ($al)"
                return 0
            fi
            return 1
            ;;
        *)
            local -a alw=()
            read -r -a alw <<<"$al"
            sub=${alw[0]:-}
            rest=("${alw[@]:1}" "${rest[@]+"${rest[@]}"}")
            ;;
        esac
    fi
    case "$sub" in push | send-pack) ;; *) return 1 ;; esac
    local -a pos=() specs=()
    local k=0 repo=""
    while [ "$k" -lt "${#rest[@]}" ]; do
        w=${rest[$k]}
        case "$w" in
        --all | --mirror | --branches)
            echo "git push $w would update the protected branch"
            return 0
            ;;
        --repo) repo=${rest[$((k + 1))]:-}; k=$((k + 1)) ;;
        --repo=*) repo=${w#--repo=} ;;
        -o | --push-option | --receive-pack | --exec) k=$((k + 1)) ;;
        -*) ;;
        *) pos+=("$w") ;;
        esac
        k=$((k + 1))
    done
    if [ -n "$repo" ]; then
        specs=("${pos[@]+"${pos[@]}"}")
    else
        repo=${pos[0]:-origin}
        specs=("${pos[@]:1}")
    fi
    local cur tgt spec dst
    cur=$(git "${gitc[@]}" branch --show-current 2>/dev/null || true)
    if [ "${#specs[@]}" -eq 0 ]; then
        # No refspec: the checked-out branch, where it would push to, and configured push refspecs.
        specs=("$cur")
        tgt=$(git "${gitc[@]}" rev-parse --abbrev-ref --symbolic-full-name '@{push}' 2>/dev/null || true)
        [ -n "$tgt" ] && specs+=("${tgt#*/}")
        while IFS= read -r c; do [ -n "$c" ] && specs+=("$c"); done < <(git "${gitc[@]}" config --get-all "remote.$repo.push" 2>/dev/null)
        for c in "${cfg[@]+"${cfg[@]}"}"; do
            case "$c" in remote.*.push=*) specs+=("${c#*=}") ;; esac
        done
    fi
    for spec in "${specs[@]}"; do
        dst=${spec#+}
        dst=${dst##*:}
        case "$dst" in
        *'$'* | *'*'* | *'{'* | *'?'* | *'['*)
            echo "git push refspec '$spec' cannot be checked (an expansion or a glob); name the branch literally"
            return 0
            ;;
        esac
        { [ "$dst" = HEAD ] || [ "$dst" = @ ]; } && dst=$cur
        dst=${dst#refs/heads/}
        dst=${dst#heads/}
        if [[ $dst =~ ^(${protected_re})$ ]]; then
            echo "git push targets protected branch '$dst'"
            return 0
        fi
    done
    return 1
}

forge_reason() {
    local protected_re="$1" cwd="${2:-.}" cur
    case "$PROG" in
    glab)
        case "${ARGS[0]:-}:${ARGS[1]:-}" in
        mr:merge) echo "glab mr merge merges into the protected branch; the owner merges"; return 0 ;;
        ci:run | pipeline:run | ci:trigger | job:play | ci:play)
            cur=$(git -C "$cwd" branch --show-current 2>/dev/null || true)
            if [ "${ARGS[1]}" = trigger ] || [ "${ARGS[1]}" = play ]; then
                echo "glab ${ARGS[0]} ${ARGS[1]} starts a manual job (deploy/ops jobs are manual); the owner runs those"
                return 0
            fi
            if has_arg -b --branch; then
                local k
                for ((k = 0; k < ${#ARGS[@]}; k++)); do
                    case "${ARGS[$k]}" in -b | --branch) cur=${ARGS[$((k + 1))]:-} ;; esac
                done
            fi
            local a
            for a in "${ARGS[@]+"${ARGS[@]}"}"; do case "$a" in --branch=*) cur=${a#--branch=} ;; esac; done
            if [[ $cur =~ ^(${protected_re})$ ]]; then
                echo "glab ${ARGS[0]} run on '$cur' runs the protected branch's deploy"
                return 0
            fi
            ;;
        esac
        ;;
    gh)
        [ "${ARGS[0]:-}" = pr ] && [ "${ARGS[1]:-}" = merge ] && { echo "gh pr merge merges into the protected branch; the owner merges"; return 0; }
        ;;
    esac
    case "$PROG" in
    glab | gh | curl | wget | http | https | xh)
        local all="${ARGS[*]+"${ARGS[*]}"}"
        if [[ $all =~ merge_requests/[^/[:space:]]+/merge([^_a-z]|$) ]]; then
            echo "$PROG calls the GitLab merge API; the owner merges"
            return 0
        fi
        if [[ $all =~ (/pipeline|/trigger/pipeline)(\?|[[:space:]]|$) ]] && [[ $all =~ (ref=|ref[[:space:]]|ref\":\")(${protected_re})([^A-Za-z0-9_-]|$) ]]; then
            echo "$PROG starts a pipeline on a protected branch through the API"
            return 0
        fi
        if [[ $all =~ /jobs/[0-9]+/play ]]; then
            echo "$PROG plays a manual job through the API; the owner runs those"
            return 0
        fi
        ;;
    esac
    return 1
}
