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

# Directory each agent reads its skills from.
_skills_dir() {
  local home
  home="$(agent_home "$1")" || return 1
  printf '%s/skills' "$home"
}

# Which agents get which skill. A skill nobody is assigned to is skipped rather
# than guessed at: the list here is the whole routing table.
#
# - `install-skills-list` only records upstream repositories, so it is identical
#   for every agent.
# - `install-mcp-memory-service` sets up the same stdio MCP server for every
#   agent, so it is identical for every agent too.
# - `install-dsh-plugins` documents `dsh plugin` and the dsh profile layout, none
#   of which exists for the other three.
_skills_agents() {
  case "$1" in
  install-skills-list) printf '%s\n' dsh codex claude omp ;;
  install-mcp-memory-service) printf '%s\n' dsh codex claude omp ;;
  install-dsh-plugins) printf '%s\n' dsh ;;
  *) return 1 ;;
  esac
}

# Link the skills in `skills/` into every agent's skill directory. A link keeps
# every agent reading this checkout, so editing a skill here takes effect without
# reinstalling, and an updated skill never leaves a stale copy behind.
_skills() {
  local source_dir="$DOTFILES_HOME/skills"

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
    if ! agents="$(_skills_agents "$name")"; then
      info "'$name' is not assigned to any agent, skip..."
      continue
    fi

    # `${agents}` is newline-separated and is read on another fd: an unquoted
    # expansion would be one word under zsh, and this loop's stdin is the
    # directory list fed in below.
    while IFS= read -r agent <&3; do
      target_dir="$(_skills_dir "$agent")"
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

# Install claude/codex/dsh/omp CLIs
_harness() {
  export PATH="$HOME/.local/bin:$PATH"
  install "npm install -g --prefix \"$HOME/.local\" pnpm" "pnpm"
  install "curl -fsSL https://claude.ai/install.sh | bash" "claude"
  install "curl -fsSL https://chatgpt.com/codex/install.sh | sh" "codex"
  install "npm install -g --prefix \"$HOME/.local\" @deepseek-ai/dsh" "dsh"
  install "curl -fsSL https://omp.sh/install | sh" "omp"

  # Setup `~/.claude/CLAUDE.md` with an import of this checkout's `claude/CLAUDE.md`
  local claude_md="$HOME/.claude/CLAUDE.md" claude_import="@$DOTFILES_HOME/claude/CLAUDE.md"
  mkdir -p "$HOME/.claude"
  if ! grep -qxF "$claude_import" "$claude_md" 2>/dev/null; then
    # `>>` on an unterminated last line would glue the import onto it, where it
    # stops being an import.
    if [ -s "$claude_md" ] && [ -n "$(tail -c 1 "$claude_md")" ]; then
      printf '\n' >>"$claude_md"
    fi
    printf '%s\n' "$claude_import" >>"$claude_md"
  fi

  # Setup `~/.codex/AGENTS.md`. codex has no import syntax, so seed the file with
  # this checkout's `codex/AGENTS.md` when it is missing or empty; an existing
  # file is the user's own and is left untouched.
  local codex_md="$HOME/.codex/AGENTS.md" codex_agents="$DOTFILES_HOME/codex/AGENTS.md"
  mkdir -p "$HOME/.codex"
  if [ ! -s "$codex_md" ]; then
    cp "$codex_agents" "$codex_md"
  fi

  # Setup `~/.omp/agent/AGENTS.md` with an import of this checkout's `omp/agent/AGENTS.md`.
  # `agent_home` and not a literal `$HOME/.omp/agent`: omp relocates that directory through
  # `PI_CODING_AGENT_DIR` / `PI_CONFIG_DIR`, and an import written to the default location would
  # then never be read.
  local omp_home omp_md omp_import
  omp_home="$(agent_home omp)"
  omp_md="$omp_home/AGENTS.md"
  omp_import="@$DOTFILES_HOME/omp/agent/AGENTS.md"
  mkdir -p "$omp_home"
  if ! grep -qxF "$omp_import" "$omp_md" 2>/dev/null; then
    # `>>` on an unterminated last line would glue the import onto it, where it
    # stops being an import.
    if [ -s "$omp_md" ] && [ -n "$(tail -c 1 "$omp_md")" ]; then
      printf '\n' >>"$omp_md"
    fi
    printf '%s\n' "$omp_import" >>"$omp_md"
  fi

  # Seed omp's `config.yml` (the TUI settings this checkout ships) when omp has none yet. omp
  # writes its own state into that file (`setupVersion`, `modelRoles`), so an existing one is the
  # user's and is left untouched - like the seeded `codex/AGENTS.md` and `dsh/AGENTS.md` above.
  local omp_config="$omp_home/config.yml" omp_config_source="$DOTFILES_HOME/omp/agent/config.yml"
  if [ ! -s "$omp_config" ]; then
    cp "$omp_config_source" "$omp_config"
  fi

  # Setup `~/.dsh/AGENTS.md`. dsh has no import syntax, so seed the file with
  # this checkout's `dsh/AGENTS.md` when it is missing or empty; an existing
  # file is the user's own and is left untouched.
  local dsh_md="$HOME/.dsh/AGENTS.md" dsh_agents="$DOTFILES_HOME/dsh/AGENTS.md"
  mkdir -p "$HOME/.dsh"
  if [ ! -s "$dsh_md" ]; then
    cp "$dsh_agents" "$dsh_md"
  fi
}

ai_deps() {
  # install claude/codex/dsh/omp
  _harness

  # install ./skills
  _skills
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

# Home of each agent (`~/.dsh`, `~/.codex`, `~/.claude`, `~/.omp/agent`): the
# directory that holds its skills and its instruction file. `dsh` honours
# `DSH_HOME` and `omp` honours `PI_CODING_AGENT_DIR`, the same way their CLIs do.
# `omp` also reads `PI_CONFIG_DIR`, which renames the `.omp` root the agent
# directory lives under; `PI_CODING_AGENT_DIR` replaces that directory whole.
agent_home() {
  case "$1" in
  dsh) printf '%s' "${DSH_HOME:-$HOME/.dsh}" ;;
  codex) printf '%s' "$HOME/.codex" ;;
  claude) printf '%s' "$HOME/.claude" ;;
  omp) printf '%s' "${PI_CODING_AGENT_DIR:-$HOME/${PI_CONFIG_DIR:-.omp}/agent}" ;;
  *)
    info "unknown agent '$1'"
    return 1
    ;;
  esac
}

profile_configs() {
  local line='[ -f ~/.dotfiles/dotfiles.sh ] && source ~/.dotfiles/dotfiles.sh'
  local zshrc="$HOME/.zshrc"
  local lazygit_dir

  # Copy `lazygit/config.yml` (the difftastic external diff) to the file lazygit
  # actually reads. That is `CONFIG_DIR` when set, else `$XDG_CONFIG_HOME/lazygit`.
  if [ -n "${CONFIG_DIR:-}" ]; then
    lazygit_dir="$CONFIG_DIR"
  elif [ -n "${XDG_CONFIG_HOME:-}" ]; then
    lazygit_dir="$XDG_CONFIG_HOME/lazygit"
  elif [ "$IS_MAC" = "1" ]; then
    lazygit_dir="$HOME/Library/Application Support/lazygit"
  else
    lazygit_dir="$HOME/.config/lazygit"
  fi
  mkdir -p "$lazygit_dir"
  cp -f "$DOTFILES_HOME/lazygit/config.yml" "$lazygit_dir/config.yml"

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
  ai_deps
  prompt_deps
  git_configs
  ghostty_configs
  profile_configs
  info "done"
}

main
