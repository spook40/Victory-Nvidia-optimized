# Unified smart setup and launcher for Victory-Nvidia-optimized (Victory-NV).
# Run via Play.cmd in the repository root, or directly:
#   .\Play.cmd                                 Auto-detect hardware, warm --used, and launch
#   .\Play.cmd check                           Show detected CPU/RAM/GPU, profile, and cache status
#   .\Play.cmd preload                         Run full shader preload + background discovery + library build
#   .\Play.cmd -Help                           Show all supported options
param(
    [string]$Exe = '',
    [switch]$Help,
    [switch]$Check,
    [switch]$FirstTime,
    [switch]$SkipPreload,
    [switch]$NoWarm,
    [ValidateRange(0, 600)][int]$BootWarmSeconds = 60,
    [switch]$SkipBootWarm,
    [switch]$Rebuild,
    [switch]$NoBuild,
    [switch]$ResetSettings,
    [switch]$NoBackup,
    [switch]$Fullscreen,
    [switch]$SeriesS,
    [ValidateSet('auto', '1440', '1080to1440', '4k')][string]$Res = 'auto',
    [ValidateSet('auto', 'off', 'dlaa', 'quality', 'balanced', 'performance')][string]$Dlss = 'auto',
    [ValidateSet('auto', 'off', '2', '3', '4', '5', '6')][string]$FrameGen = 'auto',
    [ValidateRange(1, 1000)][int]$Fps = 1000,
    [int]$SmokeTestSeconds = 0,
    [string[]]$Set = @()
)

if ($Help) {
    Write-Host @'
Victory-NV Unified Smart Launcher (Play.cmd / scripts\play-nv.ps1)

Usage:
  .\Play.cmd                         Auto-detect hardware, warm --used, and launch
  .\Play.cmd check                   Inspect CPU/RAM/GPU tier, F1 file, SDK, and caches
  .\Play.cmd preload                 Run full first-time shader preload + library pack
  .\Play.cmd [options]               Pass any options below directly

Options:
  -Exe <path>            Path to game_scarlett_master.exe or its folder
  -Check                 Show hardware check & cache status without launching
  -FirstTime             Run full shaders + background pipeline discovery + preload
  -SkipPreload           Skip first-time setup and launch right away (runs warm --used)
  -BootWarmSeconds <N>   Max seconds for background boot capture on fresh cache (default 60)
  -SkipBootWarm          Skip background boot capture during setup
  -NoWarm                Skip per-run `victory warm --used`
  -Rebuild / -NoBuild    Force Cargo release rebuild / skip build check
  -ResetSettings         Overwrite victory-settings.txt with hardware-matched defaults
  -NoBackup              Skip backing up %LOCALAPPDATA%\victory\data\7952987A
  -Fullscreen            Make the game window borderless fullscreen
  -SeriesS               Use Series S console profile (when not overridden in F1)
  -Res <mode>            auto | 1440 | 1080to1440 | 4k
  -Dlss <mode>           auto | off | dlaa | quality | balanced | performance
  -FrameGen <mode>       auto | off | 2 | 3 | 4 | 5 | 6
  -Fps <1..1000>         Frame rate cap (default 1000 = uncapped)
  -Set "K=V","K2=V2"     Override any VICTORY_* switch for this session
'@
    exit 0
}

$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent
$tomlPath = Join-Path $repo 'victory.toml'

