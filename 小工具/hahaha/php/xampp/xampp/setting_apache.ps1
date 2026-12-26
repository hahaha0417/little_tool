# Example: .\setting_apache.ps1 -Root D:\web\web\test -Public public -Port 8080
[CmdletBinding()]
param(
    [Parameter(Position=0)]
    [Alias('ProjectPath')]
    [string]$Root,
    [Parameter(Position=1)]
    [ValidateNotNullOrEmpty()]
    [string]$Public = 'public',
    [Parameter(Position=2)]
    [ValidateRange(1,65535)]
    [int]$Port = 8080,
    [string]$AccessLog,
    [string]$ErrorLog
)

$ErrorActionPreference = 'Stop'
$httpd = Join-Path $PSScriptRoot 'apache\bin\httpd.exe'
$main = Join-Path $PSScriptRoot 'apache\conf\httpd.conf'
$vhosts = Join-Path $PSScriptRoot 'apache\conf\extra\httpd-vhosts.conf'
if ($Port -in 80,443) { throw "Port $Port is already used by XAMPP. Choose another port." }
if ([string]::IsNullOrWhiteSpace($Root)) {
    Write-Host 'Example: .\setting_apache.ps1 -Root "D:\web\web\test" -Public public -Port 8080'
    return
}
$Root = (Get-Item -LiteralPath $Root.Trim('"')).FullName
if (!(Test-Path -LiteralPath (Join-Path $Root 'artisan') -PathType Leaf)) {
    throw "Missing $Root\artisan. Select the Laravel root directory."
}
$Public = $Public.Trim('"')
if (![IO.Path]::IsPathRooted($Public)) { $Public = Join-Path $Root $Public }
$webRoot = (Get-Item -LiteralPath $Public).FullName.TrimEnd('\')
if ($webRoot -eq $Root.TrimEnd('\') -or (Test-Path -LiteralPath "$webRoot\.env")) {
    throw 'Choose a public directory that does not expose the project root or .env.'
}
foreach ($file in 'index.php','.htaccess') {
    if (!(Test-Path -LiteralPath (Join-Path $webRoot $file) -PathType Leaf)) {
        throw "Missing $webRoot\$file. Check -Public."
    }
}
if (!(Test-Path -LiteralPath "$root\vendor\autoload.php")) {
    Write-Warning "Missing vendor/autoload.php. Run composer install in $root."
}
$webRoot = $webRoot.Replace('\','/')
if ($webRoot -match '["\r\n]|\$\{') { throw 'Unsupported Apache path.' }

# Relative log paths are resolved from the Laravel project root.
function Resolve-LogPath([string]$Path, [string]$DefaultName) {
    if ([string]::IsNullOrWhiteSpace($Path)) {
        $Path = Join-Path $PSScriptRoot "apache\logs\$DefaultName"
    } else {
        $Path = $Path.Trim('"')
        if (![IO.Path]::IsPathRooted($Path)) { $Path = Join-Path $Root $Path }
    }
    $Path = [IO.Path]::GetFullPath($Path)
    if ($Path -match '["\r\n]|\$\{') { throw 'Unsupported Apache log path.' }
    if (Test-Path -LiteralPath $Path -PathType Container) { throw "Log path is a directory: $Path" }
    $directory = Split-Path -Path $Path -Parent
    New-Item -ItemType Directory -Path $directory -Force | Out-Null
    return $Path.Replace('\','/')
}
$accessLogPath = Resolve-LogPath $AccessLog 'access.log'
$errorLogPath = Resolve-LogPath $ErrorLog 'error.log'
$rotate = (Join-Path $PSScriptRoot 'apache\bin\rotatelogs.exe').Replace('\','/')
if (!(Test-Path -LiteralPath $rotate -PathType Leaf)) { throw "Missing $rotate." }
if ($rotate -match '["\r\n]|\$\{') { throw 'Unsupported rotatelogs path.' }
function Get-RotatedLogPattern([string]$Path) {
    $extension = [IO.Path]::GetExtension($Path)
    return $Path.Substring(0, $Path.Length - $extension.Length) + '-%Y-%m-%d' + $extension
}
$accessPattern = Get-RotatedLogPattern $accessLogPath
$errorPattern = Get-RotatedLogPattern $errorLogPath

$utf8 = [Text.UTF8Encoding]::new($false, $true)
$before = [IO.File]::ReadAllText($vhosts, $utf8)
# Migrate the original unkeyed block so it can coexist with other ports.
$legacyMarker = '(?ms)^# BEGIN setting_apache Laravel\r?\n(?<body>.*?)^# END setting_apache Laravel(?=\r?$)'
$beforeForUpdate = [regex]::Replace($before, $legacyMarker, {
    param($match)
    $listen = [regex]::Match($match.Groups['body'].Value, '(?m)^Listen 127\.0\.0\.1:(\d+)\s*$')
    if (!$listen.Success) { throw 'Cannot determine the port of the existing setting_apache block.' }
    $oldPort = $listen.Groups[1].Value
    return "# BEGIN setting_apache Laravel $oldPort`r`n$($match.Groups['body'].Value)# END setting_apache Laravel $oldPort"
})
$marker = "(?ms)^# BEGIN setting_apache Laravel $Port\r?\n.*?^# END setting_apache Laravel $Port(?=\r?`$)"
$block = @"
# BEGIN setting_apache Laravel $Port
Listen 127.0.0.1:$Port
<VirtualHost 127.0.0.1:$Port>
    ServerName 127.0.0.1
    CustomLog "|\`"$rotate\`" -l \`"$accessPattern\`" 86400" combined
    ErrorLog "|\`"$rotate\`" -l \`"$errorPattern\`" 86400"
    DocumentRoot "$webRoot"
    <Directory "$webRoot">
        Options FollowSymLinks
        AllowOverride FileInfo Options=Indexes,MultiViews
        DirectoryIndex index.php
        Require local
    </Directory>
</VirtualHost>
# END setting_apache Laravel $Port
"@
$block = $block -replace '\r?\n', "`r`n"
if ($beforeForUpdate -match $marker) {
    $after = $beforeForUpdate -replace $marker, $block.Replace('$','$$')
} else {
    $after = $beforeForUpdate + "`r`n" + $block + "`r`n"
}

# Apache writes some diagnostic output to stderr even on success.
function Test-ApacheConfig {
    $ErrorActionPreference = 'Continue'
    $modules = & $httpd -f $main -M 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0) { throw $modules }
    foreach ($module in 'rewrite_module','php_module','dir_module') {
        if ($modules -notmatch "\b$module\b") { throw "Apache needs $module in $main." }
    }
    $sites = & $httpd -f $main -S 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0 -or $sites -notmatch "127\.0\.0\.1:$Port\b") {
        throw "Check the Include for httpd-vhosts.conf in $main. $sites"
    }
}
if ($after -cne $before) {
    $backup = "$vhosts.$(Get-Date -Format yyyyMMdd-HHmmssfff).bak"
    Copy-Item -LiteralPath $vhosts -Destination $backup
    Write-Host "Backup: $backup"
    try {
        [IO.File]::WriteAllText($vhosts, $after, $utf8)
        Test-ApacheConfig
    } catch {
        Copy-Item -LiteralPath $backup -Destination $vhosts -Force
        throw
    }
} else {
    Test-ApacheConfig
}
$cleanupScript = Join-Path $PSScriptRoot 'cleanup_apache_logs.ps1'
$configPath = Join-Path $PSScriptRoot "apache-log-cleanup-$Port.json"
@{ Paths = @($accessLogPath, $errorLogPath) } | ConvertTo-Json | Set-Content -LiteralPath $configPath -Encoding UTF8
$taskName = "XAMPP-Apache-Log-Cleanup-$Port"
$powerShellExe = Join-Path $PSHOME 'powershell.exe'
if (!(Test-Path -LiteralPath $powerShellExe)) { $powerShellExe = (Get-Command powershell.exe -ErrorAction Stop).Source }
$action = New-ScheduledTaskAction -Execute $powerShellExe -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$cleanupScript`" -ConfigPath `"$configPath`""
$trigger = New-ScheduledTaskTrigger -Daily -At '00:05'
$principal = New-ScheduledTaskPrincipal -UserId ([Security.Principal.WindowsIdentity]::GetCurrent().Name) -LogonType Interactive
Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Principal $principal -Force | Out-Null
& $cleanupScript -ConfigPath $configPath
Write-Host "Daily log cleanup task: $taskName (runs while this Windows user is signed in)."
Write-Host "Start or restart XAMPP Apache, then visit http://127.0.0.1:$Port/"
