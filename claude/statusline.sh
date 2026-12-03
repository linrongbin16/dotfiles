#!/usr/bin/env bash
# Claude Code status line: dir │ git branch │ model │ context used
# Wired up in ~/.claude/settings.json -> statusLine

payload=$(cat)

cwd=""
model=""
used=""

if [ -n "$payload" ]; then
  IFS=$'\t' read -r cwd model used < <(
    printf '%s' "$payload" | jq -r '[
      (.workspace.current_dir // .cwd // ""),
      (.model.display_name // .model.id // ""),
      (if .context_window.used_percentage == null then ""
       else (.context_window.used_percentage | round | tostring) end)
    ] | @tsv' 2>/dev/null
  )
fi

# Fall back to the shell's cwd if the payload was unusable.
[ -z "$cwd" ] && cwd=$PWD

# Abbreviate $HOME to ~
case "$cwd" in
  "$HOME")   short="~" ;;
  "$HOME"/*) short="~/${cwd#"$HOME"/}" ;;
  *)         short="$cwd" ;;
esac

# Git branch + dirty marker
branch=""
if [ -d "$cwd" ] && git -C "$cwd" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  branch=$(git -C "$cwd" symbolic-ref --quiet --short HEAD 2>/dev/null)
  [ -z "$branch" ] && branch=$(git -C "$cwd" rev-parse --short HEAD 2>/dev/null)
  if [ -n "$branch" ] && [ -n "$(git -C "$cwd" --no-optional-locks status --porcelain 2>/dev/null | head -c 1)" ]; then
    branch="${branch}*"
  fi
fi

# Colors (honour NO_COLOR)
c_path=""; c_sep=""; c_branch=""; c_model=""; c_ctx=""; c_off=""
if [ -z "${NO_COLOR:-}" ]; then
  c_path=$'\033[38;5;39m'
  c_sep=$'\033[90m'
  c_branch=$'\033[38;5;214m'
  c_model=$'\033[38;5;114m'
  c_ctx=$'\033[38;5;114m'
  c_off=$'\033[0m'

  if [ -n "$used" ]; then
    if   [ "$used" -ge 90 ]; then c_ctx=$'\033[38;5;196m'
    elif [ "$used" -ge 75 ]; then c_ctx=$'\033[38;5;208m'
    elif [ "$used" -ge 50 ]; then c_ctx=$'\033[38;5;221m'
    fi
  fi
fi

# Assemble
parts=("${c_path}${short}${c_off}")
[ -n "$branch" ] && parts+=("${c_branch}⎇ ${branch}${c_off}")
[ -n "$model" ]  && parts+=("${c_model}${model}${c_off}")
if [ -n "$used" ]; then
  parts+=("${c_ctx}${used}%${c_off}")
else
  parts+=("${c_sep}ctx —${c_off}")
fi

sep=" ${c_sep}│${c_off} "
out=${parts[0]}
for p in "${parts[@]:1}"; do
  out="${out}${sep}${p}"
done

printf '%s\n' "$out"
