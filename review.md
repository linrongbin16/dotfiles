# Review: omp support in this dotfiles repo

Scope: compare `omp` (oh-my-pi) wiring against `claude`, `codex`, `dsh` across
`inst/install.sh`, `inst/install.ps1`, `dotfiles.sh`, `dotfiles.ps1`, `README.md`,
`skills/*`, and CI.

**Verdict:** Unix/macOS omp support is complete and correct. Windows support is
entirely absent, and the README provenance list omits omp. Nothing else is
omp-incomplete.

**Update:** #134 fixed findings 1-3: `inst/install.ps1` installs and wires omp,
the stale comments are corrected, and the README records the omp instruction
file. Finding 4 (optional CI pre-install) is still open.

## Parity table

| Surface | claude | codex | dsh | omp (Linux/mac) | omp (Windows) |
|---|---|---|---|---|---|
| CLI install | yes | yes | yes | yes (`inst/install.sh:201`) | yes (`inst/install.ps1`) |
| instruction file wiring | yes (import) | yes (seed) | yes (seed) | yes (import) | yes (import) |
| shared skills routing | yes | yes | yes | yes | yes |
| skills dir resolution | yes | yes | yes | yes | yes |
| agent-shell detection | yes | yes | yes | yes (`OMPCODE`/`CLAUDECODE`) | n/a |
| skill docs mention it | yes | yes | yes | yes | yes |
| README provenance | yes | yes | yes | yes | yes |

## Findings

### 1. `inst/install.ps1` has zero omp handling (blocking) — **DONE (#134)**

Five independent gaps, all in one file:

- **`:689`** `$script:SkillAgentNames = @('dsh', 'codex', 'claude')` — omp is
  rejected by the guard at `:827`, so no skill can ever be linked.
- **`:691-793`** `Harness()` installs claude/codex/dsh/pnpm only. No `omp`
  install, no PATH probe.
- **`:770-793`** wires `~/.claude/CLAUDE.md`, `~/.codex/AGENTS.md`,
  `~/.dsh/AGENTS.md`; no `~/.omp/agent/AGENTS.md` import.
- **`:895-925`** `SkillsDir()` switch has no `omp` branch → default throws
  `unknown agent 'omp'`.
- **`:928-949`** `SkillsAgents()` returns `@('dsh','codex','claude')` for
  `install-skills-list` and `install-mcp-memory-service`; omp must be added to
  both (not `install-dsh-plugins`).

Consequence: on Windows omp is never installed, never gets the instruction file,
and even a manually installed omp gets no skills.

Shape of the fix (matches omp's documented Windows installer and
`%LOCALAPPDATA%\omp\omp.exe`):

```powershell
# Harness(), alongside codex:
$ompBin = Join-Path $env:LOCALAPPDATA 'omp'
AddProcessPathEntry -dir $ompBin
$command = 'powershell -ExecutionPolicy ByPass -c "irm https://omp.sh/install.ps1 | iex"'
InvokeChecked -command $command -action "install 'omp' with command: '$command'"
if (-not (TestCommand 'omp'))
{ throw "ran the omp installer but 'omp' is not usable (expected '$ompBin')" }

# instruction file — omp supports @ imports (docs/context-files.md), like claude:
AddImportLine -path (Join-Path $env:USERPROFILE '.omp\agent\AGENTS.md') `
              -line "@$repoSlash/omp/agent/AGENTS.md"
```

```powershell
# SkillsDir()
'omp' { return Join-Path $env:USERPROFILE '.omp\agent\skills' }   # honors PI_CODING_AGENT_DIR
```

Caveat: omp's installer adds its own **user** PATH entry; the parent process
will not see it, hence `AddProcessPathEntry` for the verification probe.

**Done in #134:** all five gaps are closed. The implementation also honours
`PI_INSTALL_DIR` for the binary directory and `PI_CODING_AGENT_DIR` for the
agent directory, so a relocated install is still found.

### 2. Stale Windows comments (cosmetic, same file) — **DONE (#134)**

- `:691` "Install claude/codex/dsh/pnpm"
- `:852` "install claude/codex/dsh"
- `:895` "the other two have no such override" (already wrong: three others)
- `:934` "none of which exists for the other two"

Update while adding omp.

### 3. README provenance list omits omp — **DONE (#134)**

`README.md:7-11` lists derivation for `dsh/`, `claude/`, `codex/` only.
`omp/agent/AGENTS.md` is undocumented there — add its source (OrcaReplay PI
prompt) or state it is original.

### 4. CI: no Windows pre-install for omp — **open (optional)**

`.github/workflows/ci.yml:76-91` pre-installs only dsh to shorten the Windows
matrix. Once omp is in `Harness()`, all four Windows legs download it from the
network each run. Optional speed fix: add an `omp --version` pre-install step
like dsh. Not a correctness gap — Unix CI already exercises omp via `_harness`.

## Verified non-gaps

- `inst/install.sh:141-143, 194-245, 284-292` — omp CLI, `@` import, skills
  routing, and `PI_CODING_AGENT_DIR` home resolution are all correct.
- omp's `@` imports resolve absolute paths and expand before injection
  (`docs/context-files.md`), so the installed import works.
- omp native skills require `description` frontmatter (`docs/skills.md`); every
  repo skill has it.
- `skills/install-skills-list/SKILL.md:10` and
  `skills/install-mcp-memory-service/SKILL.md:123` already document
  `~/.omp/agent/skills`, `~/.omp/agent/mcp.json`, and the env override.
- Config-file parity is not a gap: `claude/settings.json` and
  `codex/config.toml` were removed in commit `45d4064`; the repo intentionally
  ships only instruction files, so omp's `config.yml` needs no analogue.
- `dotfiles.sh:43-48` detects omp; even if the `OMPCODE` marker is wrong,
  `CLAUDECODE` is in the same `_is_agent` expression and omp sets it.

## Minor / out of scope

- Named omp profiles (`omp --profile work`) read
  `~/.omp/profiles/<name>/agent/skills`; skills install only into the default
  profile. Not a claude/codex/dsh parity issue, but a real limitation.
- Empty untracked dirs `.tmp-config-backup/`, `.tmp-skills/` in the worktree —
  hygiene only, not omp-related. Not present in the #134 worktree.
- `bash -n dotfiles.sh` and `zsh -n inst/install.sh` pass; `pwsh` is not
  installed here, so the PowerShell changes cannot be syntax-checked locally.
  **Resolved in #134:** the AST parses clean, and the extracted routing,
  `SkillsDir`, `OmpHome`, and `AddImportLine` functions were executed directly
  (the installer `Main` was not run).
