param(
    [Parameter(Mandatory = $true)]
    [string]$DocxPath,
    [Parameter(Mandatory = $true)]
    [string]$EndNoteXmlPath,
    [Parameter(Mandatory = $true)]
    [string]$CitationMapPath,
    [string]$EndNoteLibraryPath,
    [string]$DatabaseId,
    [string]$BackupPath
)

$ErrorActionPreference = 'Stop'

$wNs = 'http://schemas.openxmlformats.org/wordprocessingml/2006/main'
$w14Ns = 'http://schemas.microsoft.com/office/word/2010/wordml'
$xmlNs = 'http://www.w3.org/XML/1998/namespace'
$timestamp = [int64]([DateTime]::UtcNow - [DateTime]'1970-01-01').TotalSeconds

function Resolve-FullPath {
    param([string]$Path)
    return [System.IO.Path]::GetFullPath($Path)
}

function Assert-InputFile {
    param(
        [string]$Path,
        [string]$Label
    )
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "$Label not found: $Path"
    }
}

$DocxPath = Resolve-FullPath $DocxPath
$EndNoteXmlPath = Resolve-FullPath $EndNoteXmlPath
$CitationMapPath = Resolve-FullPath $CitationMapPath
Assert-InputFile $DocxPath 'DOCX'
Assert-InputFile $EndNoteXmlPath 'EndNote XML'
Assert-InputFile $CitationMapPath 'Citation map'

if ([System.IO.Path]::GetExtension($DocxPath) -ne '.docx') {
    throw "Target must be a .docx file: $DocxPath"
}

if ([string]::IsNullOrWhiteSpace($DatabaseId)) {
    if ([string]::IsNullOrWhiteSpace($EndNoteLibraryPath)) {
        throw 'Provide EndNoteLibraryPath or DatabaseId.'
    }
    $extractor = Join-Path $PSScriptRoot 'get_endnote_database_id.ps1'
    $DatabaseId = (& $extractor -EndNoteLibraryPath $EndNoteLibraryPath | Select-Object -Last 1).Trim()
}
if ($DatabaseId -notmatch '^[a-z0-9]{36}$') {
    throw "EndNote database ID must contain 36 lowercase letters/digits: $DatabaseId"
}

$workspaceTemp = Join-Path (Get-Location).Path 'Codex_temp'
if (-not (Test-Path -LiteralPath $workspaceTemp -PathType Container)) {
    [void](New-Item -ItemType Directory -Path $workspaceTemp)
}
if ([string]::IsNullOrWhiteSpace($BackupPath)) {
    $baseName = [System.IO.Path]::GetFileNameWithoutExtension($DocxPath)
    $backupName = '{0}_before_EndNote_{1}.docx' -f $baseName, (Get-Date -Format 'yyyyMMdd_HHmmss')
    $BackupPath = Join-Path $workspaceTemp $backupName
}
else {
    $BackupPath = Resolve-FullPath $BackupPath
    $backupDirectory = [System.IO.Path]::GetDirectoryName($BackupPath)
    if (-not (Test-Path -LiteralPath $backupDirectory -PathType Container)) {
        [void](New-Item -ItemType Directory -Path $backupDirectory)
    }
}
Copy-Item -LiteralPath $DocxPath -Destination $BackupPath -Force

$rawLines = & officecli raw $DocxPath /document
if ($LASTEXITCODE -ne 0) {
    throw "officecli raw failed with exit code $LASTEXITCODE"
}
$raw = $rawLines -join "`n"
if ($raw -match 'ADDIN EN\.(?:CITE|REFLIST)') {
    throw 'The target already contains EndNote fields. Validate or update it instead of inserting a second field layer.'
}

$word = New-Object System.Xml.XmlDocument
$word.PreserveWhitespace = $true
$word.LoadXml($raw)

$ns = New-Object System.Xml.XmlNamespaceManager($word.NameTable)
$ns.AddNamespace('w', $wNs)
$ns.AddNamespace('w14', $w14Ns)

[xml]$endnoteSource = Get-Content -LiteralPath $EndNoteXmlPath -Raw -Encoding UTF8
$records = @{}
foreach ($record in @($endnoteSource.xml.records.record)) {
    $number = [int]$record.'rec-number'
    if ($records.ContainsKey($number)) {
        throw "Duplicate EndNote record number: $number"
    }
    $records[$number] = $record
}
if ($records.Count -eq 0) {
    throw 'No <record> elements found under <xml><records> in the EndNote XML.'
}

