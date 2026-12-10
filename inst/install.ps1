#Requires -Version 7.0
# `install.ps1` in the repository root installs `pwsh.exe` and re-launches this
# file; `#Requires` stops a 5.1 `powershell.exe` call.

# Set-PSDebug -Trace 1

# A failing cmdlet aborts the install instead of being silently ignored.
$ErrorActionPreference = 'Stop'

$isArm = [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture -eq [System.Runtime.InteropServices.Architecture]::Arm64

# utils {

function Info([string]$content)
{
  Write-Host "[dotfiles] - $content"
}

function SkipInfo([string]$content)
{
  Info "'$content' already exist, skip..."
}

# Something the installer could not do, but not worth aborting.
function Warn([string]$content)
{
  Write-Host "[dotfiles] - warning: $content"
}

# Run `$command`; abort the install on a non-zero exit.
function InvokeChecked([string]$command, [string]$action)
{
  # Cmdlets never set `$LASTEXITCODE`; clear the stale value.
  $global:LASTEXITCODE = 0
  Info $action
  Invoke-Expression $command
  $status = $LASTEXITCODE
  if ($status -ne 0)
  {
    throw "command failed with exit code ${status}: '$command'"
  }
  Info "$action - done"
}

# Whether `$command` is on PATH *and* actually runs, e.g. `cargo --version` exiting 0.
function TestCommand([string]$command, [string]$Arguments = "--version")
{
  # `-First 1`: two copies on PATH make `Get-Command` answer an array, which `&` refuses to run.
  $exe = Get-Command -Name $command -CommandType Application -ErrorAction SilentlyContinue |
    Select-Object -First 1
  if (-not $exe)
  {
    return $false
  }

  $previous = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try
  {
    & $exe $Arguments 2>&1 | Out-Null
  } finally
  {
    $ErrorActionPreference = $previous
  }
  return $LASTEXITCODE -eq 0
}

# The scoop apps installed here, e.g. `ripgrep`. Cached: one `scoop list` costs ~0.3s.
function GetScoopApps()
{
  if ($null -eq $script:ScoopApps)
  {
    # `scoop list` prints its header through `Write-Host`
    $script:ScoopApps = @(& scoop list 6>$null | ForEach-Object { $_.Name } | Where-Object { $_ })
  }
  return $script:ScoopApps
}

# Install a scoop package unless scoop already has it.
function InstallScoop([string]$app)
{
  $name = $app.Split('/')[-1]
  if ((GetScoopApps) -contains $name)
  {
    SkipInfo $name
    return
  }

  InvokeChecked -command "scoop install $app" -action "install '$name' with command: 'scoop install $app'"
}

# Install a scoop package and pin it with `scoop hold`, so `scoop update` leaves it alone.
function InstallScoopHeld([string]$app)
{
  InstallScoop $app

  $name = $app.Split('/')[-1]
  InvokeChecked -command "scoop hold $name" -action "hold '$name', so 'scoop update' skips it"
}

# The crates installed into this `CARGO_HOME`, e.g. `rmz`.
function GetCargoCrates()
{
  if ($null -eq $script:CargoCrates)
  {
    if (Get-Command -Name cargo -ErrorAction SilentlyContinue)
    {
      $script:CargoCrates = @(
        & cargo install --list | ForEach-Object {
          if ($_ -match '^(\S+) v\d')
          {
            $Matches[1]
          }
        }
      )
    } else
    {
      # No toolchain yet: let `cargo install` fail loudly instead of guessing.
      $script:CargoCrates = @()
    }
  }
  return $script:CargoCrates
}

# Install a crate unless it is already in `CARGO_HOME`. `tree-sitter-cli` ships
# `tree-sitter.exe`, so `Get-Command` cannot be the check.
function InstallCargo([string]$crate)
{
  if ((GetCargoCrates) -contains $crate)
  {
    SkipInfo $crate
  } else
  {
    $command = "cargo binstall --locked --no-confirm --disable-telemetry $crate"
    InvokeChecked -command $command -action "install '$crate' with command: '$command'"
  }
}

# Run `$command` for a package with no command to probe (e.g. `mingw`); scoop's
# install is idempotent.
function RunCommand([string]$command)
{
  InvokeChecked -command $command -action "run command: '$command'"
}

# Prepend `$dir` to this process's PATH, so a fresh install wins over an older
# copy further down.
function AddProcessPathEntry([string]$dir)
{
  $entries = @($env:Path -split ";")
  if ($entries[0] -eq $dir)
  {
    return
  }

  # An empty entry means "the current directory" to Windows, so it survives the reorder.
  $env:Path = (@($dir) + @($entries | Where-Object { $_ -ne $dir })) -join ";"
}

# Add `$dir` to the persisted PATH of the current user, when it is not there yet.
function AddUserPathEntry([string]$dir)
{
  $userPath = [Environment]::GetEnvironmentVariable("Path", "User")
  $pathParts = @($userPath -split ";" | Where-Object { $_ })
  if ($pathParts -notcontains $dir)
  {
    [Environment]::SetEnvironmentVariable("Path", (@($pathParts) + $dir) -join ";", "User")
  }
}

function AddScoopBucket([string]$name)
{
  # `scoop bucket add` exits 2 when the bucket exists; probe the list instead
  # (`6>&1` reads scoop's `Write-Host` output).
  $global:LASTEXITCODE = 0
  $buckets = & scoop bucket list 6>&1 | Out-String
  if ($LASTEXITCODE -ne 0)
  {
    throw "failed to list scoop buckets (exit $LASTEXITCODE)"
  }
  if ($buckets -match "(?m)^$name\s")
  {
    SkipInfo "scoop bucket $name"
  } else
  {
    RunCommand -command "scoop bucket add $name"
  }
}

# utils }

# Install `mo`, the GitHub issue formatter, from its upstream release archive.
function InstallMo()
{
  if (Get-Command -Name "mo" -ErrorAction SilentlyContinue)
  {
    SkipInfo "mo"
    return
  }

  # Resolve the tag through the `releases/latest` redirect: one request, no
  # GitHub API quota (60/h per IP).
  $latest = & curl.exe -fsSL -o NUL -w "%{url_effective}" "https://github.com/k1LoW/mo/releases/latest" 2>$null
  $tag = "$latest".Trim().Split("/")[-1]
  if ($LASTEXITCODE -ne 0 -or -not $tag)
  {
    throw "failed to resolve the latest release of mo"
  }

  # Upstream ships x86-64 only; try arm64 first in case a release appears.
  $architectures = @('amd64')
  if ($isArm)
  {
    $architectures = @('arm64', 'amd64')
  }

  # Unpack in a private temp directory, leaving nothing in the checkout.
  $workDir = Join-Path ([System.IO.Path]::GetTempPath()) ("mo-install-" + [guid]::NewGuid().ToString("N"))
  $localBin = Join-Path $HOME ".local\bin"
  try
  {
    $archive = Join-Path $workDir "mo.tar.gz"
    $extractDir = Join-Path $workDir "extract"
    New-Item -ItemType Directory -Force -Path $extractDir | Out-Null

    # curl's exit code decides, so a missing name falls through to the next.
    $url = ''
    foreach ($arch in $architectures)
    {
      $candidate = "https://github.com/k1LoW/mo/releases/download/$tag/mo_${tag}_windows_${arch}.tar.gz"
      & curl.exe -fsSL -o $archive $candidate
      if ($LASTEXITCODE -eq 0)
      {
        $url = $candidate
        break
      }
    }
    if (-not $url)
    {
      throw "failed to download mo '$tag' for windows ($($architectures -join ', '))"
    }
    if ($isArm -and $url -notlike "*windows_arm64*")
    {
      Info "upstream publishes no Windows/arm64 build of mo, using the x86-64 build (windows runs it under emulation)"
    }

    InvokeChecked -command "tar -xzf '$archive' -C '$extractDir' mo.exe" -action "extract 'mo.exe'"

    # Copy only the binary: the archive also holds the license and the readme.
    $exe = Join-Path $extractDir "mo.exe"
    if (-not (Test-Path -Path $exe))
    {
      throw "the archive '$url' does not contain mo.exe"
    }
    New-Item -ItemType Directory -Force -Path $localBin | Out-Null
    Copy-Item -Path $exe -Destination (Join-Path $localBin "mo.exe") -Force
    Info "installed mo '$tag' into '$localBin'"
  } finally
  {
    # A leftover must not fail an otherwise finished installation.
    Remove-Item -Path $workDir -Recurse -Force -ErrorAction SilentlyContinue
  }

  # add ~/.local/bin to user PATH
  AddUserPathEntry -dir $localBin
  AddProcessPathEntry -dir $localBin
}

# Disable the `python.exe` / `python3.exe` app execution aliases.
function DisableWindowsAppsPythonAlias()
{
  $windowsApps = Join-Path $env:LOCALAPPDATA "Microsoft\WindowsApps"
  foreach ($alias in @("python.exe", "python3.exe"))
  {
    $path = Join-Path $windowsApps $alias

    # `Test-Path` returns `$false` for a reparse point whose target is gone, so
    # `Get-Item` decides what is already disabled.
    $entry = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
    if (-not $entry)
    {
      Info "the '$alias' app execution alias is already disabled, skip..."
      continue
    }
    Remove-Item -LiteralPath $path -Force
    Info "disabled the '$alias' app execution alias in $windowsApps"
  }
}

# Install the latest stable Python 3 through scoop and pin it. The bucket entry
# wraps python.org's `.exe`, so nothing interactive runs.
function InstallPython3()
{
  InstallScoopHeld "python"

  # The Store alias would redirect `python3` there, so disable it explicitly.
  DisableWindowsAppsPythonAlias
}

# Install `uv`, the Python package/project manager, from astral.sh's own installer.
function InstallUv()
{
  $localBin = Join-Path $HOME ".local\bin"
  AddProcessPathEntry -dir $localBin

  if (TestCommand "uv")
  {
    SkipInfo "uv"
    return
  }

  $command = 'powershell -ExecutionPolicy ByPass -c "irm https://astral.sh/uv/install.ps1 | iex"'
  InvokeChecked -command $command -action "install 'uv' with command: '$command'"

  # Fail here rather than in the first `uv sync`.
  if (-not (TestCommand "uv"))
  {
    throw "ran the uv installer but 'uv' is not usable (expected '$localBin')"
  }
}

# Install Node.js LTS through scoop and pin it; `nodejs-lts` tracks the single
# active LTS line, and its post-install keeps the global prefix out of `%APPDATA%`.
function InstallNodejs()
{
  InstallScoopHeld "nodejs-lts"
}

# Enable Windows developer mode without the Settings app.
# `AllowDevelopmentWithoutDevLicense` is the registry value behind the toggle.
function EnableDeveloperMode()
{
  $key = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock'
  $name = 'AllowDevelopmentWithoutDevLicense'

  if ((Get-ItemProperty -Path $key -Name $name -ErrorAction SilentlyContinue).$name -eq 1)
  {
    SkipInfo "developer mode"
    return
  }

  # HKLM needs elevation; say so instead of dying in `New-Item` with "access denied".
  $principal = [System.Security.Principal.WindowsPrincipal]::new([System.Security.Principal.WindowsIdentity]::GetCurrent())
  if (-not $principal.IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator))
  {
    throw "enabling developer mode writes '$key\$name' and needs an elevated PowerShell - run this script as administrator"
  }

  Info "enable developer mode"
  New-Item -Path $key -Force | Out-Null
  New-ItemProperty -Path $key -Name $name -PropertyType DWord -Value 1 -Force | Out-Null
  Info "enable developer mode - done"
}