function Read-TomlPath([string]$Key) {
    if (-not (Test-Path -LiteralPath $tomlPath)) { return $null }
    foreach ($line in Get-Content -LiteralPath $tomlPath) {
        if ($line -match "^\s*$Key\s*=\s*'([^']+)'" -or $line -match "^\s*$Key\s*=\s*`"([^`"]+)`"") {
            return $Matches[1]
        }
    }
    return $null
}

$localHome = if ($env:VICTORY_HOME) { $env:VICTORY_HOME } else { Join-Path $env:LOCALAPPDATA 'victory' }
$tomlCache = Read-TomlPath 'cache_dir'
$tomlData = Read-TomlPath 'data_dir'
$cacheDir = if ($env:VICTORY_CACHE_DIR) { $env:VICTORY_CACHE_DIR } elseif ($tomlCache) { $tomlCache } else { Join-Path $localHome 'cache' }
$dataDir = if ($env:VICTORY_DATA_DIR) { $env:VICTORY_DATA_DIR } elseif ($tomlData) { $tomlData } else { Join-Path $localHome 'data' }
$pipelinesDir = Join-Path $cacheDir 'pipelines'
$victory = Join-Path $repo 'target\release\victory.exe'

function Write-Step([string]$Tag, [string]$Message) {
    Write-Host ("[{0}] {1}" -f $Tag, $Message)
}

function Test-GameDir([string]$Dir) {
    if (-not $Dir -or -not (Test-Path -LiteralPath (Join-Path $Dir 'game_scarlett_master.exe'))) {
        return $false
    }
    return (Test-Path -LiteralPath (Join-Path $Dir 'shaders.rpf')) -or (Test-Path -LiteralPath (Join-Path $Dir 'MicrosoftGame.config'))
}

function Find-GameExe {
    if ($Exe) {
        if (Test-Path -LiteralPath $Exe -PathType Container) {
            $cand = Join-Path (Resolve-Path -LiteralPath $Exe).Path 'game_scarlett_master.exe'
            if (Test-Path -LiteralPath $cand -PathType Leaf) { return $cand }
        } elseif (Test-Path -LiteralPath $Exe -PathType Leaf) {
            return (Resolve-Path -LiteralPath $Exe).Path
        }
    }
    if ($env:VICTORY_GAME_DIR -and (Test-GameDir $env:VICTORY_GAME_DIR)) {
        return (Join-Path $env:VICTORY_GAME_DIR 'game_scarlett_master.exe')
    }
    $tomlGame = Read-TomlPath 'game_dir'
    if ($tomlGame -and (Test-GameDir $tomlGame)) {
        return (Join-Path $tomlGame 'game_scarlett_master.exe')
    }
    $txt = Join-Path $repo 'game_dir.txt'
    if (Test-Path -LiteralPath $txt) {
        $d = (Get-Content -LiteralPath $txt -Encoding UTF8 -TotalCount 1).Trim().Trim('"')
        if (Test-GameDir $d) {
            return (Join-Path $d 'game_scarlett_master.exe')
        }
    }
    foreach ($drive in (Get-PSDrive -PSProvider FileSystem | Where-Object { $null -ne $_.Free })) {
        $top = Get-ChildItem -LiteralPath $drive.Root -Directory -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -notin 'Windows', 'ProgramData', '$Recycle.Bin', 'System Volume Information', 'Recovery' }
        foreach ($dir in $top) {
            if (Test-GameDir $dir.FullName) { return (Join-Path $dir.FullName 'game_scarlett_master.exe') }
            $hits = Get-ChildItem -Path $dir.FullName -Filter 'game_scarlett_master.exe' -Depth 2 -ErrorAction SilentlyContinue
            foreach ($h in $hits) {
                $parent = Split-Path $h.FullName -Parent
                if (Test-GameDir $parent) {
                    return $h.FullName
                }
            }
        }
    }
    return $null
}

function Ensure-VictoryToml([string]$GameDir) {
    $toml = Join-Path $repo 'victory.toml'
    if (-not (Test-Path -LiteralPath $toml)) {
        $escaped = $GameDir.Replace("'", "''")
        Set-Content -LiteralPath $toml -Encoding UTF8 -Value @(
            '[paths]',
            "game_dir = '$escaped'",
            'test_titles = []'
        )
        Write-Step 'Config' "Created victory.toml pointing to $GameDir"
    }
}

function Get-VramFallbackMb([string]$GpuName) {
    if ($GpuName -match 'RTX\s*5090') { return 32768 }
    if ($GpuName -match 'RTX\s*(3090|4090)') { return 24576 }
    if ($GpuName -match 'RTX\s*(4080|5080|5070\s*Ti|4070\s*Ti\s*SUPER)') { return 16384 }
    if ($GpuName -match 'RTX\s*(5070|4070|3080\s*Ti|3060(?!\s*Ti))') { return 12288 }
    if ($GpuName -match 'RTX\s*2080\s*Ti') { return 11264 }
    if ($GpuName -match 'RTX\s*3080') { return 10240 }
    if ($GpuName -match 'RTX\s*(5060|4060|3070|3060\s*Ti|2080|2070|2060)') { return 8192 }
    return 8192
}

function Get-HardwareProfile {
    $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
    $cs = Get-CimInstance Win32_ComputerSystem | Select-Object -First 1
    $ramGb = [int][math]::Max(8, [math]::Round($cs.TotalPhysicalMemory / 1GB))

    $gpuName = 'Unknown NVIDIA GPU'
    $vramMb = 8192
    $nvidiaSmiCmd = Get-Command nvidia-smi.exe -ErrorAction SilentlyContinue
    $nvidiaSmiPath = if ($nvidiaSmiCmd) { $nvidiaSmiCmd.Source } elseif (Test-Path -LiteralPath "$env:ProgramFiles\NVIDIA Corporation\NVSMI\nvidia-smi.exe") { "$env:ProgramFiles\NVIDIA Corporation\NVSMI\nvidia-smi.exe" } else { $null }
    if ($nvidiaSmiPath) {
        try {
            $lines = & $nvidiaSmiPath --query-gpu=name,memory.total --format=csv,noheader,nounits 2>$null
            $bestMb = -1
            foreach ($line in $lines) {
                if ($line -match '^\s*(.+?)\s*,\s*(\d+)\s*$') {
                    $mb = [int]$Matches[2]
                    if ($mb -gt $bestMb) {
                        $bestMb = $mb
                        $gpuName = $Matches[1].Trim()
                        $vramMb = $mb
                    }
                }
            }
        } catch {}
    }
    if ($gpuName -eq 'Unknown NVIDIA GPU') {
        $gpus = Get-CimInstance Win32_VideoController | Where-Object { $_.Name -match 'NVIDIA|GeForce|RTX' }
        $pick = $gpus | Select-Object -First 1
        if ($pick) {
            $gpuName = $pick.Name.Trim()
            $wmiMb = [int][math]::Floor($pick.AdapterRAM / 1MB)
            $inferred = Get-VramFallbackMb $gpuName
            if ($wmiMb -ge 4090) { $vramMb = $inferred } elseif ($wmiMb -gt 0) { $vramMb = [math]::Max($wmiMb, $inferred) }
        }
    }

    $supportsFg = ($gpuName -match 'RTX\s*([45]\d{3}|[4-6]000\s*Ada|PRO\s*.*Blackwell)')
    $isRtx20Or30 = ($gpuName -match 'RTX\s*[23]\d{3}')

    if ($ramGb -le 20 -or $vramMb -le 9000) {
        $tierName = 'Compact (16 GB RAM / 8 GB VRAM safe profile)'
        $defSeriesS = $true
        $defRes = '1080to1440'
        $defDlss = if ($vramMb -gt 9000) { 'quality' } else { 'balanced' }
        $defFg = 'off'
    } elseif ($vramMb -le 13500) {
        $tierName = 'Balanced (10-12 GB VRAM RTX profile)'
        $defSeriesS = $false
        $defRes = '1080to1440'
        $defDlss = 'quality'
        $defFg = if ($supportsFg) { '2' } else { 'off' }
    } else {
        $tierName = 'High (16 GB+ VRAM RTX profile)'
        $defSeriesS = $false
        $defRes = '1440'
        $defDlss = 'quality'
        $defFg = if ($supportsFg) { '2' } else { 'off' }
    }

    return [PSCustomObject]@{
        CpuName       = $cpu.Name.Trim()
        Cores         = [int]$cpu.NumberOfCores
        Threads       = [int]$cpu.NumberOfLogicalProcessors
        RamGb         = $ramGb
        GpuName       = $gpuName
        VramMb        = $vramMb
        SupportsFg    = $supportsFg
        IsRtx20Or30   = $isRtx20Or30
        TierName      = $tierName
        DefaultSeriesS = $defSeriesS
        DefaultRes    = $defRes
        DefaultDlss   = $defDlss
        DefaultFg     = $defFg
    }
}

$hw = Get-HardwareProfile
$useSeriesS = if ($SeriesS) { $true } else { $hw.DefaultSeriesS }
$useRes = if ($Res -ne 'auto') { $Res } else { $hw.DefaultRes }
$useDlss = if ($Dlss -ne 'auto') { $Dlss } else { $hw.DefaultDlss }
$useFg = if ($FrameGen -ne 'auto') { $FrameGen } else { $hw.DefaultFg }

$gameExe = Find-GameExe
$earlyFile = Join-Path $pipelinesDir 'early-pipelines.txt'
$knownFile = Join-Path $pipelinesDir 'known-pipelines.bin'
$knownShaders = Join-Path $pipelinesDir 'known-shaders.bin'
$hostLib = Join-Path $pipelinesDir 'host-pipelines.bin'
$earlyCount = if (Test-Path -LiteralPath $earlyFile) { (Get-Content -LiteralPath $earlyFile | Where-Object { $_.Trim() -ne '' }).Count } else { 0 }
$menuFile = if ($env:VICTORY_MENU_FILE) { $env:VICTORY_MENU_FILE } else { Join-Path $localHome 'victory-settings.txt' }
$hasMenuFile = Test-Path -LiteralPath $menuFile
$slDirLocal = Join-Path $repo 'nvidia-sdk\Streamline\bin\x64'
$slDirHome = Join-Path $localHome 'nvidia-sdk\Streamline\bin\x64'
$hasDlss = (Test-Path -LiteralPath (Join-Path $slDirLocal 'sl.interposer.dll')) -or (Test-Path -LiteralPath (Join-Path $slDirHome 'sl.interposer.dll'))
$hags = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' -Name HwSchMode -ErrorAction SilentlyContinue).HwSchMode
$isWin11 = [Environment]::OSVersion.Version.Build -ge 22000
$hagsState = if ($hags -eq 2 -or ($null -eq $hags -and $isWin11)) { 'on' } else { 'off (Settings > System > Display > Graphics)' }
$cachesReady = (Test-Path -LiteralPath $knownShaders) -and (Test-Path -LiteralPath $knownFile) -and (Test-Path -LiteralPath $hostLib) -and ($earlyCount -ge 10)
$hostLibMb = if (Test-Path -LiteralPath $hostLib) { [int][math]::Round((Get-Item -LiteralPath $hostLib).Length / 1MB) } else { 0 }

if ($Check) {
    Write-Host '=== Victory-NV Hardware & Setup Check ==='
    Write-Host "CPU:           $($hw.CpuName) ($($hw.Cores)c / $($hw.Threads)t)"
    Write-Host "RAM:           $($hw.RamGb) GB"
    Write-Host "GPU:           $($hw.GpuName) (~$($hw.VramMb) MB VRAM)"
    Write-Host "Auto Profile:  $($hw.TierName)"
    Write-Host ("Default Args:  {0} --res {1} --dlss {2}{3}" -f $(if ($useSeriesS) { '--series-s' } else { '(series-x)' }), $useRes, $useDlss, $(if ($useFg -ne 'off') { " --framegen $useFg" } else { '' }))
    Write-Host "Saved F1 File: $(if ($hasMenuFile) { "present & preserved ($menuFile)" } else { "not created yet ($menuFile)" })"
    Write-Host "Game Exe:      $(if ($gameExe) { $gameExe } else { 'NOT FOUND' })"
    Write-Host "Binary:        $(if (Test-Path -LiteralPath $victory) { $victory } else { 'not built yet' })"
    Write-Host "DLSS SDK:      $(if ($hasDlss) { 'present' } else { 'missing (auto-fetched on Play)' })"
    Write-Host "HAGS:          $hagsState"
    Write-Host "Used PipeBook: $earlyCount entries ($earlyFile)"
    Write-Host "Host PipeLib:  $(if ($cachesReady) { "${hostLibMb} MB ready (Play.cmd skips full preload)" } else { "not fully built yet (Play.cmd will run first-time setup)" })"
    if ($hw.IsRtx20Or30) {
        Write-Host 'Note:          RTX 20/30 card detected. Keep Frame Gen off by default or enable MFG Unlocker in F1.'
    }
    exit 0
}

$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Step 'Warning' 'Running as Administrator changes Windows shader cache paths. Normal user mode is recommended.'
}

