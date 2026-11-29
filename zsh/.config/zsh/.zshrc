# Tibor's zshrc.

# Measure start-up performance?
ZSHZPROF=0  # 0=no, 1=yes

# Load zprof optionally
[ $ZSHZPROF -gt 0 ] && zmodload zsh/zprof

# Interactive shell configuration

# Enable bracketed paste (prevents \e[200~ leaking as literal text)
autoload -Uz bracketed-paste-magic
zle -N bracketed-paste bracketed-paste-magic

# Fzf with rg
export FZF_DEFAULT_COMMAND='rg --files --hidden --follow --glob "!.git/*"'

# Fzf to use fd (fdfind on Debian) instead of find for path candidates
_fzf_fd() {
    if command -v fd >/dev/null 2>&1; then
        command fd "$@"
    else
        command fdfind "$@"
    fi
}

_fzf_compgen_path() {
    _fzf_fd --hidden --follow --exclude ".git" . "$1"
}

_fzf_compgen_dir() {
    _fzf_fd --type d --hidden --follow --exclude ".git" . "$1"
}

# GPG terminal for pinentry
GPG_TTY=$(tty)
export GPG_TTY

# Claude Code client
export COLORTERM=truecolor

# Configure where to install Zsh plugins
ZSHPLUGGED=$HOME/.zsh/plugged

# Install Zsh plugins if necessary
if [ ! -d $ZSHPLUGGED ]; then
    mkdir -p $ZSHPLUGGED && cd $ZSHPLUGGED
    git clone https://github.com/zsh-users/zsh-syntax-highlighting
    git clone https://github.com/zsh-users/zsh-autosuggestions
    git clone https://github.com/zsh-users/zsh-history-substring-search
    git clone https://github.com/changyuheng/zsh-interactive-cd
    git clone https://github.com/zsh-users/zsh-completions
fi

# Autosuggestions (zsh-users/zsh-autosuggestions)
source $ZSHPLUGGED/zsh-autosuggestions/zsh-autosuggestions.zsh

# Completions (zsh-users/zsh-completions)
# Ensure Homebrew completions are available (in case .zprofile wasn't sourced)
[[ -d /opt/homebrew/share/zsh/site-functions ]] && fpath=(/opt/homebrew/share/zsh/site-functions $fpath)
fpath=($ZSHPLUGGED/zsh-completions/src /usr/share/zsh/vendor-completions $fpath)
autoload -Uz compinit
_zcompdump="${XDG_CACHE_HOME:-$HOME/.cache}/zsh/zcompdump"
mkdir -p "${_zcompdump:h}"
if [[ ! -f "$_zcompdump" ]] || [[ $(date +'%j') != $(stat -f '%Sm' -t '%j' "$_zcompdump" 2>/dev/null) ]]; then
  compinit -d "$_zcompdump"
else
  compinit -C -d "$_zcompdump"
fi
unset _zcompdump

# The shell-backed `git f` alias chooses remotes dynamically. Present it to
# Git's completion machinery as the native fetch command.
_git_f() {
  words[__git_cmd_idx]=fetch
  _git_fetch "$@"
}

# The shell-backed `git l` alias only selects a default output format. Keep
# native log option and revision completion for every supplied argument.
_git_l() {
  words[__git_cmd_idx]=log
  _git_log "$@"
}

# Complete the explicit workflows understood by the shell-backed `git x`
# dispatcher, and local branch names where land-branch expects one.
_git_x() {
  local subcommands="land-branch land-pr"
  local subcommand

  subcommand=$(__git_find_on_cmdline "$subcommands")
  if [ -z "$subcommand" ]; then
    __gitcomp "$subcommands"
    return
  fi

  case "$subcommand" in
  land-branch) __gitcomp_nl "$(__git_heads)" ;;
  esac
}

# Completion matching: exact -> case-insensitive -> partial-word at separators -> substring
zstyle ':completion:*' matcher-list '' 'm:{a-zA-Z}={A-Za-z}' 'r:|[._-]=* r:|=*' 'l:|=* r:|=*'

