@echo off
setlocal EnableExtensions

rem Use the `gh` account matching the directory: `user.name` from git config
rem (overridable per directory by `includeIf`), its token passed as `GH_TOKEN`
rem for this call only. `gh.exe` avoids recursing into this script.

git rev-parse --git-dir >nul 2>&1 || goto :run

set "GH_TOKEN="
set "GITHUB_TOKEN="

set "ACCOUNT="
for /f "usebackq delims=" %%A in (`git config --get user.name 2^>nul`) do set "ACCOUNT=%%A"
if not defined ACCOUNT (
  >&2 echo gh: current repository has no git user.name
  exit /b 1
)

for /f "usebackq delims=" %%T in (`gh.exe auth token --hostname github.com --user "%ACCOUNT%" 2^>nul`) do set "GH_TOKEN=%%T"
if not defined GH_TOKEN (
  >&2 echo gh: no stored login for '%ACCOUNT%' ^(user.name^); run: gh auth login
  exit /b 1
)

:run
gh.exe %*
exit /b %ERRORLEVEL%
