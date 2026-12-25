$ErrorActionPreference = 'Stop'
$php = Join-Path $PSScriptRoot 'php\php.exe'
$ini = Join-Path $PSScriptRoot 'php\php.ini'
$ext = Join-Path $PSScriptRoot 'php\ext'

# Preserve the original bytes of comments and paths in this XAMPP php.ini.
$encoding = [Text.Encoding]::GetEncoding(28591)
$original = [IO.File]::ReadAllText($ini, $encoding)
$config = $original
$nl = if ($config.Contains("`r`n")) { "`r`n" } else { "`n" }

function Set-IniValue([string]$Name, [string]$Value) {
    $pattern = '(?im)^[ \t]*;?[ \t]*' + [regex]::Escape($Name) + '[ \t]*=[^\r\n]*'
    if ($script:config -match $pattern) {
        $script:config = $script:config -replace $pattern, "$Name=$Value"
    } else {
        $script:config += "$nl$Name=$Value$nl"
    }
}

$info = (& $php -n -i) -join "`n"
if ($info -notmatch '(?m)^PHP Version => (\d+\.\d+)\.') { throw 'Cannot identify PHP version.' }
$version = $Matches[1]
if ($info -notmatch '(?m)^PHP Extension Build => API\d+,(N?TS),(VS\d+)$') { throw 'Unknown PHP build.' }
$build = "$version-$($Matches[1])-$($Matches[2])".ToLowerInvariant()
if ($info -notmatch '(?m)^Architecture => x64$') { throw 'Expected x64 PHP.' }
$build += '-x86_64'
Write-Host "PHP build: $build"

Set-IniValue 'opcache.enable' '1'
Set-IniValue 'opcache.enable_cli' '1'
if ((& $php -n -m) -notcontains 'Zend OPcache' -and $config -notmatch '(?im)^\s*zend_extension\s*=.*opcache') {
    if (!(Test-Path -LiteralPath "$ext\php_opcache.dll")) { throw 'Missing php_opcache.dll' }
    $config += $nl + 'zend_extension="php_opcache.dll"' + $nl
}

function Test-XdebugDll([string]$Path) {
    $modules = & $php -n -d "zend_extension=$Path" -m
    return ($LASTEXITCODE -eq 0 -and $modules -contains 'xdebug')
}

$hasXdebug = (& $php -c $ini -m) -contains 'xdebug'
if (!$hasXdebug) {
    $dll = Get-ChildItem -LiteralPath $ext -Filter 'php_xdebug*.dll' -File |
        Where-Object { Test-XdebugDll $_.FullName } | Select-Object -First 1
    if (!$dll) {
        $page = Invoke-WebRequest -UseBasicParsing -Uri 'https://xdebug.org/download' -TimeoutSec 30
        $pattern = '^/files/php_xdebug-\d+\.\d+\.\d+-' + [regex]::Escape($build) + '\.dll$'
        $link = $page.Links.href | Where-Object { $_ -match $pattern } | Select-Object -First 1
        if ($link) {
            $path = Join-Path $ext ([IO.Path]::GetFileName($link))
            $temp = Join-Path $ext ("download-" + [guid]::NewGuid() + ".dll")
            try {
                Write-Host "Downloading https://xdebug.org$link"
                Invoke-WebRequest -UseBasicParsing -Uri "https://xdebug.org$link" -OutFile $temp -TimeoutSec 60
                if (!(Test-XdebugDll $temp)) { throw 'Downloaded DLL failed the PHP load test.' }
                Move-Item -LiteralPath $temp -Destination $path -Force
                $dll = Get-Item -LiteralPath $path
            } finally {
                if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp }
            }
        }
    }
    if ($dll) {
        $config = $config -replace '(?im)^([ \t]*zend_extension[ \t]*=[^\r\n;]*xdebug[^\r\n]*)', ';$1'
        $config += "$nl[Xdebug]$nl" + 'zend_extension="' + $dll.Name + '"' + $nl
        $hasXdebug = $true
    }
}
if ($hasXdebug) {
    Set-IniValue 'xdebug.mode' 'develop,debug'
    Set-IniValue 'xdebug.start_with_request' 'trigger'
}

$backup = $null
if ($config -cne $original) {
    $backup = "$ini.$(Get-Date -Format yyyyMMdd-HHmmssfff).bak"
    Copy-Item -LiteralPath $ini -Destination $backup
    Write-Host "Backup saved to $backup"
}
try {
    if ($backup) { [IO.File]::WriteAllText($ini, $config, $encoding) }
    & $php -c $ini -r 'exit(opcache_get_status(false) ? 0 : 1);'
    if ($LASTEXITCODE -ne 0) { throw 'OPcache verification failed.' }
    if ($hasXdebug) {
        & $php -c $ini --ri xdebug | Select-String '^Version =>|Step Debugger'
        if ($LASTEXITCODE -ne 0) { throw 'Xdebug verification failed.' }
    }
} catch {
    if ($backup) { Copy-Item -LiteralPath $backup -Destination $ini -Force }
    throw
}
Write-Host 'OPcache enabled. Restart Apache to apply php.ini changes.'
if (!$hasXdebug) {
    Write-Warning "No stable Xdebug DLL available for $build."
    exit 1
}