# History substring searching (zsh-users/zsh-history-substring-search)
source $ZSHPLUGGED/zsh-history-substring-search/zsh-history-substring-search.zsh
HISTORY_SUBSTRING_SEARCH_HIGHLIGHT_FOUND=''
HISTORY_SUBSTRING_SEARCH_HIGHLIGHT_NOT_FOUND=''

# cd (changyuheng/zsh-interactive-cd)
source $ZSHPLUGGED/zsh-interactive-cd/zsh-interactive-cd.plugin.zsh

# Snappy Esc → command-mode switch (default 40 = 400ms is laggy)
KEYTIMEOUT=1

# Use vi bindings (must come before custom bindings)
bindkey -v

# Discard unknown CSI input without changing vi mode or waiting indefinitely.
zmodload zsh/zselect
_discard_csi() {
    emulate -L zsh
    unsetopt multibyte
    local char
    # Bound malformed input as well as the wait for each remaining byte.
    repeat 64; do
        if (( ! (KEYS_QUEUED_COUNT || PENDING) )); then
            zselect -t "$KEYTIMEOUT"
            (( KEYS_QUEUED_COUNT || PENDING )) || return 0
        fi
        read -r -s -k 1 char || return 0
        case $char in
            [@-~]) return 0 ;;
            [\ -\?]) ;;
            *) zle -U "$char"; return 0 ;;
        esac
    done
}
zle -N _discard_csi
bindkey -M viins '^[[' _discard_csi
bindkey -M vicmd '^[[' _discard_csi

# Bind arrow keys for history prefix search (like Bash's history-search-backward)
bindkey '^[[A' history-beginning-search-backward
bindkey '^[[B' history-beginning-search-forward
bindkey '^[OA' history-beginning-search-backward
bindkey '^[OB' history-beginning-search-forward
bindkey '^P' history-beginning-search-backward
bindkey '^N' history-beginning-search-forward
bindkey '^[[5~' history-beginning-search-backward
bindkey '^[[6~' history-beginning-search-forward

# Bind Home/End keys (both escape code variants for Tmux compatibility)
bindkey '^[[H' beginning-of-line
bindkey '^[OH' beginning-of-line
bindkey '^[[F' end-of-line
bindkey '^[OF' end-of-line

# Emacs-inspired comforts in vi insert mode (not exact Emacs semantics).
# (Ctrl-W backward-kill-word, Ctrl-U kill-line-backward, Ctrl-R history search work by default)
bindkey -M viins '^A' beginning-of-line
bindkey -M viins '^E' end-of-line
bindkey -M viins '^B' backward-word
bindkey -M viins '^F' forward-word
bindkey -M viins '^K' kill-line
bindkey -M viins '^Y' yank
bindkey -M viins '^[d' kill-word
bindkey -M viins '^[f' forward-word
bindkey -M viins '^[b' backward-word

# Edit current command line in $EDITOR (long pipelines benefit from full Neovim)
autoload -Uz edit-command-line
zle -N edit-command-line
bindkey -M viins '^X^E' edit-command-line
bindkey -M vicmd 'v'    edit-command-line

# In vi normal mode, k/j walk history with prefix search (matches arrow keys)
bindkey -M vicmd 'k' history-beginning-search-backward
bindkey -M vicmd 'j' history-beginning-search-forward

# Treat legacy Shift+Return (ESC CR) as normal Enter at the shell prompt.
# The abbreviation widget below later wraps this to expand before accepting.
bindkey '^[^M' accept-line

# Disable terminal bell/beep
unsetopt BEEP

# Treat ! literally at interactive prompts.  History expansion breaks common
# pasted payloads such as curl data, JSON, URLs, and passwords.
unsetopt BANG_HIST

# Shortcuts for some directories
setopt autonamedirs
r=$HOME/Code/github.com/reanahub
o=$HOME/Code/github.com/cernopendata/opendata.cern.ch
a=$HOME/Code/github.com/cernanalysispreservation/analysispreservation.cern.ch
i=$HOME/Code/github.com/inveniosoftware

# cdr / cd to recent directories
autoload -Uz chpwd_recent_dirs cdr add-zsh-hook
add-zsh-hook chpwd chpwd_recent_dirs

# History
HISTFILE=$HOME/.cache/zsh/history
HISTSIZE=90000
SAVEHIST=90000

