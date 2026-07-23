param(
    [Parameter(Mandatory = $true)]
    [string]$DocxPath,
    [int]$ExpectedCitationFields = -1,
    [int]$ExpectedUniqueRecords = -1
)

$ErrorActionPreference = 'Stop'

$rawLines = & officecli raw $DocxPath /document
if ($LASTEXITCODE -ne 0) {
    throw "officecli raw failed with exit code $LASTEXITCODE"
}
$raw = $rawLines -join "`n"

$citationFields = ([regex]::Matches($raw, 'ADDIN EN\.CITE')).Count
$bibliographyFields = ([regex]::Matches($raw, 'ADDIN EN\.REFLIST')).Count
$fieldBegin = ([regex]::Matches($raw, 'w:fldCharType="begin"')).Count
$fieldSeparate = ([regex]::Matches($raw, 'w:fldCharType="separate"')).Count
$fieldEnd = ([regex]::Matches($raw, 'w:fldCharType="end"')).Count
$recordNumbers = @(
    [regex]::Matches($raw, '&lt;RecNum&gt;(\d+)&lt;/RecNum&gt;') |
        ForEach-Object { [int]$_.Groups[1].Value }
)
$uniqueRecords = @($recordNumbers | Sort-Object -Unique)
$databaseIds = @(
    [regex]::Matches($raw, 'db-id="([^"]+)"') |
        ForEach-Object { $_.Groups[1].Value } |
        Sort-Object -Unique
)
$temporaryCitations = ([regex]::Matches($raw, '\{[^{}]+,\s*\d{4}[a-z]?\s+#\d+\}')).Count
$invalidXmlPrefixes = ([regex]::Matches($raw, 'd\d+p\d+:space|XML/1998/namespace')).Count

$checks = [ordered]@{
    has_expected_citation_fields = ($ExpectedCitationFields -lt 0 -or $citationFields -eq $ExpectedCitationFields)
    has_one_bibliography_field = ($bibliographyFields -eq 1)
    field_counts_balanced = ($fieldBegin -eq $fieldSeparate -and $fieldSeparate -eq $fieldEnd)
    field_total_matches = ($fieldBegin -eq ($citationFields + $bibliographyFields))
    has_expected_unique_records = ($ExpectedUniqueRecords -lt 0 -or $uniqueRecords.Count -eq $ExpectedUniqueRecords)
    has_one_database_id = ($databaseIds.Count -eq 1)
    has_no_temporary_citations = ($temporaryCitations -eq 0)
    has_no_invalid_xml_prefixes = ($invalidXmlPrefixes -eq 0)
}

$result = [ordered]@{
    all_checks_pass = (@($checks.Values | Where-Object { -not $_ }).Count -eq 0)
    checks = $checks
    citation_fields = $citationFields
    bibliography_fields = $bibliographyFields
    field_begin = $fieldBegin
    field_separate = $fieldSeparate
    field_end = $fieldEnd
    traveling_record_occurrences = $recordNumbers.Count
    unique_record_numbers = ($uniqueRecords -join ',')
    database_ids = ($databaseIds -join ',')
    temporary_citations = $temporaryCitations
    invalid_xml_prefixes = $invalidXmlPrefixes
}

$result | ConvertTo-Json -Depth 5

if (-not $result.all_checks_pass) {
    exit 2
}
