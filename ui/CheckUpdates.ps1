param(
    [Parameter(Mandatory = $true)][string]$RootDir,
    [Parameter(Mandatory = $true)][string]$ResultPath,
    [switch]$Manual
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$result = [ordered]@{
    Ok = $false
    Manual = [bool]$Manual
    LocalVersion = $null
    RemoteVersion = $null
    IsNewer = $false
    ReleaseUrl = $null
    Error = $null
}

try {
    $root = [IO.Path]::GetFullPath($RootDir)
    $serviceFile = Join-Path $root 'service.bat'
    if (-not (Test-Path -LiteralPath $serviceFile)) {
        throw 'Не найден service.bat в папке приложения.'
    }

    $serviceText = [IO.File]::ReadAllText($serviceFile)
    if ($serviceText -notmatch '(?im)^\s*set\s+"LOCAL_VERSION=([^"]+)"') {
        throw 'Не удалось определить локальную версию из service.bat.'
    }

    $localVersionText = $matches[1].Trim()
    $localVersion = [Version]$localVersionText.TrimStart('v')

    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $headers = @{
        'User-Agent' = 'Zapret-Control-Center'
        'Accept' = 'application/vnd.github+json'
    }
    $release = Invoke-RestMethod -Uri 'https://api.github.com/repos/Flowseal/zapret-discord-youtube/releases/latest' -Headers $headers -TimeoutSec 20 -ErrorAction Stop
    $remoteVersionText = ([string]$release.tag_name).Trim().TrimStart('v')
    if ([string]::IsNullOrWhiteSpace($remoteVersionText)) {
        throw 'GitHub не вернул номер последнего релиза.'
    }
    $remoteVersion = [Version]$remoteVersionText

    $result.Ok = $true
    $result.LocalVersion = $localVersionText
    $result.RemoteVersion = $remoteVersionText
    $result.IsNewer = ($remoteVersion -gt $localVersion)
    $result.ReleaseUrl = [string]$release.html_url
} catch {
    $result.Ok = $false
    $result.Error = $_.Exception.Message
}

$directory = Split-Path -Parent $ResultPath
if (-not (Test-Path -LiteralPath $directory)) {
    New-Item -ItemType Directory -Path $directory -Force | Out-Null
}
$tempPath = $ResultPath + '.tmp'
$json = ConvertTo-Json -InputObject $result -Depth 4 -Compress
[IO.File]::WriteAllText($tempPath, $json, (New-Object System.Text.UTF8Encoding($false)))
Move-Item -LiteralPath $tempPath -Destination $ResultPath -Force

if ($result.Ok) { exit 0 }
exit 1
