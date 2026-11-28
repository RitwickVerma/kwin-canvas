#!/usr/bin/env bash
# Part of lib-cmd.sh, which sources it: parse_seg and the small helpers (has_arg, lc_opt, lc_path, lc_ssh_split, lc_unchecked).
# Vendored unedited beside lib-cmd.sh; every copy is byte-identical to the canonical one (Hermes
# skill quality-bar, scripts/agent-hooks/). Change it there, run test-lib-cmd.sh, then re-vendor.
# shellcheck disable=SC2034 # the SEG_*, LC_* results are read by lib-cmd.sh and the guards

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
        watch:-d | strace:-o | strace:-e | strace:-p | strace:-s | strace:-u | strace:-E | strace:-a | strace:-b | \
        strace:-I | strace:-O | strace:-P | strace:-S | strace:-X | ltrace:-o | ltrace:-e | ltrace:-p | ltrace:-s | \
        ltrace:-u | ltrace:-n | ltrace:-a | coproc:*) return 0 ;;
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
    PROG_WORD=""
    ARGS=()
    SEG_REDIR=()
    SEG_RIN=()
    SEG_STDIN=""
    SEG_STDIN_EXPANDS=0
    SEG_PIPED=0
    SEG_COND=0
    SEG_CWD=""
    SEG_GITCFG=()
    SEG_GITDIR=""
    SEG_OPAQUE=0
    SEG_KWOPEN=0
    SEG_KWCLOSE=0
    PAYLOADS=()
    LC_XA=0
    _lc_parse "$1"
    local -a a=()
    local w k
    # A program word that is not literal (its basename is what runs; a $dir/ in front is fine).
    if [ -n "$PROG_WORD" ]; then
        case "$PROG_WORD" in "$LC_OP"*) PROG="(opaque)" ;; esac
        case "$PROG" in *'$'*) PROG="(opaque)" ;; esac
        PROG_WORD=${PROG_WORD#"$LC_OP"}
        PROG_WORD=${PROG_WORD//"$LC_DL"/\$}
        [ "$PROG" = "(opaque)" ] || PROG=${PROG//"$LC_DL"/\$}
    fi
    for w in "${ARGS[@]+"${ARGS[@]}"}"; do
        case "$w" in "$LC_OP"* | *'$'*) SEG_OPAQUE=1 ;; esac
        w=${w#"$LC_OP"}
        a+=("${w//"$LC_DL"/\$}")
    done
    ARGS=("${a[@]+"${a[@]}"}")
    [ "$LC_XA" = 1 ] && [ -n "$PROG" ] && SEG_OPAQUE=1
    for ((k = 0; k < ${#PAYLOADS[@]}; k++)); do
        w=${PAYLOADS[$k]//"$LC_OP"/}
        PAYLOADS[k]=${w//"$LC_DL"/\$}
    done
    for ((k = 0; k < ${#SEG_ENV[@]}; k++)); do SEG_ENV[k]=${SEG_ENV[$k]//"$LC_DL"/\$}; done
    return 0
}

_lc_parse() {
    local -a raw=() t=()
    local w
    read -r -a raw <<<"$1"
    for w in "${raw[@]+"${raw[@]}"}"; do
        if [ "${#w}" -gt 2000 ]; then
            w=$(printf '%s' "$w" | tr "$LC_US$LC_NL" ' \n') # ${w//} is quadratic on a big heredoc body
        else
            w=${w//$LC_US/ }
            w=${w//$LC_NL/$'\n'}
        fi
        case "$w" in
        "$LC_PI") SEG_PIPED=1 ;;
        "$LC_CD") SEG_COND=1 ;;
        "$LC_MT"*) SEG_CWD=${w#?} ;;
        "$LC_GC"*) SEG_GITCFG+=("${w#?}") ;;
        "$LC_GD"*) SEG_GITDIR=${w#?} ;;
        "$LC_IN"*) w=${w#?}; SEG_STDIN+=${w//"$LC_DL"/\$} ;;
        "$LC_INX"*) w=${w#?}; SEG_STDIN+=${w//"$LC_DL"/\$} SEG_STDIN_EXPANDS=1 ;;
        "$LC_RD"*) w=${w#?}; w=${w#"$LC_OP"}; SEG_REDIR+=("${w//"$LC_DL"/\$}") ;;
        "$LC_RI"*) w=${w#?}; w=${w#"$LC_OP"}; SEG_RIN+=("${w//"$LC_DL"/\$}") ;;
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
            export | declare | typeset | local | readonly | coproc | su | runuser | script | kstart | kstart5 | kstart6 | \
            strace | ltrace | valgrind)
            wrap=$w
            wpos=0
            [ "$w" = xargs ] && LC_XA=1
            ;;
        if | while | until | '{') SEG_KWOPEN=$((SEG_KWOPEN + 1)) ;;
        '}') SEG_KWCLOSE=$((SEG_KWCLOSE + 1)) ;;
        then | do | else | elif | '!' | function) ;;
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
    local nrin=${#SEG_RIN[@]}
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
                if [ "$nrin" -gt 0 ]; then
                    r=("${SEG_RIN[$((nrin - 1))]}") # bash < script.sh
                    break
                fi
                [ -n "$SEG_STDIN" ] && PAYLOADS+=("$SEG_STDIN")
                PROG="(shell-stdin)"
                return 0
            fi
            [ "$w" = busybox ] && continue
            break
            ;;
        python | python2 | python3 | python3.* | pypy | pypy3)
            r=("${r[@]:1}")
            local stdin_script=0
            while [ "${#r[@]}" -gt 0 ]; do
                case "${r[0]}" in
                -c) _lc_code_payloads "${r[1]:-}"; PROG="(python -c)"; ARGS=("${r[@]:2}"); return 0 ;;
                -m)
                    r=("${r[@]:1}")
                    [ "${r[0]:-}" = runpy ] && r=("${r[@]:1}") # python -m runpy MODULE runs MODULE
                    break
                    ;;
                -) r=("${r[@]:1}"); stdin_script=1; break ;;
                -W | -X) r=("${r[@]:2}") ;;
                -*) r=("${r[@]:1}") ;;
                *) break ;;
                esac
            done
            if [ "$stdin_script" = 1 ] || [ "${#r[@]}" -eq 0 ]; then
                if [ "$nrin" -gt 0 ]; then
                    r=("${SEG_RIN[$((nrin - 1))]}" "${r[@]+"${r[@]}"}") # python3 - < script.py
                    break
                fi
                _lc_code_payloads "$SEG_STDIN"
                PROG="(python-stdin)"
                ARGS=("${r[@]+"${r[@]}"}")
                return 0
            fi
            break
            ;;
        node | nodejs | deno | bun | tsx | ts-node)
            if [ "$w" = bun ] && [ "${r[1]:-}" = x ]; then r=("${r[@]:2}"); continue; fi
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
    PROG_WORD=${r[0]}
    PROG=${r[0]##*/}
    PROG=${PROG#npm:} # deno run npm:wrangler
    PROG=${PROG#jsr:}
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
    parallel)
        # parallel CMD ::: ARGS runs CMD with arguments it adds; parallel ::: "CMD"... runs each
        local -a tp=() pa=()
        local sep=0
        for w in "${ARGS[@]+"${ARGS[@]}"}"; do
            case "$w" in
            ::: | :::: | :::+ | ::::+) sep=1 ;;
            -*) [ "$sep" = 0 ] && [ "${#tp[@]}" -eq 0 ] && continue ;;
            *) if [ "$sep" = 1 ]; then pa+=("$w"); else tp+=("$w"); fi ;;
            esac
        done
        if [ "${#tp[@]}" -gt 0 ]; then PAYLOADS+=("${tp[*]} \$"); else PAYLOADS+=("${pa[@]+"${pa[@]}"}"); fi
        ;;
    at | batch) [ -n "$SEG_STDIN" ] && PAYLOADS+=("$SEG_STDIN"); PROG="(shell-stdin)" ;;
    ssh)
        lc_ssh_split
        [ "${#LC_SSH_CMD[@]}" -gt 0 ] && PAYLOADS+=("${LC_SSH_CMD[*]}")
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

