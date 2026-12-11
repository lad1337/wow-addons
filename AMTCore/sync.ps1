# Copies Advanced Market Tool's engine (no UI files) into engine\ and applies
# AMT Core's two small patches. Run after AMT updates, then /reload:
#   powershell -ExecutionPolicy Bypass -File .\sync.ps1
# A patch that no longer applies stops the script before anything is written.
param(
    [string]$Source = (Join-Path $PSScriptRoot '..\AdvancedMarketTool')
)
$ErrorActionPreference = 'Stop'

# Load order matters: it is the order of AdvancedMarketTool.toc, minus the UI.
$files = 'Core', 'Database', 'Bags', 'Scanner', 'Trade', 'Sales', 'Undercut', 'Ledger',
         'Share', 'Network', 'Guard', 'Compat', 'Buys'

$patches = @{
    'Core' = @(
        # Our own saved variables: AMT can stay installed next to us.
        @{ Old = 'AdvancedMarketToolDB'; New = 'AMTCoreDB'; All = $true },
        # AMT turned on as well: stay asleep, AMT does the work (Boot.lua decides).
        @{ Old = "function MR:On(event, fn)`n"; New = "function MR:On(event, fn)`n    if MR.standDown then return end -- AMT Core: AMT itself is running`n" }
    )
}

$utf8 = New-Object System.Text.UTF8Encoding($false)
$out = @{}
foreach ($f in $files) {
    $path = Join-Path $Source "$f.lua"
    if (-not (Test-Path $path)) { throw "missing $path" }
    $text = [IO.File]::ReadAllText($path, $utf8) -replace "`r`n", "`n"
    foreach ($p in $patches[$f]) {
        $n = ([regex]::Matches($text, [regex]::Escape($p.Old))).Count
        if ($n -eq 0 -or (-not $p.All -and $n -ne 1)) { throw "${f}.lua: patch target found $n times: $($p.Old.Trim())" }
        $text = $text.Replace($p.Old, $p.New)
    }
    $out[$f] = "-- Copied from Advanced Market Tool by AMT Core's sync.ps1 - do not edit here.`n" + $text
}

$dest = Join-Path $PSScriptRoot 'engine'
New-Item -ItemType Directory -Force $dest | Out-Null
foreach ($f in $files) { [IO.File]::WriteAllText((Join-Path $dest "$f.lua"), $out[$f], $utf8) }

$version = (Select-String -Path (Join-Path $Source 'AdvancedMarketTool.toc') -Pattern '^## Version:\s*(.+)$').Matches[0].Groups[1].Value.Trim()
[IO.File]::WriteAllText((Join-Path $dest 'VERSION'), "$version`n", $utf8)
Write-Host "Synced $($files.Count) engine files from Advanced Market Tool $version"
