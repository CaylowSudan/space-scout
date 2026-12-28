<#
.SYNOPSIS
    Shows what is filling a Windows drive, with plain advice about what is safe to clean.
.DESCRIPTION
    Space Scout only reads. It never deletes, moves or changes anything it scans.
.EXAMPLE
    .\SpaceScout.ps1
.EXAMPLE
    .\SpaceScout.ps1 -Path D:\ -MinMB 200 -Report report.html
#>
[CmdletBinding()]
param(
    [string]$Path = 'C:\',      # drive or folder to scan
    [int]$MinMB = 500,          # hide folders smaller than this
    [int]$MinFileMB = 250,      # hide files smaller than this
    [int]$Depth = 3,            # how many folder levels to show
    [int]$TopFiles = 15,        # how many big files to list
    [int]$MaxSeconds = 120,     # stop scanning after this long
    [string]$Report,            # also write an HTML report to this file
    [switch]$PassThru           # return the results as an object instead of printing
)
$ErrorActionPreference = 'Stop'

# The scan itself is C#, because walking a whole drive in plain PowerShell is slow.
if (-not ('SpaceScout.Scanner' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Threading;
using System.Threading.Tasks;
namespace SpaceScout {
    public class Entry {
        public string Path; public string Parent; public long Size; public int Depth;
    }
    public class Scanner {
        public List<Entry> Folders = new List<Entry>();
        public List<Entry> Files = new List<Entry>();
        public int Unreadable;
        public long FileCount;
        public bool TimedOut;
        readonly long minFolder, minFile; readonly int maxDepth, maxSeconds;
        readonly Stopwatch clock = Stopwatch.StartNew();
        const int CloudOnly = 0x400000 | 0x1000;   // OneDrive files that are not stored on this PC

        public Scanner(long minFolder, long minFile, int maxDepth, int maxSeconds) {
            this.minFolder = minFolder; this.minFile = minFile;
            this.maxDepth = maxDepth; this.maxSeconds = maxSeconds;
        }
        public long Scan(string path) { return Walk(new DirectoryInfo(path), "", 0); }

        long Walk(DirectoryInfo dir, string parent, int depth) {
            if (clock.Elapsed.TotalSeconds > maxSeconds) { TimedOut = true; return 0; }
            FileSystemInfo[] items;
            try { items = dir.GetFileSystemInfos(); }
            catch { Interlocked.Increment(ref Unreadable); return 0; }

            long total = 0;
            var subs = new List<DirectoryInfo>();
            foreach (var item in items) {
                var sub = item as DirectoryInfo;
                if (sub != null) {
                    // Skip links, so the same files are not counted twice
                    if ((sub.Attributes & FileAttributes.ReparsePoint) == 0) subs.Add(sub);
                    continue;
                }
                if (((int)item.Attributes & CloudOnly) != 0) continue;
                long size;
                try { size = ((FileInfo)item).Length; } catch { continue; }
                total += size;
                Interlocked.Increment(ref FileCount);
                if (size >= minFile) Add(Files, item.FullName, dir.FullName, size, depth);
            }
            if (depth < 2) {
                object gate = new object();
                Parallel.ForEach(subs, new ParallelOptions { MaxDegreeOfParallelism = 3 }, s => {
                    long size = Walk(s, dir.FullName, depth + 1);
                    lock (gate) { total += size; }
                });
            } else {
                foreach (var s in subs) total += Walk(s, dir.FullName, depth + 1);
            }
            if (depth > 0 && depth <= maxDepth && total >= minFolder) Add(Folders, dir.FullName, parent, total, depth);
            return total;
        }
        static void Add(List<Entry> list, string path, string parent, long size, int depth) {
            lock (list) { list.Add(new Entry { Path = path, Parent = parent, Size = size, Depth = depth }); }
        }
    }
}
'@
}

# First match wins, so keep specific places above general ones.
$advice = [ordered]@{
    '\\hiberfil\.sys$'            = 'Hibernation file. "powercfg /h off" as administrator removes it; you lose Hibernate and Fast Startup.'
    '\\(pagefile|swapfile)\.sys$' = 'Windows memory file. Leave it alone.'
    '\\Windows\.old$'             = 'Your previous Windows version. Remove it in Settings > System > Storage > Temporary files.'
    '\\Windows\\WinSxS$'          = 'Windows parts store. Never delete by hand. It looks bigger than it is, because it shares files with System32.'
    '\\Windows(\\|$)'             = 'Windows itself. Leave it alone.'
    '\\\$Recycle\.Bin$'           = 'Recycle Bin. Check it, then empty it.'
    '\\AppData\\Local\\Temp$'     = 'Temporary files. Clean it in Settings > System > Storage > Temporary files.'
    '\\Downloads$'                = 'Your downloads. Old installers here are often safe to delete.'
    '\\Program Files( \(x86\))?$' = 'Installed apps. Uninstall what you do not use in Settings > Apps; do not delete folders.'
    '\\ProgramData$'              = 'Shared app data. Leave it to the apps.'
}
function Get-Advice([string]$p) {
    foreach ($a in $advice.GetEnumerator()) { if ($p -match $a.Key) { return $a.Value } }
    return ''
}
function Format-Size([long]$bytes) {
    if ($bytes -ge 1GB) { return '{0:N1} GB' -f ($bytes / 1GB) }
    return '{0:N0} MB' -f ($bytes / 1MB)
}
# Puts each folder under its parent, biggest first
function Get-Tree($folders, [string]$parent) {
    foreach ($f in ($folders | Where-Object Parent -eq $parent | Sort-Object Size -Descending)) {
        $f
        Get-Tree $folders $f.Path
    }
}

if (-not (Test-Path -LiteralPath $Path -PathType Container)) { throw "Folder not found: $Path" }
$root = (Get-Item -LiteralPath $Path -Force).FullName
if (-not $PassThru) { Write-Host "Scanning $root (reading only, nothing is changed)..." }

$scanner = New-Object SpaceScout.Scanner ([long]$MinMB * 1MB), ([long]$MinFileMB * 1MB), $Depth, $MaxSeconds
$total = $scanner.Scan($root)
$folders = @(Get-Tree $scanner.Folders $root)
$files = @($scanner.Files | Sort-Object Size -Descending | Select-Object -First $TopFiles)

$notes = @()
if ($scanner.TimedOut) { $notes += "Stopped after $MaxSeconds seconds, so sizes are too low. Use a bigger -MaxSeconds." }
if ($scanner.Unreadable) { $notes += "$($scanner.Unreadable) folders could not be read. Run as administrator to include them." }

if ($Report) {
    function ConvertTo-Safe([string]$s) { [Net.WebUtility]::HtmlEncode($s) }
    function Get-Rows($entries, [bool]$indent) {
        foreach ($e in $entries) {
            $pad = if ($indent) { ($e.Depth - 1) * 1.5 } else { 0 }
            $name = if ($indent -and $e.Depth -gt 1) { Split-Path $e.Path -Leaf } else { $e.Path }
            '<tr><td class="size">{0}</td><td><div style="padding-left:{1}em" title="{2}">{3}</div></td><td class="tip">{4}</td></tr>' -f
                (Format-Size $e.Size), $pad.ToString([Globalization.CultureInfo]::InvariantCulture), (ConvertTo-Safe $e.Path), (ConvertTo-Safe $name), (ConvertTo-Safe (Get-Advice $e.Path))
        }
    }
    $head = '<tr><th class="size">Size</th><th>Where</th><th>Advice</th></tr>'
    $html = @"
<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width">
<title>Space Scout report</title>
<style>
:root { color-scheme: light dark; }
body { font: 16px/1.5 "Segoe UI", system-ui, sans-serif; max-width: 70rem; margin: 2rem auto; padding: 0 1rem; }
table { border-collapse: collapse; width: 100%; }
th, td { text-align: left; vertical-align: top; padding: .4rem .75rem; border-bottom: 1px solid #8884; overflow-wrap: anywhere; }
.size { text-align: right; white-space: nowrap; font-variant-numeric: tabular-nums; width: 6rem; }
.tip { width: 40%; }
</style></head><body>
<h1>Space Scout report</h1>
<p>Scanned <strong>$(ConvertTo-Safe $root)</strong> on $(Get-Date -Format 'yyyy-MM-dd HH:mm'): $(Format-Size $total) in $($scanner.FileCount.ToString('N0')) files. Nothing was changed.</p>
$(($notes | ForEach-Object { '<p>Note: ' + (ConvertTo-Safe $_) + '</p>' }) -join "`n")
<h2>Biggest folders</h2>
<table>$head
$((Get-Rows $folders $true) -join "`n")
</table>
<h2>Biggest files</h2>
<table>$head
$((Get-Rows $files $false) -join "`n")
</table>
</body></html>
"@
    $reportPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Report)
    [IO.File]::WriteAllText($reportPath, $html, (New-Object Text.UTF8Encoding $false))
}

if ($PassThru) {
    return [pscustomobject]@{
        Root = $root; TotalBytes = $total; FileCount = $scanner.FileCount
        Folders = $folders; Files = $files; Unreadable = $scanner.Unreadable; TimedOut = $scanner.TimedOut
    }
}

Write-Host "`n$(Format-Size $total) in $($scanner.FileCount.ToString('N0')) files"
Write-Host "`nBIGGEST FOLDERS" -ForegroundColor Cyan
foreach ($f in $folders) {
    Write-Host ('{0,9}  {1}{2}' -f (Format-Size $f.Size), ('  ' * ($f.Depth - 1)), $f.Path)
    $tip = Get-Advice $f.Path
    if ($tip -and $f.Depth -le 2) { Write-Host ('{0,9}  {1}-> {2}' -f '', ('  ' * ($f.Depth - 1)), $tip) -ForegroundColor DarkGray }
}
Write-Host "`nBIGGEST FILES" -ForegroundColor Cyan
foreach ($f in $files) {
    Write-Host ('{0,9}  {1}' -f (Format-Size $f.Size), $f.Path)
    $tip = Get-Advice $f.Path
    if ($tip) { Write-Host ('{0,9}  -> {1}' -f '', $tip) -ForegroundColor DarkGray }
}
foreach ($n in $notes) { Write-Host "`nNote: $n" -ForegroundColor Yellow }
if ($Report) { Write-Host "`nReport saved: $reportPath" -ForegroundColor Green }
