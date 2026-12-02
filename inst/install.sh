#!/usr/bin/env zsh

set -Eeuo pipefail

# `./install` computed what this machine is and exported it, so it survives the
# `exec` into this shell. Check rather than re-derive: a missing one means this
# file was started some other way, and the install would otherwise run against
# an empty architecture.
: "${DOTFILES_HOME:?DOTFILES_HOME is not set - start the installation with ./install}"
: "${OS:?OS is not set - start the installation with ./install}"
: "${DOTFILES_ARCH:?DOTFILES_ARCH is not set - start the installation with ./install}"
: "${IS_ARM:?IS_ARM is not set - start the installation with ./install}"
: "${IS_MAC:?IS_MAC is not set - start the installation with ./install}"

. "$DOTFILES_HOME/inst/util.sh"

# Installed once, after `util.sh` defines `report_failure`. Covers the bare
# commands in `inst/apt.sh` and `inst/brew.sh` too, which are just as likely to
# fail as anything wrapped in `install()`.
trap 'report_failure' ERR

core_deps() {
  case "$OS" in
  Linux)
    . "$DOTFILES_HOME/inst/apt.sh"
    ;;
  Darwin)
    . "$DOTFILES_HOME/inst/brew.sh"
    ;;
  *)
    info "$OS is not supported, exit..."
    exit 1
    ;;
  esac
}

# Point the git credential helper at `gh`, so `git pull` / `git push` over
# HTTPS authenticate with the token `gh` already stores (its login, or the
# system keyring) instead of asking for a password.
#
# `gh auth setup-git` writes the absolute path of the `gh` binary that ran it.
# That path moves on an upgrade (`/opt/homebrew/Cellar/gh/<version>/...`, a
# different install prefix), and the stale copy in `.gitconfig` then makes
# every HTTPS fetch fail with "could not read Password". The bare `gh` below is
# resolved through PATH on each call instead.
#
# The empty helper resets the list first: git tries the helpers in order, and
# one left behind by an older setup would otherwise shadow the `gh` one.
#
# `github.user` is deliberately not set here: `git config --global` appends to
# the end of `~/.gitconfig`, so a global value would override the per-directory
# `includeIf` sections that the `gh` wrapper in dotfiles.sh reads.
set_github_credential_helper() {
  # Fail here, with the reason, rather than writing a helper that no `git`
  # invocation can run.
  if ! command -v gh >/dev/null 2>&1; then
    info "'gh' is not on PATH, cannot configure the git credential helper"
    return 1
  fi

  local gh_host key
  for gh_host in github.com gist.github.com; do
    key="credential.https://${gh_host}.helper"
    git config --global --replace-all "$key" ''
    git config --global --add "$key" '!gh auth git-credential'
  done
}

git_configs() {
  git config --global user.email "linrongbin16@outlook.com"
  git config --global user.name "linrongbin16"
  git config --global pull.rebase false
  git config --global init.defaultBranch main

  set_github_credential_helper
}

python_deps() {
  install "curl -LsSf https://astral.sh/uv/install.sh | sh" "uv"
}

go_deps() {
  install "go install github.com/jesseduffield/lazygit@latest" "lazygit"
  install "go install github.com/umlx5h/gtrash@latest" "gtrash"
}

# rust
rust_deps() {
  export PATH="$HOME/.cargo/bin:$PATH"

  install "curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y" "rustup"

  if ! rustc --version >/dev/null 2>&1 || ! cargo --version >/dev/null 2>&1; then
    info "install 'rustc/cargo' with: 'rustup default stable'"
    rustup default stable
    info "install 'rustc/cargo' with: 'rustup default stable' - done"
  else
    skip_info "rustc/cargo"
  fi

  install "curl -L --proto '=https' --tlsv1.2 -sSf https://raw.githubusercontent.com/cargo-bins/cargo-binstall/main/install-from-binstall-release.sh | bash" "cargo-binstall"

  install "cargo binstall -y fd-find" "fd"
  install "cargo binstall -y ripgrep" "rg"
  install "cargo binstall -y --locked bat" "bat"
  install "cargo binstall -y eza" "eza"
  install "cargo binstall -y --locked rmz" "rmz"
  install "cargo binstall -y --locked cpz" "cpz"
  install "cargo binstall -y --locked tree-sitter-cli" "tree-sitter"
  install "cargo binstall -y --locked bob-nvim" "bob"

  # `bob use` asks whether to add its `nvim-bin` to `$PATH`, and it waits 120
  # seconds for an answer. Closing stdin is not enough to skip that: bob only
  # asks when *both* stdout and stderr are terminals, so redirecting stdin still
  # hangs the install on a real terminal. Piping stdout through `cat` turns it
  # into a pipe and takes bob down its non-interactive branch, which records the
  # answer in its config and returns without touching any rc file. `pipefail` is
  # set, so a failed download still fails the install. `dotfiles.sh` already
  # puts `nvim-bin` on `$PATH`, so nothing is lost by not letting bob do it.
  install "bob use stable </dev/null | cat" "nvim"
}