function Deps()
{
  Info "install core deps for windows"

  # The packages below assume code from outside the Store is allowed.
  EnableDeveloperMode

  # `7zip` must stay first: every following scoop install needs it to unpack an archive.
  RunCommand -command "scoop install 7zip"

  AddScoopBucket -name "extras"

  # shell environment. These provide no command to probe, hence `RunCommand`.
  RunCommand -command "scoop install mingw"
  RunCommand -command "scoop install coreutils"
  RunCommand -command "scoop install extras/vcredist2022"
  RunCommand -command "scoop install https://raw.githubusercontent.com/unixwin/niubash/master/installer/scoop/niubash.json"

  # c/c++ toolchain
  if ($isArm)
  {
    InstallScoop "llvm-arm64"
  } else
  {
    InstallScoop "llvm"
  }
  foreach ($app in @("make", "cmake"))
  {
    InstallScoop $app
  }

  # cli tools
  foreach ($app in @("gh", "gzip", "unzip", "curl", "wget", "which", "gawk", "sed", "difftastic"))
  {
    InstallScoop $app
  }

  # python3, uv
  InstallPython3
  InstallUv

  # node/deno/bun
  InstallNodejs
  foreach ($app in @("deno", "bun"))
  {
    InstallScoop $app
  }

  # go
  InstallScoop "go"

  # develop tools
  foreach ($app in @("extras/lazygit", "main/fzf", "fd", "ripgrep", "bat", "eza", "trashy"))
  {
    InstallScoop $app
  }
  InstallMo
  foreach ($app in @("mise", "starship"))
  {
    InstallScoop $app
  }
}