if (-not $gameExe) {
    Write-Host 'Could not locate game_scarlett_master.exe + game data.'
    Write-Host 'Pass -Exe "D:\Path\To\game_scarlett_master.exe" or set game_dir in victory.toml.'
    exit 1
}
$gameDir = Split-Path $gameExe -Parent
Ensure-VictoryToml $gameDir

if (Get-Process victory -ErrorAction SilentlyContinue) {
    Write-Host 'victory.exe is already running. Close it first before starting another session.'
    exit 1
}

Write-Step 'System' "$($hw.CpuName) ($($hw.Threads)t) | $($hw.RamGb) GB RAM | $($hw.GpuName) ($($hw.VramMb) MB)"
Write-Step 'Profile' "$($hw.TierName) | Console=$(if ($useSeriesS) { 'Series S' } else { 'Series X' }) Res=$useRes DLSS=$useDlss FG=$useFg"

# [1/5] Build release binary if missing or source files are newer
$needsBuild = $Rebuild -or (-not (Test-Path -LiteralPath $victory))
if (-not $needsBuild -and -not $NoBuild) {
    $binTime = (Get-Item -LiteralPath $victory).LastWriteTimeUtc
    $newer = Get-ChildItem -Path (Join-Path $repo 'apps'), (Join-Path $repo 'crates') -Include *.rs, Cargo.toml -Recurse -ErrorAction SilentlyContinue |
        Where-Object { $_.LastWriteTimeUtc -gt $binTime } | Select-Object -First 1
    if ($newer) { $needsBuild = $true }
}
if ($needsBuild) {
    if ($NoBuild) {
        Write-Host "Missing release binary ($victory) and -NoBuild was passed."
        exit 1
    }
    Write-Step 'Build' 'Compiling target\release\victory.exe with native CPU optimizations (-C target-cpu=native)...'
    Push-Location $repo
    try {
        $prevRustFlags = $env:RUSTFLAGS
        $env:RUSTFLAGS = '-C target-cpu=native'
        & cargo build --release -p victory
        if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
        if ($null -eq $prevRustFlags) {
            Remove-Item Env:RUSTFLAGS -ErrorAction SilentlyContinue
        } else {
            $env:RUSTFLAGS = $prevRustFlags
        }
    } finally {
        Pop-Location
    }
}

