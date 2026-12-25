$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$php = Join-Path $PSScriptRoot 'php\php.exe'
$ini = Join-Path $PSScriptRoot 'php\php.ini'
$ext = Join-Path $PSScriptRoot 'php\ext'
$dll = Join-Path $ext 'php_redis.dll'
$base = 'https://windows.php.net/downloads/pecl/releases/redis/'

if (!(Test-Path -LiteralPath $php) -or !(Test-Path -LiteralPath $ini) -or !(Test-Path -LiteralPath $ext)) {
    throw 'PHP executable, php.ini, or extension directory is missing.'
}
$info = (& $php -n -i) -join "`n"
if ($LASTEXITCODE -ne 0 -or $info -notmatch '(?m)^PHP Version => (\d+\.\d+)\.') { throw 'Cannot identify PHP version.' }
$version = $Matches[1]
if ($info -notmatch '(?m)^PHP Extension Build => API\d+,(N?TS),(VS\d+)\s*$') { throw 'Cannot identify PHP build.' }
$thread = $Matches[1].ToLowerInvariant()
$compiler = $Matches[2].ToLowerInvariant()
if ($info -notmatch '(?m)^Architecture => (x64|x86)\s*$') { throw 'Unsupported PHP architecture.' }
$arch = $Matches[1].ToLowerInvariant()
Write-Host "PHP build: $version-$thread-$compiler-$arch"

function Test-Redis([string]$Path) {
    $output = & $php -n -d "extension=$Path" -r 'exit(extension_loaded("redis") ? 0 : 1);' 2>&1
    return ($LASTEXITCODE -eq 0)
}

$temp = Join-Path $ext ('redis-temp-' + [guid]::NewGuid().ToString('N'))
$backupDll = $null
$backupIni = $null
$changedDll = $false
try {
    if (!(Test-Path -LiteralPath $dll) -or !(Test-Redis $dll)) {
        New-Item -ItemType Directory -Path $temp | Out-Null
        $page = Invoke-WebRequest -UseBasicParsing -Uri $base -TimeoutSec 30
        $versions = @($page.Links.href | Where-Object { $_ -match '^\d+\.\d+\.\d+/$' } | ForEach-Object { [version]($_.TrimEnd('/')) } | Sort-Object -Descending)
        $found = $false
        foreach ($release in $versions) {
            $filename = "php_redis-$release-$version-$thread-$compiler-$arch.zip"
            $releaseUrl = "$base$release/"
            $listing = Invoke-WebRequest -UseBasicParsing -Uri $releaseUrl -TimeoutSec 30
            if ($listing.Links.href -notcontains $filename) { continue }
            $zip = Join-Path $temp $filename
            Write-Host "Downloading $releaseUrl$filename"
            Invoke-WebRequest -UseBasicParsing -Uri "$releaseUrl$filename" -OutFile $zip -TimeoutSec 120
            $unpacked = Join-Path $temp 'unpacked'
            Expand-Archive -LiteralPath $zip -DestinationPath $unpacked -Force
            $candidate = Join-Path $unpacked 'php_redis.dll'
            if ((Test-Path -LiteralPath $candidate) -and (Test-Redis $candidate)) { $found = $true; break }
            Remove-Item -LiteralPath $unpacked -Recurse -Force
        }
        if (!$found) { throw "No loadable stable Redis extension found for $version-$thread-$compiler-$arch." }
        if (Test-Path -LiteralPath $dll) {
            $backupDll = "$dll.$(Get-Date -Format yyyyMMdd-HHmmssfff).bak"
            Copy-Item -LiteralPath $dll -Destination $backupDll
        }
        Copy-Item -LiteralPath $candidate -Destination $dll -Force
        $changedDll = $true
    } else { Write-Host 'Existing Redis DLL is compatible.' }

    $encoding = [Text.Encoding]::GetEncoding(28591)
    $original = [IO.File]::ReadAllText($ini, $encoding)
    $nl = if ($original.Contains("`r`n")) { "`r`n" } else { "`n" }
    # Disable existing Redis extension directives, including paths and commented examples.
    $pattern = '(?im)^[ \t]*;?[ \t]*extension[ \t]*=[ \t]*["'']?[^\r\n;"'']*?(?:php_)?redis(?:\.dll)?["'']?[ \t]*(?:;[^\r\n]*)?(?=\r?$)'
    $config = [regex]::Replace($original, $pattern, { param($m) '; ' + $m.Value.TrimStart(' ', "`t", ';') })
    $config += $nl + 'extension="' + $dll + '"' + $nl
    # Avoid rewriting php.ini on subsequent runs.
    $active = [regex]::Matches($original, '(?im)^[ \t]*extension[ \t]*=[^\r\n;]*redis(?:\.dll)?["'']?[ \t]*(?=\r?$)')
    if ($active.Count -eq 1 -and $active[0].Value.Trim() -eq ('extension="' + $dll + '"')) { $config = $original }
    if ($config -cne $original) {
        $backupIni = "$ini.$(Get-Date -Format yyyyMMdd-HHmmssfff).bak"
        Copy-Item -LiteralPath $ini -Destination $backupIni
        [IO.File]::WriteAllText($ini, $config, $encoding)
        Write-Host "php.ini backup: $backupIni"
    }
    & $php -c $ini -r 'exit(extension_loaded("redis") ? 0 : 1);'
    if ($LASTEXITCODE -ne 0) { throw 'Redis verification with php.ini failed.' }
    & $php -c $ini --ri redis | Select-String '^Redis Support|^Redis Version'
    Write-Host 'Redis enabled. Restart Apache to apply php.ini changes.'
} catch {
    if ($backupIni) { Copy-Item -LiteralPath $backupIni -Destination $ini -Force }
    if ($changedDll) {
        if ($backupDll) { Copy-Item -LiteralPath $backupDll -Destination $dll -Force }
        elseif (Test-Path -LiteralPath $dll) { Remove-Item -LiteralPath $dll -Force }
    }
    throw
} finally {
    if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Recurse -Force }
}
