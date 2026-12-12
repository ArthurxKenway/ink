<#
.SYNOPSIS
  End-to-end check for ink-bridge: starts the jar, installs one real Aniyomi extension
  from a repository you choose, then calls popular -> details -> episodes -> videos.

.EXAMPLE
  .\test\e2e.ps1 -RepoUrl https://example.org/repo/index.min.json
  .\test\e2e.ps1 -RepoUrl https://example.org/repo/index.min.json -Pkg eu.kanade.tachiyomi.animeextension.en.something

.NOTES
  Works in Windows PowerShell 5.1 and PowerShell 7. Needs Java 17+ and a built jar
  (.\gradlew.bat shadowJar). Exit code 0 only if every required step passed.
#>
param(
    [Parameter(Mandatory = $true)][string]$RepoUrl,
    [string]$Pkg,
    [string]$Lang = 'en',
    [string]$Java,
    [string]$Jar,
    [switch]$KeepData
)

$ErrorActionPreference = 'Stop'
$bridgeDir = Split-Path -Parent $PSScriptRoot
if (-not $Jar) { $Jar = Join-Path $bridgeDir 'build\libs\ink-bridge.jar' }
if (-not (Test-Path $Jar)) { throw "Jar not found at $Jar. Build it first: .\gradlew.bat shadowJar" }

if (-not $Java) {
    if ($env:JAVA_HOME -and (Test-Path (Join-Path $env:JAVA_HOME 'bin\java.exe'))) {
        $Java = Join-Path $env:JAVA_HOME 'bin\java.exe'
    } else {
        $cmd = Get-Command java -ErrorAction SilentlyContinue
        if (-not $cmd) { throw 'Java not found. Install a JDK 17+ (e.g. Temurin 17) or pass -Java.' }
        $Java = $cmd.Source
    }
}

