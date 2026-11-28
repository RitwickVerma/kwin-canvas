#!/usr/bin/env bash
# Part of lib-cmd.sh, which sources it: git_push_reason and forge_reason.
# Vendored unedited beside lib-cmd.sh; every copy is byte-identical to the canonical one (Hermes
# skill quality-bar, scripts/agent-hooks/). Change it there, run test-lib-cmd.sh, then re-vendor.
# shellcheck disable=SC2034 # the SEG_*, LC_* results are read by lib-cmd.sh and the guards

git_push_reason() {
    local protected_re="$1" cwd="${2:-.}"
    [ "$PROG" = git ] || return 1
    [ -n "$SEG_CWD" ] && cwd=$SEG_CWD
    local -a a=("${ARGS[@]+"${ARGS[@]}"}") gitc=(-C "$cwd") cfg=("${SEG_GITCFG[@]+"${SEG_GITCFG[@]}"}")
    local i=0 sub="" w e unknown=0 gd=$SEG_GITDIR
    [ "$cwd" = "?" ] && unknown=1
    for e in "${SEG_ENV[@]+"${SEG_ENV[@]}"}"; do
        case "$e" in
        GIT_DIR=*) gd=${e#GIT_DIR=} ;;
        GIT_WORK_TREE=*) gitc+=("--work-tree=${e#*=}") ;;
        esac
    done
    if [ -n "$gd" ]; then
        case "$gd" in *'$'*) unknown=1 ;; *) gitc+=("--git-dir=$gd") ;; esac
    fi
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
    case "${gitc[*]}" in *'$'*) unknown=1 ;; esac
    local -a rest=("${a[@]:$((i + 1))}")
    local c al=""
    if [ -n "$sub" ] && [ "$sub" != push ] && [ "$sub" != send-pack ] && [ "$sub" != subtree ]; then
        for c in "${cfg[@]+"${cfg[@]}"}"; do
            case "$c" in "alias.$sub="*) al=${c#*=} ;; esac
        done
        [ -n "$al" ] || [ "$unknown" = 1 ] || al=$(git "${gitc[@]}" config --get "alias.$sub" 2>/dev/null || true)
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
    if [ "$sub" = subtree ]; then
        [ "${rest[0]:-}" = push ] || return 1
        local last=""
        for w in "${rest[@]:1}"; do case "$w" in -P | --prefix | -m | --message) ;; -*) ;; *) last=$w ;; esac; done
        last=${last##*:}
        last=${last#refs/heads/}
        if [ -z "$last" ] || [[ $last == *'$'* ]] || [[ $last =~ ^(${protected_re})$ ]]; then
            echo "git subtree push targets protected branch '$last'"
            return 0
        fi
        return 1
    fi
    case "$sub" in push | send-pack) ;; *) return 1 ;; esac
    local -a pos=() specs=() opts=()
    local k=0 repo="" dry=0
    while [ "$k" -lt "${#rest[@]}" ]; do
        w=${rest[$k]}
        case "$w" in
        --all | --mirror | --branches)
            echo "git push $w would update the protected branch"
            return 0
            ;;
        -n | --dry-run | -h | --help) dry=1 ;;
        --repo) repo=${rest[$((k + 1))]:-}; k=$((k + 1)) ;;
        --repo=*) repo=${w#--repo=} ;;
        -o | --push-option) opts+=("${rest[$((k + 1))]:-}"); k=$((k + 1)) ;;
        --push-option=*) opts+=("${w#*=}") ;;
        -o?*) opts+=("${w#-o}") ;;
        --receive-pack | --exec) k=$((k + 1)) ;;
        -*) ;;
        *) pos+=("$w") ;;
        esac
        k=$((k + 1))
    done
    [ "$dry" = 1 ] && return 1
    for c in "${cfg[@]+"${cfg[@]}"}"; do
        case "$(printf '%s' "${c%%=*}" | tr '[:upper:]' '[:lower:]')" in push.pushoption) opts+=("${c#*=}") ;; esac
    done
    if [ "$unknown" = 0 ]; then
        while IFS= read -r c; do [ -n "$c" ] && opts+=("$c"); done < <(git "${gitc[@]}" config --get-all push.pushOption 2>/dev/null)
    fi
    for c in "${opts[@]+"${opts[@]}"}"; do
        case "$c" in
        *'$'*)
            echo "git push option '$c' is not a literal word, so it cannot be checked"
            return 0
            ;;
        merge_request.merge_when_pipeline_succeeds* | merge_request.auto_merge*)
            echo "git push -o $c merges the MR as soon as its pipeline passes; the owner merges"
            return 0
            ;;
        esac
    done
    if [ -n "$repo" ]; then
        specs=("${pos[@]+"${pos[@]}"}")
    else
        repo=${pos[0]:-origin}
        specs=("${pos[@]:1}")
    fi
    local cur="" tgt spec dst
    [ "$unknown" = 0 ] && cur=$(git "${gitc[@]}" branch --show-current 2>/dev/null || true)
    if [ "${#specs[@]}" -eq 0 ]; then
        if [ "$unknown" = 1 ]; then
            echo "git push with no branch named, from a repository this guard cannot follow (a cd or GIT_DIR it cannot resolve); name the branch: git push origin <branch>"
            return 0
        fi
        # No refspec: the checked-out branch, where it would push to, and configured push refspecs.
        specs=("$cur")
        tgt=$(git "${gitc[@]}" rev-parse --abbrev-ref --symbolic-full-name '@{push}' 2>/dev/null || true)
        [ -n "$tgt" ] && specs+=("${tgt#*/}")
        while IFS= read -r c; do [ -n "$c" ] && specs+=("$c"); done < <(git "${gitc[@]}" config --get-all "remote.$repo.push" 2>/dev/null)
    fi
    for c in "${cfg[@]+"${cfg[@]}"}"; do
        case "$c" in remote.*.push=*) specs+=("${c#*=}") ;; esac
    done
    for spec in "${specs[@]}"; do
        dst=${spec#+}
        dst=${dst##*:}
        case "$dst" in
        *'$'* | *'*'* | *'{'* | *'?'* | *'['*)
            echo "git push refspec '$spec' cannot be checked (an expansion or a glob); name the branch literally"
            return 0
            ;;
        esac
        if { [ "$dst" = HEAD ] || [ "$dst" = @ ]; } && [ "$unknown" = 1 ]; then
            echo "git push $dst from a repository this guard cannot follow; name the branch literally"
            return 0
        fi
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
    local protected_re="$1" cwd="${2:-.}" cur a k
    [ -n "$SEG_CWD" ] && [ "$SEG_CWD" != "?" ] && cwd=$SEG_CWD
    case "$PROG" in
    glab)
        case "${ARGS[0]:-}:${ARGS[1]:-}" in
        mr:merge) echo "glab mr merge merges into the protected branch; the owner merges"; return 0 ;;
        ci:retry | job:retry | pipeline:retry)
            echo "glab ${ARGS[0]} retry re-runs a job whose branch this guard cannot see (a master deploy job included); the owner retries those"
            return 0
            ;;
        alias:set)
            local exp=${ARGS[3]:-}
            case "$exp" in '!'*) echo "glab alias set defines a shell alias, which this guard cannot follow"; return 0 ;; esac
            local -a saved=("${ARGS[@]}")
            read -r -a ARGS <<<"$exp"
            if forge_reason "$protected_re" "$cwd"; then return 0; fi
            ARGS=("${saved[@]}")
            ;;
        ci:run | pipeline:run | ci:trigger | job:play | ci:play)
            cur=$(git -C "$cwd" branch --show-current 2>/dev/null || true)
            if [ "${ARGS[1]}" = trigger ] || [ "${ARGS[1]}" = play ]; then
                echo "glab ${ARGS[0]} ${ARGS[1]} starts a manual job (deploy/ops jobs are manual); the owner runs those"
                return 0
            fi
            for ((k = 0; k < ${#ARGS[@]}; k++)); do
                a=${ARGS[$k]}
                case "$a" in
                -b | --branch) cur=${ARGS[$((k + 1))]:-} ;;
                --branch=* | -b=*) cur=${a#*=} ;;
                -b?*) cur=${a#-b} ;;
                esac
            done
            if [[ $cur == *'$'* ]] || [[ $cur =~ ^(refs/heads/)?(${protected_re})$ ]]; then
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
        if [[ $all =~ (/pipeline|/trigger/pipeline)(\?|[[:space:]]|$) ]] && [[ $all =~ (ref=|ref[[:space:]]|ref\":\")(refs/heads/)?(${protected_re})([^A-Za-z0-9_-]|$) ]]; then
            echo "$PROG starts a pipeline on a protected branch through the API"
            return 0
        fi
        if [[ $all =~ /jobs/[0-9]+/play ]] || [[ $all =~ /(jobs|pipelines)/[0-9]+/retry ]]; then
            echo "$PROG plays or retries a job through the API; the owner runs those"
            return 0
        fi
        ;;
    esac
    return 1
}