# Do not share history between terminals with my Tmux workflow
setopt no_share_history
unsetopt share_history

# Allow '>' redirection to overwrite existing files
setopt clobber

# Useful aliases
alias b="$BROWSER"
alias cp='cp -i'
alias gg="lazygit"
alias i3lock="i3lock -c 000000"
alias kgd="kubectl get deployments"
alias kgdw="kubectl get deployments -o wide"
alias kgj="kubectl get jobs"
alias kgjw="kubectl get jobs -o wide"
alias kgn="kubectl get nodes -o wide"
alias kgnw="kubectl get nodes -o wide --show-labels"
alias kgp="kubectl get pods"
alias kgpw="kubectl get pods -o wide"
alias kgpwa="kubectl get pods -o wide --all-namespaces"
alias kgs="kubectl get services"
alias kgsw="kubectl get services -o wide"
alias kgx="kubectl get secrets"
alias kgxw="kubectl get secrets -o wide"
alias l="ls -la --color"
alias ll="ls -l --color"
alias mv='mv -i'
alias rm='rm -i'
alias t="tmux"
alias v="nvim"
alias vim="nvim"
alias wr='workon reana && eval "$(reana-dev client-setup-environment)"'

# Command abbreviations: Space/Tab expand exact pre-cursor keys; Enter
# expands only a bare abbreviation. Tab then runs normal completion.
# Keep keys to one lowercase letter; test.sh enforces it.
# `r` intentionally replaces Zsh's history-repeat builtin (use `builtin r`).
typeset -gA ZSH_ABBREVS=(
    d docker
    g git
    k kubectl
    o open
    r reana-client-go
)
_expand_abbrev_space() {
    [[ -n $ZSH_ABBREVS[$LBUFFER] ]] && LBUFFER=$ZSH_ABBREVS[$LBUFFER]
    zle .self-insert
}
_expand_abbrev_tab() {
    [[ -n $ZSH_ABBREVS[$LBUFFER] ]] && LBUFFER=$ZSH_ABBREVS[$LBUFFER]' '
    # Fzf's `fzf --zsh` integration rebinds Tab; defer to it when present.
    if (( $+widgets[fzf-completion] )); then
        zle fzf-completion
    else
        zle expand-or-complete
    fi
}
_expand_abbrev_accept() {
    [[ -n $ZSH_ABBREVS[$BUFFER] ]] && BUFFER=$ZSH_ABBREVS[$BUFFER]
    zle .accept-line
}
zle -N _expand_abbrev_space
zle -N _expand_abbrev_tab
zle -N _expand_abbrev_accept
bindkey -M viins ' '    _expand_abbrev_space
bindkey -M viins '^M'   _expand_abbrev_accept
bindkey -M viins '^[^M' _expand_abbrev_accept
bindkey -M vicmd '^M'   _expand_abbrev_accept

# Ignore Ctrl-J at the prompt; keep it available to terminal applications.
bindkey -r -M viins '^J'
bindkey -r -M vicmd '^J'

# Kubectl completion - lazy loaded
__kubectl_lazy_load() {
    unfunction kubectl 2>/dev/null
    [[ -o interactive ]] && source <(command kubectl completion zsh)
    kubectl() { command kubectl "$@" }
    export _kubectl_completion_loaded=1
}

kubectl() {
    __kubectl_lazy_load
    kubectl "$@"
}

_kubectl_lazy_completion() {
    __kubectl_lazy_load
    _kubectl "$@"
}

compdef _kubectl_lazy_completion kubectl

# K9s completion - lazy loaded
__k9s_lazy_load() {
    # Unfunction the command wrapper to avoid interference
    unfunction k9s 2>/dev/null
    # Load k9s completion if available (interactive only; non-interactive
    # shells don't have completion wired up, and sourcing it there warns from
    # compdef)
    if [[ -o interactive ]] && command -v k9s &> /dev/null; then
        source <(command k9s completion zsh)
    fi
    # Recreate command wrapper without lazy loading (since it's now loaded)
    k9s() { command k9s "$@" }
    # Mark as loaded
    export _k9s_completion_loaded=1
}

# Lazy load k9s completion when k9s is used for the first time
k9s() {
    __k9s_lazy_load
    k9s "$@"
}

