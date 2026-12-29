# Runs the tests outside the game: tests\*.lua in Lua 5.1 (the game's version), with a pretend
# game client (stub.lua) around Advanced Market Tool's own files and this addon's.
# Needs Lua 5.1:   winget install --id rjpcomputing.luaforwindows -e
# powershell -File tests\run.ps1
param([string]$Lua = "${env:ProgramFiles(x86)}\Lua\5.1\lua.exe")
if (-not (Get-Command $Lua -ErrorAction SilentlyContinue)) { "FAIL: no Lua at $Lua"; exit 1 }
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$addons = (Split-Path -Parent (Split-Path -Parent $here)) -replace '\\', '/'
& $Lua "$here\test.lua" $addons
exit $LASTEXITCODE
