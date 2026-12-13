# ~/.bashrc: executed by bash(1) for non-login shells.

# 1. Fast-fail for non-interactive shells
[[ $- == *i* ]] || return

# HISTORY SETTINGS
export HISTCONTROL=ignoreboth:erasedups
export HISTIGNORE="ls:cd:pwd:exit:clear:history*"
export HISTSIZE=5000
export HISTFILESIZE=5000
shopt -s histappend checkwinsize

# Pull in commands appended by other shells. Using `history -n` (rather than
# appending every command with `history -a`) keeps `erasedups` effective, so
# repeated commands are collapsed before the list is written out at shell exit.
# Trade-off: a command becomes visible to other running shells when this shell
# exits (via histappend), not the instant it is typed.
_sync_history() {
    history -n
}

# PROMPT & GIT
# Read .git/HEAD directly (walking up to the repo root) so the common case
# needs no git process per prompt (the prompt's command substitution still
# forks a subshell). Falls back to git(1) for linked worktrees and
# submodules, where .git is a file pointing at the real git dir.
_git_branch() {
    local branch ref dir
    dir=$PWD
    while [[ ! -e $dir/.git ]]; do
        [[ $dir == / ]] && break
        dir=${dir%/*}
        [[ -n $dir ]] || dir=/
    done
    if [[ -d $dir/.git ]]; then
        IFS= read -r ref < "$dir/.git/HEAD" 2>/dev/null || return 0
        case $ref in
            ref:\ refs/heads/*) branch=${ref#ref: refs/heads/} ;;
            *) branch=${ref:0:7} ;; # detached HEAD: short hash
        esac
    else
        branch=$(git branch --show-current 2>/dev/null)
        # Detached HEAD (common for worktrees): show the short hash instead.
        [ -z "$branch" ] && branch=$(git rev-parse --short HEAD 2>/dev/null)
    fi
    [[ -n $branch ]] && printf '\[\e[35m\]%s\[\e[0m\] ' "$branch"
}

# Evaluate terminal color capability ONCE at startup, not every prompt
if [[ -x /usr/bin/tput ]] && tput setaf 1 >/dev/null 2>&1; then
    _set_prompt() {
        _sync_history
        PS1="\[\e]0;\u@\h: \w\a\][\[\e[32m\]\A\[\e[0m\]][\[\e[34m\]\h\[\e[0m\]][$(_git_branch)\[\e[33m\]\w\[\e[0m\]]\$ "
    }
    PROMPT_COMMAND="_set_prompt"
else
    PROMPT_COMMAND="_sync_history"
    PS1='[\A][\h][\w]\$ '
fi

# ALIASES & COMPLETION
[[ -f ~/.config/aliasrc ]] && source ~/.config/aliasrc

if ! shopt -oq posix; then
    if [[ -r /usr/share/bash-completion/bash_completion ]]; then
        source /usr/share/bash-completion/bash_completion
    elif [[ -r /etc/bash_completion ]]; then
        source /etc/bash_completion
    fi
fi

# FZF INTEGRATION
# Keep the native fzf history widget's deduplication, exact matching, and
# newest-first history order while retaining the preferred full-height UI.
export FZF_CTRL_R_OPTS='--height 100% --tiebreak=index --no-sort --exact --bind=ctrl-d:page-down,ctrl-u:page-up'

for _fzf_script in \
    /usr/share/doc/fzf/examples/key-bindings.bash \
    "$HOME/.fzf.bash" \
    /usr/share/fzf/key-bindings.bash \
    /usr/share/fzf/shell/key-bindings.bash; do
    if [[ -r "$_fzf_script" ]]; then
        source "$_fzf_script"
        break
    fi
done
unset _fzf_script

# Keep cross-shell history synchronization before Ctrl+R. The fzf-provided
# __fzf_history__ widget deduplicates identical commands for display.
if declare -F __fzf_history__ >/dev/null; then
    __fzf_history_with_sync__() {
        _sync_history
        __fzf_history__
    }
    bind -x '"\C-r": __fzf_history_with_sync__'
fi

# Set FZF previewer ONCE at startup
if command -v bat >/dev/null 2>&1; then
    export FZF_CTRL_T_OPTS="--preview 'bat --color=always --line-range :500 {}'"
else
    export FZF_CTRL_T_OPTS="--preview 'cat {}'"
fi