$map = Get-Content -LiteralPath $CitationMapPath -Raw -Encoding UTF8 | ConvertFrom-Json
$citationItems = @($map.citations)
if ($citationItems.Count -eq 0) {
    throw 'Citation map contains no citation items.'
}
if ($null -eq $map.bibliography) {
    throw 'Citation map contains no bibliography configuration.'
}

function New-WElement {
    param(
        [System.Xml.XmlDocument]$Document,
        [string]$LocalName
    )
    return $Document.CreateElement('w', $LocalName, $wNs)
}

function Get-OfficeCliXml {
    param([System.Xml.XmlNode]$Node)
    $serialized = $Node.OuterXml
    $serialized = [regex]::Replace(
        $serialized,
        '\s+xmlns:d\d+p\d+="http://www\.w3\.org/XML/1998/namespace"',
        ''
    )
    $serialized = [regex]::Replace($serialized, '\bd\d+p\d+:space=', 'xml:space=')
    return $serialized
}

function Get-ParagraphText {
    param([System.Xml.XmlElement]$Paragraph)
    $parts = @()
    foreach ($node in $Paragraph.SelectNodes('.//w:t', $ns)) {
        $parts += $node.InnerText
    }
    return ($parts -join '')
}

function Resolve-CitationParagraph {
    param($CitationItem)

    $paragraphId = [string]$CitationItem.paragraphId
    $paragraphContains = [string]$CitationItem.paragraphContains
    $hasId = -not [string]::IsNullOrWhiteSpace($paragraphId)
    $hasText = -not [string]::IsNullOrWhiteSpace($paragraphContains)
    if ($hasId -eq $hasText) {
        throw 'Each citation item must provide exactly one of paragraphId or paragraphContains.'
    }

    if ($hasId) {
        $paragraph = $word.SelectSingleNode("//w:p[@w14:paraId='$paragraphId']", $ns)
        if ($null -eq $paragraph) {
            throw "Paragraph ID not found: $paragraphId"
        }
        return $paragraph
    }

    $matches = @()
    foreach ($paragraph in @($word.SelectNodes('/w:document/w:body/w:p', $ns))) {
        if ((Get-ParagraphText $paragraph).Contains($paragraphContains)) {
            $matches += $paragraph
        }
    }
    if ($matches.Count -ne 1) {
        throw "paragraphContains must match exactly one paragraph; '$paragraphContains' matched $($matches.Count)."
    }
    return $matches[0]
}

function Get-AuthorDisplay {
    param($Record)
    $authors = @($Record.contributors.authors.author)
    if ($authors.Count -eq 0) {
        return 'Anonymous'
    }
    $first = [string]$authors[0]
    if ([string]::IsNullOrWhiteSpace($first)) {
        return 'Anonymous'
    }
    if ($first -like '*,*') {
        return ($first.Split(',')[0]).Trim()
    }
    $tokens = $first.Trim().Split(' ')
    return $tokens[$tokens.Count - 1]
}

function Get-TravelingRecordXml {
    param(
        $SourceRecord,
        [string]$DbId
    )

    $recordDoc = New-Object System.Xml.XmlDocument
    $recordDoc.PreserveWhitespace = $false
    $recordDoc.LoadXml($SourceRecord.OuterXml)
    $root = $recordDoc.DocumentElement

    foreach ($name in @('database', 'source-app')) {
        $node = $root.SelectSingleNode("./$name")
        if ($null -ne $node) {
            [void]$root.RemoveChild($node)
        }
    }

    $key = $root.SelectSingleNode('./foreign-keys/key')
    if ($null -eq $key) {
        $foreignKeys = $recordDoc.CreateElement('foreign-keys')
        $key = $recordDoc.CreateElement('key')
        [void]$foreignKeys.AppendChild($key)
        $recNumberNode = $root.SelectSingleNode('./rec-number')
        if ($null -eq $recNumberNode) {
            throw 'EndNote record is missing <rec-number>.'
        }
        [void]$root.InsertAfter($foreignKeys, $recNumberNode)
    }
    [void]$key.SetAttribute('app', 'EN')
    [void]$key.SetAttribute('db-id', $DbId)
    [void]$key.SetAttribute('timestamp', [string]$timestamp)
    $key.InnerText = [string]$root.SelectSingleNode('./rec-number').InnerText

    return $root.OuterXml
}

