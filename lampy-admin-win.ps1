# Lampy Windows Administrator -- v2
# Single-file admin dashboard for the Lampy WSL stack.
# Runs on Windows (non-elevated, as the user who owns the distro),
# talks to the lampy distro via wsl.exe for control operations and
# via WSL localhost forwarding for read-only API probes (Ollama).
#
# Usage: powershell -ExecutionPolicy Bypass -File .\lampy-admin-win.ps1 [-Port 8900] [-Distro lampy] [-NoBrowser]
# Then open http://127.0.0.1:8900/ (opens automatically unless -NoBrowser).
# Ctrl+C to stop.
#
# Binds to 127.0.0.1 only: reachable from this Windows machine alone.
# No authentication in v2 (localhost-only exposure; see build notes).
# All service commands run as root inside the distro via wsl.exe.
# Secrets stay in locked in-distro files; none appear here or on
# any command line this app builds.

param(
    [int]$Port = 0,
    [string]$Distro = "",
    [switch]$NoBrowser
)

# --- Configuration (nothing machine-specific is hardcoded) ---
if ($Port -le 0) {
    if ($env:LAMPY_ADMIN_PORT) { $Port = [int]$env:LAMPY_ADMIN_PORT } else { $Port = 8900 }
}
if (-not $Distro) {
    if ($env:LAMPY_DISTRO) { $Distro = $env:LAMPY_DISTRO } else { $Distro = "lampy" }
}
$distro = $Distro
$port = $Port
$appVersion = "2.0.0"
$appId = "lampy-admin-win"
$runNonce = [guid]::NewGuid().ToString("N")
$ollamaBase = "http://127.0.0.1:11434"
$supervisorConf = "/etc/supervisor/conf.d/lampy.conf"

# --- Service definitions (v2: the full supervisor stack, grouped) ---
# type supervisor  -> supervisorctl -c /etc/supervisor/conf.d/lampy.conf
# type postgres    -> pg_ctl as the postgres user (not under supervisord)
# note             -> expected-state annotation shown in the UI so a
#                     normally-stopped program does not read as a fault
$serviceGroups = @("Core", "Bible family", "Gateway + Mail", "Infrastructure")
$services = @(
    @{ name = "apache2";    label = "Apache HTTPD";        type = "supervisor"; group = "Core" },
    @{ name = "postgres";   label = "PostgreSQL 16";       type = "postgres";   group = "Core" },
    @{ name = "ollama";     label = "Ollama LLM";          type = "supervisor"; group = "Core" },
    @{ name = "forum";      label = "Forum app";           type = "supervisor"; group = "Core" },
    @{ name = "codeserver"; label = "code-server";         type = "supervisor"; group = "Core" },

    @{ name = "bible";                     label = "Bible site (prod)";      type = "supervisor"; group = "Bible family" },
    @{ name = "bible-staging";             label = "Bible site (staging)";   type = "supervisor"; group = "Bible family" },
    @{ name = "bible-debug";               label = "Bible site (debug)";     type = "supervisor"; group = "Bible family" },
    @{ name = "bible-app-api";             label = "BibleApp API";           type = "supervisor"; group = "Bible family" },
    @{ name = "bible-app-api-staging";     label = "BibleApp API (staging)"; type = "supervisor"; group = "Bible family" },
    @{ name = "pgai-worker-bible";         label = "pgai worker (bible)";    type = "supervisor"; group = "Bible family" },
    @{ name = "embed-word-variants-recovery"; label = "Embed recovery job";  type = "supervisor"; group = "Bible family";
       note = "one-shot recovery job: EXITED is its normal end state" },

    @{ name = "mcp-gateway";      label = "MCP gateway";        type = "supervisor"; group = "Gateway + Mail" },
    @{ name = "james";            label = "James mail server";  type = "supervisor"; group = "Gateway + Mail" },
    @{ name = "gwen-pipeline";    label = "Gwen pipeline";      type = "supervisor"; group = "Gateway + Mail" },
    @{ name = "pgai-worker-rtheory"; label = "pgai worker (rtheory)"; type = "supervisor"; group = "Gateway + Mail" },

    @{ name = "artifact-catalog-web"; label = "Artifact catalog web"; type = "supervisor"; group = "Infrastructure" },
    @{ name = "cloudflared";          label = "Cloudflare tunnel";    type = "supervisor"; group = "Infrastructure" },
    @{ name = "tailscaled";           label = "Tailscale daemon";     type = "supervisor"; group = "Infrastructure" },
    @{ name = "sshd-lampy";           label = "sshd (distro)";        type = "supervisor"; group = "Infrastructure" },
    @{ name = "remotearc-agent";      label = "Remote Arc agent";     type = "supervisor"; group = "Infrastructure" }
)

# PostgreSQL databases treated as primary in the PG panel; every other
# database (fixtures, audits, snapshots, test/search/stage copies) is
# grouped under a collapsed "archive" heading so the real ones stand out.
$primaryDbs = @("postgres", "bible", "rtheory", "forum", "artifact_catalog",
                "bible_app", "gwen_training", "gwen_lab_bible", "gwen_lab_rtheory")

function Test-DistroVisible {
    # wsl.exe emits trailing CRs; trim each line and compare exactly
    $list = wsl --list --quiet 2>&1 | ForEach-Object { "$_".Trim() }
    return $list -contains $distro
}

function Invoke-Distro($bashCmd) {
    # Run a bash command as root in the distro, return trimmed stdout
    $out = wsl -d $distro -u root -- bash -c $bashCmd 2>&1 | Out-String
    return $out.Trim()
}

# Fail fast with a clear message if this Windows user can't see the distro
# (WSL distros are registered per-user under HKCU).
if (-not (Test-DistroVisible)) {
    Write-Output ""
    Write-Output "ERROR: WSL distro '$distro' is not visible to Windows user '$env:USERNAME'."
    Write-Output "WSL distros are registered per Windows user. Run this script as the user"
    Write-Output "that owns the '$distro' distro (the user who ran the Lampy installer),"
    Write-Output "and run it NON-elevated (an elevated token cannot see the distro)."
    Write-Output ""
    exit 1
}

function Get-SupervisorStatus($name) {
    $raw = Invoke-Distro "supervisorctl -c $supervisorConf status $name"
    # e.g. "apache2  RUNNING  pid 380, uptime 0:00:11" or "apache2  STOPPED ..."
    if ($raw -match '^\S+\s+(RUNNING|STOPPED|STARTING|BACKOFF|STOPPING|EXITED|FATAL|UNKNOWN)\b') {
        return $Matches[1]
    }
    return "UNKNOWN"
}

function Get-SupervisorStatuses {
    # One distro round-trip for the whole stack (v2 services panel).
    $raw = Invoke-Distro "supervisorctl -c $supervisorConf status"
    $map = @{}
    foreach ($line in ($raw -split "`n")) {
        if ($line -match '^(\S+)\s+(RUNNING|STOPPED|STARTING|BACKOFF|STOPPING|EXITED|FATAL|UNKNOWN)\b') {
            $map[$Matches[1]] = $Matches[2]
        }
    }
    return $map
}

function Get-PostgresStatus {
    $raw = Invoke-Distro "su postgres -c '/usr/local/pgsql/bin/pg_isready'"
    if ($raw -match 'accepting connections') { return "RUNNING" }
    return "STOPPED"
}

function Get-ServiceStatus($svc, $statusMap) {
    if ($svc.type -eq "postgres") { return Get-PostgresStatus }
    if ($statusMap -and $statusMap.ContainsKey($svc.name)) { return $statusMap[$svc.name] }
    return Get-SupervisorStatus $svc.name
}

function Invoke-SupervisorControl($name, $action) {
    # Standing supervisor discipline: try, verify, retry ONCE, then stop.
    $out = Invoke-Distro "supervisorctl -c $supervisorConf $action $name"
    Start-Sleep -Milliseconds 800
    $st = Get-SupervisorStatus $name
    $ok = $false
    if ($action -eq "start" -and $st -eq "RUNNING") { $ok = $true }
    if ($action -eq "stop" -and ($st -eq "STOPPED" -or $st -eq "EXITED")) { $ok = $true }
    if (-not $ok) {
        $out = $out + " | retry: " + (Invoke-Distro "supervisorctl -c $supervisorConf $action $name")
    }
    return $out
}

function Start-ServiceLampy($svc) {
    if ($svc.type -eq "postgres") {
        # Clear a stale postmaster.pid if postgres isn't actually running,
        # then start. (Log file is postgres-owned; fixed 2026-10-08.)
        return Invoke-Distro "if ! ps aux | grep -q '[p]ostgres'; then rm -f /var/lib/postgresql/data/postmaster.pid; fi; su postgres -c '/usr/local/pgsql/bin/pg_ctl -D /var/lib/postgresql/data -l /var/log/postgresql.log start'"
    }
    if ($svc.name -eq "apache2") {
        # Apache leaves a stale pid file and occasionally a zombie holding port 80
        # after unclean stops; clear both before asking supervisord to start it.
        return Invoke-Distro "pkill -9 apache2 2>/dev/null; sleep 1; rm -f /var/run/apache2/apache2.pid; supervisorctl -c $supervisorConf start apache2"
    }
    return Invoke-SupervisorControl $svc.name "start"
}

