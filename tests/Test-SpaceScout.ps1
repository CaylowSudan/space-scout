# Builds a small folder with known sizes, scans it, and checks the answers.
$ErrorActionPreference = 'Stop'
$script = Join-Path $PSScriptRoot '..\SpaceScout.ps1'
$work = Join-Path ([IO.Path]::GetTempPath()) ("space-scout-test-" + [guid]::NewGuid().ToString('N'))
$failed = 0
function Test-That([string]$name, [bool]$ok) {
    if ($ok) { Write-Host "PASS  $name" -ForegroundColor Green }
    else { Write-Host "FAIL  $name" -ForegroundColor Red; $script:failed++ }
}
function New-File([string]$path, [long]$size) {
    [void][IO.Directory]::CreateDirectory((Split-Path $path))
    $s = [IO.File]::Create($path); $s.SetLength($size); $s.Close()
}
try {
    New-File "$work\big\inner\movie.bin" 5MB
    New-File "$work\big\note.bin" 1MB
    New-File "$work\Downloads\a.bin" 2MB
    New-File "$work\tiny\b.bin" 10KB
    New-File "$work\R&D\c.bin" 3MB
    New-Item -ItemType Junction -Path "$work\link-to-big" -Target "$work\big" | Out-Null
    $before = @(Get-ChildItem $work -Recurse -Force).Count

    $r = & $script -Path $work -MinMB 1 -MinFileMB 2 -Report "$work.html" -PassThru
    $html = [IO.File]::ReadAllText("$work.html")

    Test-That 'total size is exact, and the link is not counted twice' ($r.TotalBytes -eq (11MB + 10KB))
    Test-That 'every file is counted once' ($r.FileCount -eq 5)
    Test-That 'folders are listed biggest first, with children under parents' ((($r.Folders | ForEach-Object { $_.Path.Substring($work.Length + 1) }) -join ',') -eq 'big,big\inner,R&D,Downloads')
    Test-That 'folder size includes its subfolders' ($r.Folders[0].Size -eq 6MB)
    Test-That 'biggest file comes first' ($r.Files[0].Path -like '*movie.bin' -and $r.Files.Count -eq 3)
    Test-That 'scan finished and could read everything' (-not $r.TimedOut -and $r.Unreadable -eq 0)
    Test-That 'special characters are safe in the report' ($html.Contains('R&amp;D') -and -not $html.Contains('R&D'))
    Test-That 'advice is shown for a known folder' ($html.Contains('Old installers here'))
    Test-That 'nothing in the scanned folder was changed' (@(Get-ChildItem $work -Recurse -Force).Count -eq $before)

    $one = & $script -Path $work -MinMB 1 -MinFileMB 2 -TopFiles 1 -Depth 1 -PassThru
    Test-That '-TopFiles and -Depth limit the lists' ($one.Files.Count -eq 1 -and -not ($one.Folders | Where-Object Depth -gt 1))

    $threw = $false
    try { & $script -Path "$work\missing" -PassThru | Out-Null } catch { $threw = $true }
    Test-That 'a missing folder gives an error' $threw
} finally {
    # Remove the link first, so the clean-up never follows it
    if (Test-Path "$work\link-to-big") { [IO.Directory]::Delete("$work\link-to-big") }
    Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item "$work.html" -ErrorAction SilentlyContinue
}
if ($failed) { Write-Host "`n$failed failed"; exit 1 }
Write-Host "`nAll tests passed"
