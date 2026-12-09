#!/usr/bin/env zsh

set -Eeuo pipefail

# `./install` exported the machine identity across its `exec` into this shell;
# a missing value means this file was started directly.
: "${DOTFILES_HOME:?DOTFILES_HOME is not set - start the installation with ./install}"
: "${OS:?OS is not set - start the installation with ./install}"
: "${DOTFILES_ARCH:?DOTFILES_ARCH is not set - start the installation with ./install}"
: "${IS_ARM:?IS_ARM is not set - start the installation with ./install}"
: "${IS_MAC:?IS_MAC is not set - start the installation with ./install}"

. "$DOTFILES_HOME/inst/util.sh"

# Install after `util.sh` defines `report_failure`; this covers the bare
# commands in `inst/apt.sh` / `inst/brew.sh` too.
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

# Point git's credential helper at `gh`, so HTTPS pull/push uses `gh`'s stored
# token instead of asking for a password.
#
# The bare `gh` is resolved through PATH on each call: `gh auth setup-git`
# stores an absolute path that breaks on upgrades. The empty helper resets the
# list first, so an older helper cannot shadow this one.
#
# `github.user` is not set here: global config would override the per-directory
# `includeIf` sections the `gh` wrapper in dotfiles.sh reads.
set_github_credential_helper() {
  # Fail here rather than writing a helper that no `git` invocation can run.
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

  # `bob use` prompts (and waits 120s) only when both stdout and stderr are
  # terminals. Piping through `cat` forces its non-interactive branch; `pipefail`
  # still fails on a download error. dotfiles.sh already puts `nvim-bin` on PATH.
  install "bob use stable </dev/null | cat" "nvim"
}

# Directory each agent reads its skills from.
_skills_dir() {
  local home
  home="$(agent_home "$1")" || return 1
  printf '%s/skills' "$home"
}

# The whole routing table; an unassigned skill is skipped, not guessed at.
# Both skills below are identical for every agent.
_skills_agents() {
  case "$1" in
  install-skills-list) printf '%s\n' codex claude omp ;;
  install-mcp-memory-service) printf '%s\n' codex claude omp ;;
  *) return 1 ;;
  esac
}

# Link each skill into every agent's skill directory: agents read this checkout
# directly, so edits apply without reinstalling and copies never go stale.
_skills() {
  local source_dir="$DOTFILES_HOME/skills"

  if [ ! -d "$source_dir" ]; then
    info "'$source_dir' is not a directory, skip..."
    return 0
  fi

  local skill name agents agent target_dir target
  while IFS= read -r skill <&4; do
    # `find` prints nothing for an empty directory; skip the blank line.
    [ -n "$skill" ] || continue

    name="$(basename "$skill")"
    if ! agents="$(_skills_agents "$name")"; then
      info "'$name' is not assigned to any agent, skip..."
      continue
    fi

    # Read on another fd: unquoted expansion would be one word under zsh, and
    # this loop's stdin is the directory list.
    while IFS= read -r agent <&3; do
      target_dir="$(_skills_dir "$agent")"
      target="$target_dir/$name"
      mkdir -p "$target_dir"

      # Clear an older copy or stale link first; `rm -rf` on a link removes the
      # link, never the checkout directory it points at.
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

# Keep exactly one `@` import in an agent instruction file.
_ensure_import() {
  local file="$1" import="$2"
  mkdir -p "$(dirname "$file")"
  if grep -qxF "$import" "$file" 2>/dev/null; then
    return 0
  fi
  # Close an unterminated last line, or the import is glued onto it.
  if [ -s "$file" ] && [ -n "$(tail -c 1 "$file")" ]; then
    printf '\n' >>"$file"
  fi
  printf '%s\n' "$import" >>"$file"
}

# codex has no import syntax: embed the shared block in `~/.codex/AGENTS.md`.
# The block is delimited by `<!-- .dotfiles/AGENTS.md -->`; a later install
# replaces only that block and leaves the user's own text around it alone.
_codex_agents() {
  local codex_md="$HOME/.codex/AGENTS.md" codex_agents="$DOTFILES_HOME/AGENTS.md"
  local codex_marker='<!-- .dotfiles/AGENTS.md -->' codex_count codex_tmp
  mkdir -p "$HOME/.codex"
  if [ ! -s "$codex_md" ]; then
    cp "$codex_agents" "$codex_md"
  else
    codex_count="$(grep -cxF "$codex_marker" "$codex_md" || true)"
    if [ "$codex_count" -eq 0 ]; then
      # Existing user content with no managed block: keep it and append the block.
      if [ -n "$(tail -c 1 "$codex_md")" ]; then
        printf '\n' >>"$codex_md"
      fi
      cat "$codex_agents" >>"$codex_md"
    elif [ "$codex_count" -eq 2 ]; then
      # Replace the first marker through the second marker with this checkout's
      # current copy, preserving everything before and after it.
      codex_tmp="$(mktemp)"
      awk -v block="$codex_agents" -v marker="$codex_marker" '
        $0 == marker {
          if (!seen) {
            while ((getline line < block) > 0) print line
            close(block)
            seen = 1
          } else if (!done) {
            done = 1
          }
          next
        }
        !seen || done { print }
      ' "$codex_md" >"$codex_tmp"
      cat "$codex_tmp" >"$codex_md"
      rm -f "$codex_tmp"
    else
      info "'$codex_md' has $codex_count '$codex_marker' markers, skip..."
    fi
  fi
}

# Install claude/codex/omp CLIs
_harness() {
  export PATH="$HOME/.local/bin:$PATH"
  install "npm install -g --prefix \"$HOME/.local\" pnpm" "pnpm"
  install "curl -fsSL https://claude.ai/install.sh | bash" "claude"
  install "curl -fsSL https://chatgpt.com/codex/install.sh | sh" "codex"
  install "curl -fsSL https://omp.sh/install | sh" "omp"

  # Import this checkout's shared `AGENTS.md` from `~/.claude/CLAUDE.md`.
  _ensure_import "$HOME/.claude/CLAUDE.md" "@$DOTFILES_HOME/AGENTS.md"

  # codex has no import syntax: embed the shared block.
  _codex_agents

  # Import this checkout's shared `AGENTS.md`. Use `agent_home`, not a literal
  # `$HOME/.omp/agent`: omp relocates it via `PI_CODING_AGENT_DIR` / `PI_CONFIG_DIR`.
  local omp_home
  omp_home="$(agent_home omp)"
  _ensure_import "$omp_home/AGENTS.md" "@$DOTFILES_HOME/AGENTS.md"
}

ai_deps() {
  # install claude/codex/omp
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

# Home of each agent (`~/.codex`, `~/.claude`, `~/.omp/agent`): its skills and
# instruction file. omp honours `PI_CODING_AGENT_DIR` (replaces the directory)
# and `PI_CONFIG_DIR` (renames the `.omp` root).
agent_home() {
  case "$1" in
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

  # Write `lazygit/config.yml` where lazygit reads it: `CONFIG_DIR`, else
  # `$XDG_CONFIG_HOME/lazygit`.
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

  # Avoid duplicating the source line.
  if grep -qxF "$line" "$zshrc" 2>/dev/null; then
    info "'$zshrc' already sources dotfiles.sh, skip..."
    return 0
  fi

  if ! printf '\n%s\n%s\n' '# dotfiles' "$line" >>"$zshrc"; then
    info "failed to append to '$zshrc'"
    # Already reported above; skip `report_failure`'s generic line.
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