function Stop-ServiceLampy($svc) {
    if ($svc.type -eq "postgres") {
        return Invoke-Distro "su postgres -c '/usr/local/pgsql/bin/pg_ctl -D /var/lib/postgresql/data stop -m fast'"
    }
    return Invoke-SupervisorControl $svc.name "stop"
}

function Invoke-PgQuery($db, $sql) {
    # Run SQL via the lampy-pg.py helper as the postgres superuser.
    # Base64-wrapped so quoting survives PowerShell -> wsl -> bash -> su.
    # Returns the helper's JSON string (columns/rows/rowcount/error).
    $req = @{db=$db; sql=$sql} | ConvertTo-Json -Compress
    $b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($req))
    $cmd = "echo $b64 | base64 -d | su postgres -c '/usr/bin/python3 /usr/local/bin/lampy-pg.py'"
    $out = wsl -d $distro -u root -- bash -c $cmd 2>&1 | Out-String
    return $out.Trim()
}

function Invoke-Psql($db, $cmd) {
    # Run a psql command (SQL or meta-command like \dt) via the psql CLI,
    # which understands meta-commands that psycopg2 cannot. Command goes
    # over stdin (base64-wrapped). Returns a JSON string {output|error}.
    # Shell escapes (\!) are blocked; db name is strictly validated.
    if ($db -notmatch '^[a-zA-Z0-9_]+$') {
        return (@{ error = "bad database name" } | ConvertTo-Json)
    }
    if ($cmd -match '(?m)^\s*\\!') {
        return (@{ error = "shell escapes (\\!) are blocked" } | ConvertTo-Json)
    }
    $b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($cmd))
    $psql = "echo $b64 | base64 -d | su postgres -c '/usr/local/pgsql/bin/psql -X -q -d $db'"
    $out = wsl -d $distro -u root -- bash -c $psql 2>&1 | Out-String
    return (@{ output = $out.Trim() } | ConvertTo-Json)
}

function Get-IpConfig {
    $winHost = $env:COMPUTERNAME
    $winIps = (Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Where-Object { $_.IPAddress -notlike '169.254.*' -and $_.IPAddress -ne '127.0.0.1' } |
        Select-Object -ExpandProperty IPAddress) -join ', '
    $tailscale = (Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Where-Object { $_.IPAddress -like '100.*' } |
        Select-Object -ExpandProperty IPAddress -First 1)
    $distroIp = Invoke-Distro "hostname -I"
    # Health-signal probes (v2 framing): WSL localhost forwarding works on
    # this stack; a failed probe is a signal to investigate, not a given.
    $reachLocal = $false; $reachDistro = $false; $reachOllama = $false
    try { (Invoke-WebRequest -Uri 'http://127.0.0.1/' -UseBasicParsing -TimeoutSec 4).StatusCode | Out-Null; $reachLocal = $true } catch {}
    try { (Invoke-WebRequest -Uri 'http://127.0.0.1:11434/api/tags' -UseBasicParsing -TimeoutSec 4).StatusCode | Out-Null; $reachOllama = $true } catch {}
    if ($distroIp) {
        try { (Invoke-WebRequest -Uri "http://$($distroIp.Split()[0])/" -UseBasicParsing -TimeoutSec 4).StatusCode | Out-Null; $reachDistro = $true } catch {}
    }
    return @{
        windowsHost    = $winHost
        windowsIps     = $winIps
        tailscaleIp    = $tailscale
        distroIp       = $distroIp
        reachLocalhost = $reachLocal
        reachOllama    = $reachOllama
        reachDistroIp  = $reachDistro
    }
}

function Format-Bytes($n) {
    $v = [double]$n
    foreach ($u in @("B", "KB", "MB", "GB", "TB")) {
        if ($v -lt 1024 -or $u -eq "TB") {
            if ($u -eq "B") { return ("{0} B" -f [int]$v) }
            return ("{0:N1} {1}" -f $v, $u)
        }
        $v = $v / 1024
    }
}

# --- HTTPD panel backend (read-only; one distro round-trip) ---
function Get-HttpdInfo {
    $bash = 'echo ===VHOST===; cat /etc/apache2/sites-enabled/lampy.conf 2>&1; ' +
            'echo ===CONFIGTEST===; apache2ctl configtest 2>&1; ' +
            'echo ===DUMP_S===; apache2ctl -S 2>&1; ' +
            'echo ===ERRLOG===; tail -n 60 /var/log/apache2/error.log 2>&1; ' +
            'echo ===ACCLOG===; tail -n 60 /var/log/apache2/other_vhosts_access.log 2>&1'
    $raw = Invoke-Distro $bash
    $sections = @{}
    $current = "pre"
    $sections[$current] = @()
    foreach ($line in ($raw -split "`n")) {
        if ($line -match '^===(\w+)===\s*$') { $current = $Matches[1]; $sections[$current] = @(); continue }
        $sections[$current] += $line
    }
    $vhostText = ($sections["VHOST"] -join "`n")
    $vh = @{ raw = $vhostText; routes = @() }
    $m = [regex]::Match($vhostText, '<VirtualHost\s+([^>]+)>'); if ($m.Success) { $vh["listen"] = $m.Groups[1].Value.Trim() }
    $m = [regex]::Match($vhostText, '(?m)^\s*ServerName\s+(\S+)'); if ($m.Success) { $vh["serverName"] = $m.Groups[1].Value }
    $m = [regex]::Match($vhostText, '(?m)^\s*DocumentRoot\s+(\S+)'); if ($m.Success) { $vh["documentRoot"] = $m.Groups[1].Value }
    foreach ($line in ($vhostText -split "`n")) {
        if ($line -match '^\s*ProxyPass\s+(\S+)\s+(\S+)') {
            $vh.routes += @{ kind = "proxy"; path = $Matches[1]; target = $Matches[2] }
        } elseif ($line -match '^\s*Alias\s+(\S+)\s+(\S+)') {
            $vh.routes += @{ kind = "alias"; path = $Matches[1]; target = $Matches[2] }
        }
    }
    $ctText = ($sections["CONFIGTEST"] -join "`n").Trim()
    $configTest = @{ ok = ($ctText -match 'Syntax OK'); output = $ctText }
    $dumpS = ($sections["DUMP_S"] -join "`n").Trim()
    # mod_status summary via WSL localhost forwarding (Windows side).
    $status = $null
    try {
        $body = (Invoke-WebRequest -Uri 'http://127.0.0.1/server-status?auto' -UseBasicParsing -TimeoutSec 5).Content
        $kv = @{}
        foreach ($line in ($body -split "`n")) {
            if ($line -match '^([^:]+):\s*(.*)$') { $kv[$Matches[1].Trim()] = $Matches[2].Trim() }
        }
        $status = @{
            serverVersion = $kv["ServerVersion"]; uptime = $kv["ServerUptime"]
            totalAccesses = $kv["Total Accesses"]; totalKBytes = $kv["Total kBytes"]
            busyWorkers = $kv["BusyWorkers"]; idleWorkers = $kv["IdleWorkers"]
            cpuLoad = $kv["CPULoad"]; reqPerSec = $kv["ReqPerSec"]
        }
    } catch { $status = @{ error = "mod_status unreachable: $($_.Exception.Message)" } }
    return @{
        vhost = $vh
        configTest = $configTest
        dumpS = $dumpS
        status = $status
        logs = @{
            error  = @($sections["ERRLOG"])
            access = @($sections["ACCLOG"])
        }
    }
}

# --- Ollama panel backend (WSL localhost forwarding, Windows side) ---
function Invoke-OllamaApi($method, $path, $body, $timeoutSec) {
    if (-not $timeoutSec) { $timeoutSec = 30 }
    try {
        $p = @{ Uri = "$ollamaBase$path"; Method = $method; TimeoutSec = $timeoutSec;
                ContentType = 'application/json'; ErrorAction = 'Stop' }
        if ($null -ne $body) { $p.Body = ($body | ConvertTo-Json -Depth 5 -Compress) }
        $r = Invoke-RestMethod @p
        return @{ ok = $true; data = $r }
    } catch {
        $msg = $_.Exception.Message
        try {
            $resp = $_.Exception.Response
            if ($resp) {
                $sr = New-Object System.IO.StreamReader($resp.GetResponseStream())
                $txt = $sr.ReadToEnd(); $sr.Close()
                if ($txt) { $msg = $txt }
            }
        } catch {}
        return @{ ok = $false; error = $msg }
    }
}

