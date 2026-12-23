# Steam Auto-Update

A small self-contained utility (single `.bat` file) that makes **Steam automatically download updates for the games in your library**, without waiting for the planned time. That is useful when you use a second PC to share local files to download games or provide quicker updates within the LAN.

## What it does

Run `SteamAutoUpdate-Install.bat` once. It creates everything it needs by itself:

1. `steam-autoupdate.ps1` — the updater script (embedded inside the `.bat`);
2. `SteamAutoUpdate-Launcher.vbs` — a hidden launcher that runs the updater at every Windows logon;
3. Removes Steam from Windows autostart;
4. Puts the launcher into Startup and runs the updater once.

From then on, at every logon the updater:

- **finds Steam** — first from the registry; if it is not there, by a bounded breadth-first scan of all fixed disks (first folder level, then deeper, up to depth 5; known noise dirs like `Windows`, `AppData`, `Users` are skipped);
- **discovers all Steam libraries** — from `libraryfolders.vdf` (multiple disks supported), and remembers already-seen library paths so full scans are not repeated;
- for every installed game that is **not in the processed list yet**, sets `AutoUpdateBehavior = 2` ("download updates immediately") in its `appmanifest_*.acf` — after backing the manifest up to `acf-backups\`;
- **never touches a game twice**: processed appids are stored in `autoupdate-processed.txt`, so any manual changes you make later are preserved;
- starts Steam (silently), replacing the removed autostart.

If Steam is running, manifests are **not** edited (Steam would overwrite them) — close Steam and re-run.

## Files created

| File | Purpose |
|---|---|
| `%LOCALAPPDATA%\SteamAutoUpdate\steam-autoupdate.ps1` | the updater |
| `%LOCALAPPDATA%\SteamAutoUpdate\SteamAutoUpdate-Launcher.vbs` | hidden logon launcher |
| `%LOCALAPPDATA%\SteamAutoUpdate\autoupdate.log` | log of every run |
| `%LOCALAPPDATA%\SteamAutoUpdate\autoupdate-processed.txt` | memory: already-configured appids |
| `%LOCALAPPDATA%\SteamAutoUpdate\seen-libraries.txt` | memory: already-scanned library paths |
| `%LOCALAPPDATA%\SteamAutoUpdate\acf-backups\` | backups of edited manifests |

## Usage

1. Download `SteamAutoUpdate-Install.bat`.
2. Run it (double-click or from a terminal).
3. Done — from the next logon on, newly installed games update automatically.

Safe to re-run: already-processed games are skipped.

## License

MIT