# Point git's credential helper at `gh`, so HTTPS pull/push uses `gh`'s stored
# token. Spelled out rather than `gh auth setup-git`, which writes an absolute
# path that breaks on every scoop upgrade.
function SetGitHubCredentialHelper()
{
  # Fail here rather than writing a helper no `git` invocation can run.
  if (-not (Get-Command -Name gh -ErrorAction SilentlyContinue))
  {
    throw "gh is not on PATH, cannot configure the git credential helper"
  }

  foreach ($ghHost in @('github.com', 'gist.github.com'))
  {
    $key = "credential.https://$ghHost.helper"

    # A leading empty value clears helpers from every scope (Git for Windows ships
    # `manager`, which prompts); `--replace-all` keeps re-runs from stacking. `""` is
    # a real empty argument in pwsh 7.
    RunCommand -command ('git config --global --replace-all "{0}" ""' -f $key)
    RunCommand -command "git config --global --add $key '!gh auth git-credential'"
  }
}

function GitConfigs()
{
  Info "install git configs for windows"

  # [user] / [github] / behavior
  foreach ($config in @(
      'user.email "linrongbin16@outlook.com"',
      'user.name "linrongbin16"',
      'github.user "linrongbin16"',
      'pull.rebase false',
      'init.defaultBranch main'
    ))
  {
    RunCommand -command "git config --global $config"
  }

  # [safe] *
  RunCommand -command 'git config --global --replace-all safe.directory "*"'

  SetGitHubCredentialHelper
}

