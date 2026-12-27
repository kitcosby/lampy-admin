# Overview / Reachability handler for Lampy Windows Admin Tool v3 (PowerShell 5.1 compatible)

function Get-WslDistros {
    param([int]$TimeoutMs = 5000)
    $distros = @()
    try {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = "wsl.exe"
        $psi.Arguments = "-l -q"
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true

        $proc = [System.Diagnostics.Process]::Start($psi)
        if (-not $proc.WaitForExit($TimeoutMs)) {
            try { $proc.Kill() } catch { }
            return @{ distros = @(); error = "wsl.exe -l -q timed out" }
        }
        $stdout = $proc.StandardOutput.ReadToEnd()
        $stderr = $proc.StandardError.ReadToEnd()
        if ($proc.ExitCode -ne 0) {
            return @{ distros = @(); error = "wsl.exe exit $($proc.ExitCode): $($stderr.Trim())" }
        }
        # wsl.exe often emits UTF-16LE NUL bytes in PS 5.1 output capture
        $clean = $stdout -replace "`0", ""
        foreach ($line in ($clean -split "\r?\n")) {
            $name = $line.Trim()
            if ($name.Length -gt 0) { $distros += $name }
        }
        return @{ distros = $distros; error = $null }
    } catch {
        return @{ distros = @(); error = $_.Exception.Message }
    }
}

function Test-WindowsTcpPort {
    param(
        [string]$TargetHost = "127.0.0.1",
        [int]$Port,
        [int]$TimeoutMs = 2000
    )
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $iar = $client.BeginConnect($TargetHost, $Port, $null, $null)
        if (-not $iar.AsyncWaitHandle.WaitOne($TimeoutMs, $false)) {
            return $false
        }
        $client.EndConnect($iar)
        return $true
    } catch {
        return $false
    } finally {
        $client.Close()
    }
}

function Test-WslTcpPort {
    param(
        [string]$DistroName,
        [int]$Port,
        [int]$TimeoutMs = 5000
    )
    if ([string]::IsNullOrWhiteSpace($DistroName)) {
        return @{ reachable = $null; error = "no_distro" }
    }
    try {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = "wsl.exe"
        # Use bash /dev/tcp so no netcat/python dependency is required inside the distro
        $psi.Arguments = "-d `"$DistroName`" -- bash -lc `"timeout 2 bash -c 'cat < /dev/null > /dev/tcp/127.0.0.1/$Port' 2>/dev/null`""
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true

        $proc = [System.Diagnostics.Process]::Start($psi)
        if (-not $proc.WaitForExit($TimeoutMs)) {
            try { $proc.Kill() } catch { }
            return @{ reachable = $null; error = "wsl_timeout" }
        }
        if ($proc.ExitCode -eq 0) {
            return @{ reachable = $true; error = $null }
        }
        return @{ reachable = $false; error = $null }
    } catch {
        return @{ reachable = $null; error = $_.Exception.Message }
    }
}

function Invoke-HttpHealthProbe {
    param(
        [string]$Name,
        [string]$Url,
        [int]$ExpectedStatus,
        [int]$TimeoutMs = 4000
    )
    $status = $null
    $errMsg = $null
    try {
        $req = [System.Net.HttpWebRequest]::Create($Url)
        $req.Method = "GET"
        $req.Timeout = $TimeoutMs
        $req.ReadWriteTimeout = $TimeoutMs
        $req.AllowAutoRedirect = $false
        $resp = [System.Net.HttpWebResponse]$req.GetResponse()
        $status = [int]$resp.StatusCode
        $resp.Close()
    } catch [System.Net.WebException] {
        if ($null -ne $_.Exception.Response) {
            $resp = [System.Net.HttpWebResponse]$_.Exception.Response
            $status = [int]$resp.StatusCode
            $resp.Close()
        } else {
            $errMsg = $_.Exception.Message
        }
    } catch {
        $errMsg = $_.Exception.Message
    }

    $state = "error"
    if ($null -ne $status) {
        if ($status -eq $ExpectedStatus) { $state = "ok" } else { $state = "mismatch" }
    }

    return [ordered]@{
        name            = $Name
        url             = $Url
        expected_status = $ExpectedStatus
        actual_status   = $status
        state           = $state
        error           = $errMsg
    }
}

function Invoke-LampyOverviewHandler {
    param(
        [object]$Config,
        [string]$RequestedDistro = ""
    )
    $tcpTimeout  = [int]$Config.tcp_timeout_ms
    $httpTimeout = [int]$Config.http_timeout_ms
    $wslTimeout  = [int]$Config.wsl_timeout_ms

    $discovery = Get-WslDistros -TimeoutMs $wslTimeout
    $distros = @($discovery.distros)
    $selectedDistro = ""

    if (-not [string]::IsNullOrWhiteSpace($RequestedDistro) -and ($distros -contains $RequestedDistro)) {
        $selectedDistro = $RequestedDistro
    } elseif ($distros.Count -gt 0) {
        $lampyMatch = $distros | Where-Object { $_ -match "lampy" } | Select-Object -First 1
        if ($null -ne $lampyMatch) { $selectedDistro = [string]$lampyMatch } else { $selectedDistro = [string]$distros[0] }
    }

    $portResults = @()
    $forwardingSuspect = $false

    foreach ($p in $Config.ports) {
        $portNum = [int]$p.port
        $winOk = Test-WindowsTcpPort -TargetHost "127.0.0.1" -Port $portNum -TimeoutMs $tcpTimeout
        $wslOk = $null
        $wslErr = $null
        $status = "open"

        if (-not $winOk) {
            $wslCheck = Test-WslTcpPort -DistroName $selectedDistro -Port $portNum -TimeoutMs $wslTimeout
            $wslOk = $wslCheck.reachable
            $wslErr = $wslCheck.error
            if ($wslOk -eq $true) {
                $status = "forwarding_broken"
                $forwardingSuspect = $true
            } elseif ($wslOk -eq $false) {
                $status = "service_down"
            } else {
                $status = "unknown"
            }
        }

        $portResults += [ordered]@{
            name        = [string]$p.name
            port        = $portNum
            windows_tcp = $winOk
            wsl_tcp     = $wslOk
            status      = $status
            wsl_error   = $wslErr
        }
    }

    $httpResults = @()
    foreach ($h in $Config.http_probes) {
        $httpResults += Invoke-HttpHealthProbe -Name ([string]$h.name) -Url ([string]$h.url) -ExpectedStatus ([int]$h.expected_status) -TimeoutMs $httpTimeout
    }

    return [ordered]@{
        checked_at         = [DateTime]::UtcNow.ToString("o")
        distros            = $distros
        selected_distro    = $selectedDistro
        discovery_error    = $discovery.error
        forwarding_suspect = $forwardingSuspect
        tcp                = $portResults
        http               = $httpResults
    }
}
