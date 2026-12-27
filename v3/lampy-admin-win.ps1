# Lampy Windows Admin Tool v3 - Modular Dispatcher (PowerShell 5.1 compatible)
# Binds 127.0.0.1 only. Ephemeral CSPRNG session token stays in RAM only.
[CmdletBinding()]
param(
    [int]$Port = 0,
    [string]$Distro = "",
    [switch]$NoOpen
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$ScriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$ConfigPath = Join-Path $ScriptRoot "config.default.json"
$UiRoot     = [System.IO.Path]::GetFullPath((Join-Path $ScriptRoot "ui"))
$OverviewHandlerPath = Join-Path $ScriptRoot "handlers\overview.ps1"

if (-not (Test-Path -LiteralPath $ConfigPath)) {
    throw "Missing config file: $ConfigPath"
}
$Config = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json

# Override resolution: CLI param > env var > config.default.json
$BindHost = [string]$Config.host
if ($BindHost -ne "127.0.0.1") {
    throw "Security refusal: host must be 127.0.0.1 (got '$BindHost')."
}

if ($Port -le 0) {
    if ($env:LAMPY_ADMIN_PORT) {
        $Port = [int]$env:LAMPY_ADMIN_PORT
    } else {
        $Port = [int]$Config.port
    }
}

if ([string]::IsNullOrWhiteSpace($Distro)) {
    if ($env:LAMPY_ADMIN_DISTRO) {
        $Distro = $env:LAMPY_ADMIN_DISTRO.Trim()
    } else {
        $Distro = [string]$Config.distro
    }
}

if (-not $NoOpen -and $env:LAMPY_ADMIN_NO_OPEN -eq "1") {
    $NoOpen = $true
}

# Load route handlers
. $OverviewHandlerPath

function New-RandomHexToken {
    param([int]$ByteCount = 32)
    $bytes = New-Object byte[] $ByteCount
    $rng = New-Object System.Security.Cryptography.RNGCryptoServiceProvider
    try {
        $rng.GetBytes($bytes)
    } finally {
        $rng.Dispose()
    }
    return ([System.BitConverter]::ToString($bytes) -replace '-', '').ToLowerInvariant()
}

function Test-FixedTimeEqual {
    param([string]$Left, [string]$Right)
    if ($null -eq $Left -or $null -eq $Right) { return $false }
    $a = [System.Text.Encoding]::UTF8.GetBytes($Left)
    $b = [System.Text.Encoding]::UTF8.GetBytes($Right)
    if ($a.Length -ne $b.Length) { return $false }
    $diff = 0
    for ($i = 0; $i -lt $a.Length; $i++) {
        $diff = $diff -bor ($a[$i] -bxor $b[$i])
    }
    return ($diff -eq 0)
}

function Write-JsonResponse {
    param(
        [System.Net.HttpListenerResponse]$Response,
        [int]$StatusCode,
        [object]$Payload
    )
    $json = $Payload | ConvertTo-Json -Depth 8 -Compress
    $buf = [System.Text.Encoding]::UTF8.GetBytes($json)
    $Response.StatusCode = $StatusCode
    $Response.ContentType = "application/json; charset=utf-8"
    $Response.Headers["Cache-Control"] = "no-store"
    $Response.ContentLength64 = $buf.Length
    $Response.OutputStream.Write($buf, 0, $buf.Length)
    $Response.OutputStream.Close()
}

function Read-RequestBody {
    param([System.Net.HttpListenerRequest]$Request)
    $reader = New-Object System.IO.StreamReader($Request.InputStream, [System.Text.Encoding]::UTF8)
    try {
        return $reader.ReadToEnd()
    } finally {
        $reader.Dispose()
    }
}

function Get-MimeType {
    param([string]$FilePath)
    switch ([System.IO.Path]::GetExtension($FilePath).ToLowerInvariant()) {
        ".html" { return "text/html; charset=utf-8" }
        ".js"   { return "application/javascript; charset=utf-8" }
        ".css"  { return "text/css; charset=utf-8" }
        ".json" { return "application/json; charset=utf-8" }
        ".svg"  { return "image/svg+xml" }
        ".png"  { return "image/png" }
        default { return "application/octet-stream" }
    }
}

function Test-ValidHostHeader {
    param([System.Net.HttpListenerRequest]$Request, [int]$ExpectedPort)
    $hostHeader = $Request.Headers["Host"]
    if ([string]::IsNullOrWhiteSpace($hostHeader)) { return $false }
    $allowed = @("127.0.0.1:$ExpectedPort", "localhost:$ExpectedPort")
    return ($allowed -contains $hostHeader.ToLowerInvariant())
}

function Test-ValidSession {
    param(
        [System.Net.HttpListenerRequest]$Request,
        [string]$ExpectedCookie,
        [string]$ExpectedHeader
    )
    $cookie = $Request.Cookies["lampy_session"]
    if ($null -eq $cookie) { return $false }
    $headerVal = $Request.Headers["X-Lampy-Session"]
    if ([string]::IsNullOrWhiteSpace($headerVal)) { return $false }
    return (Test-FixedTimeEqual $cookie.Value $ExpectedCookie) -and (Test-FixedTimeEqual $headerVal $ExpectedHeader)
}

# In-memory ephemeral credentials and instance identity (never persisted)
$AppId            = [string]$Config.app_id
$AppVersion       = [string]$Config.version
$InstanceNonce    = New-RandomHexToken -ByteCount 16
$StartedAtUtc     = [DateTime]::UtcNow.ToString("o")
$BootstrapToken   = New-RandomHexToken -ByteCount 32
$SessionCookieVal = New-RandomHexToken -ByteCount 32
$SessionHeaderVal = New-RandomHexToken -ByteCount 32

$Prefix = "http://127.0.0.1:$Port/"
$Listener = New-Object System.Net.HttpListener
$Listener.Prefixes.Add($Prefix)

try {
    $Listener.Start()
    Write-Host "Lampy Admin v3 listening on $Prefix"
    if (-not $NoOpen) {
        $launchUrl = "${Prefix}#token=$BootstrapToken"
        try {
            Start-Process $launchUrl | Out-Null
        } catch {
            Write-Warning "Auto-open browser failed ($($_.Exception.Message)). Server remains running on $Prefix"
        }
    }

    while ($Listener.IsListening) {
        $Context = $Listener.GetContext()
        $Request = $Context.Request
        $Response = $Context.Response
        try {
            if (-not (Test-ValidHostHeader -Request $Request -ExpectedPort $Port)) {
                Write-JsonResponse -Response $Response -StatusCode 403 -Payload @{ error = "invalid_host" }
                continue
            }

            $Path = $Request.Url.AbsolutePath
            $Method = $Request.HttpMethod.ToUpperInvariant()

            # /api/identity is intentionally UNAUTHENTICATED:
            # Returns only app_id, version, nonce, and started_at (no stack data, no controls,
            # no tokens) so the launcher and headless tests can verify readiness without
            # holding the in-memory ephemeral session token.
            if ($Path -eq "/api/identity" -and $Method -eq "GET") {
                Write-JsonResponse -Response $Response -StatusCode 200 -Payload @{
                    app_id     = $AppId
                    version    = $AppVersion
                    nonce      = $InstanceNonce
                    started_at = $StartedAtUtc
                }
                continue
            }

            # Session exchange: swaps the one-time URL fragment bootstrap token for an
            # HttpOnly SameSite=Strict cookie + in-memory X-Lampy-Session header value.
            if ($Path -eq "/api/session/exchange" -and $Method -eq "POST") {
                $origin = $Request.Headers["Origin"]
                if (-not [string]::IsNullOrWhiteSpace($origin)) {
                    $validOrigins = @("http://127.0.0.1:$Port", "http://localhost:$Port")
                    if (-not ($validOrigins -contains $origin.ToLowerInvariant())) {
                        Write-JsonResponse -Response $Response -StatusCode 403 -Payload @{ error = "invalid_origin" }
                        continue
                    }
                }
                $rawBody = Read-RequestBody -Request $Request
                $bodyObj = $null
                try { $bodyObj = $rawBody | ConvertFrom-Json } catch { $bodyObj = $null }
                $provided = if ($null -ne $bodyObj -and $null -ne $bodyObj.token) { [string]$bodyObj.token } else { "" }

                if (-not (Test-FixedTimeEqual -Left $provided -Right $BootstrapToken)) {
                    Write-JsonResponse -Response $Response -StatusCode 401 -Payload @{ error = "invalid_bootstrap_token" }
                    continue
                }

                # Set HttpOnly, SameSite=Strict cookie directly on header for PS 5.1 reliability
                $Response.Headers.Add("Set-Cookie", "lampy_session=$SessionCookieVal; HttpOnly; SameSite=Strict; Path=/")
                Write-JsonResponse -Response $Response -StatusCode 200 -Payload @{
                    ok             = $true
                    session_header = $SessionHeaderVal
                }
                continue
            }

            # Protected API routes
            if ($Path.StartsWith("/api/")) {
                if (-not (Test-ValidSession -Request $Request -ExpectedCookie $SessionCookieVal -ExpectedHeader $SessionHeaderVal)) {
                    Write-JsonResponse -Response $Response -StatusCode 401 -Payload @{ error = "unauthorized" }
                    continue
                }

                if ($Path -eq "/api/overview" -and $Method -eq "GET") {
                    $reqDistro = $Request.QueryString["distro"]
                    $targetDistro = if (-not [string]::IsNullOrWhiteSpace($reqDistro)) { $reqDistro.Trim() } else { $Distro }
                    $result = Invoke-LampyOverviewHandler -Config $Config -RequestedDistro $targetDistro
                    Write-JsonResponse -Response $Response -StatusCode 200 -Payload $result
                    continue
                }

                Write-JsonResponse -Response $Response -StatusCode 404 -Payload @{ error = "not_found" }
                continue
            }

            # Static files under ui/
            $relPath = if ($Path -eq "/" -or $Path -eq "") { "index.html" } else { $Path.TrimStart("/").Replace("/", "\") }
            $fullPath = [System.IO.Path]::GetFullPath((Join-Path $UiRoot $relPath))
            if (-not $fullPath.StartsWith($UiRoot + "\", [System.StringComparison]::OrdinalIgnoreCase)) {
                $Response.StatusCode = 403
                $Response.OutputStream.Close()
                continue
            }
            if (-not (Test-Path -LiteralPath $fullPath -PathType Leaf)) {
                $Response.StatusCode = 404
                $Response.OutputStream.Close()
                continue
            }

            $bytes = [System.IO.File]::ReadAllBytes($fullPath)
            $Response.StatusCode = 200
            $Response.ContentType = Get-MimeType -FilePath $fullPath
            $Response.Headers["Cache-Control"] = "no-store"
            $Response.ContentLength64 = $bytes.Length
            $Response.OutputStream.Write($bytes, 0, $bytes.Length)
            $Response.OutputStream.Close()
        } catch {
            try {
                Write-JsonResponse -Response $Response -StatusCode 500 -Payload @{
                    error   = "internal_error"
                    message = $_.Exception.Message
                }
            } catch {
                try { $Response.OutputStream.Close() } catch { }
            }
        }
    }
} finally {
    if ($Listener.IsListening) { $Listener.Stop() }
    $Listener.Close()
}
