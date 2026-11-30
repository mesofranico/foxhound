# RX 6800 Series X triage helpers for the Victory / foxhound GTA6 plan.
#
#   .\scripts\triage-rx6800.ps1 -Action Warm              # compile book (--used then rest)
#   .\scripts\triage-rx6800.ps1 -Action Warm -UsedOnly    # only pipelines earlier runs drew
#   .\scripts\triage-rx6800.ps1 -Action AnalyzeLog        # newest foxhound log (or -Log Path)
#   .\scripts\triage-rx6800.ps1 -Action WatchVram         # 15 min GPU dedicated + commit (or -Minutes N)
#   .\scripts\triage-rx6800.ps1 -Action Panel             # print F3 / VICTORY_PANEL wall-readout guide
#   .\scripts\triage-rx6800.ps1 -Action Symptom -Name flicker|shadows|water|leaveout|unkpipe
#
# Finds victory.exe beside the launcher build, then target\release, then foxhound-windows-x64.
param(
    [ValidateSet('Warm', 'AnalyzeLog', 'WatchVram', 'Panel', 'Symptom')]
    [string]$Action = 'AnalyzeLog',
    [string]$Log = '',
    [int]$Minutes = 15,
    [int]$IntervalSec = 5,
    [switch]$UsedOnly,
    [ValidateSet('flicker', 'shadows', 'water', 'leaveout', 'unkpipe')]
    [string]$Name = 'flicker',
    [string]$DumpDir = ''
)

$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent
$outDir = Join-Path $env:LOCALAPPDATA 'foxhound\triage'
New-Item -ItemType Directory -Force $outDir | Out-Null

function Find-Victory {
    $candidates = @(
        (Join-Path $repo 'target\foxhound-windows-x64\victory.exe'),
        (Join-Path $repo 'target\dist\dist\victory.exe'),
        (Join-Path $repo 'target\release\victory.exe'),
        (Join-Path $repo 'target\diag\victory.exe')
    )
    foreach ($c in $candidates) {
        if (Test-Path -LiteralPath $c) { return (Get-Item -LiteralPath $c).FullName }
    }
    throw "No victory.exe under target\. Build or unpack foxhound first."
}

function Strip-Ansi([string]$s) {
    [regex]::Replace($s, '\x1b\[[0-9;]*m', '')
}

function Latest-FoxhoundLog {
    $dir = Join-Path $env:LOCALAPPDATA 'foxhound\logs'
    Get-ChildItem -LiteralPath $dir -Filter 'foxhound-*.log' -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending |
        Select-Object -First 1 -ExpandProperty FullName
}

function Invoke-Warm {
    $victory = Find-Victory
    Push-Location $repo
    try {
        Write-Host "victory: $victory"
        Write-Host 'Compiling pipelines earlier runs drew (--used)...'
        & $victory warm --used 2>&1 | ForEach-Object {
            $l = "$_"
            if ($l -match '^\d+ of \d+|pipelines known|made in') { Write-Host "  $(Strip-Ansi $l)" }
        }
        if ($UsedOnly) { return }
        Write-Host 'Compiling remaining known pipelines...'
        & $victory warm 2>&1 | ForEach-Object {
            $l = "$_"
            if ($l -match '^\d+ of \d+|pipelines known|made in') { Write-Host "  $(Strip-Ansi $l)" }
        }
    } finally { Pop-Location }
}