# Install `rustup` and its default (stable) toolchain from the Rust project instead of scoop.
function InstallRustup()
{
  # The installer edits the user PATH, which this process does not pick up.
  $cargoBin = Join-Path $HOME ".cargo\bin"
  AddProcessPathEntry -dir $cargoBin

  if (TestCommand "rustup")
  {
    SkipInfo "rustup"
    if ((TestCommand "rustc") -and (TestCommand "cargo"))
    {
      return
    }
    InvokeChecked -command "rustup default stable" -action "install the default rust toolchain"
    return
  }

  $triple = "x86_64-pc-windows-msvc"
  if ($isArm)
  {
    $triple = "aarch64-pc-windows-msvc"
  }
  $url = "https://static.rust-lang.org/rustup/dist/$triple/rustup-init.exe"
  $installer = Join-Path ([System.IO.Path]::GetTempPath()) "rustup-init.exe"

  InvokeChecked -command "curl.exe -fsSL -o '$installer' '$url'" -action "download '$url'"
  InvokeChecked -command "& '$installer' -y --default-toolchain stable" -action "install rustup with the stable toolchain"
  # Cleanup only; a leftover installer must not fail the install.
  Remove-Item -Path $installer -Force -ErrorAction SilentlyContinue

  # Fail here rather than in the first `cargo install`.
  if (-not (TestCommand "cargo"))
  {
    throw "rustup finished but 'cargo' is not usable (expected '$cargoBin')"
  }
}

# Install `cargo-binstall`, the `cargo install` replacement `InstallCargo` uses.
function InstallCargoBinstall()
{
  if (TestCommand "cargo-binstall" "-V")
  {
    SkipInfo "cargo-binstall"
    return
  }

  $url = "https://raw.githubusercontent.com/cargo-bins/cargo-binstall/main/install-from-binstall-release.ps1"
  Info "download '$url'"
  $installer = (Invoke-WebRequest -Uri $url).Content

  # `iex` runs in this scope; `4>$null` drops its verbose timing lines.
  Invoke-Expression $installer 4>$null

  # Fail here rather than in the first `cargo binstall` with "no such command".
  if (-not (TestCommand "cargo-binstall" "-V"))
  {
    $cargoBin = Join-Path $HOME ".cargo\bin"
    throw "ran the cargo-binstall installer but 'cargo-binstall' is not usable (expected '$cargoBin')"
  }
}

# Install the latest stable neovim through `bob`, instead of a scoop package that pins one build.
function InstallNeovim()
{
  if (-not (TestCommand "bob"))
  {
    $cargoBin = Join-Path $HOME ".cargo\bin"
    throw "installed 'bob-nvim' but 'bob' is not usable (expected '$cargoBin')"
  }

  # Put `nvim-bin` on PATH so `bob use` returns early instead of prompting and
  # rewriting the user PATH in lowercase.
  AddProcessPathEntry -dir (Join-Path $env:LOCALAPPDATA "bob\nvim-bin")

  RunCommand -command "bob use stable"
}

