#Requires -Version 7.0
# `install.ps1` in the repository root installs `pwsh.exe` and re-launches this file with it; the
# `#Requires` above keeps a `powershell.exe` (5.1) call from getting this far.

# Set-PSDebug -Trace 1

# A failing cmdlet aborts the installation instead of being printed and then silently ignored.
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

# Something the installer could not do as asked, but not a reason to abort.
function Warn([string]$content)
{
  Write-Host "[dotfiles] - warning: $content"
}

# Run `$command` and abort the whole installation when it exits with a non-zero code.
function InvokeChecked([string]$command, [string]$action)
{
  # Cmdlets never touch $LASTEXITCODE: a stale value would be mistaken for this one.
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
      # No toolchain yet: let the `cargo install` below fail loudly instead of guessing.
      $script:CargoCrates = @()
    }
  }
  return $script:CargoCrates
}

# Install a crate unless it is already in this `CARGO_HOME`. `tree-sitter-cli` ships
# `tree-sitter.exe`, so this cannot be `Get-Command`.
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

# Run `$command` for a package that provides no command to probe, e.g. `mingw`. Scoop's install is
# idempotent, so no extra guard is needed.
function RunCommand([string]$command)
{
  InvokeChecked -command $command -action "run command: '$command'"
}

# Put `$dir` in front of the PATH of the current process, so a directory this script just filled wins
# over a copy a parent process already had further down.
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
  # `scoop bucket add` exits 2 when the bucket exists, so probe the list instead. scoop prints
  # through `Write-Host`, hence `6>&1` to read it back.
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

  # Resolve the tag through the `releases/latest` redirect: one request, no GitHub API quota (60/h
  # per IP, and a CI runner shares its IP).
  $latest = & curl.exe -fsSL -o NUL -w "%{url_effective}" "https://github.com/k1LoW/mo/releases/latest" 2>$null
  $tag = "$latest".Trim().Split("/")[-1]
  if ($LASTEXITCODE -ne 0 -or -not $tag)
  {
    throw "failed to resolve the latest release of mo"
  }

  # Upstream publishes x86-64 only; asking for a native build first picks up a future ARM64 release.
  $architectures = @('amd64')
  if ($isArm)
  {
    $architectures = @('arm64', 'amd64')
  }

  # Download and unpack in a private temporary directory, so nothing is left in the checkout.
  $workDir = Join-Path ([System.IO.Path]::GetTempPath()) ("mo-install-" + [guid]::NewGuid().ToString("N"))
  $localBin = Join-Path $HOME ".local\bin"
  try
  {
    $archive = Join-Path $workDir "mo.tar.gz"
    $extractDir = Join-Path $workDir "extract"
    New-Item -ItemType Directory -Force -Path $extractDir | Out-Null

    # curl's exit code decides, so a name the release does not carry moves on to the next one.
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

# Turn off the `python.exe` / `python3.exe` *app execution aliases* in
# `%LOCALAPPDATA%\Microsoft\WindowsApps`.
function DisableWindowsAppsPythonAlias()
{
  $windowsApps = Join-Path $env:LOCALAPPDATA "Microsoft\WindowsApps"
  foreach ($alias in @("python.exe", "python3.exe"))
  {
    $path = Join-Path $windowsApps $alias

    # `Test-Path` answers `$false` for a reparse point whose target is gone -- exactly the state the
    # Store leaves behind -- so `Get-Item` decides what is already disabled.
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

# Install the latest stable Python 3 through scoop, then pin it.
#
# The bucket entry wraps python.org's own `.exe` build, so nothing interactive ever runs here -- the
# GUI that makes `winget install` unusable on this machine never appears.
function InstallPython3()
{
  InstallScoopHeld "python"

  # `Add-Path` prepends, but the Store alias redirects `python3` to the Store: an ordering accident
  # should not decide which one wins.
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

  # Fail here, with the reason, rather than in the first `uv sync`.
  if (-not (TestCommand "uv"))
  {
    throw "ran the uv installer but 'uv' is not usable (expected '$localBin')"
  }
}

# Install the latest Node.js LTS through scoop, then pin it. Same reasoning as `InstallPython3`:
# `env_add_path` puts it on PATH and `post_install` keeps the global prefix out of `%APPDATA%`.
# Node.js keeps a single active LTS line, so `nodejs-lts` *is* "latest LTS".
function InstallNodejs()
{
  InstallScoopHeld "nodejs-lts"
}

# Turn on Windows *developer mode*, so this machine can sideload and debug apps without the
# interactive trip through the Settings app. `AllowDevelopmentWithoutDevLicense` is the value behind
# the toggle; the optional-features package the Settings page also installs is only for remote
# deployment.
function EnableDeveloperMode()
{
  $key = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock'
  $name = 'AllowDevelopmentWithoutDevLicense'

  if ((Get-ItemProperty -Path $key -Name $name -ErrorAction SilentlyContinue).$name -eq 1)
  {
    SkipInfo "developer mode"
    return
  }

  # It lives in HKLM, so an elevated process is required: report that instead of dying in `New-Item`
  # with a bare "Access to the registry key ... is denied".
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

  # First: the packages below assume a machine allowed to run code that did not come from the Store.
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

# Point the git credential helper at `gh`, so `git pull` / `git push` over HTTPS authenticate with
# the token `gh` already stored instead of asking for a password.
#
# Spelled out rather than `gh auth setup-git`, which stores the absolute path of the `gh.exe` it ran
# from: that path moves on every scoop upgrade, and a stale copy in .gitconfig makes every HTTPS
# fetch fail with "could not read Password".
function SetGitHubCredentialHelper()
{
  # Fail here, with the reason, rather than writing a helper that no `git` invocation can run.
  if (-not (Get-Command -Name gh -ErrorAction SilentlyContinue))
  {
    throw "gh is not on PATH, cannot configure the git credential helper"
  }

  foreach ($ghHost in @('github.com', 'gist.github.com'))
  {
    $key = "credential.https://$ghHost.helper"

    # A leading empty value clears the helpers git accumulated from every scope: Git for Windows
    # ships `manager` at system scope, which would prompt for a password. `--replace-all` keeps a
    # re-run from stacking a second copy. The `""` is a real empty argument -- PowerShell 7 passes
    # it, 5.1 dropped it.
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
  # The installer edits the *user* PATH, which this process does not pick up: add it first, so the
  # probes look at the directory the install puts its proxies in.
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
  # Cleanup only: a leftover installer in TEMP must not fail an otherwise finished install.
  Remove-Item -Path $installer -Force -ErrorAction SilentlyContinue

  # Fail here, with the reason, rather than in the first `cargo install`.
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

  # `iex` runs in *this* scope, so the variables it assigns stay here instead of leaking into the
  # rest of the script. `4>$null` drops its `Write-Verbose -Verbose` timing lines.
  Invoke-Expression $installer 4>$null

  # Fail here, with the reason, rather than in the first `cargo binstall` with a bare
  # "no such command: binstall".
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

  # Put `nvim-bin` on PATH first, so `bob use` takes its "already in PATH" early return instead of
  # blocking on a prompt whose answer rewrites the whole user Path in lowercase.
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

# Detect the encoding an existing startup file is stored in, by its byte order mark.
#
# This script writes BOM-less UTF-8, but a profile written by an older Windows PowerShell is UTF-16LE,
# and appending UTF-8 bytes to one corrupts it.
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

# Append the `# dotfiles` marker and one source line to a shell startup file, unless the source line
# is already in there.
#
# `-newLine` defaults to CRLF, which is what the PowerShell profiles take; a bash rc gets LF instead.
# `-probe` is an optional regex that also counts as "already there", for a file that was
# hand-configured before this script had a line for it.
function AddProfileSource([string]$path, [string]$line, [string]$newLine = "`r`n", [string]$probe = '')
{
  New-Item -ItemType Directory -Path (Split-Path $path) -Force | Out-Null

  $encoding = GetProfileEncoding -path $path

  $content = ''
  if (Test-Path -Path $path)
  {
    $content = [System.IO.File]::ReadAllText($path, $encoding)
  }

  # Probe before appending: an unconditional write added a copy per run, and `dotfiles.ps1` got
  # sourced once more each time, stacking the PATH entries it appends.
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

  # `AppendAllText` with an explicit encoder, rather than `Add-Content`, which writes a BOM when it
  # has to create the file. `AppendAllText` does not terminate the previous line, so close it first.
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

# Append `$line` to the instruction file at `$path` unless it is already there as a whole line.
#
# An unterminated last line is closed first, so the import does not get glued onto it and stop being
# an import.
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

# Every agent this installer manages. The routing table (`SkillsAgents`) picks a subset per skill,
# and `Skills` walks a skill's agents from it.
$script:SkillAgentNames = @('dsh', 'codex', 'claude', 'omp')

# Install claude/codex/dsh/omp and pnpm, and wire each agent's instruction file.
function Harness()
{
  # claude lands in `~/.local/bin` and leaves PATH alone; pnpm and dsh are installed with `--prefix`
  # pointing there. Add it first, so the probes look at the directory the installs land in.
  $localBin = Join-Path $env:USERPROFILE '.local\bin'
  AddProcessPathEntry -dir $localBin

  # pnpm: npm is the route pnpm documents for Windows, where the standalone `.exe` may be blocked by
  # Defender. On Windows the shims land directly in the prefix, so `pnpm` ends up in `~/.local/bin`.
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

  # codex installs under `%LOCALAPPDATA%\Programs\OpenAI\Codex` and edits the user PATH itself, which
  # this process does not pick up. `CODEX_NON_INTERACTIVE` keeps it from offering to launch codex --
  # or to replace an older install -- at the end.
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

  # A plain npm package. On Windows `--prefix` puts the `dsh` shim directly in the prefix, so the
  # prefix is `~/.local/bin` itself.
  if (TestCommand 'dsh')
  {
    SkipInfo 'dsh'
  } else
  {
    $command = "npm install -g --prefix '$localBin' @deepseek-ai/dsh"
    InvokeChecked -command $command -action "install 'dsh' with command: '$command'"
    if (-not (TestCommand 'dsh'))
    {
      throw "ran the dsh installer but 'dsh' is not usable (expected '$localBin')"
    }
  }

  # omp installs a prebuilt `omp.exe` under `%LOCALAPPDATA%\omp` and appends that directory to the
  # user PATH itself, which this process does not pick up. Add it first, so the probe looks there.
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

  AddUserPathEntry -dir $localBin

  # The `@` import is parsed by the agent, a Node program, which resolves `/` on Windows as well.
  $repoRoot = Split-Path -Parent $PSScriptRoot
  $repoSlash = $repoRoot -replace '\\', '/'
  AddImportLine -path (Join-Path $env:USERPROFILE '.claude\CLAUDE.md') -line "@$repoSlash/claude/CLAUDE.md"

  # omp resolves the `@` import the same way, from its agent directory.
  AddImportLine -path (Join-Path (OmpHome) 'AGENTS.md') -line "@$repoSlash/omp/agent/AGENTS.md"

  # Seed omp's `config.yml` (the TUI settings this checkout ships) when omp has none yet. omp
  # writes its own state into that file (`setupVersion`, `modelRoles`), so an existing one is the
  # user's and is left untouched - like the seeded `codex/AGENTS.md` and `dsh/AGENTS.md` below.
  $ompConfig = Join-Path (OmpHome) 'config.yml'
  $ompConfigSource = Join-Path $repoRoot 'omp\agent\config.yml'
  if (-not (Test-Path -LiteralPath $ompConfig) -or (Get-Item -LiteralPath $ompConfig).Length -eq 0)
  {
    Copy-Item -Path $ompConfigSource -Destination $ompConfig -Force
  }

  # codex has no import syntax, so seed the file with this checkout's `codex/AGENTS.md` when it is
  # missing or empty; an existing file is the user's own and is left untouched.
  $codexMd = Join-Path $env:USERPROFILE '.codex\AGENTS.md'
  $codexAgents = Join-Path $repoRoot 'codex\AGENTS.md'
  New-Item -ItemType Directory -Path (Split-Path $codexMd) -Force | Out-Null
  if (-not (Test-Path -LiteralPath $codexMd) -or (Get-Item -LiteralPath $codexMd).Length -eq 0)
  {
    Copy-Item -Path $codexAgents -Destination $codexMd -Force
  }

  # dsh has no import syntax, so seed the file with this checkout's `dsh/AGENTS.md` when it is
  # missing or empty; an existing file is the user's own and is left untouched.
  $dshMd = Join-Path $env:USERPROFILE '.dsh\AGENTS.md'
  $dshAgents = Join-Path $repoRoot 'dsh\AGENTS.md'
  New-Item -ItemType Directory -Path (Split-Path $dshMd) -Force | Out-Null
  if (-not (Test-Path -LiteralPath $dshMd) -or (Get-Item -LiteralPath $dshMd).Length -eq 0)
  {
    Copy-Item -Path $dshAgents -Destination $dshMd -Force
  }
}

# Link the skills in `skills/` into every agent that should get it.
#
# A junction, not a symlink, so no administrator rights are needed. Whatever is already at the target
# is removed first, so a copy from an older install or a link to a renamed skill never lingers.
function Skills()
{
  # The repository root is the parent of `inst/`, where this file lives.
  $sourceDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'skills'

  if (-not (Test-Path -LiteralPath $sourceDir -PathType Container))
  {
    Info "'$sourceDir' is not a directory, skip..."
    return
  }

  foreach ($skill in (Get-ChildItem -LiteralPath $sourceDir -Directory | Sort-Object -Property Name))
  {
    # `@()` around the call, because `SkillsAgents` answers with a bare string for a one-agent skill
    # and with `$null` when a skill is routed nowhere.
    $agents = @(SkillsAgents -name $skill.Name)
    if ($agents.Count -eq 0)
    {
      # The table is the whole routing table, so this skill installs nowhere, and nothing else would
      # ever report it: say it out loud instead of skipping quietly.
      Warn "'$($skill.Name)' is not assigned to any agent, skipped"
      continue
    }

    foreach ($agent in $agents)
    {
      # Fail here, rather than linking a skill into a directory no agent reads.
      if ($script:SkillAgentNames -notcontains $agent)
      {
        throw "skill '$($skill.Name)' is assigned to unknown agent '$agent'"
      }

      $targetDir = SkillsDir -agent $agent
      New-Item -ItemType Directory -Path $targetDir -Force | Out-Null

      $target = Join-Path $targetDir $skill.Name
      # `Test-Path` follows a link and would miss a junction left dangling by a renamed checkout, so
      # `RemoveItemNoFollow` -- which looks at the path itself -- is the whole check. A junction may
      # not be created over an existing path.
      RemoveItemNoFollow -path $target

      # `-Value` is the existing directory the link points at, which a junction requires to be
      # absolute: `FullName` is.
      New-Item -ItemType Junction -Path $target -Value $skill.FullName | Out-Null
      Info "link '$($skill.FullName)' to '$target' - done"
    }
  }
}

# Install the agent CLIs, then link the skills in `skills/`.
function AiDeps()
{
  # install claude/codex/dsh/omp
  Harness

  # install ./skills
  Skills
}

# Delete whatever sits at `$path` without ever following a link. `Remove-Item -Recurse` on a directory
# link deletes the directory it points at instead of the link -- on a machine installed by an older
# version of this script that directory is this checkout's own `skills/`.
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

  # Non-recursive delete of a reparse point removes the link itself and leaves its target untouched.
  # `Remove-Item` is the fallback for a link .NET refuses to delete.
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

# omp's agent directory: `~/.omp/agent`, unless `PI_CODING_AGENT_DIR` relocates it.
# `PI_CONFIG_DIR` renames the `.omp` root the agent directory lives under, and
# `PI_CODING_AGENT_DIR` replaces that directory whole.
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

# Directory each agent reads its skills from. `dsh` honours `DSH_HOME` and `omp` honours
# `PI_CODING_AGENT_DIR`; the other two have no such override.
#
# `$env:USERPROFILE` rather than `$HOME`: pwsh derives `$HOME` from an inherited `HOME` when the
# environment sets one (git-bash and some CI images do), and the skills would land in the wrong
# profile.
function SkillsDir()
{
  param([string] $agent)

  switch ($agent)
  {
    'dsh'
    {
      $dshHome = if ($env:DSH_HOME)
      { $env:DSH_HOME 
      } else
      { Join-Path $env:USERPROFILE '.dsh' 
      }
      return Join-Path $dshHome 'skills'
    }
    'omp'
    { return Join-Path (OmpHome) 'skills' 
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

# Which agents get which skill. A skill nobody is assigned to is skipped rather than guessed at:
# the list here is the whole routing table.
#
# - `install-skills-list` only records upstream repositories, so it is identical for every agent.
# - `install-mcp-memory-service` registers the same stdio MCP server for every agent, so it is
#   identical for every agent too.
# - `install-dsh-plugins` documents `dsh plugin` and the dsh profile layout, none of which exists
#   for the other three.
function SkillsAgents()
{
  param([string] $name)

  switch ($name)
  {
    'install-skills-list'
    { return @('dsh', 'codex', 'claude', 'omp') 
    }
    'install-mcp-memory-service'
    { return @('dsh', 'codex', 'claude', 'omp') 
    }
    'install-dsh-plugins'
    { return @('dsh') 
    }
    default
    { return @() 
    }
  }
}

function ProfileConfigs()
{
  Info "install PROFILE configs for windows"

  LazygitConfigs

  $line = '. $env:USERPROFILE\.dotfiles\dotfiles.ps1'

  # `$PROFILE` names exactly the file this pwsh reads on startup, including on a machine whose
  # Documents folder was relocated (OneDrive), where `$HOME\Documents` is not the answer.
  AddProfileSource -path $PROFILE -line $line

  # `Set-ExecutionPolicy RemoteSigned -Scope CurrentUser` (README.md) covers 5.1 only. pwsh 7 has its
  # own policies and is pinned to `RemoteSigned` by `$PSHOME\powershell.config.json`, so there is
  # nothing to set up here.

  # Add source `dotfiles.sh` for `~/.niubashrc`.
  AddProfileSource `
    -path (Join-Path $env:USERPROFILE ".niubashrc") `
    -line '[ -f ~/.dotfiles/dotfiles.sh ] && source ~/.dotfiles/dotfiles.sh' `
    -newLine "`n" `
    -probe '^(?:\.|source)\s+\S*dotfiles\.sh$'
}

# Seed lazygit's config with this checkout's `lazygit/config.yml`.
#
# `%LOCALAPPDATA%\lazygit` is the directory lazygit looks in first on Windows (docs/Config.md); the
# older `%APPDATA%\jesseduffield\lazygit` is not used. The copy is skipped when the destination
# already holds the same bytes, so a re-run leaves an up-to-date file alone and a hand-edited one is
# only replaced when the checkout's version actually differs.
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
