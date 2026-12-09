#!/bin/bash

# set -x

info() {
  local content="$*"
  printf "[dotfiles] - %s\n" "$content"
}

skip_info() {
  local old="$IFS"
  IFS='/'
  local target="'$*'"
  info "$target already exist, skip..."
  IFS=$old
}

# Target `install()` is working on, or empty for a bare command (e.g. an
# `apt-get` at the top level of `inst/apt.sh`).
DOTFILES_CURRENT_TARGET=""

# Set by a function that already explained its failure, so the handler does not
# append a vague "a command failed". Both shells name the `return` statement,
# which the handler clears as noise.
DOTFILES_FAILURE_REPORTED=0

# zsh has no `BASH_COMMAND`: a DEBUG trap records each command so the handler
# can name it, including the failing step of a multi-step `install`.
DOTFILES_LAST_COMMAND=""
if [ -n "${ZSH_VERSION:-}" ]; then
  trap 'DOTFILES_LAST_COMMAND=$ZSH_DEBUG_CMD' DEBUG
fi

# Failure handler installed by `install` as the `ERR` trap: without it `set -e`
# dies silently. `$?` comes through the default (`local` would reset it), and
# `code` avoids zsh's read-only `status`.
report_failure() {
  local code="${1:-$?}"
  local failed="${BASH_COMMAND:-${DOTFILES_LAST_COMMAND:-}}"

  # A returning function already explained itself, so clear `return`/`exit`
  # noise; still name `DOTFILES_CURRENT_TARGET` when `install()` set one.
  case "$failed" in
  return* | exit*) failed="" ;;
  esac

  if [ "$DOTFILES_FAILURE_REPORTED" = "1" ]; then
    exit "$code"
  fi

  if [ -n "$DOTFILES_CURRENT_TARGET" ]; then
    if [ -n "$failed" ]; then
      info "install '$DOTFILES_CURRENT_TARGET' with: '$failed' - failed (exit $code)"
    else
      info "install '$DOTFILES_CURRENT_TARGET' - failed (exit $code)"
    fi
  elif [ -n "$failed" ]; then
    info "'$failed' failed (exit $code)"
  else
    info "a command failed (exit $code)"
  fi
  exit "$code"
}

install() {
  local command="$1"
  local target="$2"
  if type "$target" >/dev/null 2>&1; then
    skip_info $target
    return 0
  fi

  info "install '$target' with: '$command'"
  # Run the command bare: inside `if` or behind `||` errexit is disabled, and a
  # multi-step installer would continue past its first failure.
  DOTFILES_CURRENT_TARGET="$target"
  eval "$command"
  DOTFILES_CURRENT_TARGET=""
  info "install '$target' with: '$command' - done"
}
