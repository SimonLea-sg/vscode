<#
.SYNOPSIS
    Applies SEARCH/REPLACE patch blocks and creates new files (including missing
    directories) from clipboard across ONE or MULTIPLE files.
    Ignores conversational text and maintains LF line endings.
#>

$ErrorActionPreference = "Stop"

# 1. Fetch clipboard content
$clipboard = Get-Clipboard -Raw
if ([string]::IsNullOrWhiteSpace($clipboard)) {
    Write-Host "[ERROR] Clipboard is empty." -ForegroundColor Red
    exit 1
}

# 2. Split clipboard into sections starting at each file header
$headerSplitPattern = '(?m)^(?=(?:###\s*(?:NEW\s+)?FILE:\s*|(?:NEW\s+)?FILE:\s*))'
$fileSections = [regex]::Split($clipboard, $headerSplitPattern)

$rootPath = (Get-Location).Path
$rootWithSep = $rootPath.TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)

$patchedFiles = 0
$createdFiles = 0
$failedFiles = 0
$totalBlocksApplied = 0

# Supports empty SEARCH (new files) and empty REPLACE (deletions) without bleeding across blocks
$blockPattern = '(?s)<<<<<<<\s*SEARCH[ \t]*\r?\n(?:(?========[ \t]*\r?\n)|(.*?)\r?\n)=======[ \t]*\r?\n(?:(?=>>>>>>>\s*REPLACE)|(.*?)\r?\n)>>>>>>>\s*REPLACE'
# Supports markdown fenced code blocks (3+ backticks)
$fencePattern = '(?m)^(`{3,})[^\r\n]*\r?\n(?:([\s\S]*?)\r?\n)?\1[ \t]*(?:\r?\n|$)'