prompt_deps() {
  # git-prompt
  mkdir -p "$HOME/.config"
  mkdir -p "$HOME/.zsh"
  if [ ! -d "$HOME/.zsh/git-prompt.zsh" ]; then
    git clone --depth=1 https://github.com/woefe/git-prompt.zsh $HOME/.zsh/git-prompt.zsh
  fi

  # atuin
  install "curl --proto '=https' --tlsv1.2 -LsSf https://setup.atuin.sh | sh -s -- --non-interactive" "atuin"
  mkdir -p $HOME/.atuin
  if [ ! -f "$HOME/.atuin/config.toml" ]; then
    cp "$DOTFILES_HOME/atuin.toml" "$HOME/.atuin/config.toml"
  fi
}

ghostty_configs() {
  mkdir -p "$HOME/.config"
  if [ -d "$HOME/.config/ghostty" ]; then
    rm -rf $HOME/.config/ghostty
  fi
  if [ "$IS_MAC" = "1" ]; then
    ln -s "$DOTFILES_HOME/ghostty_mac" "$HOME/.config/ghostty"
  else
    ln -s "$DOTFILES_HOME/ghostty_unix" "$HOME/.config/ghostty"
  fi

  touch "$HOME/.config/ghostty/ghostty-custom"
}

# Home of each agent (`~/.dsh`, `~/.codex`, `~/.claude`): the directory that
# holds its skills and its instruction file. `dsh` honours `DSH_HOME`, the same
# way the dsh CLI does; the other two have no such override.
agent_home() {
  case "$1" in
  dsh) printf '%s' "${DSH_HOME:-$HOME/.dsh}" ;;
  codex) printf '%s' "$HOME/.codex" ;;
  claude) printf '%s' "$HOME/.claude" ;;
  *)
    info "unknown agent '$1'"
    return 1
    ;;
  esac
}

# Directory each agent reads its skills from.
skills_dir() {
  local home
  home="$(agent_home "$1")" || return 1
  printf '%s/skills' "$home"
}

# Which agents get which skill. A skill nobody is assigned to is skipped rather
# than guessed at: the list here is the whole routing table.
#
# - `install-skills-list` only records upstream repositories, so it is identical
#   for every agent.
# - `install-dsh-plugins` documents `dsh plugin` and the dsh profile layout, none
#   of which exists for the other two.
skills_agents() {
  case "$1" in
  install-skills-list) printf '%s\n' dsh codex claude ;;
  install-dsh-plugins) printf '%s\n' dsh ;;
  *) return 1 ;;
  esac
}

# Instruction file each agent reads out of its own directory in this checkout.
# Claude Code only looks for `CLAUDE.md`; DSH and Codex read `AGENTS.md`.
agent_instruction_file() {
  case "$1" in
  claude) printf '%s' 'CLAUDE.md' ;;
  *) printf '%s' 'AGENTS.md' ;;
  esac
}

# Keep the file that is about to be rewritten, under a timestamped name so one
# change never overwrites the backup of an earlier one. A link from an older
# install is backed up as the content it points at, not as the link.
backup_instruction_file() {
  local target="$1"
  local backup

  # Nothing worth keeping behind a dangling link.
  if [ ! -e "$target" ]; then
    return 0
  fi

  backup="$target.bak-$(date +%Y%m%d-%H%M%S)"
  cp -p "$target" "$backup"
  info "backup '$target' to '$backup' - done"
}

# Make `$2` a real file reading the checkout's `$1` through the `@` reference
# that Claude Code and Codex expand on load. The reference goes last, so lines
# the user keeps in `$2` stay in front of it, and it is written at most once.
reference_instruction_file() {
  local source="$1"
  local target="$2"
  local marker="@$source"

  mkdir -p "$(dirname "$target")"

  # An earlier install may already have added it, at the top under the old style
  # or at the end: never add a second copy.
  if [ -e "$target" ] && grep -qxF -- "$marker" "$target"; then
    info "'$target' already references '$source', skip..."
    return 0
  fi

  # A link is what the older install style left behind. Writing through it would
  # edit this checkout, and appending to the copy it resolves to would load the
  # same content twice, so keep that content as a backup and start the file over.
  if [ -L "$target" ]; then
    backup_instruction_file "$target"
    rm -f "$target"
  elif [ -f "$target" ]; then
    # An older install also copied the checkout's file here: same reason, the
    # copy is replaced instead of being kept in front of the reference.
    if cmp -s "$source" "$target"; then
      backup_instruction_file "$target"
      printf '%s\n' "$marker" >"$target"
      info "reference '$source' from '$target' - done"
      return 0
    fi
    backup_instruction_file "$target"
  fi

  # Append on a line of its own: the substitution is empty only when the file
  # already ends with a newline, and gluing the reference onto the last line
  # would keep it from being a reference at all.
  if [ -s "$target" ] && [ -n "$(tail -c 1 "$target")" ]; then
    printf '\n' >>"$target"
  fi
  printf '%s\n' "$marker" >>"$target"
  info "reference '$source' from '$target' - done"
}

