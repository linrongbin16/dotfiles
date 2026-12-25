#!/bin/zsh

# Sourced by `.zshrc` and safe from `bash` too: zsh-only blocks (`git-prompt.zsh`,
# `bindkey`, `setopt`) are skipped, while aliases, PATH and `TERM` still apply.

# performance: Apple M1 defaults to 61440; fall back to the classic 10240.
if [ -n "${ZSH_VERSION:-}" ]; then
  ulimit -n 61440 2>/dev/null || ulimit -n 10240
  ulimit -u 2660
fi

# The sourcing shell, not the login shell: `$SHELL` stays `/bin/zsh` in a bash
# subshell, where `bindkey` does not exist.
if [ -n "${ZSH_VERSION:-}" ]; then
  DOTFILES_SHELL=zsh
else
  DOTFILES_SHELL=bash
fi

# shell predicates: cheap builtins, so they run first; the blocks below then
# decide whether to intercept a command and whether the tool exists.
#
# `_is_interactive` reads `$-` (`i` only in an interactive shell, in both bash
# and zsh), so CI, plain scripts, cron and `ssh host cmd` skip interception.
_is_interactive() {
  case $- in
  *i*) return 0 ;;
  *) return 1 ;;
  esac
}

# `_is_agent` detects a shell spawned by a coding agent from its marker:
#   AI_AGENT         Claude Code (>= 2.1.138), OpenCode, pi, GitHub Copilot CLI
#   CLAUDECODE       Claude Code, the widest Claude marker
#   CODEX_THREAD_ID  Codex CLI shell commands
#   CURSOR_AGENT     Cursor Agent
#   GEMINI_CLI       Gemini CLI
#   OMPCODE          omp (it also sets CLAUDECODE and `AGENT=1` for compatibility)
#   OPENCODE         OpenCode (it also sets a very generic `AGENT=1`)
#   PI_CODING_AGENT  pi (>= 0.67.1)
#   DSH_SHELL        dsh (managed shell env)
#   DSH_SESSION_ID   dsh terminal sessions
_is_agent() {
  [ -n "${AI_AGENT:-}${CLAUDECODE:-}${CODEX_THREAD_ID:-}${CURSOR_AGENT:-}${GEMINI_CLI:-}${OMPCODE:-}${OPENCODE:-}${PI_CODING_AGENT:-}${DSH_SHELL:-}${DSH_SESSION_ID:-}" ]
}

# ls
alias l="eza -lh"
alias ll="eza -alh"

# lazygit
alias lg="lazygit"

# git
alias gs="git status"
alias gp="git pull"
alias gP="git push"
alias ga="git add"
alias gcm="git commit"

# gh
#
# Use the `gh` account that belongs to the repository: `user.name` from git
# config (an `includeIf` can override it per directory), whose token is passed
# through `GH_TOKEN` for this call only, leaving the active account untouched.
# `command gh` avoids recursing into this function; `printf ... >&2` works in
# bash, where zsh's `print -u2` does not exist.
gh() {
  local account token
  account=$(command git config --get user.name 2>/dev/null) || return 1
  if [ -z "$account" ]; then
    printf '%s\n' 'gh: current repository has no git user.name' >&2
    return 1
  fi

  if ! token=$( (unset GH_TOKEN GITHUB_TOKEN; command gh auth token --hostname github.com --user "$account") 2>/dev/null) || [ -z "$token" ]; then
    printf '%s\n' "gh: no stored login for '$account' (user.name); run: gh auth login" >&2
    return 1
  fi

  GH_TOKEN="$token" GITHUB_TOKEN= command gh "$@"
}

# cargo
export PATH="$HOME/.cargo/bin:$PATH"

# go
export GOPATH="$HOME/go" # user workspace
export PATH="$PATH:$GOPATH/bin"

# deno
if [ -f "$HOME/.deno/env" ]; then
  . "$HOME/.deno/env"
fi