lc_unchecked() {
    case "$PROG" in
    "(opaque)")
        LC_REASON="the program name '$PROG_WORD' is not a literal word (a \$variable, \$( ), backtick, brace or ANSI-C escape decides it), so it cannot be checked. Write the program name out."
        return 0
        ;;
    "(too-deep)")
        LC_REASON="commands nested more than 4 levels deep (eval, bash -c, a shell fed by a pipe) are not checked. Run the inner command directly."
        return 0
        ;;
    esac
    return 1
}

has_arg() {
    local a w
    for a in "${ARGS[@]+"${ARGS[@]}"}"; do
        for w in "$@"; do [ "$a" = "$w" ] && return 0; done
    done
    return 1
}

lc_opt() {
    local w=${1%%=*}
    [ "${#w}" -ge "$3" ] && [ "${2#"$w"}" != "$2" ]
}

lc_path() {
    local p=$1 base=${SEG_CWD:-$PWD} c
    case "$p" in \~) p=$HOME ;; \~/*) p=$HOME/${p#\~/} ;; esac
    if [ "${p:0:1}" != / ]; then
        if [ "$base" = "?" ]; then
            LC_PATH="?/$p"
            return 0
        fi
        p=$base/$p
    fi
    local -a parts=() st=()
    IFS=/ read -r -a parts <<<"$p"
    for c in "${parts[@]+"${parts[@]}"}"; do
        case "$c" in
        '' | .) ;;
        ..) [ "${#st[@]}" -gt 0 ] && st=("${st[@]:0:${#st[@]}-1}") ;;
        *) st+=("$c") ;;
        esac
    done
    local IFS=/
    LC_PATH="/${st[*]+"${st[*]}"}"
}

lc_ssh_split() {
    LC_SSH_OPTS=()
    LC_SSH_DEST=""
    LC_SSH_CMD=()
    local -a sa=("${ARGS[@]+"${ARGS[@]}"}")
    while [ "${#sa[@]}" -gt 0 ]; do
        case "${sa[0]}" in
        -[FJlop]) LC_SSH_OPTS+=("${sa[0]}" "${sa[1]:-}"); sa=("${sa[@]:2}") ;;
        -[FJlop]?*) LC_SSH_OPTS+=("${sa[0]}"); sa=("${sa[@]:1}") ;;
        -[bcDEeIiLmOPQRSWw]) sa=("${sa[@]:2}") ;;
        --) sa=("${sa[@]:1}"); break ;;
        -*) sa=("${sa[@]:1}") ;;
        *) break ;;
        esac
    done
    LC_SSH_DEST=${sa[0]:-}
    LC_SSH_CMD=("${sa[@]:1}")
}