function Get-OllamaModels {
    $tags = Invoke-OllamaApi "GET" "/api/tags" $null 15
    if (-not $tags.ok) { return @{ error = "Ollama unreachable via $ollamaBase -- $($tags.error)" } }
    $running = @()
    $ps = Invoke-OllamaApi "GET" "/api/ps" $null 15
    if ($ps.ok) { $running = @($ps.data.models | ForEach-Object { $_.name }) }
    $models = @()
    $total = 0
    foreach ($mdl in @($tags.data.models)) {
        $total += [double]$mdl.size
        $models += @{
            name = $mdl.name
            size = $mdl.size
            sizeHuman = (Format-Bytes $mdl.size)
            modified = ("" + $mdl.modified_at).Replace("T", " ").Substring(0, [Math]::Min(19, ("" + $mdl.modified_at).Length))
            family = $mdl.details.family
            parameterSize = $mdl.details.parameter_size
            quantization = $mdl.details.quantization_level
            running = ($running -contains $mdl.name)
        }
    }
    return @{ models = $models; totalSize = $total; totalSizeHuman = (Format-Bytes $total); running = $running }
}

function Get-OllamaShow($name) {
    if ($name -notmatch '^[a-zA-Z0-9][a-zA-Z0-9._:/-]*$') { return @{ error = "bad model name" } }
    $r = Invoke-OllamaApi "POST" "/api/show" @{ name = $name } 30
    if (-not $r.ok) { return @{ error = $r.error } }
    return @{
        details = $r.data.details
        parameters = $r.data.parameters
        capabilities = $r.data.capabilities
        template = $r.data.template
    }
}

function Invoke-OllamaTest($model, $mode, $prompt) {
    if ($model -notmatch '^[a-zA-Z0-9][a-zA-Z0-9._:/-]*$') { return @{ error = "bad model name" } }
    if ($mode -eq "embed") {
        $r = Invoke-OllamaApi "POST" "/api/embed" @{ model = $model; input = $prompt } 300
        if (-not $r.ok) { return @{ error = $r.error } }
        $vec = @($r.data.embeddings[0])
        $preview = @($vec | Select-Object -First 5 | ForEach-Object { [Math]::Round($_, 5) })
        return @{ mode = "embed"; dimensions = $vec.Count; preview = $preview }
    }
    $r = Invoke-OllamaApi "POST" "/api/generate" @{ model = $model; prompt = $prompt; stream = $false } 300
    if (-not $r.ok) { return @{ error = $r.error } }
    $secs = $null
    if ($r.data.total_duration) { $secs = [Math]::Round($r.data.total_duration / 1000000000, 2) }
    return @{ mode = "generate"; response = $r.data.response; evalCount = $r.data.eval_count; seconds = $secs }
}

function Start-OllamaPull($name) {
    if ($name -notmatch '^[a-zA-Z0-9][a-zA-Z0-9._:/-]*$') { return @{ error = "bad model name" } }
    # The pull runs in the FOREGROUND under supervisord (program
    # "ollama-pull" running /usr/local/bin/lampy-ollama-pull-fg.sh,
    # a companion installed with the app, like lampy-pg.py). A
    # background child of a wsl.exe session dies with that session
    # (verified 2026-12-18: even a setsid/nohup child launched via
    # wsl.exe never wrote its file), so the app hands the work to the
    # stack's process manager. Progress NDJSON lands in
    # /tmp/ollama-pull-<safe>.log, read by the status endpoint.
    $probe = Invoke-Distro "supervisorctl -c $supervisorConf status ollama-pull"
    if ($probe -match 'no such|ERROR') {
        return @{ error = "the ollama-pull supervisor program is not installed in the distro (app companion missing)" }
    }
    if ($probe -match 'RUNNING') {
        return @{ error = "a pull is already in progress (ollama-pull is RUNNING)" }
    }
    $b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($name))
    [void](Invoke-Distro "echo $b64 | base64 -d > /tmp/ollama-pull-current.txt")
    $out = Invoke-Distro "supervisorctl -c $supervisorConf start ollama-pull"
    return @{ started = $true; name = $name; detail = $out }
}

function Get-OllamaPullStatus($name) {
    if ($name -notmatch '^[a-zA-Z0-9][a-zA-Z0-9._:/-]*$') { return @{ error = "bad model name" } }
    $safe = $name -replace '[^a-zA-Z0-9._-]', '_'
    # Running state comes from supervisorctl (the pull's owner). A
    # pgrep for the curl pattern is NOT used: it matches this check's
    # own bash command line and so always reports "running"
    # (v2 testing artifact -- do not revive).
    $raw = Invoke-Distro "tail -n 1 /tmp/ollama-pull-$safe.log 2>/dev/null; supervisorctl -c $supervisorConf status ollama-pull"
    $lines = @($raw -split "`n" | Where-Object { $_ -ne "" })
    $last = $null; $running = $false
    foreach ($l in $lines) {
        if ($l -match '^\{') { $last = $l }
        elseif ($l -match '\bRUNNING\b') { $running = $true }
    }
    if (-not $last) { return @{ name = $name; state = "unknown"; running = $running } }
    try {
        $j = $last | ConvertFrom-Json
        $pct = $null
        if ($j.total -and $j.completed) { $pct = [Math]::Floor(100 * $j.completed / $j.total) }
        $done = ($j.status -eq "success") -or ($null -ne $j.error)
        return @{ name = $name; state = $j.status; error = $j.error; percent = $pct;
                  completed = $j.completed; total = $j.total; done = [bool]$done; running = ($running -and -not $done) }
    } catch {
        return @{ name = $name; state = "unparsable"; raw = $last; running = $running }
    }
}

function Remove-OllamaModel($name) {
    if ($name -notmatch '^[a-zA-Z0-9][a-zA-Z0-9._:/-]*$') { return @{ error = "bad model name" } }
    $r = Invoke-OllamaApi "DELETE" "/api/delete" @{ name = $name } 60
    if (-not $r.ok) { return @{ error = $r.error } }
    return @{ deleted = $name }
}

# --- PG panel: database grouping + freshness badges ---
function Get-PgDbGroups {
    $j = Invoke-PgQuery 'postgres' 'SELECT datname FROM pg_database WHERE datistemplate = false ORDER BY 1' | ConvertFrom-Json
    if ($j.error) { return @{ error = $j.error } }
    $names = @($j.rows | ForEach-Object { $_[0] })
    return @{
        primary = @($names | Where-Object { $primaryDbs -contains $_ })
        archive = @($names | Where-Object { $primaryDbs -notcontains $_ })
        total = $names.Count
    }
}

function Get-FreshVerdict($pairs) {
    $behind = $false; $diff = $false
    foreach ($p in $pairs) {
        if ($p.pg -lt $p.sqlite) { $behind = $true }
        if ($p.pg -ne $p.sqlite) { $diff = $true }
    }
    if ($behind) { return "BEHIND" }
    if (-not $diff) { return "IN SYNC" }
    return "PG AHEAD"
}

function Invoke-SqliteCounts($dbPath, $sql) {
    # SQL reaches sqlite3 over stdin, base64-wrapped: embedded double
    # quotes do not survive the PowerShell -> wsl.exe -> bash layers
    # (proven the hard way -- bash got the SQL unquoted and choked).
    $b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($sql))
    $raw = Invoke-Distro "echo $b64 | base64 -d | sqlite3 $dbPath"
    return @($raw -split "`n" | Where-Object { $_ -match '^\s*\d+\s*$' } | ForEach-Object { [int]$_.Trim() })
}

function Get-PgFreshness {
    # Counts are computed at call time from BOTH stores -- never hardcoded.
    try {
    $rtPgJ = Invoke-PgQuery 'rtheory' 'SELECT (SELECT count(*) FROM prose_embeddings), (SELECT count(*) FROM changelog), (SELECT count(*) FROM theorems)' | ConvertFrom-Json
    $rtSq = Invoke-SqliteCounts '/opt/rtheory/rtheory.db' 'SELECT count(*) FROM prose_embeddings; SELECT count(*) FROM changelog; SELECT count(*) FROM theorems;'
    $bbPgJ = Invoke-PgQuery 'bible' 'SELECT (SELECT count(*) FROM books), (SELECT count(*) FROM verses), (SELECT count(*) FROM words), (SELECT count(*) FROM kjv_words)' | ConvertFrom-Json
    $bbSq = Invoke-SqliteCounts '/opt/bible/bible_v2.db' 'SELECT count(*) FROM books; SELECT count(*) FROM verses; SELECT count(*) FROM words; SELECT count(*) FROM kjv_words;'
    $rtPairs = @()
    if (-not $rtPgJ.error -and $rtSq.Count -ge 3) {
        $labels = @("prose_embeddings", "changelog", "theorems")
        for ($i = 0; $i -lt 3; $i++) { $rtPairs += @{ label = $labels[$i]; pg = [int]$rtPgJ.rows[0][$i]; sqlite = $rtSq[$i] } }
    }
    $bbPairs = @()
    if (-not $bbPgJ.error -and $bbSq.Count -ge 4) {
        $labels = @("books", "verses", "words", "kjv_words")
        for ($i = 0; $i -lt 4; $i++) { $bbPairs += @{ label = $labels[$i]; pg = [int]$bbPgJ.rows[0][$i]; sqlite = $bbSq[$i] } }
    }
    $rtVerdict = Get-FreshVerdict $rtPairs
    $bbVerdict = Get-FreshVerdict $bbPairs
    return @{
        rtheory = @{ pgDb = "rtheory"; sqlitePath = "/opt/rtheory/rtheory.db";
                     tables = $rtPairs; verdict = $rtVerdict;
                     syncAvailable = ($rtVerdict -eq "BEHIND");
                     syncDisabledReason = $null;
                     error = $rtPgJ.error }
        bible = @{ pgDb = "bible"; sqlitePath = "/opt/bible/bible_v2.db";
                   tables = $bbPairs; verdict = $bbVerdict;
                   syncAvailable = $false;
                   syncDisabledReason = "Sync disabled: PostgreSQL is the live Bible database, and bible_v2.db is a historical snapshot.";
                   error = $bbPgJ.error }
    }
    } catch {
        return @{ rtheory = @{ error = $_.Exception.Message }; bible = @{ error = $_.Exception.Message } }
    }
}