function RustDeps()
{
  Info "install rust deps for windows"

  InstallRustup
  InstallCargoBinstall
  foreach ($crate in @("rmz", "cpz", "tree-sitter-cli", "bob-nvim"))
  {
    InstallCargo $crate
  }
  InstallNeovim
}

# Detect an existing startup file's encoding by its BOM: this script writes
# BOM-less UTF-8, but an older Windows PowerShell profile is UTF-16LE and
# appending UTF-8 bytes would corrupt it.
function GetProfileEncoding([string]$path)
{
  $head = New-Object byte[] 3
  $read = 0
  if (Test-Path -Path $path)
  {
    $stream = [System.IO.File]::OpenRead($path)
    try
    {
      $read = $stream.Read($head, 0, $head.Length)
    } finally
    {
      $stream.Dispose()
    }
  }

  if ($read -ge 2 -and $head[0] -eq 0xFF -and $head[1] -eq 0xFE)
  {
    return [System.Text.UnicodeEncoding]::new($false, $true) # UTF-16LE
  }
  if ($read -ge 3 -and $head[0] -eq 0xEF -and $head[1] -eq 0xBB -and $head[2] -eq 0xBF)
  {
    return [System.Text.UTF8Encoding]::new($true) # UTF-8 with BOM
  }

  # Missing file or no BOM: BOM-less UTF-8, which is what this script writes.
  return [System.Text.UTF8Encoding]::new($false)
}

# Append the `# dotfiles` marker and a source line, unless the line (or `-probe`
# regex) is already there. `-newLine` defaults to CRLF; a bash rc passes LF.
function AddProfileSource([string]$path, [string]$line, [string]$newLine = "`r`n", [string]$probe = '')
{
  New-Item -ItemType Directory -Path (Split-Path $path) -Force | Out-Null

  $encoding = GetProfileEncoding -path $path

  $content = ''
  if (Test-Path -Path $path)
  {
    $content = [System.IO.File]::ReadAllText($path, $encoding)
  }

  # Probe first: an unconditional write added a copy per run, stacking PATH entries.
  foreach ($existing in $content -split "\r?\n")
  {
    $trimmed = $existing.Trim()
    if ($trimmed -eq $line)
    {
      Info "source '$line' is already in '$path', skip..."
      return
    }
    if ($probe -and $trimmed -match $probe)
    {
      Info "'$path' already sources dotfiles ('$trimmed'), skip..."
      return
    }
  }

  # `AppendAllText` with an explicit encoder, unlike `Add-Content` which adds a
  # BOM; it does not terminate the previous line, so close that first.
  $prefix = ''
  if ($content.Length -gt 0)
  {
    if (-not $content.EndsWith("`n"))
    {
      $prefix += $newLine
    }
    $prefix += $newLine
  }

  $block = "$prefix# dotfiles$newLine$line$newLine"
  [System.IO.File]::AppendAllText($path, $block, $encoding)
}

# Append `$line` to the instruction file unless already present as a whole line;
# close an unterminated last line first so the import is not glued onto it.
function AddImportLine([string]$path, [string]$line)
{
  New-Item -ItemType Directory -Path (Split-Path $path) -Force | Out-Null

  $encoding = GetProfileEncoding -path $path

  $content = ''
  if (Test-Path -Path $path)
  {
    $content = [System.IO.File]::ReadAllText($path, $encoding)
  }

  foreach ($existing in $content -split "\r?\n")
  {
    if ($existing.Trim() -eq $line)
    {
      Info "'$line' is already in '$path', skip..."
      return
    }
  }

  $prefix = ''
  if ($content.Length -gt 0 -and -not $content.EndsWith("`n"))
  {
    $prefix += "`n"
  }

  [System.IO.File]::AppendAllText($path, "$prefix$line`n", $encoding)
}

