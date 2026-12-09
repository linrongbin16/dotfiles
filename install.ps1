# Bootstrap: the only script that may run under `powershell.exe` (5.1), where it
# installs `pwsh.exe` and hands over to `inst/install.ps1`.

# A failing cmdlet aborts the install instead of being silently ignored.
$ErrorActionPreference = 'Stop'

# The caller's arguments, forwarded verbatim by `InvokeInstaller` (`$args` is
# per-function).
$scriptArgs = @($args)

function Info([string]$content)
{
  Write-Host "[dotfiles] - $content"
}

# Whether `$exe` is a usable `pwsh.exe`. `Get-Command` can report a winget app
# alias whose package is gone, so require a bare version number back.
function TestPwsh([string]$exe)
{
  $previous = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try
  {
    $version = & $exe -NoLogo -NoProfile -Command '$PSVersionTable.PSVersion.Major' 2>&1
  } finally
  {
    $ErrorActionPreference = $previous
  }
  return $LASTEXITCODE -eq 0 -and "$version" -match '^\d+$'
}

# The `pwsh.exe` to run the installer with, or `$null`. Well-known paths cover a
# fresh install that only updated the user PATH.
function ResolvePwsh()
{
  $exe = Get-Command -Name "pwsh.exe" -CommandType Application -ErrorAction SilentlyContinue |
    Select-Object -First 1
  if ($exe -and (TestPwsh $exe.Source))
  {
    return $exe.Source
  }

  foreach ($candidate in @(
      (Join-Path $env:ProgramFiles "PowerShell\7\pwsh.exe"),
      (Join-Path $env:LOCALAPPDATA "Microsoft\WindowsApps\pwsh.exe")
    ))
  {
    if ((Test-Path -Path $candidate) -and (TestPwsh $candidate))
    {
      return $candidate
    }
  }

  return $null
}

# Install PowerShell 7 through winget unless `pwsh.exe` already works.
function InstallPwsh()
{
  if (-not (Get-Command -Name "winget.exe" -CommandType Application -ErrorAction SilentlyContinue))
  {
    throw "winget is not on PATH, cannot install PowerShell 7 - install 'App Installer' from the Microsoft Store first"
  }

  Info "install 'Microsoft.PowerShell' with winget"
  $previous = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try
  {
    # `--disable-interactivity`: winget otherwise waits for a key press.
    & winget.exe install --exact --id Microsoft.PowerShell --source winget --no-upgrade `
      --accept-source-agreements --accept-package-agreements --disable-interactivity
  } finally
  {
    $ErrorActionPreference = $previous
  }

  # 0 = installed; -1978335135 = this version already is, so go find it.
  if ($LASTEXITCODE -ne 0 -and $LASTEXITCODE -ne -1978335135)
  {
    throw "winget failed to install 'Microsoft.PowerShell' (exit ${LASTEXITCODE})"
  }
  Info "install 'Microsoft.PowerShell' with winget - done"
}

# Run `inst/install.ps1` under `pwsh.exe` and exit with its code.
function InvokeInstaller([string]$pwsh)
{
  $installer = Join-Path $PSScriptRoot "inst\install.ps1"
  if (-not (Test-Path -LiteralPath $installer))
  {
    throw "cannot find '${installer}'"
  }

  Info "run '${installer}' with '${pwsh}'"
  # `-NoProfile`: a leftover profile would source `dotfiles.ps1` into the installer.
  & $pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File $installer @scriptArgs
  exit $LASTEXITCODE
}

try
{
  # Resolve paths from the checkout, not the caller's cwd; `Push-Location` so the
  # change does not leak back into the caller's session.
  Push-Location -LiteralPath $PSScriptRoot
  try
  {
    $pwsh = ResolvePwsh
    if ($pwsh)
    {
      Info "'pwsh.exe' is already installed ('${pwsh}'), skip..."
    } else
    {
      InstallPwsh
      $pwsh = ResolvePwsh
      if (-not $pwsh)
      {
        throw "installed PowerShell 7 but 'pwsh.exe' is not usable - open a new shell and run this script again"
      }
    }

    InvokeInstaller -pwsh $pwsh
  } finally
  {
    Pop-Location
  }
} catch
{
  # Report the reason, then exit non-zero so CI (and the caller) sees the failure.
  Info "install failed: $($_.Exception.Message)"
  exit 1
}
