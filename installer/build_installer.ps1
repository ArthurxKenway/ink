# Builds installer\out\InkSetup-<version>.exe from the Windows release build.
#   powershell -ExecutionPolicy Bypass -File installer\build_installer.ps1 [-Build] [-Version 1.2.3]
# -Build runs `flutter build windows --release` first. -Version overrides the one in
# pubspec.yaml (the release workflow passes the tag's). Needs nothing beyond Windows:
# it uses the C# compiler and WPF that come with the .NET Framework.
param([switch]$Build, [string]$Version = '')
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here
$release = Join-Path $root 'build\windows\x64\runner\Release'
$out = Join-Path $here 'out'
$fw = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319'
$csc = Join-Path $fw 'csc.exe'

if ($Build) {
  Push-Location $root
  & flutter build windows --release
  if ($LASTEXITCODE -ne 0) { throw 'flutter build failed' }
  Pop-Location
}
$jar = Join-Path $root 'bridge\build\libs\ink-bridge.jar'
if (Test-Path $jar) {
  New-Item -ItemType Directory -Force (Join-Path $release 'bridge') | Out-Null
  Copy-Item $jar (Join-Path $release 'bridge\ink-bridge.jar') -Force
}
if (-not (Test-Path (Join-Path $release 'ink.exe'))) { throw "No release build at $release. Run with -Build." }

$version = $Version
if (-not $version) { $version = ((Select-String -Path (Join-Path $root 'pubspec.yaml') -Pattern '^version:\s*([^+\s]+)').Matches[0].Groups[1].Value) }
New-Item -ItemType Directory -Force $out | Out-Null

# Stage a copy so the build folder stays as it is. The bundled Java is a full JDK
# (compiler, sources, jmods); ink-bridge only needs a runtime, so jlink makes one.
$stage = Join-Path $out 'stage'
if (Test-Path $stage) { Remove-Item -Recurse -Force $stage }
Write-Host 'Staging...'
& robocopy $release $stage /E /XD (Join-Path $release 'jre') /NFL /NDL /NJH /NJS /NP | Out-Null
if ($LASTEXITCODE -ge 8) { throw 'copying the build failed' }
$jdk = Join-Path $release 'jre'
if (Test-Path (Join-Path $jdk 'jmods')) {
  Write-Host 'Trimming Java to a runtime...'
  $modules = 'java.se,jdk.crypto.ec,jdk.crypto.cryptoki,jdk.crypto.mscapi,jdk.charsets,jdk.localedata,jdk.zipfs,jdk.unsupported,jdk.net,jdk.naming.dns,jdk.httpserver,jdk.dynalink,jdk.security.auth,jdk.security.jgss,jdk.management,jdk.xml.dom,jdk.nio.mapmode'
  & (Join-Path $jdk 'bin\jlink.exe') --module-path (Join-Path $jdk 'jmods') --add-modules $modules --strip-debug --no-header-files --no-man-pages --compress zip-6 --output (Join-Path $stage 'jre')
  if ($LASTEXITCODE -ne 0) { throw 'jlink failed' }
} elseif (Test-Path $jdk) {
  & robocopy $jdk (Join-Path $stage 'jre') /E /NFL /NDL /NJH /NJS /NP | Out-Null
}

$sizeMB = [int][Math]::Ceiling((Get-ChildItem $stage -Recurse -File | Measure-Object Length -Sum).Sum / 1MB / 10) * 10
Set-Content -Encoding UTF8 (Join-Path $out 'BuildInfo.cs') "namespace InkSetup { static class BuildInfo { public const string Version = `"$version`"; public const int SizeMB = $sizeMB; } }"
Write-Host "Packing Ink $version..."
$zip = Join-Path $out 'payload.zip'
if (Test-Path $zip) { Remove-Item $zip }
Add-Type -AssemblyName System.IO.Compression.FileSystem
[IO.Compression.ZipFile]::CreateFromDirectory($stage, $zip, [IO.Compression.CompressionLevel]::Optimal, $false)

$wpf = Join-Path $fw 'WPF'
$refs = @(
  "/r:$wpf\PresentationFramework.dll", "/r:$wpf\PresentationCore.dll", "/r:$wpf\WindowsBase.dll",
  "/r:$fw\System.Xaml.dll", "/r:System.IO.Compression.dll", "/r:System.Windows.Forms.dll", "/r:Microsoft.CSharp.dll", "/r:System.Core.dll"
)
$icon = Join-Path $root 'windows\runner\resources\app_icon.ico'
$common = @('/nologo', '/target:winexe', '/optimize+', '/platform:anycpu', '/nowarn:162,618', "/win32icon:$icon", "/win32manifest:$here\app.manifest",
  "/resource:$root\assets\fonts\Geist.ttf,Geist.ttf", "/resource:$root\assets\fonts\Newsreader.ttf,Newsreader.ttf", "/resource:$icon,app_icon.ico") + $refs
$src = @("$here\InkSetup.cs", "$out\BuildInfo.cs")

Write-Host 'Compiling the uninstaller...'
& $csc @common '/define:UNINSTALLER' "/out:$out\uninstall.exe" @src
if ($LASTEXITCODE -ne 0) { throw 'uninstaller build failed' }

Write-Host 'Compiling the installer...'
$setup = Join-Path $out "InkSetup-$version.exe"
& $csc @common "/resource:$zip,payload.zip" "/resource:$out\uninstall.exe,uninstall.exe" "/out:$setup" @src
if ($LASTEXITCODE -ne 0) { throw 'installer build failed' }

Remove-Item $zip
Remove-Item -Recurse -Force $stage
'{0}  ({1:N0} MB)' -f $setup, ((Get-Item $setup).Length / 1MB)