# codex and opencode have no import syntax: embed the shared block in their
# instruction file. The block is delimited by `<!-- .dotfiles/AGENTS.md -->`; a
# later install replaces only that block and leaves the user's own text alone.
function AddManagedBlock([string]$path, [string]$source)
{
  $marker = '<!-- .dotfiles/AGENTS.md -->'
  New-Item -ItemType Directory -Path (Split-Path $path) -Force | Out-Null

  if (-not (Test-Path -LiteralPath $path) -or (Get-Item -LiteralPath $path).Length -eq 0)
  {
    Copy-Item -Path $source -Destination $path -Force
    return
  }

  $encoding = GetProfileEncoding -path $path
  $content = [System.IO.File]::ReadAllText($path, $encoding)

  # Keep the file's own line ending: rewriting a CRLF file as LF creates diff
  # churn and makes a second install differ from the first.
  $newLine = "`n"
  if ($content.Contains("`r`n"))
  {
    $newLine = "`r`n"
  }

  # A marker is a whole line, never a substring of one of the user's lines.
  $markerPattern = '(?m)^' + [regex]::Escape($marker) + '(?=\r?\n|\z)'
  $markerMatches = [regex]::Matches($content, $markerPattern)

  $blockEncoding = GetProfileEncoding -path $source
  $block = [System.IO.File]::ReadAllText($source, $blockEncoding)
  # The block comes from this checkout; write it in the file's line-ending style.
  $block = [regex]::Replace($block, "\r?\n", $newLine)

  if ($markerMatches.Count -eq 0)
  {
    # Existing user content with no managed block: keep it and append the block.
    $prefix = ''
    if ($content.Length -gt 0 -and -not $content.EndsWith("`n"))
    {
      $prefix = $newLine
    }
    [System.IO.File]::AppendAllText($path, "$prefix$block", $encoding)
  }
  elseif ($markerMatches.Count -eq 2)
  {
    # Splice only the marked region, so user content before and after keeps
    # its bytes (line endings included) and repeated runs are stable.
    $start = $markerMatches[0].Index
    $end = $markerMatches[1].Index + $markerMatches[1].Length
    if ($content.Length - $end -ge 2 -and $content.Substring($end, 2) -ceq "`r`n")
    {
      $end += 2
    }
    elseif ($content.Length - $end -ge 1 -and $content.Substring($end, 1) -ceq "`n")
    {
      $end += 1
    }

    $updated = $content.Substring(0, $start) + $block
    if ($end -lt $content.Length -and -not $block.EndsWith("`n"))
    {
      $updated += $newLine
    }
    $updated += $content.Substring($end)
    [System.IO.File]::WriteAllText($path, $updated, $encoding)
  }
  else
  {
    Warn "'$path' has $($markerMatches.Count) '$marker' markers, skip..."
  }
}

# Per-skill routing: a skill directory omitted here is skipped, not guessed at.
$script:SkillAgents = @{
  'install-agents-md'          = @('codex', 'claude', 'omp', 'opencode')
  'install-context7'           = @('codex', 'claude', 'omp', 'opencode')
  'install-mcp-memory-service' = @('codex', 'claude', 'omp', 'opencode')
  'install-skills-list'        = @('codex', 'claude', 'omp', 'opencode')
}

