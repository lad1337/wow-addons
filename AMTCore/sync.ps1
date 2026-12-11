# Copies Advanced Market Tool's engine (and its network map, the only window
# we keep) into engine\, ui\ and Media\, and applies AMT Core's small patches.
# Run after AMT updates, then /reload:
#   powershell -ExecutionPolicy Bypass -File .\sync.ps1
# A patch that no longer applies stops the script before anything is written.
param(
    [string]$Source = (Join-Path $PSScriptRoot '..\AdvancedMarketTool')
)
$ErrorActionPreference = 'Stop'

# source file (relative to AMT) -> destination (relative to AMT Core).
# Load order is AMT Core's TOC; it follows AdvancedMarketTool.toc.
$files = [ordered]@{
    'Core.lua'              = 'engine\Core.lua'
    'Database.lua'          = 'engine\Database.lua'
    'Bags.lua'              = 'engine\Bags.lua'
    'Scanner.lua'           = 'engine\Scanner.lua'
    'Trade.lua'             = 'engine\Trade.lua'
    'Sales.lua'             = 'engine\Sales.lua'
    'Undercut.lua'          = 'engine\Undercut.lua'
    'Ledger.lua'            = 'engine\Ledger.lua'
    'Share.lua'             = 'engine\Share.lua'
    'Network.lua'           = 'engine\Network.lua'
    'Guard.lua'             = 'engine\Guard.lua'
    'Compat.lua'            = 'engine\Compat.lua'
    'Buys.lua'              = 'engine\Buys.lua'
    'UI\Widgets.lua'        = 'ui\Widgets.lua'
    'UI\NetworkMap.lua'     = 'ui\NetworkMap.lua'
    'UI\NetworkMapFx.lua'   = 'ui\NetworkMapFx.lua'
}

# Textures and fonts paths point at AMT's folder; ours has its own copy.
$mediaPath = @{ Old = 'AddOns\\AdvancedMarketTool\\'; New = 'AddOns\\AMTCore\\'; All = $true }
$patches = @{
    'Core.lua' = @(
        # Our own saved variables: AMT can stay installed next to us.
        @{ Old = 'AdvancedMarketToolDB'; New = 'AMTCoreDB'; All = $true },
        # AMT turned on as well: stay asleep, AMT does the work (Boot.lua decides).
        @{ Old = "function MR:On(event, fn)`n"; New = "function MR:On(event, fn)`n    if MR.standDown then return end -- AMT Core: AMT itself is running`n" }
    )
    'UI\Widgets.lua' = @(
        $mediaPath,
        # Window style from the saved settings, applied when *our* addon loads.
        @{ Old = 'if name == "AdvancedMarketTool" and MR.db then'; New = 'if name == "AMTCore" and MR.db then' }
    )
    'UI\NetworkMap.lua' = @( $mediaPath )
}

$utf8 = New-Object System.Text.UTF8Encoding($false)
$out = @{}
foreach ($src in $files.Keys) {
    $path = Join-Path $Source $src
    if (-not (Test-Path $path)) { throw "missing $path" }
    $text = [IO.File]::ReadAllText($path, $utf8) -replace "`r`n", "`n"
    foreach ($p in $patches[$src]) {
        $n = ([regex]::Matches($text, [regex]::Escape($p.Old))).Count
        if ($n -eq 0 -or (-not $p.All -and $n -ne 1)) { throw "${src}: patch target found $n times: $($p.Old.Trim())" }
        $text = $text.Replace($p.Old, $p.New)
    }
    $out[$src] = "-- Copied from Advanced Market Tool by AMT Core's sync.ps1 - do not edit here.`n" + $text
}

foreach ($src in $files.Keys) {
    $dest = Join-Path $PSScriptRoot $files[$src]
    New-Item -ItemType Directory -Force (Split-Path $dest) | Out-Null
    [IO.File]::WriteAllText($dest, $out[$src], $utf8)
}

# Media: textures the map draws with, fonts the window styles can pick.
$media = Join-Path $PSScriptRoot 'Media'
New-Item -ItemType Directory -Force (Join-Path $media 'Fonts') | Out-Null
Copy-Item (Join-Path $Source 'Media\*.tga') $media -Force
Copy-Item (Join-Path $Source 'Media\Fonts\*') (Join-Path $media 'Fonts') -Force

$version = (Select-String -Path (Join-Path $Source 'AdvancedMarketTool.toc') -Pattern '^## Version:\s*(.+)$').Matches[0].Groups[1].Value.Trim()
[IO.File]::WriteAllText((Join-Path $PSScriptRoot 'engine\VERSION'), "$version`n", $utf8)
Write-Host "Synced $($files.Count) files and Media from Advanced Market Tool $version"
