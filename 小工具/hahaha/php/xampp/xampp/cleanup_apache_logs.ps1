[CmdletBinding(DefaultParameterSetName = 'Directory')]
param(
    [Parameter(Mandatory, Position = 0, ParameterSetName = 'Directory')]
    [Alias('Path')]
    [string]$Directory,
    [Parameter(Mandatory, ParameterSetName = 'Config')]
    [string]$ConfigPath
)

$ErrorActionPreference = 'Stop'
if ($PSCmdlet.ParameterSetName -eq 'Config') {
    $paths = (Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json).Paths
} else {
    $directoryPath = (Get-Item -LiteralPath $Directory -ErrorAction Stop)
    if (!$directoryPath.PSIsContainer) { throw "Not a directory: $Directory" }
    $paths = @((Join-Path $directoryPath.FullName 'access.log'), (Join-Path $directoryPath.FullName 'error.log'))
}
$cutoff = (Get-Date).Date.AddDays(-30)
foreach ($path in $paths) {
    $directory = [IO.Path]::GetDirectoryName($path)
    $extension = [IO.Path]::GetExtension($path)
    $prefix = [IO.Path]::GetFileNameWithoutExtension($path)
    $pattern = '^' + [regex]::Escape($prefix) + '-(\d{4}-\d{2}-\d{2})' + [regex]::Escape($extension) + '$'
    if (!(Test-Path -LiteralPath $directory -PathType Container)) { continue }
    $childOptions = @{ LiteralPath = $directory; File = $true }
    if ($PSCmdlet.ParameterSetName -eq 'Directory') { $childOptions.Recurse = $true }
    foreach ($file in Get-ChildItem @childOptions) {
        if ($file.Name -notmatch $pattern) { continue }
        $date = [datetime]::MinValue
        if ([datetime]::TryParseExact($Matches[1], 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$date) -and $date -lt $cutoff) {
            Remove-Item -LiteralPath $file.FullName -ErrorAction Stop
        }
    }
}