# Seed F1 settings cleanly ONLY on first run or explicit -ResetSettings; never overwrite existing user settings!
New-Item -ItemType Directory -Force (Split-Path $menuFile -Parent) | Out-Null
$hasMenuFile = Test-Path -LiteralPath $menuFile
if ($ResetSettings -or -not $hasMenuFile) {
    $menuConsole = if ($useSeriesS) { 'series-s' } else { 'series-x' }
    $menuFg = if ($useFg -eq 'off') { '0' } else { $useFg }
    Set-Content -LiteralPath $menuFile -Encoding UTF8 -Value @(
        '# Initial hardware-matched settings created by Play.cmd (edit live via F1 in-game).'
        "VICTORY_MENU_CONSOLE=$menuConsole"
        "VICTORY_MENU_RES=$useRes"
        "VICTORY_MENU_DLSS=$useDlss"
        "VICTORY_MENU_FRAMEGEN=$menuFg"
        'VICTORY_MENU_FPS=1000'
        'VICTORY_DLSS_PRESET=k'
        'VICTORY_BVH_BUILDER='
        'VICTORY_AMBIENT=0.8'
        'VICTORY_AMBIENT_AIR=1.5'
        'VICTORY_AMBIENT_SPECULAR=1'
        'VICTORY_WATER_LIGHT=1'
    )
    Write-Step 'Settings' "Initialized hardware-matched F1 defaults in $menuFile"
} else {
    Write-Step 'Settings' "Using your saved F1 settings in $menuFile (unchanged)"
    if ($SeriesS -or $Res -ne 'auto' -or $Dlss -ne 'auto' -or $FrameGen -ne 'auto' -or $PSBoundParameters.ContainsKey('Fps')) {
        Write-Step 'Note' 'Saved values in victory-settings.txt take priority over CLI profile flags (edit in F1, pass -Set, or pass -ResetSettings).'
    }
}