function New-EndNoteInstruction {
    param(
        [int[]]$RecordNumbers,
        [string]$DisplayText
    )

    $builder = New-Object System.Text.StringBuilder
    [void]$builder.Append('<EndNote>')
    for ($i = 0; $i -lt $RecordNumbers.Count; $i++) {
        $number = $RecordNumbers[$i]
        if (-not $records.ContainsKey($number)) {
            throw "Citation map refers to missing EndNote record number $number."
        }
        $record = $records[$number]
        [void]$builder.Append('<Cite><Author>')
        [void]$builder.Append([System.Security.SecurityElement]::Escape((Get-AuthorDisplay $record)))
        [void]$builder.Append('</Author><Year>')
        [void]$builder.Append([System.Security.SecurityElement]::Escape([string]$record.dates.year))
        [void]$builder.Append('</Year><RecNum>')
        [void]$builder.Append($number)
        [void]$builder.Append('</RecNum>')
        if ($i -eq 0) {
            [void]$builder.Append('<DisplayText>')
            [void]$builder.Append([System.Security.SecurityElement]::Escape($DisplayText))
            [void]$builder.Append('</DisplayText>')
        }
        [void]$builder.Append((Get-TravelingRecordXml -SourceRecord $record -DbId $DatabaseId))
        [void]$builder.Append('</Cite>')
    }
    [void]$builder.Append('</EndNote>')
    return $builder.ToString()
}

function New-FieldRuns {
    param(
        [string]$FieldType,
        [string]$Instruction,
        [AllowNull()]
        [string]$ResultText
    )

    $runs = New-Object System.Collections.Generic.List[System.Xml.XmlElement]

    $beginRun = New-WElement $word 'r'
    $begin = New-WElement $word 'fldChar'
    [void]$begin.SetAttribute('fldCharType', $wNs, 'begin')
    [void]$beginRun.AppendChild($begin)
    $runs.Add($beginRun)

    $instructionRun = New-WElement $word 'r'
    $instructionText = New-WElement $word 'instrText'
    [void]$instructionText.SetAttribute('space', $xmlNs, 'preserve')
    $instructionText.InnerText = " ADDIN $FieldType $Instruction"
    [void]$instructionRun.AppendChild($instructionText)
    $runs.Add($instructionRun)

    $separateRun = New-WElement $word 'r'
    $separate = New-WElement $word 'fldChar'
    [void]$separate.SetAttribute('fldCharType', $wNs, 'separate')
    [void]$separateRun.AppendChild($separate)
    $runs.Add($separateRun)

    if ($null -ne $ResultText) {
        $resultRun = New-WElement $word 'r'
        $resultProperties = New-WElement $word 'rPr'
        $noProof = New-WElement $word 'noProof'
        [void]$resultProperties.AppendChild($noProof)
        [void]$resultRun.AppendChild($resultProperties)
        $result = New-WElement $word 't'
        $result.InnerText = $ResultText
        [void]$resultRun.AppendChild($result)
        $runs.Add($resultRun)
    }

    $endRun = New-WElement $word 'r'
    $end = New-WElement $word 'fldChar'
    [void]$end.SetAttribute('fldCharType', $wNs, 'end')
    [void]$endRun.AppendChild($end)
    $runs.Add($endRun)

    return $runs
}

function New-EndFieldRun {
    $run = New-WElement $word 'r'
    $end = New-WElement $word 'fldChar'
    [void]$end.SetAttribute('fldCharType', $wNs, 'end')
    [void]$run.AppendChild($end)
    return $run
}