# Copy the checkout's file to `$2` only while nothing is there yet: `dsh`
# expands no `@` import, so its instruction file has to carry the content
# itself, but a file already at that path may be a local edit and outranks this
# checkout. Nothing is overwritten, and no backup is needed for a file that is
# never touched.
copy_instruction_file() {
  local source="$1"
  local target="$2"

  if [ -e "$target" ] || [ -L "$target" ]; then
    info "'$target' already exists, skip..."
    return 0
  fi

  cp -f "$source" "$target"
  info "copy '$source' to '$target' - done"
}

# Install each agent's instruction file into the agent's home: a `@` reference
# for `claude`/`codex`, a copy for `dsh` because DSH expands no import.
#
# Measured on Codex 0.172.0: its AGENTS.md `@` line is NOT expanded, so that
# reference is currently inert there and the dsh-style copy is the fallback.
agents_md() {
  local agent name source target_dir target

  for agent in dsh codex claude; do
    name="$(agent_instruction_file "$agent")"
    source="$DOTFILES_HOME/$agent/$name"
    if [ ! -f "$source" ]; then
      info "'$source' is not a file, skip..."
      continue
    fi

    target_dir="$(agent_home "$agent")"
    target="$target_dir/$name"
    mkdir -p "$target_dir"

    case "$agent" in
    dsh) copy_instruction_file "$source" "$target" ;;
    *) reference_instruction_file "$source" "$target" ;;
    esac
  done
}

# Link the skills in `skills/` into every agent's skill directory. A link keeps
# every agent reading this checkout, so editing a skill here takes effect without
# reinstalling, and an updated skill never leaves a stale copy behind.
agents() {
  local source_dir="$DOTFILES_HOME/skills"

  # Independent of the skills below: the instruction file is worth linking even
  # when this checkout has no skills directory.
  agents_md

  if [ ! -d "$source_dir" ]; then
    info "'$source_dir' is not a directory, skip..."
    return 0
  fi

  local skill name agents agent target_dir target
  while IFS= read -r skill <&4; do
    # `find` prints nothing when the directory only holds `.gitkeep`, and the
    # here-string below then yields one empty line.
    [ -n "$skill" ] || continue

    name="$(basename "$skill")"
    if ! agents="$(skills_agents "$name")"; then
      info "'$name' is not assigned to any agent, skip..."
      continue
    fi

    # `${agents}` is newline-separated and is read on another fd: an unquoted
    # expansion would be one word under zsh, and this loop's stdin is the
    # directory list fed in below.
    while IFS= read -r agent <&3; do
      target_dir="$(skills_dir "$agent")"
      target="$target_dir/$name"
      mkdir -p "$target_dir"

      # Clear whatever is already there (a copy from an older install, or a stale
      # link) so the new link always wins. `rm -rf` on a link removes the link
      # itself, not the directory it points at, so the checkout is never touched.
      if [ -e "$target" ] || [ -L "$target" ]; then
        rm -rf "$target"
      fi

      ln -s "$skill" "$target"
      info "link '$skill' to '$target' - done"
    done 3<<<"$agents"
  done 4<<EOF
$(find "$source_dir" -mindepth 1 -maxdepth 1 -type d)
EOF
}

profile_configs() {
  local line='[ -f ~/.dotfiles/dotfiles.sh ] && source ~/.dotfiles/dotfiles.sh'
  local zshrc="$HOME/.zshrc"

  # search if the `line` already exists and avoid duplication.
  if grep -qxF "$line" "$zshrc" 2>/dev/null; then
    info "'$zshrc' already sources dotfiles.sh, skip..."
    return 0
  fi

  if ! printf '\n%s\n%s\n' '# dotfiles' "$line" >>"$zshrc"; then
    info "failed to append to '$zshrc'"
    # `report_failure` clears the `return` statement as noise, which would leave
    # it printing a pointless "a command failed" after this message.
    DOTFILES_FAILURE_REPORTED=1
    return 1
  fi
}

main() {
  core_deps
  python_deps
  go_deps
  rust_deps
  prompt_deps
  git_configs
  ghostty_configs
  agents
  profile_configs
  info "done"
}

main
