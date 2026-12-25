# set English (optional): Set-WinSystemLocale en-US

# eza
function l
{
  eza -lh $args
}
function ll
{
  eza -lha $args
}

# lazygit
function lg
{
  lazygit $args
}

# git
function gs
{
  git status $args
}
function ga
{
  git add $args
}
function gcm
{
  git commit $args
}

# Add a directory to PATH exactly once, in front of the other entries.
function AddPathEntry([string]$dir)
{
  if ([string]::IsNullOrEmpty($dir))
  { return 
  }
  $entries = @($env:PATH -split ';' | Where-Object { $_ })
  $target = $dir.TrimEnd('\')
  $kept = @($entries | Where-Object { $_.TrimEnd('\') -ine $target })
  $env:PATH = (@($dir) + $kept) -join ';'
}

# rust/cargo
AddPathEntry "$env:USERPROFILE\.cargo\bin"

# go
$env:GOPATH = "$env:USERPROFILE\go"
AddPathEntry (Join-Path $env:GOPATH 'bin')

# node
$env:NODE_USE_ENV_PROXY = "1"

# bob-nvim
AddPathEntry "$env:LOCALAPPDATA\bob\nvim-bin"

# starship prompt
if (Get-Command starship -ErrorAction Ignore)
{
  $env:STARSHIP_CONFIG = "$env:USERPROFILE\.dotfiles\starship.toml"
  Invoke-Expression (&starship init powershell)
}

# gh
#
# Use the `gh` account matching the directory: `user.name` from git config
# (overridable per directory by `includeIf`), its token passed as `GH_TOKEN` for
# this call only. `gh.exe` avoids recursing into this function.
function gh
{
  $oldGhToken = $env:GH_TOKEN
  $oldGithubToken = $env:GITHUB_TOKEN
  try
  {
    Remove-Item Env:GH_TOKEN -ErrorAction SilentlyContinue
    Remove-Item Env:GITHUB_TOKEN -ErrorAction SilentlyContinue

    $account = git config --get user.name 2>$null
    if (-not $account)
    {
      throw "gh: current repository has no git user.name"
    }

    $token = gh.exe auth token --hostname github.com --user $account 2>$null
    if (-not $token)
    {
      throw "gh: no stored login for '$account' (user.name); run: gh auth login"
    }

    $env:GH_TOKEN = $token
    gh.exe @args
  } finally
  {
    if ($null -eq $oldGhToken)
    {
      Remove-Item Env:GH_TOKEN -ErrorAction SilentlyContinue
    } else
    {
      $env:GH_TOKEN = $oldGhToken
    }

    if ($null -eq $oldGithubToken)
    {
      Remove-Item Env:GITHUB_TOKEN -ErrorAction SilentlyContinue
    } else
    {
      $env:GITHUB_TOKEN = $oldGithubToken
    }
  }
}

# mise activate writes PATH, so run it once per shell; `__MISE_ORIG_PATH` is
# mise's own "already active" marker.
if (-not (Test-Path -Path Env:/__MISE_ORIG_PATH) -and (Get-Command mise -ErrorAction Ignore))
{
  (&mise activate pwsh) | Out-String | Invoke-Expression
}
