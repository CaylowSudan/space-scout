# Space Scout

**See what is filling your Windows drive, and what is safe to clean.**

Is your C drive full? Space Scout lists the biggest folders and files and explains the common ones in plain words, such as `hiberfil.sys`, `WinSxS` and `Windows.old`.

It **only reads**. It never deletes, moves or changes the files it scans.

## Use it

You need Windows 10 or 11. There is nothing to install.

1. Click **Code > Download ZIP** on this page and unzip it.
2. Double-click `Run Space Scout.cmd`.

It scans C, then opens a report in your browser.

Or use PowerShell:

```powershell
.\SpaceScout.ps1 -Path D:\ -MinMB 200 -Report report.html
```

| Option | What it does | Default |
|---|---|---|
| `-Path` | Drive or folder to scan | `C:\` |
| `-MinMB` | Hide folders smaller than this | 500 |
| `-MinFileMB` | Hide files smaller than this | 250 |
| `-Depth` | Folder levels to show | 3 |
| `-TopFiles` | How many big files to list | 15 |
| `-MaxSeconds` | Stop scanning after this long | 120 |
| `-Report` | Also save an HTML report | off |

## Good to know

- Some system folders can only be read as administrator. The report says how many were skipped.
- `WinSxS` looks bigger than it is, because Windows shares its files with other folders.
- OneDrive files that are only in the cloud are not counted.
- A report contains your folder names and Windows user name. Check it before you share it.

## Help out

Ideas for a first change:

- Add advice for another common folder (the `$advice` list in `SpaceScout.ps1`)
- Show free space on the drive at the top of the report
- Add size bars to the report
- Translate the advice into another language

Run the tests before you send a pull request:

```powershell
powershell -ExecutionPolicy Bypass -File tests\Test-SpaceScout.ps1
```

## License

[MIT](LICENSE)