# Ensure Windows 10 Agility SDK & NVIDIA DLSS Streamline are present
if (-not $isWin11) {
    $d3d12Core = Join-Path (Split-Path $victory -Parent) 'D3D12\D3D12Core.dll'
    if (-not (Test-Path -LiteralPath $d3d12Core)) {
        Write-Step 'Prereq' 'Windows 10 detected without local D3D12Core.dll; fetching Microsoft D3D12 Agility SDK...'
        & $victory get-d3d12
    }
}
if ($useDlss -ne 'off' -and -not $hasDlss) {
    Write-Step 'Prereq' 'Fetching NVIDIA Streamline DLSS files once (~70 MB)...'
    & $victory get-dlss
}
if ($useFg -ne 'off' -and $hagsState -ne 'on') {
    Write-Step 'Notice' 'Hardware-Accelerated GPU Scheduling is OFF; DLSS Frame Generation requires HAGS ON in Windows Display Graphics settings.'
}

# [2/5] Save backup (capped to 5 most recent backups)
$saveSrc = Join-Path $dataDir '7952987A'
if (-not $NoBackup -and (Test-Path -LiteralPath $saveSrc)) {
    $backupRoot = if (Test-Path 'D:\') { 'D:\victory-save-backups' } else { Join-Path $env:USERPROFILE 'victory-save-backups' }
    New-Item -ItemType Directory -Force $backupRoot | Out-Null
    $dst = Join-Path $backupRoot ('7952987A-{0:yyyyMMdd-HHmmss}' -f (Get-Date))
    Copy-Item -LiteralPath $saveSrc -Destination $dst -Recurse -Force
    Get-ChildItem -LiteralPath $backupRoot -Directory | Sort-Object LastWriteTime -Descending | Select-Object -Skip 5 | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    Write-Step 'Saves' "Backed up save folder to $dst"
}

# Build CLI fallback arguments for victory.exe play (saved F1 values in victory-settings.txt always win)
$playArgs = @('play', $gameExe, '--res', $useRes, '--dlss', $useDlss, '--fps', [string]$Fps)
if ($useSeriesS) { $playArgs += '--series-s' }
if ($useFg -ne 'off') { $playArgs += @('--framegen', $useFg) }
foreach ($item in $Set) { if ($item -match '=') { $playArgs += @('--set', $item) } }

# [3/5] First-time setup: run only on fresh caches (missing shader/pipeline caches) or explicit -FirstTime (`Play.cmd preload`).
# Rebuilds of victory.exe do NOT re-trigger full 88k preload; daily `warm --used` skips already-compiled pipelines via warm-done.txt.
$setupMarker = Join-Path $localHome 'nv-setup-v1.done'
$setupDone = $cachesReady -or (Test-Path -LiteralPath $setupMarker)
$ranFullPreload = $false

if ($FirstTime -or (-not $setupDone -and -not $SkipPreload)) {
    $prevPreloadJobs = $env:VICTORY_PRELOAD_JOBS
    $setCompactJobs = ($hw.RamGb -le 20 -and -not $prevPreloadJobs)
    if ($setCompactJobs) { $env:VICTORY_PRELOAD_JOBS = '4' }
    Push-Location $repo
    try {
        Write-Step 'Setup 1/3' 'Pre-translating shaders for your GPU (already-cached shaders are skipped automatically)...'
        & $victory shaders $gameDir
        if ($LASTEXITCODE -ne 0) {
            Write-Step 'Warning' 'Shader pass stopped early; progress saved and will resume next time.'
        }

        $earlyCount = if (Test-Path -LiteralPath $earlyFile) { (Get-Content -LiteralPath $earlyFile | Where-Object { $_.Trim() -ne '' }).Count } else { 0 }
        $hasKnown = Test-Path -LiteralPath $knownFile
        if (-not $SkipBootWarm -and $BootWarmSeconds -gt 0 -and ($FirstTime -or -not $hasKnown -or $earlyCount -lt 10)) {
            Write-Step 'Setup 2/3' "Launching title minimized in background for up to ${BootWarmSeconds}s to discover prologue/world pipelines..."
            $bgArgs = $playArgs + @('--set', 'VICTORY_WARMUP_RESTART=0')
            $proc = Start-Process -FilePath $victory -ArgumentList $bgArgs -WorkingDirectory $repo -WindowStyle Minimized -PassThru
            $sw = [Diagnostics.Stopwatch]::StartNew()
            while (-not $proc.HasExited -and $sw.Elapsed.TotalSeconds -lt $BootWarmSeconds) {
                Start-Sleep 5
                $nowCount = if (Test-Path -LiteralPath $earlyFile) { (Get-Content -LiteralPath $earlyFile | Where-Object { $_.Trim() -ne '' }).Count } else { 0 }
                $knownKb = if (Test-Path -LiteralPath $knownFile) { [int][math]::Round((Get-Item -LiteralPath $knownFile).Length / 1KB) } else { 0 }
                $elapsed = [int]$sw.Elapsed.TotalSeconds
                Write-Step 'Warmup' "${elapsed}s / ${BootWarmSeconds}s | known book: ${knownKb} KB | used pipelines: $nowCount"
            }
            if (-not $proc.HasExited) {
                Write-Step 'Setup 2/3' 'Closing background capture cleanly to flush pipeline books...'
                [void]$proc.CloseMainWindow()
                $null = $proc.WaitForExit(8000)
                if (-not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
            }
        }

        Write-Step 'Setup 3/3' 'Compiling remaining pipelines and packing host pipeline library (already-done pipelines are skipped)...'
        & $victory preload $gameDir
        if ($LASTEXITCODE -ne 0) {
            Write-Step 'Warning' 'Preload stopped early; partial progress was saved and will resume next time.'
        } else {
            $ranFullPreload = $true
            Set-Content -LiteralPath $setupMarker -Encoding UTF8 -Value $hw.GpuName
            Write-Step 'Setup 3/3' 'First-time shader & pipeline setup complete.'
        }
    } finally {
        Pop-Location
        if ($setCompactJobs) { Remove-Item Env:VICTORY_PRELOAD_JOBS -ErrorAction SilentlyContinue }
    }
} elseif ($cachesReady) {
    if (-not (Test-Path -LiteralPath $setupMarker)) {
        Set-Content -LiteralPath $setupMarker -Encoding UTF8 -Value $hw.GpuName
    }
    Write-Step 'Setup' 'Existing shader & pipeline caches detected (skipping full preload; use Play.cmd preload to force).'
}

# [4/5] Every run: pre-compile any newly seen pipelines from previous sessions using warm --used
if (-not $NoWarm -and -not $ranFullPreload -and (Test-Path -LiteralPath $earlyFile)) {
    $earlyLines = (Get-Content -LiteralPath $earlyFile | Where-Object { $_.Trim() -ne '' }).Count
    if ($earlyLines -gt 0) {
        $warmArgs = @('warm', '--used')
        $warmJobs = if ($env:VICTORY_PRELOAD_JOBS) { $env:VICTORY_PRELOAD_JOBS } elseif ($hw.RamGb -le 20) { '4' } else { $null }
        if ($warmJobs) { $warmArgs += @('--jobs', $warmJobs) }
        Write-Step 'Warm' "Checking $earlyLines used pipelines (--used; skipping already-done)..."
        Push-Location $repo
        try {
            & $victory @warmArgs
        } finally {
            Pop-Location
        }
    }
}

# [5/5] Launch game (or timed automated smoke test)
Write-Step 'Launch' "Starting Victory-NV ($($hw.GpuName)). Press F1 in-game for settings/keybinds, F3 for live stats."
if ($SmokeTestSeconds -gt 0) {
    $logsDir = Join-Path $localHome 'logs'
    $beforeLogs = @(Get-ChildItem -LiteralPath $logsDir -Filter 'victory-nvidia-play-*.log' -ErrorAction SilentlyContinue | Select-Object -ExpandProperty FullName)
    $proc = Start-Process -FilePath $victory -ArgumentList $playArgs -WorkingDirectory $repo -WindowStyle Minimized -PassThru
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while (-not $proc.HasExited -and $sw.Elapsed.TotalSeconds -lt $SmokeTestSeconds) {
        Start-Sleep 5
        $elapsed = [int]$sw.Elapsed.TotalSeconds
        Write-Step 'SmokeTest' "Running ${elapsed}s / ${SmokeTestSeconds}s (pid=$($proc.Id))"
    }
    $exitedEarly = $proc.HasExited
    $exitCode = if ($exitedEarly) { $proc.ExitCode } else { 0 }
    if (-not $exitedEarly) {
        [void]$proc.CloseMainWindow()
        $null = $proc.WaitForExit(5000)
        if (-not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
    }
    $latestLog = Get-ChildItem -LiteralPath $logsDir -Filter 'victory-nvidia-play-*.log' -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -notin $beforeLogs } | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (-not $latestLog) {
        $latestLog = Get-ChildItem -LiteralPath $logsDir -Filter 'victory-nvidia-play-*.log' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    }
    Write-Step 'SmokeTest' "exitedEarly=$exitedEarly exitCode=$exitCode log=$(if ($latestLog) { $latestLog.FullName } else { 'none' })"
    exit 0
}

if ($Fullscreen) {
    Start-Process powershell -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $PSScriptRoot 'fullscreen.ps1')) -WindowStyle Hidden | Out-Null
}

Push-Location $repo
try {
    & $victory @playArgs
    exit $LASTEXITCODE
} finally {
    Pop-Location
}