# Install claude/codex/omp/opencode and pnpm, and wire each agent's instruction
# file.
function Harness()
{
  # claude and pnpm land in `~/.local/bin`; add it first so the probes see them.
  $localBin = Join-Path $env:USERPROFILE '.local\bin'
  AddProcessPathEntry -dir $localBin

  # npm is pnpm's documented Windows route (Defender may block the standalone
  # `.exe`); the shims land directly in `~/.local/bin`.
  if (TestCommand 'pnpm')
  {
    SkipInfo 'pnpm'
  } else
  {
    $command = "npm install -g --prefix '$localBin' pnpm"
    InvokeChecked -command $command -action "install 'pnpm' with command: '$command'"
    if (-not (TestCommand 'pnpm'))
    {
      throw "ran the pnpm installer but 'pnpm' is not usable (expected '$localBin')"
    }
  }

  if (TestCommand 'claude')
  {
    SkipInfo 'claude'
  } else
  {
    $command = 'powershell -ExecutionPolicy ByPass -c "irm https://claude.ai/install.ps1 | iex"'
    InvokeChecked -command $command -action "install 'claude' with command: '$command'"
    if (-not (TestCommand 'claude'))
    {
      throw "ran the claude installer but 'claude' is not usable (expected '$localBin')"
    }
  }

  # codex edits the user PATH itself; add its bin first. `CODEX_NON_INTERACTIVE`
  # stops it offering to launch or replace at the end.
  if (TestCommand 'codex')
  {
    SkipInfo 'codex'
  } else
  {
    $codexBin = Join-Path $env:LOCALAPPDATA 'Programs\OpenAI\Codex\bin'
    AddProcessPathEntry -dir $codexBin

    $env:CODEX_NON_INTERACTIVE = '1'
    try
    {
      $command = 'powershell -ExecutionPolicy ByPass -c "irm https://chatgpt.com/codex/install.ps1 | iex"'
      InvokeChecked -command $command -action "install 'codex' with command: '$command'"
    } finally
    {
      Remove-Item Env:CODEX_NON_INTERACTIVE -ErrorAction SilentlyContinue
    }
    if (-not (TestCommand 'codex'))
    {
      throw "ran the codex installer but 'codex' is not usable (expected '$codexBin')"
    }
  }

  # omp appends its own directory to the user PATH; add it first for the probe.
  if (TestCommand 'omp')
  {
    SkipInfo 'omp'
  } else
  {
    $ompBin = if ($env:PI_INSTALL_DIR)
    { $env:PI_INSTALL_DIR 
    } else
    { Join-Path $env:LOCALAPPDATA 'omp' 
    }
    AddProcessPathEntry -dir $ompBin

    $command = 'powershell -ExecutionPolicy ByPass -c "irm https://omp.sh/install.ps1 | iex"'
    InvokeChecked -command $command -action "install 'omp' with command: '$command'"
    if (-not (TestCommand 'omp'))
    {
      throw "ran the omp installer but 'omp' is not usable (expected '$ompBin')"
    }
  }

  # opencode ships a native binary through the npm package's postinstall; the
  # shim lands in `$localBin` like pnpm's.
  if (TestCommand 'opencode')
  {
    SkipInfo 'opencode'
  } else
  {
    $command = "npm install -g --prefix '$localBin' @opencode/cli@latest"
    InvokeChecked -command $command -action "install 'opencode' with command: '$command'"
    if (-not (TestCommand 'opencode'))
    {
      throw "ran the opencode installer but 'opencode' is not usable (expected '$localBin')"
    }
  }

  AddUserPathEntry -dir $localBin

  # The agent (a Node program) resolves `/` in `@` imports on Windows too.
  $repoRoot = Split-Path -Parent $PSScriptRoot
  $repoSlash = $repoRoot -replace '\\', '/'
  $claudeMd = Join-Path $env:USERPROFILE '.claude\CLAUDE.md'
  AddImportLine -path $claudeMd -line "@$repoSlash/AGENTS.md"

  # omp resolves the `@` import from its agent directory too.
  $ompMd = Join-Path (OmpHome) 'AGENTS.md'
  AddImportLine -path $ompMd -line "@$repoSlash/AGENTS.md"

  # codex and opencode have no import syntax: embed the shared block.
  $agentsMd = Join-Path $repoRoot 'AGENTS.md'
  AddManagedBlock -path (Join-Path $env:USERPROFILE '.codex\AGENTS.md') -source $agentsMd
  AddManagedBlock -path (Join-Path (OpenCodeHome) 'AGENTS.md') -source $agentsMd
}

# Link each skill into every agent that should get it. Junctions avoid needing
# admin rights; whatever is already at the target is removed first.
function Skills()
{
  $sourceDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'skills'

  if (-not (Test-Path -LiteralPath $sourceDir -PathType Container))
  {
    Info "'$sourceDir' is not a directory, skip..."
    return
  }

  foreach ($skill in (Get-ChildItem -LiteralPath $sourceDir -Directory | Sort-Object -Property Name))
  {
    if (-not $script:SkillAgents.ContainsKey($skill.Name))
    {
      # The routing table is exhaustive, so report instead of skipping quietly.
      Warn "'$($skill.Name)' is not assigned to any agent, skipped"
      continue
    }

    foreach ($agent in $script:SkillAgents[$skill.Name])
    {
      $targetDir = SkillsDir -agent $agent
      New-Item -ItemType Directory -Path $targetDir -Force | Out-Null

      $target = Join-Path $targetDir $skill.Name
      # `Test-Path` follows a dangling junction, so `RemoveItemNoFollow` looks at
      # the path itself. A junction cannot be created over an existing path.
      RemoveItemNoFollow -path $target

      # A junction needs an absolute target: `FullName` is.
      New-Item -ItemType Junction -Path $target -Value $skill.FullName | Out-Null
      Info "link '$($skill.FullName)' to '$target' - done"
    }
  }
}

# Install the agent CLIs, then link the skills in `skills/`.
function AiDeps()
{
  # install claude/codex/omp/opencode
  Harness

  # install ./skills
  Skills
}

# Delete `$path` without following a link: `Remove-Item -Recurse` on a
# directory link would delete the target (an older install's `skills/`).
function RemoveItemNoFollow()
{
  param([string] $path)

  $item = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
  if (-not $item)
  {
    return
  }

  if (-not $item.LinkType)
  {
    Remove-Item -LiteralPath $path -Recurse -Force
    return
  }

  # A non-recursive delete removes the link, not its target; `Remove-Item` is the
  # fallback for a link .NET refuses to delete.
  try
  {
    if ($item -is [System.IO.DirectoryInfo])
    {
      [System.IO.Directory]::Delete($path, $false)
    } else
    {
      [System.IO.File]::Delete($path)
    }
  } catch
  {
    Remove-Item -LiteralPath $path -Force
  }
}