function Invoke-AnalyzeLog {
    $path = if ($Log) { $Log } else { Latest-FoxhoundLog }
    if (-not $path -or -not (Test-Path -LiteralPath $path)) { throw "No log at $path" }
    Write-Host "Log: $path"

    $frames = New-Object System.Collections.Generic.List[object]
    $fps = New-Object System.Collections.Generic.List[object]
    $vram = New-Object System.Collections.Generic.List[object]
    $unkPipe = 0; $unkPause = 0; $texReup = 0; $removed = 0

    Get-Content -LiteralPath $path -ReadCount 4000 | ForEach-Object {
        foreach ($line in $_) {
            $p = Strip-Ansi $line
            if ($p -match 'frame times: (\d+) frames, median ([\d.]+) ms, p95 ([\d.]+), p99 ([\d.]+), longest ([\d.]+); (\d+) over 50 ms, (\d+) over 100 ms') {
                [void]$frames.Add([pscustomobject]@{
                    N = [int]$Matches[1]; Med = [double]$Matches[2]; P95 = [double]$Matches[3]
                    P99 = [double]$Matches[4]; Max = [double]$Matches[5]
                    Over50 = [int]$Matches[6]; Over100 = [int]$Matches[7]
                })
            }
            elseif ($p -match '([\d.]+) fps, ([\d.]+) ms/frame \(([\d.]+) preparing:.*?textures ([\d.]+) ms.*?([\d.]+) on the GPU') {
                $prep = [double]$Matches[3]; $tex = [double]$Matches[4]; $gpu = [double]$Matches[5]
                $wall = if ($prep -ge $gpu -and $prep -ge $tex) { 'submit' }
                    elseif ($gpu -ge $prep -and $gpu -ge $tex) { 'card' }
                    else { 'textures' }
                [void]$fps.Add([pscustomobject]@{
                    Fps = [double]$Matches[1]; Ms = [double]$Matches[2]
                    Prep = $prep; Tex = $tex; Gpu = $gpu; Wall = $wall
                })
            }
            elseif ($p -match "the card's own: budget ([\d.]+) MB, in use ([\d.]+) MB") {
                $budgetMb = [double]$Matches[1]
                $usedMb = [double]$Matches[2]
                $shared = 0.0
                if ($p -match 'shared with the card: budget [\d.]+ MB, in use ([\d.]+) MB') {
                    $shared = [double]$Matches[1]
                }
                [void]$vram.Add([pscustomobject]@{
                    Budget = $budgetMb; Used = $usedMb; Shared = $shared
                })
            }
            elseif ($p -match 'pipeline creation method that is not implemented') { $unkPipe++ }
            elseif ($p -match 'called again after a pause') { $unkPause++ }
            elseif ($p -match 'texture picked by index changed') { $texReup++ }
            elseif ($p -match 'GetDeviceRemovedReason|DEVICE_REMOVED|device is removed') { $removed++ }
        }
    }

    $report = Join-Path $outDir ('analyze-{0:yyyyMMdd-HHmmss}.txt' -f (Get-Date))
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine("log=$path")
    [void]$sb.AppendLine("frame_windows=$($frames.Count)")
    if ($frames.Count -gt 0) {
        $medAvg = ($frames | Measure-Object -Property Med -Average).Average
        $medMax = ($frames | Measure-Object -Property Med -Maximum).Maximum
        $longMax = ($frames | Measure-Object -Property Max -Maximum).Maximum
        $o50 = ($frames | Measure-Object -Property Over50 -Sum).Sum
        $o100 = ($frames | Measure-Object -Property Over100 -Sum).Sum
        [void]$sb.AppendLine(("median_ms avg={0:n1} max_window={1:n1}; longest={2:n1}; over50={3}; over100={4}" -f $medAvg, $medMax, $longMax, $o50, $o100))
    }
    [void]$sb.AppendLine("unknown_pipeline_warns=$unkPipe pause_mid_scene=$unkPause tex_reupload=$texReup device_removed=$removed")
    if ($vram.Count -gt 0) {
        $peak = ($vram | Measure-Object -Property Used -Maximum).Maximum
        $budget = ($vram | Select-Object -Last 1).Budget
        $sharedPeak = ($vram | Measure-Object -Property Shared -Maximum).Maximum
        [void]$sb.AppendLine(("vram_peak_mb={0:n0} of budget {1:n0}; shared_peak_mb={2:n0}" -f $peak, $budget, $sharedPeak))
    }
    [void]$sb.AppendLine('fps_wall_samples:')
    foreach ($f in $fps) {
        [void]$sb.AppendLine(("  {0,5:n1} fps  {1,6:n1} ms  wall={2,-9} prep={3:n1} gpu={4:n1} tex={5:n1}" -f $f.Fps, $f.Ms, $f.Wall, $f.Prep, $f.Gpu, $f.Tex))
    }
    if ($fps.Count -gt 0) {
        $heavy = $fps | Sort-Object Ms -Descending | Select-Object -First 1
        [void]$sb.AppendLine(("heaviest_sample_wall={0} ({1:n1} ms/frame)" -f $heavy.Wall, $heavy.Ms))
    }
    $text = $sb.ToString()
    [IO.File]::WriteAllText($report, $text)
    Write-Host $text
    Write-Host "Wrote $report"
}

