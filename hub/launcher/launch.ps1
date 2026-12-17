# AetherShell launcher for Windows. Started by Start_Windows.bat; follows the
# same steps as launch.sh (macOS and Linux).
#
# Starts the Python vision worker and the Java hub, waits until the hub has
# printed both tunnel addresses (ngrok over plain HTTP for the DS, cloudflared
# over HTTPS for iOS), then writes CONNECTION_INFO.txt. Ctrl+C stops
# everything this script started, and nothing else.
#
# Two layouts are supported:
#   release mode - hub\backend\ holds hub.jar and vision_engine.exe
#   source mode  - a git clone: builds target\hub.jar and creates hub\venv as needed
#
# Must run on Windows PowerShell 5.1, and stay ASCII-only (5.1 reads a script
# without a byte order mark as ANSI).
#
# Environment overrides:
#   AETHERSHELL_TUNNEL_TIMEOUT  seconds to wait for both tunnels (default 90)
#   AETHERSHELL_NO_OPEN=1       do not open CONNECTION_INFO.txt in Notepad

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2

# PowerShell 7 puts its own module folders on PSModulePath. A Windows PowerShell
# started from it (for example Start_Windows.bat run in a PowerShell 7 terminal)
# inherits them and then cannot load its own modules, so keep only Windows
# PowerShell's folders.
$modulePaths = @("$PSHOME\Modules")
foreach ($p in ("$env:PSModulePath" -split ';')) {
    if ($p -and $p -notmatch '\\PowerShell\\' -and $modulePaths -notcontains $p) { $modulePaths += $p }
}
$env:PSModulePath = $modulePaths -join ';'

$HubDir = Split-Path -Parent $PSScriptRoot
$TunnelTimeout = 90
if ($env:AETHERSHELL_TUNNEL_TIMEOUT) { $TunnelTimeout = [int]$env:AETHERSHELL_TUNNEL_TIMEOUT }

try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }

function Say([string]$Text) { Write-Host $Text }
function Step([string]$N, [string]$Text) { Write-Host "[$N] $Text" }

$script:FailLines = $null
function Fail {
    # Arguments may be strings or arrays of lines (a log tail); flatten them.
    $script:FailLines = @(foreach ($a in $args) { foreach ($x in @($a)) { "$x" } })
    throw 'AETHERSHELL_FAIL'
}

# Runs a program and returns its combined output as strings. Native stderr is
# captured without turning into PowerShell errors.
function Invoke-Capture([string]$Exe, [string[]]$Arguments) {
    $old = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $out = & $Exe @Arguments 2>&1 | ForEach-Object { "$_" }
    } finally {
        $ErrorActionPreference = $old
    }
    if ($null -eq $out) { return ,@() }
    return ,@($out)
}

# Runs a setup command, appending its output to the setup log; returns the exit code.
function Invoke-Logged([string]$Exe, [string[]]$Arguments) {
    $out = Invoke-Capture $Exe $Arguments
    $code = $LASTEXITCODE
    if ($out.Count -gt 0) { Add-Content -Path $SetupLog -Value $out -Encoding UTF8 }
    return $code
}