# omp's agent directory: `~/.omp/agent`, unless `PI_CODING_AGENT_DIR` replaces
# it or `PI_CONFIG_DIR` renames the `.omp` root.
function OmpHome()
{
  if ($env:PI_CODING_AGENT_DIR)
  {
    return $env:PI_CODING_AGENT_DIR
  }
  $configDir = if ($env:PI_CONFIG_DIR)
  { $env:PI_CONFIG_DIR 
  } else
  { '.omp' 
  }
  return Join-Path (Join-Path $env:USERPROFILE $configDir) 'agent'
}

# opencode's global config directory: `~/.config/opencode` on every platform,
# unless `OPENCODE_CONFIG_DIR` replaces it or `XDG_CONFIG_HOME` moves `.config`.
function OpenCodeHome()
{
  if ($env:OPENCODE_CONFIG_DIR)
  {
    return $env:OPENCODE_CONFIG_DIR
  }
  $configRoot = if ($env:XDG_CONFIG_HOME)
  { $env:XDG_CONFIG_HOME
  } else
  { Join-Path $env:USERPROFILE '.config'
  }
  return Join-Path $configRoot 'opencode'
}

# Directory each agent reads its skills from; omp and opencode have overrides.
#
# `$env:USERPROFILE` rather than `$HOME`: pwsh derives `$HOME` from an inherited
# `HOME` (git-bash, some CI images), which would point at the wrong profile.
function SkillsDir()
{
  param([string] $agent)

  switch ($agent)
  {
    'omp'
    { return Join-Path (OmpHome) 'skills' 
    }
    'opencode'
    { return Join-Path (OpenCodeHome) 'skills'
    }
    'codex'
    { return Join-Path $env:USERPROFILE '.codex\skills' 
    }
    'claude'
    { return Join-Path $env:USERPROFILE '.claude\skills' 
    }
    default
    { throw "unknown agent '$agent'" 
    }
  }
}

function ProfileConfigs()
{
  Info "install PROFILE configs for windows"

  LazygitConfigs

  $line = '. $env:USERPROFILE\.dotfiles\dotfiles.ps1'

  # `$PROFILE` is exact, even when Documents was relocated (OneDrive).
  AddProfileSource -path $PROFILE -line $line

  # pwsh 7 is pinned to RemoteSigned by `$PSHOME\powershell.config.json`, so
  # there is nothing to set here.

  # Source `dotfiles.sh` from `~/.niubashrc`.
  AddProfileSource `
    -path (Join-Path $env:USERPROFILE ".niubashrc") `
    -line '[ -f ~/.dotfiles/dotfiles.sh ] && source ~/.dotfiles/dotfiles.sh' `
    -newLine "`n" `
    -probe '^(?:\.|source)\s+\S*dotfiles\.sh$'
}

# Seed lazygit's config from `lazygit/config.yml`. `%LOCALAPPDATA%\lazygit` is the
# directory lazygit reads on Windows; skip the copy when the bytes already match.
function LazygitConfigs()
{
  Info "install lazygit config for windows"

  $repoRoot = Split-Path -Parent $PSScriptRoot
  $source = Join-Path $repoRoot 'lazygit\config.yml'
  $dest = Join-Path $env:LOCALAPPDATA 'lazygit\config.yml'

  if (-not (Test-Path -LiteralPath $source -PathType Leaf))
  {
    Warn "'$source' is missing, skip lazygit config"
    return
  }

  New-Item -ItemType Directory -Path (Split-Path $dest) -Force | Out-Null

  if ((Test-Path -LiteralPath $dest -PathType Leaf) -and
    ((Get-FileHash -LiteralPath $source).Hash -eq (Get-FileHash -LiteralPath $dest).Hash))
  {
    SkipInfo 'lazygit config'
    return
  }

  Copy-Item -LiteralPath $source -Destination $dest -Force
  Info "copy '$source' to '$dest' - done"
}

function Main()
{
  Deps
  RustDeps
  AiDeps
  GitConfigs
  ProfileConfigs
  Info "done"
}

try
{
  Main
} catch
{
  # Report the reason, then exit non-zero so CI (and the caller) sees the failure.
  Info "install failed: $($_.Exception.Message)"
  exit 1
}