function Invoke-PgSync($db) {
    # The sync companion is deliberately narrow: rtheory only, insert-only,
    # with a pg_dump backup before any table it modifies. Bible is refused
    # here as well as in the companion because PG is its live database.
    if ($db -eq "bible") {
        return @{ error = "Sync disabled for bible: PostgreSQL is the live Bible database." }
    }
    if ($db -ne "rtheory") {
        return @{ error = "PG sync is available only for rtheory." }
    }
    $req = @{ database = $db } | ConvertTo-Json -Compress
    $b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($req))
    $out = Invoke-Distro "echo $b64 | base64 -d | /usr/local/bin/lampy-pg-sync.py"
    try {
        return ($out | ConvertFrom-Json)
    } catch {
        return @{ error = "lampy-pg-sync.py returned unparseable output: $($_.Exception.Message)"; raw = $out }
    }
}

$dashboardHtml = @'
<!DOCTYPE html>
<html><head><meta charset="utf-8"><title>Lampy Admin v2</title>
<style>
body{font-family:Segoe UI,Arial,sans-serif;background:#1e1e1e;color:#ddd;margin:0;padding:20px}
h1{color:#fff;font-size:22px;margin:0 0 4px}h2{color:#fff;font-size:16px;margin:24px 0 8px}
h3{color:#fff;font-size:14px;margin:12px 0 6px}
.sub{color:#888;font-size:12px;margin-bottom:16px}
.card{background:#2d2d2d;border-radius:8px;padding:14px 16px;margin-bottom:12px}
table{width:100%;border-collapse:collapse}
th{text-align:left;color:#888;font-size:12px;padding:6px 8px;border-bottom:1px solid #444}
td{padding:8px;border-bottom:1px solid #333;font-size:14px}
.grp td{background:#262626;color:#9ecbff;font-weight:600;font-size:13px;letter-spacing:.4px}
.badge{display:inline-block;padding:2px 10px;border-radius:12px;font-size:12px;font-weight:600}
.ok{background:#1a4d1a;color:#7dffa7}.bad{background:#4d1a1a;color:#ff8d7d}.warn{background:#4d3d1a;color:#ffd97d}
.info{background:#1a3a4d;color:#7dc4ff}
button{background:#0e639c;color:#fff;border:0;border-radius:6px;padding:6px 14px;font-size:13px;cursor:pointer;margin-right:6px}
button:hover{background:#1177bb}button.stop{background:#8c2b2b}button.stop:hover{background:#a53434}
button.danger{background:#8c2b2b}button.danger:hover{background:#a53434}
button:disabled{opacity:.4;cursor:default}
.kv{display:grid;grid-template-columns:220px 1fr;gap:4px 12px;font-size:14px}
.kv b{color:#aaa;font-weight:600}
.note{color:#888;font-size:12px}
#msg{color:#ffd97d;font-size:13px;min-height:18px;margin-top:8px}
.refresh{float:right;font-size:12px;color:#888}
pre.log{background:#0a0a0a;color:#bbb;border:1px solid #444;border-radius:6px;padding:10px;max-height:320px;overflow:auto;font-family:Consolas,monospace;font-size:12px;white-space:pre-wrap}
pre.result{background:#0a0a0a;color:#c8e6c9;border:1px solid #444;border-radius:6px;padding:10px;max-height:300px;overflow:auto;font-family:Consolas,monospace;font-size:12px;white-space:pre-wrap}
select,input[type=text],textarea{background:#1a1a1a;color:#ddd;border:1px solid #444;border-radius:6px;padding:7px;font-size:13px}
.chip{display:inline-block;background:#333;border:1px solid #555;border-radius:12px;padding:2px 10px;margin:2px 4px 2px 0;font-size:12px;cursor:pointer}
.chip:hover{background:#0e639c}
details summary{cursor:pointer;color:#9ecbff;font-size:13px;margin:6px 0}
.fresh{display:grid;grid-template-columns:1fr 1fr;gap:12px}
@media(max-width:900px){.fresh{grid-template-columns:1fr}}
</style></head><body>
<h1>Lampy Administrator <span class="note">v2</span></h1>
<div class="sub">Windows-side control panel for the Lampy WSL stack &mdash; control via wsl.exe, probes via localhost forwarding</div>
<div id="identity" class="sub">connecting...</div>

<h2>Network (IPconfig)</h2>
<div class="card"><div class="kv" id="ipconfig"><div>Loading...</div></div>
<div class="note" style="margin-top:8px">Probes are health signals: a reachable probe means the path is up right now; an unreachable one is worth investigating, not assumed permanent.</div></div>

<h2>Services <span class="refresh"><button onclick="loadServices()">Refresh</button></span></h2>
<div class="card"><table>
<tr><th>Service</th><th>Status</th><th>Action</th></tr>
<tbody id="services"><tr><td colspan="3">Loading...</td></tr></tbody>
</table><div id="msg"></div>
</div>

<h2>Apache HTTPD</h2>
<div class="card">
<div id="httpd"><div>Loading...</div></div>
<details><summary>apache2ctl -S (full dump)</summary><pre class="log" id="httpd-dumps">...</pre></details>
<details><summary>Error log (last 60 lines)</summary><pre class="log" id="httpd-errlog">...</pre></details>
<details><summary>Vhost access log (last 60 lines)</summary><pre class="log" id="httpd-acclog">...</pre></details>
<div style="margin-top:8px"><button onclick="loadHttpd()">Refresh HTTPD</button> <span class="note">Read-only panel -- Apache start/stop lives in Services above. No config editing in v2.</span></div>
</div>

<h2>Ollama</h2>
<div class="card">
<div id="ollama"><div>Loading...</div></div>
<h3>Model detail</h3>
<pre class="result" id="ollama-show">(select Show on a model)</pre>
<h3>Test a model</h3>
<div style="display:flex;gap:8px;flex-wrap:wrap;margin-bottom:8px">
<label>Model: <select id="ollama-model"></select></label>
<label>Mode: <select id="ollama-mode"><option value="generate">generate</option><option value="embed">embed</option></select></label>
</div>
<textarea id="ollama-prompt" rows="3" style="width:100%;font-family:Consolas,monospace">Reply with exactly: PONG</textarea>
<div style="margin:8px 0"><button onclick="runOllamaTest()">Run test</button><span id="ollama-msg" style="color:#ffd97d;font-size:13px;margin-left:10px"></span></div>
<pre class="result" id="ollama-result">(no test run yet)</pre>
<h3>Pull a model</h3>
<div style="display:flex;gap:8px">
<input type="text" id="ollama-pull-name" placeholder="e.g. qwen3:1.7b" style="flex:1">
<button onclick="startOllamaPull()">Pull</button>
</div>
<div id="ollama-pull-status" class="note" style="margin-top:6px"></div>
</div>

<h2>PostgreSQL Admin</h2>
<div class="card">
<h3 style="margin-top:0">Copy freshness (PG vs live SQLite source, computed at load)</h3>
<div class="fresh" id="pgfresh"><div>Loading...</div></div>
<div id="pgsync-report" style="margin-top:12px"></div>
<h3>Databases</h3>
<div id="pggroups"><div>Loading...</div></div>
<div style="margin:10px 0">
<label>Database: <select id="pgdb" onchange="loadPgAll()"></select></label>
<button onclick="loadPgAll()">Refresh</button>
<span id="pginfo" style="color:#888;font-size:12px;margin-left:12px"></span>
</div>
<h3>Tables</h3>
<table><tr><th>Schema</th><th>Table</th><th>Size</th><th>Est. rows</th></tr>
<tbody id="pgtables"><tr><td colspan="4">Loading...</td></tr></tbody></table>
<h3>Query</h3>
<textarea id="pgsq1" rows="4" style="width:100%;background:#1a1a1a;color:#ddd;border:1px solid #444;border-radius:6px;padding:8px;font-family:Consolas,monospace;font-size:13px">SELECT * FROM </textarea>
<div style="margin:8px 0"><button onclick="runPgQuery()">Run query</button><span id="pgmsg" style="color:#ffd97d;font-size:13px;margin-left:10px"></span></div>
<div style="overflow-x:auto"><table id="pgresults"></table></div>
<h3>PSQL Console</h3>
<div id="psqlout" style="background:#0a0a0a;color:#c8e6c9;border:1px solid #444;border-radius:6px;padding:10px;height:300px;overflow-y:auto;font-family:Consolas,monospace;font-size:13px;white-space:pre-wrap"></div>
<div style="margin-top:8px;display:flex;gap:8px">
<input id="psqlin" style="flex:1" placeholder="psql command, e.g. \dt  or  SELECT count(*) FROM words;  (uses database above)">
<button onclick="runPsql()">Run</button>
</div>
</div>

<script>
function esc(s){return String(s==null?'':s).replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;');}
function badge(s){
  if(s==='RUNNING')return '<span class="badge ok">RUNNING</span>';
  if(s==='STOPPED')return '<span class="badge bad">STOPPED</span>';
  return '<span class="badge warn">'+esc(s)+'</span>';
}
async function loadIdentity(){
  try{
    const r=await fetch('/api/identity');const j=await r.json();
    document.getElementById('identity').textContent='identity: '+j.app+' v'+j.version+' | port '+j.port+' | distro '+j.distro+' | pid '+j.pid;
  }catch(e){ document.getElementById('identity').innerHTML='<span class="badge bad">identity check failed -- this may not be the Lampy Admin app</span>'; }
}
async function loadIp(){
  const r=await fetch('/api/ipconfig');const j=await r.json();
  const row=(k,v)=>'<b>'+k+'</b><div>'+(v||'--')+'</div>';
  const sig=(ok)=>ok?'<span class="badge ok">reachable</span>':'<span class="badge bad">unreachable</span>';
  document.getElementById('ipconfig').innerHTML=
    row('Windows host',j.windowsHost)+row('Windows IPs',j.windowsIps)+
    row('Tailscale IP',j.tailscaleIp)+row('Distro IP (lampy)',j.distroIp)+
    row('Forwarding: Windows -> localhost:80',sig(j.reachLocalhost))+
    row('Forwarding: Windows -> localhost:11434 (Ollama)',sig(j.reachOllama))+
    row('Windows -> distro IP:80',sig(j.reachDistroIp));
}
async function loadServices(){
  const r=await fetch('/api/services');const j=await r.json();
  let h='';
  j.groups.forEach(g=>{
    h+='<tr class="grp"><td colspan="3">'+esc(g.group)+'</td></tr>';
    g.services.forEach(s=>{
      const running=s.status==='RUNNING';
      h+='<tr><td>'+esc(s.label)+(s.note?'<div class="note">'+esc(s.note)+'</div>':'')+'</td><td>'+badge(s.status)+'</td><td>'+
        '<button '+(running?'disabled':'')+' onclick="toggleService(\''+s.name+'\',\'start\')">Start</button>'+
        '<button class="stop" '+(!running?'disabled':'')+' onclick="toggleService(\''+s.name+'\',\'stop\')">Stop</button>'+
        '</td></tr>';
    });
  });
  document.getElementById('services').innerHTML=h;
}
async function toggleService(name,action){
  document.getElementById('msg').textContent=action+'ing '+name+'...';
  const r=await fetch('/api/service/'+name+'/'+action,{method:'POST'});
  const j=await r.json();
  document.getElementById('msg').textContent=j.result||j.error||'done';
  setTimeout(loadServices,2500);
}
async function loadHttpd(){
  const r=await fetch('/api/httpd');const j=await r.json();
  if(j.error){document.getElementById('httpd').innerHTML='<span style="color:#ff8d7d">'+esc(j.error)+'</span>';return;}
  let h='<div class="kv">';
  h+='<b>VirtualHost</b><div>'+esc(j.vhost.listen||'')+' &nbsp; ServerName: '+esc(j.vhost.serverName||'')+'</div>';
  h+='<b>DocumentRoot</b><div>'+esc(j.vhost.documentRoot||'')+'</div>';
  h+='<b>Config test</b><div>'+(j.configTest.ok?'<span class="badge ok">Syntax OK</span>':'<span class="badge bad">FAILED</span>')+' <span class="note">'+esc(j.configTest.output)+'</span></div>';
  if(j.status&&!j.status.error){
    h+='<b>mod_status</b><div>'+esc(j.status.serverVersion||'')+' | up '+esc(j.status.uptime||'')+
      ' | accesses '+esc(j.status.totalAccesses||'')+' | '+esc(j.status.totalKBytes||'')+' kB'+
      ' | busy '+esc(j.status.busyWorkers||'')+' / idle '+esc(j.status.idleWorkers||'')+'</div>';
  } else {
    h+='<b>mod_status</b><div><span class="badge warn">unavailable</span> <span class="note">'+esc(j.status?j.status.error:'')+'</span></div>';
  }
  h+='</div>';
  h+='<h3>Routes (from the live vhost config)</h3><table><tr><th>Kind</th><th>Path</th><th>Target</th></tr>';
  (j.vhost.routes||[]).forEach(rt=>{ h+='<tr><td>'+esc(rt.kind)+'</td><td>'+esc(rt.path)+'</td><td>'+esc(rt.target)+'</td></tr>'; });
  h+='</table>';
  document.getElementById('httpd').innerHTML=h;
  document.getElementById('httpd-dumps').textContent=j.dumpS||'';
  document.getElementById('httpd-errlog').textContent=(j.logs.error||[]).join('\n');
  document.getElementById('httpd-acclog').textContent=(j.logs.access||[]).join('\n');
}
let ollamaModels=[];
async function loadOllama(){
  const r=await fetch('/api/ollama/models');const j=await r.json();
  if(j.error){document.getElementById('ollama').innerHTML='<span style="color:#ff8d7d">'+esc(j.error)+'</span>';return;}
  ollamaModels=j.models;
  let h='<table><tr><th>Model</th><th>Size</th><th>Modified</th><th>Family / params</th><th>State</th><th>Actions</th></tr>';
  j.models.forEach(m=>{
    h+='<tr><td>'+esc(m.name)+'</td><td>'+esc(m.sizeHuman)+'</td><td>'+esc(m.modified)+'</td><td>'+
      esc(m.family||'')+' '+esc(m.parameterSize||'')+' '+esc(m.quantization||'')+'</td><td>'+
      (m.running?'<span class="badge ok">loaded</span>':'<span class="note">on disk</span>')+'</td><td>'+
      '<button onclick="showOllamaModel(\''+esc(m.name)+'\')">Show</button>'+
      '<button class="danger" id="del-'+esc(m.name)+'" onclick="askDeleteOllama(\''+esc(m.name)+'\')">Delete</button>'+
      '</td></tr>';
  });
  h+='</table><div class="note">Total on disk: '+esc(j.totalSizeHuman)+' across '+j.models.length+' model(s)</div>';
  document.getElementById('ollama').innerHTML=h;
  const sel=document.getElementById('ollama-model');const cur=sel.value;
  sel.innerHTML=j.models.map(m=>'<option value="'+esc(m.name)+'">'+esc(m.name)+'</option>').join('');
  if(cur&&[...sel.options].some(o=>o.value===cur))sel.value=cur;
}
async function showOllamaModel(name){
  const el=document.getElementById('ollama-show');
  el.textContent='loading '+name+'...';
  const r=await fetch('/api/ollama/show?name='+encodeURIComponent(name));const j=await r.json();
  if(j.error){el.textContent='ERROR: '+j.error;return;}
  el.textContent=JSON.stringify({details:j.details,capabilities:j.capabilities,parameters:j.parameters},null,2);
}
function askDeleteOllama(name){
  const cell=document.getElementById('del-'+name).parentElement;
  cell.innerHTML='<span style="color:#ffd97d">Delete '+esc(name)+'?</span> '+
    '<button class="danger" onclick="doDeleteOllama(\''+esc(name)+'\')">Confirm delete</button> '+
    '<button onclick="loadOllama()">Cancel</button>';
}
async function doDeleteOllama(name){
  const r=await fetch('/api/ollama/delete',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({name:name})});
  const j=await r.json();
  document.getElementById('ollama-msg').textContent=j.error?('delete failed: '+j.error):('deleted '+j.deleted);
  loadOllama();
}
async function runOllamaTest(){
  const model=document.getElementById('ollama-model').value;
  const mode=document.getElementById('ollama-mode').value;
  const prompt=document.getElementById('ollama-prompt').value;
  document.getElementById('ollama-msg').textContent='running...';
  const r=await fetch('/api/ollama/test',{method:'POST',headers:{'Content-Type':'application/json'},
    body:JSON.stringify({model:model,mode:mode,prompt:prompt})});
  const j=await r.json();
  document.getElementById('ollama-msg').textContent='';
  if(j.error){document.getElementById('ollama-result').textContent='ERROR: '+j.error;return;}
  if(j.mode==='embed'){
    document.getElementById('ollama-result').textContent='embedding: '+j.dimensions+' dimensions\nfirst values: '+(j.preview||[]).join(', ');
  } else {
    document.getElementById('ollama-result').textContent=(j.response||'')+'\n\n[eval tokens: '+(j.evalCount||'?')+', '+(j.seconds||'?')+'s]';
  }
}
let pullTimer=null;
async function startOllamaPull(){
  const name=document.getElementById('ollama-pull-name').value.trim();
  if(!name)return;
  const st=document.getElementById('ollama-pull-status');
  st.textContent='starting pull of '+name+'...';
  const r=await fetch('/api/ollama/pull',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({name:name})});
  const j=await r.json();
  if(j.error){st.textContent='pull failed to start: '+j.error;return;}
  if(pullTimer)clearInterval(pullTimer);
  pullTimer=setInterval(()=>pollPull(name),2000);pollPull(name);
}
async function pollPull(name){
  const st=document.getElementById('ollama-pull-status');
  const r=await fetch('/api/ollama/pullstatus?name='+encodeURIComponent(name));const j=await r.json();
  if(j.error){st.textContent='pull status error: '+j.error;clearInterval(pullTimer);return;}
  let txt='pull '+name+': '+(j.state||'...');
  if(j.percent!=null)txt+=' '+j.percent+'%';
  if(j.error)txt+=' ERROR: '+j.error;
  st.textContent=txt;
  if(j.done){clearInterval(pullTimer);st.textContent=txt+' -- done';loadOllama();}
}
async function loadPgFresh(){
  const r=await fetch('/api/pg/freshness');const j=await r.json();
  const card=(title,d)=>{
    if(!d||d.error||!d.tables||!d.tables.length)return '<div class="card" style="margin:0"><b>'+title+'</b><div style="color:#ff8d7d">freshness check failed: '+esc(d?d.error:'no data')+'</div></div>';
    const vb=d.verdict==='IN SYNC'?'ok':(d.verdict==='BEHIND'?'bad':'info');
    let h='<div class="card" style="margin:0"><b>'+title+'</b> <span class="badge '+vb+'">'+esc(d.verdict)+'</span>';
    h+='<div class="note">PG db "'+esc(d.pgDb)+'" vs SQLite '+esc(d.sqlitePath)+'</div><table>';
    d.tables.forEach(t=>{h+='<tr><td>'+esc(t.label)+'</td><td>PG '+t.pg+'</td><td>SQLite '+t.sqlite+'</td><td>'+(t.pg===t.sqlite?'<span class="badge ok">match</span>':(t.pg<t.sqlite?'<span class="badge bad">PG behind</span>':'<span class="badge info">PG ahead</span>'))+'</td></tr>';});
    h+='</table>';
    if(d.syncAvailable){
      h+='<div style="margin-top:10px"><button id="sync-'+esc(d.pgDb)+'" onclick="syncPg(\''+esc(d.pgDb)+'\')">Sync PG from SQLite</button> <span class="note">Insert-only. A pg_dump backup is taken before each table is modified.</span></div>';
    } else if(d.syncDisabledReason){
      h+='<div class="note" style="margin-top:10px">'+esc(d.syncDisabledReason)+'</div>';
    }
    return h+'</div>';
  };
  document.getElementById('pgfresh').innerHTML=card('R Theory copy',j.rtheory)+card('Bible copy',j.bible);
}
function renderPgSyncReport(j){
  const box=document.getElementById('pgsync-report');
  if(!j||j.error&&!j.tables){box.innerHTML='<div class="card" style="margin:0"><b>PG sync</b><div style="color:#ff8d7d">'+esc(j?j.error:'no response')+'</div></div>';return;}
  let h='<div class="card" style="margin:0"><b>PG sync report: '+esc(j.database)+'</b> <span class="badge '+(j.status==='SYNCED'||j.status==='IN_SYNC'?'ok':'warn')+'">'+esc(j.status)+'</span>';
  if(j.error)h+='<div style="color:#ff8d7d">'+esc(j.error)+'</div>';
  if(j.totals)h+='<div class="note">Inserted '+j.totals.inserted+' row(s) across '+j.totals.tables_synced+' table(s); '+j.totals.tables_skipped+' skipped, '+j.totals.tables_not_syncable+' not syncable, '+j.totals.tables_error+' error(s).</div>';
  h+='<table><tr><th>Table</th><th>SQLite</th><th>PG before</th><th>Inserted</th><th>PG after</th><th>Status / detail</th></tr>';
  (j.tables||[]).forEach(t=>{
    let detail=esc(t.status||'');
    const extra=t.skipped_reason||t.error||'';
    if(extra)detail+='<div class="note">'+esc(extra)+'</div>';
    if(t.key)detail+='<div class="note">key: '+esc(t.key.join(', '))+'</div>';
    if(t.backup)detail+='<div class="note">backup: '+esc(t.backup)+'</div>';
    (t.warnings||[]).forEach(w=>{detail+='<div class="note">'+esc(w)+'</div>';});
    h+='<tr><td>'+esc(t.table)+'</td><td>'+esc(t.sqlite_rows)+'</td><td>'+esc(t.pg_rows_before)+'</td><td>'+esc(t.inserted)+'</td><td>'+esc(t.pg_rows_after)+'</td><td>'+detail+'</td></tr>';
  });
  box.innerHTML=h+'</table></div>';
}
async function syncPg(db){
  if(!confirm('Sync the '+db+' PostgreSQL copy from SQLite?\n\nThis is insert-only: missing rows are added, and no PostgreSQL row is updated or deleted. A pg_dump backup is taken before each modified table.'))return;
  const btn=document.getElementById('sync-'+db);if(btn)btn.disabled=true;
  const box=document.getElementById('pgsync-report');
  box.innerHTML='<div class="card" style="margin:0"><b>PG sync running for '+esc(db)+'...</b></div>';
  try{
    const r=await fetch('/api/pg/sync',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({db:db})});
    const j=await r.json();renderPgSyncReport(j);
  }catch(e){renderPgSyncReport({error:String(e)});}
  await loadPgFresh();
}
async function loadPgGroups(){
  const r=await fetch('/api/pg/dbgroups');const j=await r.json();
  if(j.error){document.getElementById('pggroups').innerHTML='<span style="color:#ff8d7d">'+esc(j.error)+'</span>';return;}
  let h='<div><b>Primary ('+j.primary.length+')</b><br>';
  j.primary.forEach(n=>{h+='<span class="chip" onclick="pickDb(\''+esc(n)+'\')">'+esc(n)+'</span>';});
  h+='</div><details><summary>Snapshots, fixtures and test databases ('+j.archive.length+') -- collapsed by default</summary><div>';
  j.archive.forEach(n=>{h+='<span class="chip" onclick="pickDb(\''+esc(n)+'\')">'+esc(n)+'</span>';});
  h+='</div></details>';
  document.getElementById('pggroups').innerHTML=h;
}
function pickDb(name){
  const sel=document.getElementById('pgdb');
  if(![...sel.options].some(o=>o.value===name)){const o=document.createElement('option');o.value=name;o.textContent=name;sel.appendChild(o);}
  sel.value=name;loadPgAll();
}
async function loadPgDbs(){
  const r=await fetch('/api/pg/databases');const j=await r.json();
  if(j.error){document.getElementById('pgdb').innerHTML='<option>'+esc(j.error)+'</option>';return;}
  const sel=document.getElementById('pgdb');const cur=sel.value;
  sel.innerHTML=j.rows.map(x=>'<option value="'+esc(x[0])+'">'+esc(x[0])+' ('+esc(x[1])+')</option>').join('');
  if(cur&&[...sel.options].some(o=>o.value===cur))sel.value=cur;
}
async function loadPgInfo(){
  const db=document.getElementById('pgdb').value;if(!db)return;
  const r=await fetch('/api/pg/info?db='+encodeURIComponent(db));const j=await r.json();
  let v='';try{v=JSON.parse(j.version).rows[0][0].split(' on ')[0];}catch(e){}
  let exts='';try{exts=JSON.parse(j.extensions).rows.map(x=>x[0]+' '+x[1]).join(', ');}catch(e){}
  document.getElementById('pginfo').textContent=v+(exts?' | ext: '+exts:'');
}
async function loadPgTables(){
  const db=document.getElementById('pgdb').value;if(!db)return;
  const r=await fetch('/api/pg/tables?db='+encodeURIComponent(db));const j=await r.json();
  if(j.error){document.getElementById('pgtables').innerHTML='<tr><td colspan="4">'+esc(j.error)+'</td></tr>';return;}
  document.getElementById('pgtables').innerHTML=j.rows.map(x=>
    '<tr><td>'+esc(x[0])+'</td><td><a href="#" style="color:#4da3ff" onclick="browseTable(\''+esc(x[0])+'\',\''+esc(x[1])+'\');return false">'+esc(x[1])+'</a></td><td>'+esc(x[2])+'</td><td>'+esc(x[3])+'</td></tr>'
  ).join('')||'<tr><td colspan="4">no tables</td></tr>';
}
function browseTable(schema,tbl){
  document.getElementById('pgsq1').value='SELECT * FROM "'+schema+'"."'+tbl+'" LIMIT 100';
  runPgQuery();
}
async function runPgQuery(){
  const db=document.getElementById('pgdb').value;
  const sql=document.getElementById('pgsq1').value;
  document.getElementById('pgmsg').textContent='running...';
  const r=await fetch('/api/pg/query',{method:'POST',headers:{'Content-Type':'application/json'},
    body:JSON.stringify({db:db,sql:sql})});
  const j=await r.json();
  if(j.error){document.getElementById('pgmsg').textContent='';document.getElementById('pgresults').innerHTML='<tr><td style="color:#ff8d7d">'+esc(j.error)+'</td></tr>';return;}
  document.getElementById('pgmsg').textContent=j.rowcount+' row(s)';
  let h='<tr>'+j.columns.map(c=>'<th>'+esc(c)+'</th>').join('')+'</tr>';
  h+=j.rows.map(row=>'<tr>'+row.map(c=>'<td>'+esc(c)+'</td>').join('')+'</tr>').join('');
  document.getElementById('pgresults').innerHTML=h||'<tr><td>done</td></tr>';
}
async function runPsql(){
  const db=document.getElementById('pgdb').value;
  const cmd=document.getElementById('psqlin').value;
  if(!cmd.trim())return;
  const out=document.getElementById('psqlout');
  out.innerHTML+='<div style="color:#4da3ff">'+esc(db)+'# '+esc(cmd)+'</div>';
  document.getElementById('psqlin').value='';
  out.innerHTML+='<div style="color:#888">...</div>';
  out.scrollTop=out.scrollHeight;
  const r=await fetch('/api/pg/psql',{method:'POST',headers:{'Content-Type':'application/json'},
    body:JSON.stringify({db:db,cmd:cmd})});
  const j=await r.json();
  out.lastChild.remove();
  const txt=j.error?'ERROR: '+j.error:(j.output||'(no output)');
  const col=j.error?'#ff8d7d':'#c8e6c9';
  out.innerHTML+='<div style="color:'+col+'">'+esc(txt)+'</div>';
  out.scrollTop=out.scrollHeight;
}
async function loadPgAll(){await loadPgDbs();await loadPgInfo();await loadPgTables();}
loadIdentity();loadIp();loadServices();loadHttpd();loadOllama();loadPgFresh();loadPgGroups();loadPgAll();
setInterval(loadServices,15000);
setInterval(loadPgDbs,30000);
document.getElementById('psqlin').addEventListener('keydown',e=>{if(e.key==='Enter')runPsql();});
</script></body></html>
'@

function Send-Json($res, $obj, $depth) {
    if (-not $depth) { $depth = 8 }
    $json = ($obj | ConvertTo-Json -Depth $depth)
    $buf = [Text.Encoding]::UTF8.GetBytes($json)
    $res.ContentType = 'application/json'
    $res.OutputStream.Write($buf, 0, $buf.Length)
}

function Read-JsonBody($req) {
    $reader = New-Object System.IO.StreamReader($req.InputStream, [Text.Encoding]::UTF8)
    $text = $reader.ReadToEnd()
    $reader.Close()
    if (-not $text) { return $null }
    return ($text | ConvertFrom-Json)
}

# --- HTTP server + startup guard ---
# v1 died silently on the port-8899 collision (wslrelay holds it for
# artifact-catalog-web). v2 binds a configurable port and then PROVES
# the listener is itself via the /api/identity nonce before serving.
$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add("http://127.0.0.1:$port/")
try {
    $listener.Start()
} catch {
    Write-Output ""
    Write-Output "ERROR: Lampy Admin v2 could not bind http://127.0.0.1:$port/"
    Write-Output "The port is already in use on this machine (another app or a WSL relay"
    Write-Output "may be holding it -- port 8899, v1's port, is held by wslrelay today)."
    Write-Output "Pick a free port:  powershell -ExecutionPolicy Bypass -File .\lampy-admin-win.ps1 -Port <port>"
    Write-Output "or set the LAMPY_ADMIN_PORT environment variable. Detail: $($_.Exception.Message)"
    Write-Output ""
    exit 2
}
Write-Output "Lampy Admin v2 bound http://127.0.0.1:$port/ -- verifying identity..."

# Startup identity check: a one-shot worker asks the listener who it is;
# the accept loop confirms the answer (nonce match) before announcing
# readiness or opening a browser, and refuses to serve on a mismatch.
$startupCheck = [hashtable]::Synchronized(@{ done = $false; ok = $false; message = "" })
$checkScript = {
    param($chk, $p, $nonce, $expectedApp)
    Start-Sleep -Milliseconds 400
    try {
        $r = Invoke-RestMethod -Uri "http://127.0.0.1:$p/api/identity" -TimeoutSec 10
        if ($r.app -eq $expectedApp -and $r.nonce -eq $nonce) {
            $chk.ok = $true; $chk.message = "identity verified"
        } else {
            $chk.ok = $false; $chk.message = "port answered but identity mismatch (app=$($r.app)) -- another program owns this port"
        }
    } catch {
        $chk.ok = $false; $chk.message = "identity self-check failed: $($_.Exception.Message)"
    }
    $chk.done = $true
}
$checkPs = [powershell]::Create()
[void]$checkPs.AddScript($checkScript).AddArgument($startupCheck).AddArgument($port).AddArgument($runNonce).AddArgument($appId)
$checkHandle = $checkPs.BeginInvoke()
$startupHandled = $false
$startTicks = Get-Date

# --- Concurrent request handling (from v1, Kit 2026-10-13: allowed HTTP = 12) ---
$maxConcurrent = 12

$handler = {
    param($ctx)
    $req = $ctx.Request; $res = $ctx.Response
    $path = $req.Url.LocalPath
    try {
        if ($path -eq '/' -and $req.HttpMethod -eq 'GET') {
            $buf = [Text.Encoding]::UTF8.GetBytes($dashboardHtml)
            $res.ContentType = 'text/html; charset=utf-8'
            $res.OutputStream.Write($buf, 0, $buf.Length)
        }
        elseif ($path -eq '/api/identity' -and $req.HttpMethod -eq 'GET') {
            Send-Json $res @{ app = $appId; version = $appVersion; nonce = $runNonce;
                              port = $port; distro = $distro; pid = $PID }
        }
        elseif ($path -eq '/api/ipconfig' -and $req.HttpMethod -eq 'GET') {
            Send-Json $res (Get-IpConfig)
        }
        elseif ($path -eq '/api/services' -and $req.HttpMethod -eq 'GET') {
            $map = Get-SupervisorStatuses
            $groupsOut = @()
            foreach ($g in $serviceGroups) {
                $svcs = @($services | Where-Object { $_.group -eq $g } | ForEach-Object {
                    @{ name = $_.name; label = $_.label; status = (Get-ServiceStatus $_ $map); note = $_.note }
                })
                $groupsOut += @{ group = $g; services = $svcs }
            }
            Send-Json $res @{ groups = $groupsOut } 6
        }
        elseif ($path -match '^/api/service/([^/]+)/(start|stop)$' -and $req.HttpMethod -eq 'POST') {
            $svc = $services | Where-Object { $_.name -eq $Matches[1] } | Select-Object -First 1
            if ($svc) {
                if ($Matches[2] -eq 'start') { $out = Start-ServiceLampy $svc } else { $out = Stop-ServiceLampy $svc }
                Send-Json $res @{ result = "$($Matches[2]) $($svc.name): $out" }
            } else {
                $res.StatusCode = 404
                Send-Json $res @{ error = "unknown service" }
            }
        }
        elseif ($path -eq '/api/httpd' -and $req.HttpMethod -eq 'GET') {
            Send-Json $res (Get-HttpdInfo) 8
        }
        elseif ($path -eq '/api/ollama/models' -and $req.HttpMethod -eq 'GET') {
            Send-Json $res (Get-OllamaModels) 6
        }
        elseif ($path -eq '/api/ollama/show' -and $req.HttpMethod -eq 'GET') {
            Send-Json $res (Get-OllamaShow $req.QueryString['name']) 6
        }
        elseif ($path -eq '/api/ollama/test' -and $req.HttpMethod -eq 'POST') {
            $params = Read-JsonBody $req
            Send-Json $res (Invoke-OllamaTest $params.model $params.mode $params.prompt) 6
        }
        elseif ($path -eq '/api/ollama/pull' -and $req.HttpMethod -eq 'POST') {
            $params = Read-JsonBody $req
            Send-Json $res (Start-OllamaPull $params.name)
        }
        elseif ($path -eq '/api/ollama/pullstatus' -and $req.HttpMethod -eq 'GET') {
            Send-Json $res (Get-OllamaPullStatus $req.QueryString['name'])
        }
        elseif ($path -eq '/api/ollama/delete' -and $req.HttpMethod -eq 'POST') {
            $params = Read-JsonBody $req
            Send-Json $res (Remove-OllamaModel $params.name)
        }
        elseif ($path -eq '/api/pg/databases' -and $req.HttpMethod -eq 'GET') {
            $buf = [Text.Encoding]::UTF8.GetBytes(
                (Invoke-PgQuery 'postgres' 'SELECT datname AS database, pg_size_pretty(pg_database_size(datname)) AS size FROM pg_database WHERE datistemplate = false ORDER BY 1'))
            $res.ContentType = 'application/json'
            $res.OutputStream.Write($buf, 0, $buf.Length)
        }
        elseif ($path -eq '/api/pg/dbgroups' -and $req.HttpMethod -eq 'GET') {
            Send-Json $res (Get-PgDbGroups) 4
        }
        elseif ($path -eq '/api/pg/freshness' -and $req.HttpMethod -eq 'GET') {
            Send-Json $res (Get-PgFreshness) 6
        }
        elseif ($path -eq '/api/pg/sync' -and $req.HttpMethod -eq 'POST') {
            $params = Read-JsonBody $req
            Send-Json $res (Invoke-PgSync $params.db) 12
        }
        elseif ($path -eq '/api/pg/info' -and $req.HttpMethod -eq 'GET') {
            $db = $req.QueryString['db']; if (-not $db) { $db = 'postgres' }
            $ver = Invoke-PgQuery $db 'SELECT version() AS version'
            $ext = Invoke-PgQuery $db 'SELECT extname AS extension, extversion AS version FROM pg_extension ORDER BY 1'
            Send-Json $res @{ version = $ver; extensions = $ext } 5
        }
        elseif ($path -eq '/api/pg/tables' -and $req.HttpMethod -eq 'GET') {
            $db = $req.QueryString['db']; if (-not $db) { $db = 'postgres' }
            $buf = [Text.Encoding]::UTF8.GetBytes(
                (Invoke-PgQuery $db "SELECT n.nspname AS schema, c.relname AS tbl, pg_size_pretty(pg_total_relation_size(c.oid)) AS size, c.reltuples::bigint AS est_rows FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace WHERE c.relkind IN ('r','p') AND n.nspname NOT IN ('pg_catalog','information_schema') ORDER BY 1,2"))
            $res.ContentType = 'application/json'
            $res.OutputStream.Write($buf, 0, $buf.Length)
        }
        elseif ($path -eq '/api/pg/query' -and $req.HttpMethod -eq 'POST') {
            $params = Read-JsonBody $req
            $buf = [Text.Encoding]::UTF8.GetBytes((Invoke-PgQuery $params.db $params.sql))
            $res.ContentType = 'application/json'
            $res.OutputStream.Write($buf, 0, $buf.Length)
        }
        elseif ($path -eq '/api/pg/psql' -and $req.HttpMethod -eq 'POST') {
            $params = Read-JsonBody $req
            $buf = [Text.Encoding]::UTF8.GetBytes((Invoke-Psql $params.db $params.cmd))
            $res.ContentType = 'application/json'
            $res.OutputStream.Write($buf, 0, $buf.Length)
        }
        else { $res.StatusCode = 404 }
    } catch {
        $res.StatusCode = 500
        $buf = [Text.Encoding]::UTF8.GetBytes("error: $($_.Exception.Message)")
        try { $res.OutputStream.Write($buf, 0, $buf.Length) } catch {}
    }
    $res.Close()
}

# Pool runspaces need the helper functions and shared state in their
# initial session state (they do not inherit this script's scope).
$iss = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
foreach ($fn in 'Invoke-Distro','Get-SupervisorStatus','Get-SupervisorStatuses',
                'Get-PostgresStatus','Get-ServiceStatus','Invoke-SupervisorControl',
                'Start-ServiceLampy','Stop-ServiceLampy',
                'Invoke-PgQuery','Invoke-Psql','Get-IpConfig','Format-Bytes',
                'Get-HttpdInfo','Invoke-OllamaApi','Get-OllamaModels','Get-OllamaShow',
                'Invoke-OllamaTest','Start-OllamaPull','Get-OllamaPullStatus',
                'Remove-OllamaModel','Get-PgDbGroups','Get-FreshVerdict',
                'Invoke-SqliteCounts','Get-PgFreshness','Invoke-PgSync',
                'Send-Json','Read-JsonBody') {
    $iss.Commands.Add([System.Management.Automation.Runspaces.SessionStateFunctionEntry]::new(
        $fn, (Get-Command $fn).Definition))
}
$iss.Variables.Add([System.Management.Automation.Runspaces.SessionStateVariableEntry]::new('services', $services, $null))
$iss.Variables.Add([System.Management.Automation.Runspaces.SessionStateVariableEntry]::new('serviceGroups', $serviceGroups, $null))
$iss.Variables.Add([System.Management.Automation.Runspaces.SessionStateVariableEntry]::new('primaryDbs', $primaryDbs, $null))
$iss.Variables.Add([System.Management.Automation.Runspaces.SessionStateVariableEntry]::new('distro', $distro, $null))
$iss.Variables.Add([System.Management.Automation.Runspaces.SessionStateVariableEntry]::new('dashboardHtml', $dashboardHtml, $null))
$iss.Variables.Add([System.Management.Automation.Runspaces.SessionStateVariableEntry]::new('port', $port, $null))
$iss.Variables.Add([System.Management.Automation.Runspaces.SessionStateVariableEntry]::new('appId', $appId, $null))
$iss.Variables.Add([System.Management.Automation.Runspaces.SessionStateVariableEntry]::new('appVersion', $appVersion, $null))
$iss.Variables.Add([System.Management.Automation.Runspaces.SessionStateVariableEntry]::new('runNonce', $runNonce, $null))
$iss.Variables.Add([System.Management.Automation.Runspaces.SessionStateVariableEntry]::new('ollamaBase', $ollamaBase, $null))
$iss.Variables.Add([System.Management.Automation.Runspaces.SessionStateVariableEntry]::new('supervisorConf', $supervisorConf, $null))
$pool = [runspacefactory]::CreateRunspacePool(1, $maxConcurrent, $iss, $Host)
$pool.Open()

$jobs = [System.Collections.ArrayList]::new()
try {
    # Async accept loop in 200ms slices: GetContext() blocks forever and swallows
    # Ctrl+C, but WaitOne(200) lets the stop request through promptly.
    $ar = $listener.BeginGetContext($null, $null)
    while ($true) {
        # Reap finished request jobs
        for ($i = $jobs.Count - 1; $i -ge 0; $i--) {
            if ($jobs[$i].Handle.IsCompleted) {
                try { $jobs[$i].PS.EndInvoke($jobs[$i].Handle) } catch {}
                $jobs[$i].PS.Dispose()
                $jobs.RemoveAt($i)
            }
        }
        # Startup identity guard verdict (checked once, promptly)
        if (-not $startupHandled) {
            if ($startupCheck.done) {
                $startupHandled = $true
                try { $checkPs.EndInvoke($checkHandle) } catch {}
                $checkPs.Dispose()
                if ($startupCheck.ok) {
                    Write-Output "Lampy Admin v2 running at http://127.0.0.1:$port/  (identity verified -- Ctrl+C to stop)"
                    if (-not $NoBrowser) {
                        # Browser launch is best-effort only: in non-interactive
                        # contexts (WMI/scheduled launches) Start-Process can
                        # throw, and that must never take the server down.
                        try { Start-Process "http://127.0.0.1:$port/" -ErrorAction Stop }
                        catch { Write-Output "note: could not open a browser ($($_.Exception.Message)); open http://127.0.0.1:$port/ manually" }
                    }
                } else {
                    Write-Output "ERROR: startup guard failed on port ${port}: $($startupCheck.message)"
                    Write-Output "Refusing to serve: the listener on this port is not provably this app. Stopping."
                    break
                }
            } elseif (((Get-Date) - $startTicks).TotalSeconds -gt 25) {
                $startupHandled = $true
                Write-Output "ERROR: startup identity check timed out on port ${port}. Refusing to serve. Stopping."
                break
            }
        }
        if (-not $ar.AsyncWaitHandle.WaitOne(200)) { continue }
        try { $ctx = $listener.EndGetContext($ar) }
        catch { break }  # listener was stopped
        $ar = $listener.BeginGetContext($null, $null)
        $ps = [powershell]::Create()
        $ps.RunspacePool = $pool
        [void]$ps.AddScript($handler).AddArgument($ctx)
        $handle = $ps.BeginInvoke()
        [void]$jobs.Add(@{ PS = $ps; Handle = $handle })
    }
} finally {
    if ($listener.IsListening) { $listener.Stop() }
    $pool.Close(); $pool.Dispose()
}
