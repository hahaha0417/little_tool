[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [string]$Path
)

try {
    Set-Location -LiteralPath $PSScriptRoot -ErrorAction Stop
    if (-not $Path) { $Path = Join-Path $PSScriptRoot ("access-{0}.log" -f (Get-Date -Format 'yyyy-MM-dd')) }
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "Log file not found: $Path"
    }
    Get-Content -LiteralPath $Path -Tail 50 -Wait -ErrorAction Stop
} catch {
    Write-Host $_.Exception.Message -ForegroundColor Red
}