function Get-CommitMb {
    $os = Get-CimInstance Win32_OperatingSystem
    [pscustomobject]@{
        CommitUsedMb = [math]::Round(($os.TotalVirtualMemorySize - $os.FreeVirtualMemory) / 1024.0, 0)
        CommitLimitMb = [math]::Round($os.TotalVirtualMemorySize / 1024.0, 0)
        FreePhysMb = [math]::Round($os.FreePhysicalMemory / 1024.0, 0)
    }
}

function Get-GpuDedicatedMb {
    try {
        $samples = (Get-Counter '\GPU Adapter Memory(*)\Dedicated Usage' -ErrorAction Stop).CounterSamples
        $best = $samples | Sort-Object CookedValue -Descending | Select-Object -First 1
        return [math]::Round($best.CookedValue / 1MB, 0)
    } catch {
        return -1
    }
}

function Invoke-WatchVram {
    $csv = Join-Path $outDir ('vram-{0:yyyyMMdd-HHmmss}.csv' -f (Get-Date))
    "utc,dedicated_mb,commit_used_mb,commit_limit_mb,free_phys_mb,victory_running" | Set-Content -LiteralPath $csv -Encoding utf8
    $end = (Get-Date).AddMinutes($Minutes)
    Write-Host "Watching GPU dedicated + commit for $Minutes min -> $csv (Ctrl+C to stop)"
    $peakDed = 0; $peakCommit = 0
    while ((Get-Date) -lt $end) {
        $ded = Get-GpuDedicatedMb
        $c = Get-CommitMb
        $running = [bool](Get-Process -Name 'victory','game_scarlett_master' -ErrorAction SilentlyContinue)
        if ($ded -gt $peakDed) { $peakDed = $ded }
        if ($c.CommitUsedMb -gt $peakCommit) { $peakCommit = $c.CommitUsedMb }
        $line = '{0:o},{1},{2},{3},{4},{5}' -f (Get-Date).ToUniversalTime(), $ded, $c.CommitUsedMb, $c.CommitLimitMb, $c.FreePhysMb, $running
        Add-Content -LiteralPath $csv -Value $line
        Write-Host ("  dedicated={0} MB  commit={1}/{2} MB  free_phys={3} MB  game={4}" -f $ded, $c.CommitUsedMb, $c.CommitLimitMb, $c.FreePhysMb, $running)
        Start-Sleep -Seconds $IntervalSec
    }
    Write-Host ("Done. peak dedicated={0} MB  peak commit={1} MB" -f $peakDed, $peakCommit)
    Write-Host "CSV: $csv"
    Write-Host 'Do not enable VICTORY_COPY_BESIDE or VICTORY_PORT_CONSTANTS on spike frames; keep foxhound texture defaults.'
}

