[CmdletBinding()]
param([string]$PlatformToolsZip, [string]$AgentApk)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$cache = Join-Path $root '.build\win'
$tools = Join-Path $cache 'Tools'
New-Item -ItemType Directory -Path $tools -Force | Out-Null
$manifest = ConvertFrom-StringData (Get-Content -LiteralPath (Join-Path $root 'Resources\agent_release.lock') -Raw)

function Get-VerifiedArtifact([string]$LocalFile, [string]$CacheName, [string]$Uri, [string]$Digest) {
    if ($Digest -notmatch '^[0-9a-f]{64}$') { throw 'Invalid SHA-256 in manifest.' }
    if (!$LocalFile) {
        $LocalFile = Join-Path $cache $CacheName
        if (!(Test-Path -LiteralPath $LocalFile) -or (Get-FileHash -LiteralPath $LocalFile).Hash -ne $Digest) {
            curl.exe --fail --silent --show-error --location --retry 2 --connect-timeout 15 --max-time 180 $Uri -o $LocalFile
            if ($LASTEXITCODE) { throw "Could not download $Uri" }
        }
    }
    if ((Get-FileHash -LiteralPath $LocalFile).Hash -ne $Digest) {
        throw "SHA-256 mismatch for $CacheName. Supply a matching local file or review upstream before updating the pin."
    }
    return (Resolve-Path -LiteralPath $LocalFile).Path
}

$url = "https://github.com/$($manifest.AGENT_REPO)/releases/download/$($manifest.AGENT_TAG)/GProCopilotAgent.apk"
$apk = Get-VerifiedArtifact $AgentApk 'GProCopilotAgent.apk' $url $manifest.AGENT_APK_SHA256
# Google SDK Platform-Tools 37.0.3 for Windows. Reject changes to the moving download URL.
$zip = Get-VerifiedArtifact $PlatformToolsZip 'platform-tools.zip' 'https://dl.google.com/android/repository/platform-tools-latest-windows.zip' '89D108360A3BF2924D3BEA837239EDACCC22FD6FF5BEFD3787C4348A9FE4F09D'
Expand-Archive -LiteralPath $zip -DestinationPath $cache -Force
foreach ($file in 'adb.exe','AdbWinApi.dll','AdbWinUsbApi.dll','NOTICE.txt','source.properties') {
    Copy-Item -LiteralPath (Join-Path $cache "platform-tools\$file") -Destination $tools -Force
}
Copy-Item -LiteralPath $apk -Destination (Join-Path $tools 'GProCopilotAgent.apk') -Force
Write-Host "Verified Agent $($manifest.AGENT_TAG) and Platform-Tools in $tools"
