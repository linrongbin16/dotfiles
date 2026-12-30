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

AddPathEntry "$env:USERPROFILE\.dotfiles\bin"

# starship prompt
if (Get-Command starship -ErrorAction Ignore)
{
  $env:STARSHIP_CONFIG = "$env:USERPROFILE\.dotfiles\starship.toml"
  Invoke-Expression (&starship init powershell)
}

# mise activate writes PATH, so run it once per shell; `__MISE_ORIG_PATH` is
# mise's own "already active" marker.
if (-not (Test-Path -Path Env:/__MISE_ORIG_PATH) -and (Get-Command mise -ErrorAction Ignore))
{
  (&mise activate pwsh) | Out-String | Invoke-Expression
}