function Invoke-Panel {
    $guide = @"
On-screen panel (wall classification)
-------------------------------------
1. Launch foxhound as usual (Series X / 1440p / DLSS off on RX 6800).
2. Press F3 while the game window has focus to show/hide the panel
   (or set Further switches: PANEL=1 so it starts visible).
3. In a heavy cutscene or street chase (~60-90 s), read:

   SUBMIT BUSY   -> submit/preparing thread wall
   GPU BUSY      -> card wall
   RECORDING / being-made drops -> pipeline wait / compile hitch

4. Compare FRAME MS and LONGEST to the title's 33.3 ms budget.
5. After the run: .\scripts\triage-rx6800.ps1 -Action AnalyzeLog

Panel lines (from crates/victory-gpu/src/host/panel.rs):
  FPS / FRAME MS / LONGEST
  SUBMIT BUSY / WAITS FOR GPU
  GPU BUSY / IDLE BEHIND US
  MB UP / TEXTURES / RAM / VRAM
"@
    $path = Join-Path $outDir 'panel-guide.txt'
    [IO.File]::WriteAllText($path, $guide)
    Write-Host $guide
    Write-Host "Wrote $path"
    Write-Host ''
    Write-Host 'To preload the panel via launcher.ini Further switches, add a line: PANEL=1'
}

function Invoke-Symptom {
    $presets = @{
        flicker = @{
            Desc = 'Outdoor flicker / empty draws after an oversized indirect record'
            Extra = "INDIRECT_REST=0"
            Note = 'One run only. Compare log frame-line indirect counts before/after.'
        }
        shadows = @{
            Desc = 'Square holes / dashed shadow edges (AMD wave helper lanes)'
            Extra = ''
            Note = 'Known AMD issue; no switch fix. Do not spam unrelated VICTORY_* toggles.'
        }
        water = @{
            Desc = 'Boats sink / water height wrong (ocean maps not read back)'
            Extra = ''
            Note = 'Do not set TEXTURE_BACK=0. Confirm this build includes texture read-back (default on).'
        }
        leaveout = @{
            Desc = 'Missing effect that maps to a left-out pipeline hash'
            Extra = 'LEAVE_OUT='
            Note = 'Clears LEAVE_OUT (removes decal-defrag and heat-haze skips). Or delete only one hash from the default pair 02384a60fda6f2d0,731a39171b568298.'
        }
        unkpipe = @{
            Desc = 'Unknown pipeline slots 0x1c8/0x218 still suspicious mid-scene'
            Extra = ''
            Note = 'Needs a diagnostics build. Set DUMP_UNKNOWN_PIPELINES to a folder outside the repo.'
        }
    }
    $p = $presets[$Name]
    if ($Name -eq 'unkpipe') {
        if (-not $DumpDir) {
            $DumpDir = Join-Path $outDir 'unknown-pipelines'
        }
        New-Item -ItemType Directory -Force $DumpDir | Out-Null
        $p.Extra = "DUMP_UNKNOWN_PIPELINES=$DumpDir"
        $p.Note += " Dump folder: $DumpDir"
    }

    $snippet = Join-Path $outDir ("symptom-$Name.txt")
    $body = @"
Symptom: $Name
$($p.Desc)

Further switches (launcher.ini "extra", one per line; VICTORY_ is prefixed):
$($p.Extra)

$($p.Note)

Do not stack with COPY_BESIDE / PORT_CONSTANTS. Revert after the one experiment.
"@
    [IO.File]::WriteAllText($snippet, $body)
    Write-Host $body
    Write-Host "Wrote $snippet"

    if ($p.Extra) {
        Write-Host ''
        Write-Host 'Suggested launcher.ini extra block:'
        Write-Host $p.Extra
    } else {
        Write-Host ''
        Write-Host 'No Further-switch change for this symptom; follow the note above.'
    }
}

switch ($Action) {
    'Warm' { Invoke-Warm }
    'AnalyzeLog' { Invoke-AnalyzeLog }
    'WatchVram' { Invoke-WatchVram }
    'Panel' { Invoke-Panel }
    'Symptom' { Invoke-Symptom }
}