function Insert-EndNoteCitation {
    param(
        [System.Xml.XmlElement]$Paragraph,
        [string]$Marker,
        [int[]]$RecordNumbers
    )

    if ([string]::IsNullOrWhiteSpace($Marker)) {
        throw 'Citation marker cannot be empty.'
    }
    if ($RecordNumbers.Count -eq 0) {
        throw "Citation marker $Marker has no record numbers."
    }

    $targetText = $null
    foreach ($textNode in @($Paragraph.SelectNodes('.//w:t', $ns))) {
        if ($textNode.InnerText.Contains($Marker)) {
            $targetText = $textNode
            break
        }
    }
    if ($null -eq $targetText) {
        throw "Citation marker '$Marker' was not found in a single text run in: $(Get-ParagraphText $Paragraph)"
    }

    $run = $targetText.ParentNode
    $pieces = $targetText.InnerText.Split(@($Marker), 2, [System.StringSplitOptions]::None)
    $prefix = $pieces[0]
    $suffix = $pieces[1]

    if ($prefix.Length -gt 0) {
        $prefixRun = $run.CloneNode($true)
        $prefixText = $prefixRun.SelectSingleNode('.//w:t', $ns)
        $prefixText.InnerText = $prefix
        [void]$prefixText.SetAttribute('space', $xmlNs, 'preserve')
        [void]$run.ParentNode.InsertBefore($prefixRun, $run)
    }

    $instruction = New-EndNoteInstruction -RecordNumbers $RecordNumbers -DisplayText $Marker
    foreach ($fieldRun in (New-FieldRuns -FieldType 'EN.CITE' -Instruction $instruction -ResultText $Marker)) {
        [void]$run.ParentNode.InsertBefore($fieldRun, $run)
    }

    if ($suffix.Length -gt 0) {
        $suffixRun = $run.CloneNode($true)
        $suffixText = $suffixRun.SelectSingleNode('.//w:t', $ns)
        $suffixText.InnerText = $suffix
        [void]$suffixText.SetAttribute('space', $xmlNs, 'preserve')
        [void]$run.ParentNode.InsertBefore($suffixRun, $run)
    }
    [void]$run.ParentNode.RemoveChild($run)
}

$changedParagraphs = @{}
$mappedRecordOccurrences = 0
$mappedRecordNumbers = New-Object System.Collections.Generic.List[int]
foreach ($item in $citationItems) {
    $paragraph = Resolve-CitationParagraph $item
    $numbers = @($item.recordNumbers | ForEach-Object { [int]$_ })
    Insert-EndNoteCitation -Paragraph $paragraph -Marker ([string]$item.marker) -RecordNumbers $numbers
    $paraId = $paragraph.GetAttribute('paraId', $w14Ns)
    if ([string]::IsNullOrWhiteSpace($paraId)) {
        throw 'Target paragraph has no w14:paraId; use officecli to assign or normalize the paragraph first.'
    }
    $changedParagraphs[$paraId] = $paragraph
    $mappedRecordOccurrences += $numbers.Count
    foreach ($number in $numbers) {
        $mappedRecordNumbers.Add($number)
    }
}

$allParagraphs = @($word.SelectNodes('/w:document/w:body/w:p', $ns))
$heading = [string]$map.bibliography.heading
$nextHeading = [string]$map.bibliography.nextHeading
$referencePattern = [string]$map.bibliography.referencePattern
if ([string]::IsNullOrWhiteSpace($referencePattern)) {
    $referencePattern = '^\d+\.\s'
}
$referencesHeadingIndex = -1
$nextHeadingIndex = -1
for ($i = 0; $i -lt $allParagraphs.Count; $i++) {
    $text = (Get-ParagraphText $allParagraphs[$i]).Trim()
    if ($text -eq $heading) {
        if ($referencesHeadingIndex -ge 0) {
            throw "Bibliography heading '$heading' is not unique."
        }
        $referencesHeadingIndex = $i
    }
    if ($referencesHeadingIndex -ge 0 -and $i -gt $referencesHeadingIndex -and $text -eq $nextHeading) {
        $nextHeadingIndex = $i
        break
    }
}
if ($referencesHeadingIndex -lt 0 -or $nextHeadingIndex -lt 0) {
    throw "Could not find bibliography boundaries '$heading' and '$nextHeading'."
}

$bibliographyParagraphs = @()
for ($i = $referencesHeadingIndex + 1; $i -lt $nextHeadingIndex; $i++) {
    $text = (Get-ParagraphText $allParagraphs[$i]).Trim()
    if ($text -match $referencePattern) {
        $bibliographyParagraphs += $allParagraphs[$i]
    }
}
if ($bibliographyParagraphs.Count -eq 0) {
    throw 'No static bibliography paragraphs matched the configured referencePattern.'
}
$expectedCount = [int]$map.bibliography.expectedCount
if ($expectedCount -gt 0 -and $bibliographyParagraphs.Count -ne $expectedCount) {
    throw "Expected $expectedCount bibliography paragraphs; found $($bibliographyParagraphs.Count)."
}

