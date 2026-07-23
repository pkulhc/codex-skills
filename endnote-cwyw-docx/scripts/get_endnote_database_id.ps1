param(
    [Parameter(Mandatory = $true)]
    [string]$EndNoteLibraryPath
)

$ErrorActionPreference = 'Stop'

$library = [System.IO.Path]::GetFullPath($EndNoteLibraryPath)
if (-not (Test-Path -LiteralPath $library -PathType Leaf)) {
    throw "EndNote library not found: $library"
}

$dataDirectory = [System.IO.Path]::Combine(
    [System.IO.Path]::GetDirectoryName($library),
    [System.IO.Path]::GetFileNameWithoutExtension($library) + '.Data'
)
$databaseFile = [System.IO.Path]::Combine($dataDirectory, 'sdb', 'sdb.eni')
if (-not (Test-Path -LiteralPath $databaseFile -PathType Leaf)) {
    throw "EndNote database metadata not found: $databaseFile"
}

$stream = New-Object System.IO.FileStream(
    $databaseFile,
    [System.IO.FileMode]::Open,
    [System.IO.FileAccess]::Read,
    [System.IO.FileShare]::ReadWrite
)
try {
    $bytes = New-Object byte[] $stream.Length
    [void]$stream.Read($bytes, 0, $bytes.Length)
}
finally {
    $stream.Dispose()
}

$text = [System.Text.Encoding]::UTF8.GetString($bytes)
$candidates = @(
    [regex]::Matches($text, '(?<![a-z0-9])[a-z0-9]{36}(?![a-z0-9])') |
        ForEach-Object { $_.Value } |
        Sort-Object -Unique
)

if ($candidates.Count -ne 1) {
    throw "Expected exactly one 36-character EndNote database ID in $databaseFile; found $($candidates.Count)."
}

$candidates[0]
