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
    $targetEnv = Join-Path (Join-Path $envRoot $relativePath) '.env'
    $projectEnv = Join-Path $PSScriptRoot '.env'
    if (-not (Test-Path -LiteralPath $targetEnv -PathType Leaf)) { throw 'External .env not found.' }
    $item = Get-Item -LiteralPath $projectEnv -Force -ErrorAction SilentlyContinue
    if ($item -and $item.LinkType -ne 'SymbolicLink') { throw 'Project .env is not a symbolic link; it will not be overwritten.' }
    $linkTarget = $null
    if ($item) {
        $linkTarget = $item.Target
        Remove-Item -LiteralPath $projectEnv -Force
    }
    try { Copy-Item -LiteralPath $targetEnv -Destination $projectEnv -ErrorAction Stop }
    catch {
        if ($item -and -not (Test-Path -LiteralPath $projectEnv)) {
            try { New-Item -ItemType SymbolicLink -Path $projectEnv -Target $linkTarget | Out-Null }
            catch { Write-Host ('Could not restore link: ' + $_.Exception.Message) -ForegroundColor Red }
        }
        throw
    }
    Write-Host 'Done. Project .env restored from the external file. The external file remains unchanged.'
} catch { Write-Host ('Error: ' + $_.Exception.Message) -ForegroundColor Red }
Read-Host 'Press Enter to close'
