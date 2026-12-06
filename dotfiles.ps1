# set English
# Set-WinSystemLocale en-US

# eza
function DotLs1
{
  eza -lh $args
}
function DotLs2
{
  eza -lha $args
}
Set-Alias -name l -value DotLs1
Set-Alias -name ll -value DotLs2

# lazygit
Set-Alias -name lg -value lazygit

# Add a directory to the PATH, exactly once, and in front of the other entries.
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
# Use the `gh` account that matches the directory: read `github.user` from the repo's git config
# (global by default, overridden per directory by an `includeIf` section), fetch that account's token
# and hand it to `gh` through `GH_TOKEN` for the duration of the call. Without this, `gh` always acts
# as the *active* account.
#
# `gh.exe` on purpose: inside a function named `gh`, a plain `gh` would call the function again.
function gh
{
  $u = git config github.user 2>$null
  if ($u)
  {
    $tok = gh.exe auth token --user $u 2>$null
    if ($tok)
    {
      $old = $env:GH_TOKEN
      try
      {
        $env:GH_TOKEN = $tok
        gh.exe @args
      } finally
      {
        if ($null -eq $old)
        {
          Remove-Item Env:GH_TOKEN -ErrorAction SilentlyContinue
        } else
        {
          $env:GH_TOKEN = $old
        }
      }
      return
    }
    [Console]::Error.WriteLine("gh: no stored login for '$u' (github.user), using active account; run: gh auth login")
  }
  gh.exe @args
}

# mise
#
# `mise activate pwsh` writes the PATH, so it may run only once per shell: a second run puts the shims
# into the PATH twice. `__MISE_ORIG_PATH` is the marker mise itself sets on the first activation, so it
# tells whether mise is already active.
if (-not (Test-Path -Path Env:/__MISE_ORIG_PATH) -and (Get-Command mise -ErrorAction Ignore))
{
  (&mise activate pwsh) | Out-String | Invoke-Expression
}