# Completion trigger function that loads k9s on first TAB
_k9s_lazy_completion() {
    __k9s_lazy_load
    # Now call the real k9s completion function
    _k9s "$@"
}

# Set up completion to trigger lazy load
compdef _k9s_lazy_completion k9s

alias rg='command rg --line-number --with-filename --no-heading --hidden --glob "!.git/"'

# Virtualenv helpers (replacing virtualenvwrapper)
workon() { source ~/.virtualenvs/${1}/bin/activate }
mkvirtualenv() {
  local python_bin="python3"
  local OPTIND=1 opt
  while getopts "p:" opt; do
    case $opt in
      p) python_bin="$OPTARG" ;;
      *) ;;
    esac
  done
  shift $((OPTIND - 1))
  local name=$1
  ${python_bin} -m venv ~/.virtualenvs/${name} && workon ${name}
}
lsvirtualenvs() { local d; for d in ~/.virtualenvs/*/; do [ -d "$d" ] && basename "$d"; done }
rmvirtualenv() {
  if [ "$#" -ne 1 ] || [ -z "$1" ]; then
    echo "usage: rmvirtualenv <name>" >&2
    return 2
  fi

  case $1 in
  .|..|*/*)
    echo "rmvirtualenv: invalid environment name: $1" >&2
    return 2
    ;;
  esac

  local target="$HOME/.virtualenvs/$1"
  command rm -rf -- "$target"
}

# SSH agent
# $(ssh-add -l | grep -q 'The agent has no identities') && ssh-add

# Use mise activate for full PATH/env management (hooks, auto-venv, etc.)
eval "$(mise activate zsh)"

# Prompt
eval "$(starship init zsh)"

# Change terminal window titles
set_terminal_window_title() {
    local cmd=$(echo $1 | cut -d' ' -f1)
    if [ "$cmd" != "" ]; then
        echo -ne "\033]0;$cmd\007"
    else
        echo -ne "\033]0;$(basename "$PWD")\007"
    fi
}

# Show the current directory in the title before each prompt
typeset -ga precmd_functions
precmd_functions+=(set_terminal_window_title)

# Reset cursor visibility before each prompt (prevents invisible cursor)
_reset_cursor() { echo -ne '\e[?25h\e[6 q' }
precmd_functions+=(_reset_cursor)

# Cursor shape reflects vi keymap: bar in insert, block in normal
_vi_cursor_shape() {
    case $KEYMAP in
        vicmd|visual) echo -ne '\e[2 q' ;;
        main|viins|*) echo -ne '\e[6 q' ;;
    esac
}

# Compose cursor updates with Starship's vi-mode prompt hook
autoload -Uz add-zle-hook-widget
add-zle-hook-widget keymap-select _vi_cursor_shape
add-zle-hook-widget line-init _vi_cursor_shape

# Show the running command in the title before execution
typeset -ga preexec_functions
preexec_functions+=(set_terminal_window_title)

# Fuzzy finder - cached for faster startup
_fzf_completion_cache="$HOME/.cache/zsh/fzf-completion.zsh"
if [[ ! -f "$_fzf_completion_cache" ]] || [[ $(command -v fzf) -nt "$_fzf_completion_cache" ]]; then
    mkdir -p "${_fzf_completion_cache:h}"
    fzf --zsh > "$_fzf_completion_cache" 2>/dev/null
fi
[[ -f "$_fzf_completion_cache" ]] && source "$_fzf_completion_cache"
unset _fzf_completion_cache

# Restore abbreviation expansion on Tab; Fzf's source rebinds `^I` to fzf-completion.
bindkey -M viins '^I' _expand_abbrev_tab

# Load local host customisations
[ -f $HOME/.zshrc.local ] && source $HOME/.zshrc.local

# Load Zoxide
eval "$(zoxide init zsh)"

# Syntax highlighting (zsh-users/zsh-syntax-highlighting)
# Limit syntax highlighting to shorter inputs for better performance for longer inputs
ZSH_HIGHLIGHT_MAXLENGTH=100
source $ZSHPLUGGED/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh

# Load keychain
# eval $(keychain --eval --agents ssh --quick --quiet)

# Report on performance
[ $ZSHZPROF -gt 0 ] && zprof