$outDir = Join-Path $PSScriptRoot 'out'
$dataDir = Join-Path $outDir ('data-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
New-Item -ItemType Directory -Force -Path $dataDir | Out-Null
$logFile = Join-Path $outDir 'bridge-stderr.log'
$token = -join ((1..24) | ForEach-Object { '{0:x2}' -f (Get-Random -Maximum 256) })

$results = New-Object System.Collections.Generic.List[object]
function Step([string]$name, [bool]$ok, [string]$detail) {
    $results.Add([pscustomobject]@{ Step = $name; Result = $(if ($ok) { 'PASS' } else { 'FAIL' }); Detail = $detail })
    $color = if ($ok) { 'Green' } else { 'Red' }
    Write-Host ("[{0}] {1}: {2}" -f $(if ($ok) { 'PASS' } else { 'FAIL' }), $name, $detail) -ForegroundColor $color
}

# --- start the bridge exactly the way Ink does -----------------------------------------
$psi = New-Object System.Diagnostics.ProcessStartInfo
$psi.FileName = $Java
$psi.Arguments = "-Xmx768m -jar `"$Jar`" --port 0 --data `"$dataDir`""
$psi.UseShellExecute = $false
$psi.RedirectStandardOutput = $true
$psi.RedirectStandardError = $true
$psi.RedirectStandardInput = $true   # kept open; the bridge exits when it closes
$psi.EnvironmentVariables['INK_BRIDGE_TOKEN'] = $token
$proc = New-Object System.Diagnostics.Process
$proc.StartInfo = $psi
# Drain stdout/stderr on background threads so the bridge never blocks on a full pipe.
if (-not ('InkBridgeProcLog' -as [type])) {
    Add-Type -TypeDefinition @"
using System.Collections.Concurrent;
using System.Diagnostics;
using System.Text;
public class InkBridgeProcLog {
    public readonly BlockingCollection<string> Out = new BlockingCollection<string>();
    private readonly StringBuilder err = new StringBuilder();
    public void Attach(Process p) {
        p.OutputDataReceived += (s, e) => { if (e.Data != null) Out.Add(e.Data); };
        p.ErrorDataReceived += (s, e) => { if (e.Data != null) lock (err) { err.AppendLine(e.Data); } };
    }
    public string ErrText() { lock (err) { return err.ToString(); } }
}
"@
}
$procLog = New-Object InkBridgeProcLog
$procLog.Attach($proc)
[void]$proc.Start()
$proc.BeginOutputReadLine()
$proc.BeginErrorReadLine()

$base = $null
$exitCode = 1
try {
    $deadline = (Get-Date).AddSeconds(60)
    while (-not $base -and (Get-Date) -lt $deadline) {
        $line = $null
        if ($procLog.Out.TryTake([ref]$line, 500)) {
            Write-Host "bridge stdout: $line"
            if ($line -match '^INK_BRIDGE_LISTENING (\S+)$') { $base = $Matches[1] }
        } elseif ($proc.HasExited) {
            break
        }
    }
    Step 'ready line' ([bool]$base) $(if ($base) { $base } else { 'no INK_BRIDGE_LISTENING line within 60s' })
    if (-not $base) { throw 'bridge did not start' }

    $headers = @{ 'X-Ink-Token' = $token }
    function Call([string]$method, [string]$path, $body) {
        $req = @{ Method = $method; Uri = "$base$path"; Headers = $headers; TimeoutSec = 180 }
        if ($null -ne $body) {
            $json = $body | ConvertTo-Json -Depth 30 -Compress
            $req.Body = [System.Text.Encoding]::UTF8.GetBytes($json)
            $req.ContentType = 'application/json; charset=utf-8'
        }
        try {
            # Windows PowerShell 5.1 emits a JSON array as one object; going through a
            # variable lets the function output enumerate it so @(...) works for callers.
            $r = Invoke-RestMethod @req
            return $r
        } catch {
            $msg = $_.ErrorDetails.Message
            if (-not $msg) { $msg = $_.Exception.Message }
            throw "$method $path failed: $msg"
        }
    }

    # token check
    try {
        Invoke-RestMethod -Uri "$base/health" -Headers @{ 'X-Ink-Token' = 'wrong' } | Out-Null
        Step 'token check' $false 'request with a wrong token was accepted'
    } catch {
        $code = $_.Exception.Response.StatusCode.value__
        Step 'token check' ($code -eq 401) "wrong token -> HTTP $code"
    }

    $health = Call GET '/health' $null
    Step 'health' ($null -ne $health.version) ("version {0}, extensionsLib {1}" -f $health.version, $health.extensionsLib)

    # --- pick an extension from the repository -----------------------------------------
    $rawIndex = Invoke-RestMethod -Uri $RepoUrl -TimeoutSec 60
    $index = @($rawIndex)
    $repoBase = $RepoUrl.Substring(0, $RepoUrl.LastIndexOf('/'))
    if ($Pkg) {
        $entry = $index | Where-Object { $_.pkg -eq $Pkg } | Select-Object -First 1
        if (-not $entry) { throw "$Pkg is not in $RepoUrl" }
    } else {
        $entry = $index | Where-Object { $_.lang -eq $Lang -and -not ($_.nsfw -eq 1 -or $_.nsfw -eq $true) } | Select-Object -First 1
        if (-not $entry) { $entry = $index | Select-Object -First 1 }
    }
    Write-Host ("Using {0} ({1}) from a repository with {2} extensions" -f $entry.name, $entry.pkg, $index.Count)

    $ext = Call POST '/extensions/install' @{ pkg = $entry.pkg; apkUrl = "$repoBase/apk/$($entry.apk)"; iconUrl = "$repoBase/icon/$($entry.pkg).png" }
    $sources = @($ext.sources)
    Step 'install' ($sources.Count -gt 0) ("{0} {1}, lib {2}, {3} source(s)" -f $ext.name, $ext.versionName, $ext.libVersion, $sources.Count)
    if ($sources.Count -eq 0) { throw "extension loaded no sources: $($ext.error)" }

    $listed = @(Call GET '/extensions' $null)
    Step 'list' (@($listed | Where-Object { $_.pkg -eq $ext.pkg }).Count -eq 1) "$($listed.Count) installed"

    $src = $sources | Where-Object { $_.lang -eq $Lang } | Select-Object -First 1
    if (-not $src) { $src = $sources[0] }
    $sid = $src.id
    Write-Host ("Source {0} [{1}] id {2} {3}" -f $src.name, $src.lang, $sid, $src.baseUrl)

    try { $filters = @(Call GET "/sources/$sid/filters" $null); Step 'filters' $true "$($filters.Count) filter(s)" } catch { Step 'filters' $false "$_" }
    # Filtered browse: change the first Select (or TriState inside a Group) and search with no query.
    try {
        if ($filters.Count -gt 0) {
            $applied = $false
            foreach ($f in $filters) {
                if (-not $applied -and $f.type -eq 'Select' -and @($f.values).Count -gt 1) { $f.state = 1; $applied = "$($f.name) = $(@($f.values)[1])" }
                elseif (-not $applied -and $f.type -eq 'Group') {
                    $c = @($f.state) | Where-Object { $_.type -eq 'TriState' -or $_.type -eq 'CheckBox' } | Select-Object -First 1
                    if ($c) { $c.state = if ($c.type -eq 'TriState') { 1 } else { $true }; $applied = "$($f.name) / $($c.name)" }
                }
            }
            $fr = Call POST "/sources/$sid/search" @{ query = ''; page = 1; filters = $filters }
            Step 'filtered search' (@($fr.animes).Count -gt 0) ("{0} entries with {1}" -f @($fr.animes).Count, $applied)
        }
    } catch { Step 'filtered search' $false "$_" }
    try { $prefs = @(Call GET "/sources/$sid/preferences" $null); Step 'preferences' $true "$($prefs.Count) setting(s)" } catch { Step 'preferences' $false "$_" }

    # --- popular -> details -> episodes -> videos ------------------------------------------
    $popular = Call GET "/sources/$sid/popular?page=1" $null
    $animes = @($popular.animes)
    Step 'popular' ($animes.Count -gt 0) ("{0} entries, hasNextPage={1}" -f $animes.Count, $popular.hasNextPage)
    if ($animes.Count -eq 0) { throw 'popular returned nothing' }

    $episodes = @()
    $anime = $null
    # Some entries on a popular page have no episodes yet; try a few.
    foreach ($candidate in ($animes | Select-Object -First 3)) {
        $anime = Call POST "/sources/$sid/details" $candidate
        $episodes = @(Call POST "/sources/$sid/episodes" $anime)
        if ($episodes.Count -gt 0) { break }
    }
    $desc = if ($anime.description) { $anime.description.Substring(0, [Math]::Min(60, $anime.description.Length)) } else { '' }
    Step 'details' ($null -ne $anime.url) ("'{0}' status {1} genre '{2}' {3}" -f $anime.title, $anime.status, $anime.genre, $desc)
    Step 'episodes' ($episodes.Count -gt 0) ("{0} episode(s); newest: {1}" -f $episodes.Count, $(if ($episodes.Count) { $episodes[0].name } else { '-' }))
    if ($episodes.Count -eq 0) { throw 'no episodes' }

    $videos = @(Call POST "/sources/$sid/videos" $episodes[0])
    $first = $videos | Select-Object -First 1
    $hdrs = if ($first) { ($first.headers.PSObject.Properties | ForEach-Object { $_.Name }) -join ', ' } else { '' }
    Step 'videos' ($videos.Count -gt 0) ("{0} video(s); first '{1}' {2} headers [{3}]" -f $videos.Count, $(if ($first) { $first.quality } else { '-' }), $(if ($first) { $first.videoUrl } else { '' }), $hdrs)

    # --- uninstall ---------------------------------------------------------------------------
    try { Call DELETE "/extensions/$($ext.pkg)" $null | Out-Null; Step 'uninstall' $true $ext.pkg } catch { Step 'uninstall' $false "$_" }

    $required = 'ready line', 'token check', 'health', 'install', 'popular', 'details', 'episodes', 'videos'
    $failed = @($results | Where-Object { $_.Result -eq 'FAIL' -and $required -contains $_.Step })
    $exitCode = if ($failed.Count -eq 0) { 0 } else { 1 }
} catch {
    Write-Host "ERROR: $_" -ForegroundColor Red
    $exitCode = 1
} finally {
    if (-not $proc.HasExited) {
        try { $proc.StandardInput.Close() } catch {}
        if (-not $proc.WaitForExit(5000)) { $proc.Kill() }
    }
    New-Item -ItemType Directory -Force -Path $outDir | Out-Null
    $procLog.ErrText() | Set-Content -Path $logFile -Encoding UTF8
    Write-Host ''
    $results | Format-Table -AutoSize | Out-String | Write-Host
    Write-Host "Bridge stderr: $logFile"
    if (-not $KeepData) { Remove-Item -Recurse -Force $dataDir -ErrorAction SilentlyContinue } else { Write-Host "Data dir kept: $dataDir" }
}
exit $exitCode