$firstBibliography = $bibliographyParagraphs[0]
$firstContent = $firstBibliography.SelectSingleNode('./w:r[1]', $ns)
if ($null -eq $firstContent) {
    throw 'The first bibliography paragraph contains no text run.'
}
foreach ($fieldRun in (New-FieldRuns -FieldType 'EN.REFLIST' -Instruction '' -ResultText $null)) {
    if ($fieldRun.SelectSingleNode('./w:fldChar[@w:fldCharType="end"]', $ns)) {
        continue
    }
    [void]$firstBibliography.InsertBefore($fieldRun, $firstContent)
}

$endFieldParagraph = New-WElement $word 'p'
[void]$endFieldParagraph.AppendChild((New-EndFieldRun))

$commands = New-Object System.Collections.Generic.List[object]
foreach ($paraId in $changedParagraphs.Keys) {
    $commands.Add([ordered]@{
        command = 'raw-set'
        part = '/document'
        xpath = "//w:p[@w14:paraId='$paraId']"
        action = 'replace'
        xml = Get-OfficeCliXml $changedParagraphs[$paraId]
    })
}

$firstBibliographyId = $firstBibliography.GetAttribute('paraId', $w14Ns)
$commands.Add([ordered]@{
    command = 'raw-set'
    part = '/document'
    xpath = "//w:p[@w14:paraId='$firstBibliographyId']"
    action = 'replace'
    xml = Get-OfficeCliXml $firstBibliography
})

$lastBibliography = $bibliographyParagraphs[$bibliographyParagraphs.Count - 1]
$lastBibliographyId = $lastBibliography.GetAttribute('paraId', $w14Ns)
$commands.Add([ordered]@{
    command = 'raw-set'
    part = '/document'
    xpath = "//w:p[@w14:paraId='$lastBibliographyId']"
    action = 'insertafter'
    xml = Get-OfficeCliXml $endFieldParagraph
})

$json = $commands | ConvertTo-Json -Depth 10 -Compress
$psi = New-Object System.Diagnostics.ProcessStartInfo
$psi.FileName = 'officecli'
$psi.Arguments = "batch `"$DocxPath`" --json --stop-on-error"
$psi.UseShellExecute = $false
$psi.RedirectStandardInput = $true
$psi.RedirectStandardOutput = $true
$psi.RedirectStandardError = $true
$psi.CreateNoWindow = $true

$process = New-Object System.Diagnostics.Process
$process.StartInfo = $psi
[void]$process.Start()
$process.StandardInput.Write($json)
$process.StandardInput.Close()
$stdout = $process.StandardOutput.ReadToEnd()
$stderr = $process.StandardError.ReadToEnd()
$process.WaitForExit()
if ($process.ExitCode -ne 0) {
    Copy-Item -LiteralPath $BackupPath -Destination $DocxPath -Force
    throw "officecli batch failed and the backup was restored: $stderr`n$stdout"
}

$validator = Join-Path $PSScriptRoot 'validate_endnote_fields.ps1'
$uniqueMappedCount = @($mappedRecordNumbers | Sort-Object -Unique).Count
$validationOutput = & $validator `
    -DocxPath $DocxPath `
    -ExpectedCitationFields $citationItems.Count `
    -ExpectedUniqueRecords $uniqueMappedCount
if ($LASTEXITCODE -ne 0) {
    throw "Field insertion completed but validation failed. Backup: $BackupPath`n$validationOutput"
}

[ordered]@{
    success = $true
    docx = $DocxPath
    backup = $BackupPath
    database_id = $DatabaseId
    citation_fields = $citationItems.Count
    mapped_record_occurrences = $mappedRecordOccurrences
    unique_mapped_records = $uniqueMappedCount
    bibliography_entries = $bibliographyParagraphs.Count
    validation = ($validationOutput -join "`n" | ConvertFrom-Json)
} | ConvertTo-Json -Depth 8