# Reads a log another process is still writing.
function Read-Shared([string]$Path) {
    try {
        $fs = [IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite, Delete')
        try {
            $reader = New-Object IO.StreamReader($fs, [Text.Encoding]::UTF8)
            return $reader.ReadToEnd()
        } finally { $fs.Dispose() }
    } catch { return '' }
}

function Get-Tail([string]$Path) {
    $lines = (Read-Shared $Path) -split "`r?`n"
    return @($lines | Select-Object -Last 15)
}

# --- Layout -------------------------------------------------------------------
if (Test-Path (Join-Path $HubDir 'backend\hub.jar')) {
    $Mode = 'release'
    $RunDir = Join-Path $HubDir 'backend'
    $Jar = Join-Path $RunDir 'hub.jar'
    $WorkerExe = Join-Path $RunDir 'vision_engine.exe'
    $WorkerMark = $WorkerExe
} elseif (Test-Path (Join-Path $HubDir 'pom.xml')) {
    $Mode = 'source'
    $RunDir = $HubDir
    $Jar = Join-Path $HubDir 'target\hub.jar'
    $WorkerMark = Join-Path $HubDir 'app.py'
} else {
    Write-Host ''
    Write-Host 'ERROR: Cannot find the AetherShell hub next to this launcher.'
    Write-Host "       Expected backend\hub.jar (release download) or pom.xml (git clone) in $HubDir"
    exit 1
}

$LogDir = Join-Path $RunDir 'logs'
$HubLog = Join-Path $LogDir 'hub.log'
$WorkerLog = Join-Path $LogDir 'worker.log'
$SetupLog = Join-Path $LogDir 'setup.log'
$PidFile = Join-Path $LogDir 'aethershell.pids'
$InfoFile = Join-Path $HubDir 'CONNECTION_INFO.txt'
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null

# --- Process helpers (only ever applied to processes this script started) -----
function Get-ProcessTable {
    return @(Get-CimInstance Win32_Process -Property ProcessId, ParentProcessId, CommandLine)
}

function Get-Descendants([int]$RootId, $Table) {
    $found = New-Object System.Collections.Generic.List[int]
    $queue = New-Object System.Collections.Generic.Queue[int]
    $queue.Enqueue($RootId)
    while ($queue.Count -gt 0) {
        $parent = $queue.Dequeue()
        foreach ($p in $Table) {
            if ($p.ParentProcessId -eq $parent -and $p.ProcessId -ne $RootId -and -not $found.Contains([int]$p.ProcessId)) {
                $found.Add([int]$p.ProcessId)
                $queue.Enqueue([int]$p.ProcessId)
            }
        }
    }
    return ,$found
}

function Get-CommandLine([int]$Id, $Table) {
    foreach ($p in $Table) {
        if ($p.ProcessId -eq $Id) { if ($p.CommandLine) { return [string]$p.CommandLine } else { return '' } }
    }
    return $null
}

function Stop-Tree([int[]]$Ids) {
    foreach ($id in $Ids) {
        if (Get-Process -Id $id -ErrorAction SilentlyContinue) {
            & taskkill.exe /PID $id /T /F 2>&1 | Out-Null
        }
    }
}

function Add-PidRecord([int]$Id, [string]$Mark) {
    $existing = @()
    if (Test-Path $PidFile) { $existing = @(Get-Content $PidFile) }
    foreach ($line in $existing) { if ($line.StartsWith("$Id`t")) { return } }
    Add-Content -Path $PidFile -Value "$Id`t$Mark" -Encoding UTF8
}

# PIDs from the PID file whose process still runs the program recorded for it,
# so a reused PID is never touched.
function Get-RecordedLiving($Table) {
    $alive = @()
    if (-not (Test-Path $PidFile)) { return ,$alive }
    foreach ($line in @(Get-Content $PidFile)) {
        $parts = $line -split "`t", 2
        if ($parts.Count -ne 2) { continue }
        $id = 0
        if (-not [int]::TryParse($parts[0], [ref]$id)) { continue }
        $cmd = Get-CommandLine $id $Table
        if ($null -ne $cmd -and $cmd.Contains($parts[1])) { $alive += $id }
    }
    return ,$alive
}

function Stop-Leftovers {
    $table = Get-ProcessTable
    $ids = Get-RecordedLiving $table
    if ($ids.Count -gt 0) {
        Step '0/4' ("Stopping processes left over from a previous AetherShell run: " + ($ids -join ' '))
        Stop-Tree $ids
    }
    Remove-Item -Force -ErrorAction SilentlyContinue $PidFile
}

$script:HubProc = $null
$script:WorkerProc = $null

function Register-Tunnels {
    if ($null -eq $script:HubProc) { return }
    $table = Get-ProcessTable
    foreach ($id in (Get-Descendants $script:HubProc.Id $table)) {
        $cmd = Get-CommandLine $id $table
        if ($cmd -and ($cmd -like '*cloudflared*tunnel*--url*http://localhost:8443*' -or $cmd -like '*ngrok*http*8080*--scheme*http*')) {
            Add-PidRecord $id $cmd
        }
    }
}

function Stop-Everything {
    $ids = @()
    foreach ($p in @($script:HubProc, $script:WorkerProc)) { if ($null -ne $p) { $ids += $p.Id } }
    $table = Get-ProcessTable
    $ids += Get-RecordedLiving $table
    $ids = @($ids | Select-Object -Unique)
    if ($ids.Count -gt 0) {
        Say ''
        Say 'Stopping AetherShell...'
        Stop-Tree $ids
    }
    Remove-Item -Force -ErrorAction SilentlyContinue $PidFile
}

function Test-PortInUse([int]$Port) {
    $client = New-Object Net.Sockets.TcpClient
    try {
        $attempt = $client.BeginConnect('127.0.0.1', $Port, $null, $null)
        if (-not $attempt.AsyncWaitHandle.WaitOne(500)) { return $false }
        try { $client.EndConnect($attempt); return $true } catch { return $false }
    } finally { $client.Close() }
}

function Get-PortOwner([int]$Port) {
    try {
        $conn = Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction Stop | Select-Object -First 1
        $proc = Get-Process -Id $conn.OwningProcess -ErrorAction Stop
        return "$($proc.ProcessName) (PID $($proc.Id))"
    } catch { return '' }
}

# Starts a program through cmd.exe so its output and errors go to one log file
# that this script can read while the program runs.
function Start-Logged([string]$CommandLine, [string]$LogPath) {
    $inner = $CommandLine + ' > "' + $LogPath + '" 2>&1'
    return Start-Process -FilePath $env:ComSpec -ArgumentList ('/d /s /c "' + $inner + '"') `
        -WorkingDirectory $RunDir -NoNewWindow -PassThru
}

function Find-Python {
    $candidates = @()
    if (Get-Command py -ErrorAction SilentlyContinue) { $candidates += , @('py', '-3') }
    if (Get-Command python -ErrorAction SilentlyContinue) { $candidates += , @('python') }
    if (Get-Command python3 -ErrorAction SilentlyContinue) { $candidates += , @('python3') }
    foreach ($c in $candidates) {
        $exe = $c[0]
        $pre = @()
        if ($c.Count -gt 1) { $pre = @($c[1..($c.Count - 1)]) }
        $out = Invoke-Capture $exe ($pre + @('-c', 'import sys; sys.exit(0 if sys.version_info >= (3, 10) else 3)'))
        if ($LASTEXITCODE -eq 0) { return , $c }
    }
    return $null
}

$exitCode = 0
try {
    Clear-Host
    Say '------------------------------------------------'
    Say '        AETHERSHELL HUB SYSTEM STARTUP          '
    Say '------------------------------------------------'
    Say "Mode: $Mode ($RunDir)"

    Stop-Leftovers

    # --- 1. Prerequisites -----------------------------------------------------
    Step '1/4' 'Checking prerequisites...'

    if (-not (Get-Command java -ErrorAction SilentlyContinue)) {
        Fail 'Java was not found.' 'Install a Java 21 (or newer) runtime, for example Eclipse Temurin 21:' 'https://adoptium.net/'
    }
    $versionText = (Invoke-Capture 'java' @('-version')) -join "`n"
    $javaMajor = 0
    if ($versionText -match 'version "(\d+)(\.(\d+))?') {
        $javaMajor = [int]$Matches[1]
        if ($javaMajor -eq 1 -and $Matches[3]) { $javaMajor = [int]$Matches[3] }
    } else {
        Fail "Could not read the Java version from 'java -version'."
    }
    if ($javaMajor -lt 21) {
        Fail "Java $javaMajor is too old; the hub needs Java 21 or newer." 'Install Eclipse Temurin 21 from https://adoptium.net/ and make sure it comes first on PATH.'
    }

    foreach ($tool in @('ngrok', 'cloudflared')) {
        if (-not (Test-Path (Join-Path $RunDir "$tool.exe")) -and -not (Get-Command "$tool.exe" -ErrorAction SilentlyContinue)) {
            if ($tool -eq 'ngrok') {
                Fail 'ngrok was not found.' 'It provides the plain-HTTP tunnel the DS connects through.' 'Install it from https://ngrok.com/download (or: winget install ngrok.ngrok),' 'then run once: ngrok config add-authtoken <your free token>'
            } else {
                Fail 'cloudflared was not found.' 'It provides the HTTPS tunnel the iPhone app connects through.' 'Install it with: winget install --id Cloudflare.cloudflared' 'or from https://developers.cloudflare.com/cloudflare-one/connections/connect-networks/downloads/'
            }
        }
    }

    # ngrok refuses to open a tunnel without an authtoken, and the hub does not
    # show ngrok's own error output, so check for one here. A warning, not an
    # error: the token can also come from places this check does not look.
    if (-not $env:NGROK_AUTHTOKEN) {
        $ngrokExe = 'ngrok.exe'
        if (Test-Path (Join-Path $RunDir 'ngrok.exe')) { $ngrokExe = Join-Path $RunDir 'ngrok.exe' }
        $cfg = ''
        foreach ($line in (Invoke-Capture $ngrokExe @('config', 'check'))) {
            if ($line -match '^Valid configuration file at (.+)$') { $cfg = $Matches[1].Trim(); break }
        }
        $hasToken = $false
        if ($cfg -and (Test-Path $cfg)) {
            $hasToken = [bool](Select-String -Path $cfg -Pattern '^\s*authtoken:\s*\S' -Quiet)
        }
        if (-not $hasToken) {
            Say '      WARNING: no ngrok authtoken found. The DS tunnel will not start without one.'
            Say '               Get a free token at https://dashboard.ngrok.com and run:'
            Say '               ngrok config add-authtoken <your token>'
        }
    }

    foreach ($port in @(8080, 8443, 5001)) {
        if (Test-PortInUse $port) {
            $owner = Get-PortOwner $port
            $by = ''
            if ($owner) { $by = " by $owner" }
            Fail "Port $port is already in use$by." 'AetherShell needs ports 8080 (DS), 8443 (iPhone) and 5001 (worker).' 'Stop that program and start AetherShell again. Nothing was stopped automatically.'
        }
    }

    # --- 2. Setup (source mode only) -------------------------------------------
    Set-Content -Path $SetupLog -Value '' -Encoding UTF8
    if ($Mode -eq 'source') {
        Step '2/4' 'Preparing the Python worker and the Java hub...'

        $Venv = Join-Path $HubDir 'venv'
        $VenvPy = Join-Path $Venv 'Scripts\python.exe'
        if (-not (Test-Path $VenvPy)) {
            $py = Find-Python
            if ($null -eq $py) {
                Fail 'Python 3.10 or newer was not found.' 'Install it from https://www.python.org/downloads/ and tick "Add python.exe to PATH".'
            }
            Say '      Creating the Python environment in hub\venv (first run only)...'
            $pre = @()
            if ($py.Count -gt 1) { $pre = @($py[1..($py.Count - 1)]) }
            if ((Invoke-Logged $py[0] ($pre + @('-m', 'venv', $Venv))) -ne 0) {
                Fail "Could not create a Python virtual environment in $Venv" "Details: $SetupLog"
            }
        }
        $reqFile = Join-Path $HubDir 'requirements.txt'
        $stamp = Join-Path $Venv '.aethershell-requirements'
        $sha = [Security.Cryptography.SHA256]::Create()
        try { $reqHash = [BitConverter]::ToString($sha.ComputeHash([IO.File]::ReadAllBytes($reqFile))) -replace '-', '' }
        finally { $sha.Dispose() }
        $oldHash = ''
        if (Test-Path $stamp) { $oldHash = (Get-Content $stamp -Raw).Trim() }
        if ($oldHash -ne $reqHash) {
            Say '      Installing Python packages from requirements.txt...'
            if ((Invoke-Logged $VenvPy @('-m', 'pip', 'install', '--disable-pip-version-check', '-r', $reqFile)) -ne 0) {
                Fail 'Installing the Python packages failed.' "Details: $SetupLog"
            }
            Set-Content -Path $stamp -Value $reqHash -Encoding ASCII
        }

        $needBuild = -not (Test-Path $Jar)
        if (-not $needBuild) {
            $jarTime = (Get-Item $Jar).LastWriteTimeUtc
            $newer = @(Get-ChildItem -Recurse -File (Join-Path $HubDir 'src'), (Join-Path $HubDir 'pom.xml') |
                Where-Object { $_.LastWriteTimeUtc -gt $jarTime })
            $needBuild = $newer.Count -gt 0
        }
        if ($needBuild) {
            Say '      Building the hub (the first build downloads dependencies)...'
            Push-Location $HubDir
            try {
                $code = Invoke-Logged (Join-Path $HubDir 'mvnw.cmd') @('-B', '-q', 'package', '-DskipTests')
            } finally { Pop-Location }
            if ($code -ne 0 -or -not (Test-Path $Jar)) { Fail 'Building the hub failed.' "Details: $SetupLog" }
        }
    } else {
        Step '2/4' 'Using the prebuilt hub in backend\'
        if (-not (Test-Path $WorkerExe)) { Fail 'backend\vision_engine.exe is missing from this release folder.' }
    }

    # --- 3. Launch ----------------------------------------------------------------
    Step '3/4' 'Starting the vision worker and the hub...'
    foreach ($f in @($HubLog, $WorkerLog, $PidFile)) { Set-Content -Path $f -Value $null -Encoding UTF8 }

    if ($Mode -eq 'source') {
        $env:PYTHONUNBUFFERED = '1'
        $script:WorkerProc = Start-Logged ('"' + $VenvPy + '" "' + (Join-Path $HubDir 'app.py') + '"') $WorkerLog
    } else {
        $script:WorkerProc = Start-Logged ('"' + $WorkerExe + '"') $WorkerLog
    }
    $null = $script:WorkerProc.Handle   # keeps ExitCode readable after exit (5.1)
    Add-PidRecord $script:WorkerProc.Id $WorkerMark

    $script:HubProc = Start-Logged ('java -Dstdout.encoding=UTF-8 -Dstderr.encoding=UTF-8 -jar "' + $Jar + '"') $HubLog
    $null = $script:HubProc.Handle
    Add-PidRecord $script:HubProc.Id $Jar

    # --- 4. Wait for both tunnels and the worker ----------------------------------
    Step '4/4' "Establishing tunnels (up to ${TunnelTimeout}s)..."
    $deadline = (Get-Date).AddSeconds($TunnelTimeout)
    $ngrokHost = ''
    $hubKey = ''
    $cfUrl = ''
    $workerUp = $false
    $hubUp = $false
    while ($true) {
        # Note the time before looking, so a slow pass still gets one last look
        # at the log after the deadline instead of failing on stale results.
        $expired = (Get-Date) -ge $deadline
        if ($script:HubProc.HasExited) {
            Fail 'The hub stopped during startup.' "Its log: $HubLog" '' @(Get-Tail $HubLog)
        }
        if ($script:WorkerProc.HasExited) {
            Fail 'The vision worker stopped during startup.' "Its log: $WorkerLog" '' @(Get-Tail $WorkerLog)
        }
        $text = Read-Shared $HubLog
        if (-not $ngrokHost -and $text -match '(?m)^SERVER_HOST=([A-Za-z0-9.-]+\.ngrok-free\.(app|dev))') { $ngrokHost = $Matches[1] }
        if (-not $hubKey -and $text -match '(?m)^SERVER_KEY=([a-z0-9]+)') { $hubKey = $Matches[1] }
        if (-not $cfUrl -and $text -match 'https://[A-Za-z0-9-]+\.trycloudflare\.com') { $cfUrl = $Matches[0] }
        if (-not $workerUp) { $workerUp = Test-PortInUse 5001 }
        # The hub reports the tunnel addresses before its web server is
        # listening, so wait for both of its ports as well.
        if (-not $hubUp) { $hubUp = (Test-PortInUse 8080) -and (Test-PortInUse 8443) }
        Register-Tunnels

        if ($ngrokHost -and $hubKey -and $cfUrl -and $workerUp -and $hubUp) { break }

        if ($expired) {
            $missing = @()
            if (-not $ngrokHost) { $missing += '- ngrok (the DS tunnel) did not report an address.'; $missing += '  Is the authtoken set? Run: ngrok config add-authtoken <your token>' }
            if (-not $hubKey) { $missing += "- The hub did not print its key. Its log: $HubLog" }
            if (-not $cfUrl) { $missing += '- cloudflared (the iPhone tunnel) did not report an address.' }
            if (-not $workerUp) { $missing += "- The vision worker is not listening on port 5001. Its log: $WorkerLog" }
            if (-not $hubUp) { $missing += "- The hub is not listening on ports 8080 and 8443. Its log: $HubLog" }
            $all = @("Startup did not finish within $TunnelTimeout seconds:") + $missing + @('', "Hub log: $HubLog", 'Check the network connection, or allow longer with: set AETHERSHELL_TUNNEL_TIMEOUT=180')
            Fail $all
        }
        Start-Sleep -Seconds 1
    }

    # --- Connection details ---------------------------------------------------------
    $lines = (Read-Shared $HubLog) -split "`r?`n"
    $dsBlock = @()
    $inDs = $false
    foreach ($l in $lines) {
        if ($l -match '^SERVER_HOST=') { $inDs = $true }
        if ($inDs) { $dsBlock += $l }
        if ($inDs -and $l -match '^SERVER_KEY=') { break }
    }
    $qrBlock = @()
    $inQr = $false
    foreach ($l in $lines) {
        if ($l -match '\[ SCAN FOR IPHONE \]') { $inQr = $true; continue }
        if ($inQr -and $l -match '^\s*ID:') { break }
        if ($inQr) { $qrBlock += $l }
    }
    $cfId = $cfUrl -replace '^https://', '' -replace '\.trycloudflare\.com$', ''

    $info = @(
        '================================================='
        '          AETHERSHELL CONNECTION INFO            '
        "          $(Get-Date)"
        '================================================='
        ''
        '--- [ NDS CONFIGURATION ] ---'
        'Paste these lines into config.txt on the SD card:'
        '-------------------------------------------------'
    ) + $dsBlock + @(
        '-------------------------------------------------'
        "Or, on the DS, press SELECT and type: $($ngrokHost.Split('.')[0])"
        "Then the key: $hubKey"
        ''
        '--- [ IPHONE / IPAD LINK ] ---'
        "URL: $cfUrl"
        "ID:  $cfId"
        "Key: $hubKey (the QR code holds the ID and the key)"
        ''
        '--- [ QR CODE ] ---'
    ) + $qrBlock + @(
        ''
        '================================================='
    )
    Set-Content -Path $InfoFile -Value $info -Encoding UTF8

    Clear-Host
    $info | ForEach-Object { Write-Host $_ }
    Say ''
    Say '------------------------------------------------'
    Say '        AETHERSHELL IS NOW ONLINE               '
    Say '------------------------------------------------'
    Say "  > Connection info saved to: $InfoFile"
    Say "  > Logs: $LogDir"
    Say '  PRESS CTRL+C TO SHUT DOWN ALL SYSTEMS'
    Say '------------------------------------------------'

    if (-not $env:AETHERSHELL_NO_OPEN) {
        try { Start-Process notepad.exe -ArgumentList ('"' + $InfoFile + '"') } catch { }
    }

    # Poll rather than WaitForExit(), which would not return to PowerShell for Ctrl+C.
    while (-not $script:HubProc.HasExited) { Start-Sleep -Seconds 1 }
    $exitCode = $script:HubProc.ExitCode
    if ($null -eq $exitCode) { $exitCode = 1 }
    Say ''
    Say "The hub stopped (exit code $exitCode). Its log: $HubLog"
} catch {
    $exitCode = 1
    Write-Host ''
    if ($script:FailLines) {
        Write-Host ('ERROR: ' + $script:FailLines[0])
        foreach ($l in ($script:FailLines | Select-Object -Skip 1)) { Write-Host ('       ' + $l) }
    } else {
        Write-Host ('ERROR: ' + $_.Exception.Message)
        Write-Host $_.ScriptStackTrace
    }
} finally {
    Stop-Everything
}
exit $exitCode