foreach ($section in $fileSections) {
    # Check if section starts with a file header
    if ($section -notmatch '(?m)^(?:###\s*((?:NEW\s+)?)FILE:\s*|((?:NEW\s+)?)FILE:\s*)([^\r\n]+)') {
        continue # Skips conversation/preamble text before the first file header
    }

    $isNewFileHeader = (-not [string]::IsNullOrWhiteSpace($matches[1])) -or (-not [string]::IsNullOrWhiteSpace($matches[2]))
    $rawPath = $matches[3].Trim()
    $rawPath = $rawPath -ireplace '\s*(?:\(new\)|\[new\])\s*$', ''
    $relPath = $rawPath.Trim().Trim('`', '"', "'").Trim()

    if ([string]::IsNullOrWhiteSpace($relPath)) {
        Write-Host "[ERROR] Encountered empty file path in header." -ForegroundColor Red
        $failedFiles++
        continue
    }

    if ($relPath -match '^[A-Za-z]:' -or $relPath -match '^\\\\') {
        Write-Host "[ERROR] Absolute or UNC paths are not allowed: $relPath" -ForegroundColor Red
        $failedFiles++
        continue
    }

    $cleanRelPath = $relPath.TrimStart('/', '\') -replace '/', '\'
    $targetPath = [System.IO.Path]::GetFullPath((Join-Path $rootPath $cleanRelPath))

    if (-not $targetPath.StartsWith($rootWithSep, [System.StringComparison]::OrdinalIgnoreCase)) {
        Write-Host "[ERROR] Refusing path outside workspace root: $relPath" -ForegroundColor Red
        $failedFiles++
        continue
    }

    if (Test-Path -Path $targetPath -PathType Container) {
        Write-Host "[ERROR] Target path is a directory, not a file: $relPath" -ForegroundColor Red
        $failedFiles++
        continue
    }

    $targetExists = Test-Path -Path $targetPath -PathType Leaf
    $regexMatches = [regex]::Matches($section, $blockPattern)

    if (-not $targetExists) {
        # --- NEW FILE CREATION ---
        $newContent = $null
        $startBlockIdx = 0

        if ($regexMatches.Count -gt 0) {
            $firstSearch = $regexMatches[0].Groups[1].Value -replace "\r\n", "`n"
            if (-not [string]::IsNullOrWhiteSpace($firstSearch)) {
                Write-Host "[ERROR] Target file not found: $relPath (SEARCH block #1 is non-empty; cannot patch a missing file)." -ForegroundColor Red
                $failedFiles++
                continue
            }

            $newContent = $regexMatches[0].Groups[2].Value -replace "\r\n", "`n"
            $startBlockIdx = 1
        }
        else {
            $fenceMatches = [regex]::Matches($section, $fencePattern)
            if ($fenceMatches.Count -gt 0) {
                if ($fenceMatches.Count -gt 1) {
                    Write-Host "[WARN] Multiple fenced code blocks found for new file $relPath; using the first block." -ForegroundColor Yellow
                }
                $newContent = $fenceMatches[0].Groups[2].Value -replace "\r\n", "`n"
            }
            elseif ($isNewFileHeader) {
                $body = $section -replace '^[^\r\n]*(?:\r?\n|$)', ''
                if ($body -match '(?m)^(?:<<<<<<<\s*SEARCH|=======|>>>>>>>\s*REPLACE)\b') {
                    Write-Host "[ERROR] Malformed SEARCH/REPLACE block in new file section: $relPath" -ForegroundColor Red
                    $failedFiles++
                    continue
                }
                $body = $body -replace '^(?:\r?\n)+', ''
                $body = $body.TrimEnd("`r", "`n")
                $newContent = $body -replace "\r\n", "`n"
            }
            else {
                Write-Host "[ERROR] Target file not found: $relPath. To create a new file, use an empty SEARCH block, a fenced code block, or '### NEW FILE: $relPath'." -ForegroundColor Red
                $failedFiles++
                continue
            }
        }

        # Apply any additional SEARCH/REPLACE blocks on the newly created content
        $fileBlocksApplied = 0
        $fileFailed = $false
        for ($i = $startBlockIdx; $i -lt $regexMatches.Count; $i++) {
            $searchBlock  = $regexMatches[$i].Groups[1].Value -replace "\r\n", "`n"
            $replaceBlock = $regexMatches[$i].Groups[2].Value -replace "\r\n", "`n"

            if ([string]::IsNullOrEmpty($searchBlock)) {
                Write-Host "[ERROR] Subsequent SEARCH block #$($i + 1) in new file $relPath is empty." -ForegroundColor Red
                $fileFailed = $true
                break
            }

            $firstIdx = $newContent.IndexOf($searchBlock)
            if ($firstIdx -lt 0) {
                Write-Host "[ERROR] SEARCH block #$($i + 1) not found in new file $relPath." -ForegroundColor Red
                $fileFailed = $true
                break
            }

            $lastIdx = $newContent.LastIndexOf($searchBlock)
            if ($firstIdx -ne $lastIdx) {
                Write-Host "[ERROR] SEARCH block #$($i + 1) matched multiple locations in new file $relPath." -ForegroundColor Red
                $fileFailed = $true
                break
            }

            $newContent = $newContent.Substring(0, $firstIdx) + $replaceBlock + $newContent.Substring($firstIdx + $searchBlock.Length)
            $fileBlocksApplied++
        }

        if ($fileFailed) {
            $failedFiles++
            continue
        }

        if ($newContent.Length -gt 0 -and -not $newContent.EndsWith("`n")) {
            $newContent += "`n"
        }

        $parentDir = [System.IO.Path]::GetDirectoryName($targetPath)
        if (-not [string]::IsNullOrWhiteSpace($parentDir) -and -not (Test-Path -Path $parentDir -PathType Container)) {
            New-Item -ItemType Directory -Path $parentDir -Force | Out-Null
            $relParent = Split-Path -Parent $cleanRelPath
            if (-not [string]::IsNullOrWhiteSpace($relParent)) {
                Write-Host "[INFO] Created directory: $($relParent -replace '\\', '/')" -ForegroundColor DarkCyan
            }
        }

        [System.IO.File]::WriteAllText($targetPath, $newContent, $utf8NoBom)
        Write-Host "[SUCCESS] Created: $relPath" -ForegroundColor Green
        $createdFiles++
        $totalBlocksApplied += $fileBlocksApplied
        continue
    }

    # --- EXISTING FILE PATCHING ---
    if ($regexMatches.Count -eq 0) {
        Write-Host "[WARN] Found header for $relPath (file already exists) but no valid SEARCH/REPLACE blocks." -ForegroundColor Yellow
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

        if ([string]::IsNullOrEmpty($searchBlock)) {
            Write-Host "[ERROR] SEARCH block #$($fileBlocksApplied + 1) in existing file $relPath is empty." -ForegroundColor Red
            $fileFailed = $true
            break
        }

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
        [System.IO.File]::WriteAllText($targetPath, $normFile, $utf8NoBom)
        Write-Host "[SUCCESS] Patched: $relPath ($fileBlocksApplied block(s))" -ForegroundColor Green
        $patchedFiles++
        $totalBlocksApplied += $fileBlocksApplied
    }
    elseif ($fileFailed) {
        $failedFiles++
    }
}

if (($patchedFiles + $createdFiles) -eq 0) {
    Write-Host "[ERROR] No patches or new files were applied. Ensure your clipboard contains '### FILE: <path>' or '### NEW FILE: <path>'." -ForegroundColor Red
    exit 1
}

Write-Host "`n[DONE] Patched $patchedFiles file(s) ($totalBlocksApplied block(s)), created $createdFiles file(s)." -ForegroundColor Cyan

if ($failedFiles -gt 0) {
    Write-Host "[WARN] $failedFiles file(s) failed to process." -ForegroundColor Yellow
    exit 1
}