[CmdletBinding()]
param([string]$PlatformToolsZip, [string]$AgentApk)
$ErrorActionPreference = 'Stop'
& "$PSScriptRoot\prepare-tools.ps1" -PlatformToolsZip $PlatformToolsZip -AgentApk $AgentApk
$dest = Join-Path $PSScriptRoot '..\.build\release\GProCopilot-Windows-x64'
$stage = Join-Path $PSScriptRoot '..\.build\win\stage'
dotnet run --project "$PSScriptRoot\Tests" -c Release
if ($LASTEXITCODE) { throw 'Tests failed.' }
dotnet run --project "$PSScriptRoot\UITests" -c Release
if ($LASTEXITCODE) { throw 'WPF rendering tests failed.' }
dotnet publish "$PSScriptRoot\App" -c Release -r win-x64 --self-contained true -o $stage -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -p:EnableCompressionInSingleFile=true -p:DebugType=None
if ($LASTEXITCODE) { throw 'Publish failed.' }
$assets = Get-Content -LiteralPath "$PSScriptRoot\App\obj\project.assets.json" -Raw | ConvertFrom-Json
$notices = Join-Path $stage 'Licenses'
New-Item -ItemType Directory -Path $notices -Force | Out-Null
foreach ($lib in $assets.project.frameworks.PSObject.Properties.Value.downloadDependencies) {
    if ($lib.Name -notmatch '^Microsoft\.(NETCore|WindowsDesktop)\.App\.Runtime\.win-x64$') { continue }
    $version = [regex]::Match($lib.version, '\d+\.\d+\.\d+').Value
    foreach ($folder in $assets.packageFolders.PSObject.Properties.Name) {
        $packagePath = Join-Path $folder "$($lib.Name)\$version"
        if (!(Test-Path -LiteralPath $packagePath)) { continue }
        Get-ChildItem -LiteralPath $packagePath -File | Where-Object { $_.Name -match '^(LICENSE|THIRD-PARTY-NOTICES)(\.TXT)?$' } | ForEach-Object {
            Copy-Item -LiteralPath $_.FullName -Destination (Join-Path $notices ($lib.Name + '-' + $_.Name)) -Force
        }
    }
}
if ((Get-ChildItem $notices -File).Count -lt 3) { throw 'Runtime notices missing.' }
foreach ($item in 'GProCopilot.exe','Tools\adb.exe','Tools\GProCopilotAgent.apk','Tools\agent_release.lock','Tools\AdbWinApi.dll','Tools\AdbWinUsbApi.dll','Tools\NOTICE.txt','README.md','LICENSE') {
    if (!(Test-Path -LiteralPath (Join-Path $stage $item))) { throw "Missing $item" }
}
New-Item -ItemType Directory -Path $dest -Force | Out-Null
# Do not overwrite an identical adb.exe or DLL in use by an existing ADB server.
$stageRoot = (Resolve-Path -LiteralPath $stage).Path
Get-ChildItem -LiteralPath $stageRoot -Recurse -File | ForEach-Object {
    $file = Join-Path $dest $_.FullName.Substring($stageRoot.Length + 1)
    if (!(Test-Path -LiteralPath $file) -or
        (Get-FileHash -LiteralPath $file).Hash -ne (Get-FileHash -LiteralPath $_.FullName).Hash) {
        New-Item -ItemType Directory -Path (Split-Path -Parent $file) -Force | Out-Null
        Copy-Item -LiteralPath $_.FullName -Destination $file -Force
    }
}
Compress-Archive -Path "$stage\*" -DestinationPath "$dest.zip" -CompressionLevel Fastest -Force
Get-FileHash -LiteralPath "$dest.zip" | Format-List