# node
export NODE_USE_ENV_PROXY=1

# bun
if [ -d "$HOME/.bun/bin" ]; then
  export PATH="$PATH:$HOME/.bun/bin"
fi

# bob-nvim
if [ -d "$HOME/.local/share/bob/nvim-bin" ]; then
  export PATH="$PATH:$HOME/.local/share/bob/nvim-bin"
fi
if [ -d "$HOME/Library/Application Support/bob/nvim-bin" ]; then
  export PATH="$PATH:$HOME/Library/Application Support/bob/nvim-bin"
fi

# local bins
export PATH="$HOME/.local/bin:$PATH"

# mise
if command -v mise >/dev/null 2>&1; then
  eval "$(mise activate "$DOTFILES_SHELL")"
fi

# zoxide
if command -v zoxide >/dev/null 2>&1 && _is_interactive && ! _is_agent; then
  eval "$(zoxide init --cmd cd "$DOTFILES_SHELL")"
fi

# atuin
if [ -f "$HOME/.atuin/bin/env" ]; then
  . "$HOME/.atuin/bin/env"
fi
if command -v atuin >/dev/null 2>&1 && _is_interactive && ! _is_agent; then
  eval "$(atuin init "$DOTFILES_SHELL")"
fi

# git-prompt.zsh {{{
if [ "$DOTFILES_SHELL" = "zsh" ] && [ -f "$HOME/.zsh/git-prompt.zsh/git-prompt.zsh" ]; then
  source $HOME/.zsh/git-prompt.zsh/git-prompt.zsh

  # ZSH_THEME_GIT_PROMPT_PREFIX="["
  # ZSH_THEME_GIT_PROMPT_SUFFIX="] "
  # ZSH_THEME_GIT_PROMPT_SEPARATOR="|"
  ZSH_THEME_GIT_PROMPT_PREFIX=""
  ZSH_THEME_GIT_PROMPT_SUFFIX=""
  ZSH_THEME_GIT_PROMPT_SEPARATOR=" "
  ZSH_THEME_GIT_PROMPT_DETACHED="%{$fg_bold[cyan]%}:"
  ZSH_THEME_GIT_PROMPT_BRANCH="%{$fg_bold[magenta]%}"
  ZSH_THEME_GIT_PROMPT_UPSTREAM_PREFIX="%{$fg[red]%}(%{$fg[yellow]%}"
  ZSH_THEME_GIT_PROMPT_UPSTREAM_SUFFIX="%{$fg[red]%})"
  ZSH_THEME_GIT_PROMPT_UNMERGED="%{$fg[red]%}x"
  ZSH_THEME_GIT_PROMPT_STAGED="%{$fg[green]%}o"
  ZSH_THEME_GIT_PROMPT_UNSTAGED="%{$fg[red]%}+"
  ZSH_THEME_GIT_PROMPT_BEHIND="↓"
  ZSH_THEME_GIT_PROMPT_AHEAD="↑"
  ZSH_THEME_GIT_PROMPT_UNTRACKED="…"
  ZSH_THEME_GIT_PROMPT_CLEAN="%{$fg_bold[green]%}✓"
  ZSH_THEME_GIT_PROMPT_UPSTREAM_SYMBOL="%{$fg_bold[yellow]%}⟳"
  ZSH_THEME_GIT_PROMPT_STASHED="%{$fg[blue]%}⚑"

  # `$(gitprompt)` expands only with PROMPT_SUBST; the prompt is built here.
  setopt PROMPT_SUBST

  PROMPT=$'%F{blue}%~%f %b$(gitprompt)%f
%(12V.%F{242}%12v%f .)%(?.%F{cyan}.%F{red})❯%f '

  RPROMPT=''
fi
# git-prompt.zsh }}}

# xterm
export TERM="xterm-256color"

# zsh disable vi-mode, enforce emacs-mode
if [ "$DOTFILES_SHELL" = "zsh" ]; then
  bindkey -e
fi
