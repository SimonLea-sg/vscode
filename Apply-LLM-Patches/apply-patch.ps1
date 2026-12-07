<#
.SYNOPSIS
    Applies SEARCH/REPLACE patch blocks from clipboard across ONE or MULTIPLE files.
    Ignores conversational text and maintains LF line endings.
#>

$ErrorActionPreference = "Stop"

# 1. Fetch clipboard content
$clipboard = Get-Clipboard -Raw
if ([string]::IsNullOrWhiteSpace($clipboard)) {
    Write-Host "[ERROR] Clipboard is empty." -ForegroundColor Red
    exit 1
}

# 2. Split clipboard into sections starting at each "### FILE:" or "FILE:"
$fileSections = [regex]::Split($clipboard, '(?m)^(?=(?:###\s*FILE:\s*|FILE:\s*))')

$processedFiles = 0
$totalBlocksApplied = 0

foreach ($section in $fileSections) {
    # Check if section starts with a file header
    if ($section -notmatch '(?m)^(?:###\s*FILE:\s*|FILE:\s*)([^\r\n]+)') {
        continue # Skips conversation/preamble text before the first file header
    }

    $relPath = $matches[1].Trim()
    $targetPath = Join-Path (Get-Location) $relPath

    if (-not (Test-Path -Path $targetPath -PathType Leaf)) {
        Write-Host "[ERROR] Target file not found: $relPath" -ForegroundColor Red
        continue
    }

    # Extract all SEARCH/REPLACE blocks for this specific file
    $blockPattern = '(?s)<<<<<<<\s*SEARCH\r?\n(.*?)\r?\n=======\r?\n(.*?)\r?\n>>>>>>>\s*REPLACE'
    $regexMatches = [regex]::Matches($section, $blockPattern)

    if ($regexMatches.Count -eq 0) {
        Write-Host "[WARN] Found header for $relPath but no valid SEARCH/REPLACE blocks." -ForegroundColor Yellow
        continue
    }

    # Read and normalize target file to LF
    $fileContent = [System.IO.File]::ReadAllText($targetPath)
    $normFile = $fileContent -replace "\r\n", "`n"

    $fileBlocksApplied = 0
    $fileFailed = $false

    foreach ($match in $regexMatches) {
        $searchBlock  = $match.Groups[1].Value -replace "\r\n", "`n"
        $replaceBlock = $match.Groups[2].Value -replace "\r\n", "`n"

        $firstIdx = $normFile.IndexOf($searchBlock)
        if ($firstIdx -lt 0) {
            Write-Host "[ERROR] SEARCH block #$($fileBlocksApplied + 1) not found in $relPath." -ForegroundColor Red
            Write-Host "Snippet searched:`n$($searchBlock.Substring(0, [Math]::Min(120, $searchBlock.Length)))..." -ForegroundColor Yellow
            $fileFailed = $true
            break
        }

        $lastIdx = $normFile.LastIndexOf($searchBlock)
        if ($firstIdx -ne $lastIdx) {
            Write-Host "[ERROR] SEARCH block #$($fileBlocksApplied + 1) matched multiple locations in $relPath." -ForegroundColor Red
            $fileFailed = $true
            break
        }

        # Apply replacement
        $normFile = $normFile.Substring(0, $firstIdx) + $replaceBlock + $normFile.Substring($firstIdx + $searchBlock.Length)
        $fileBlocksApplied++
    }

    # Write file only if all blocks for this file matched cleanly
    if (-not $fileFailed -and $fileBlocksApplied -gt 0) {
        $utf8NoBom = [System.Text.UTF8Encoding]::new($false)
        [System.IO.File]::WriteAllText($targetPath, $normFile, $utf8NoBom)
        Write-Host "[SUCCESS] Patched: $relPath ($fileBlocksApplied block(s))" -ForegroundColor Green
        $processedFiles++
        $totalBlocksApplied += $fileBlocksApplied
    }
}

if ($processedFiles -eq 0) {
    Write-Host "[ERROR] No patches were applied. Ensure your clipboard contains '### FILE: <path>'." -ForegroundColor Red
    exit 1
} else {
    Write-Host "`n[DONE] Successfully updated $processedFiles file(s) ($totalBlocksApplied total block(s))." -ForegroundColor Cyan
}