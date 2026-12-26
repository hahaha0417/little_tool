$ErrorActionPreference = 'Stop'
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($identity)
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Start-Process powershell.exe -Verb RunAs -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $PSCommandPath + '"')
    exit
}

try {
    $appRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
    if ((Split-Path $appRoot -Leaf) -ne 'web') { throw 'Expected this script under web\<project>\<folder>.' }
    $envRoot = Join-Path (Split-Path $appRoot -Parent) 'env'
    $relativePath = $PSScriptRoot.Substring($appRoot.Length).TrimStart([char[]]'\/')
    $targetDir = Join-Path $envRoot $relativePath
    $projectEnv = Join-Path $PSScriptRoot '.env'
    $targetEnv = Join-Path $targetDir '.env'
    $item = Get-Item -LiteralPath $projectEnv -Force -ErrorAction SilentlyContinue
    if ($item -and $item.LinkType) { throw 'A link already exists at the project .env path.' }
    New-Item -ItemType Directory -Path $targetDir -Force | Out-Null
    if (-not $item -or $item.PSIsContainer) { throw 'Project .env file not found.' }
    $backupEnv = Join-Path $PSScriptRoot '.env.backup'
    $backupItem = Get-Item -LiteralPath $backupEnv -Force -ErrorAction SilentlyContinue
    $targetItem = Get-Item -LiteralPath $targetEnv -Force -ErrorAction SilentlyContinue
    if (($backupItem -and ($backupItem.LinkType -or $backupItem.PSIsContainer)) -or ($targetItem -and ($targetItem.LinkType -or $targetItem.PSIsContainer))) { throw 'Backup or external .env is a link or directory; refusing to overwrite.' }
    Copy-Item -LiteralPath $projectEnv -Destination $backupEnv -Force
    Copy-Item -LiteralPath $projectEnv -Destination $targetEnv -Force
    Remove-Item -LiteralPath $projectEnv -Force
    try { New-Item -ItemType SymbolicLink -Path $projectEnv -Target $targetEnv -ErrorAction Stop | Out-Null }
    catch { Copy-Item -LiteralPath $backupEnv -Destination $projectEnv -Force; throw }
    Write-Host "Done. Project .env links to: $targetEnv"
} catch { Write-Host ('Error: ' + $_.Exception.Message) -ForegroundColor Red }
Read-Host 'Press Enter to close'
