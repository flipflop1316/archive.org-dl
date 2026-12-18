# ArchiveDL

A native macOS app for downloading files from archive.org with parallel HTTP range requests.

archive.org throttles each single connection to roughly 30 KB/s. ArchiveDL splits a file into chunks and fetches them over many parallel connections, which bypasses the per-connection cap. It is a self-contained SwiftUI app — no Python, no Terminal, and no third-party dependencies.

## Features

- Native macOS window (SwiftUI), fully standalone app bundle
- Paste an archive.org item link, file link, or identifier — or drag a link / `.webloc` / text file onto the window or app icon
- Browse an item's files grouped by type — Images, Audio, Video, Documents, Archives, Data & Metadata — with category filter chips, search, and per-category select all; pick one or several to download
- Item details from archive.org: thumbnail, creator, date and description
- File details from archive.org metadata: format, video resolution and quality (e.g. 640×480 (480p)), duration and bitrate; image pixel dimensions are probed automatically for images that lack them in metadata
- Sort files by name or size, see selected count and total size, and use **Download All**
- Multiple downloads with a polite queue: 2 active at once by default, each using 8 parallel connections; extra downloads wait their turn
- **Move to Top** for queued downloads, plus bulk actions (Pause All, Resume All, Retry Failed, Clear Completed)
- **MD5 verification** against archive.org metadata before assembly completes, and a disk-space check before starting
- Clear error messages for restricted items (401/403), missing files (404), rate limits (429) and server errors
- **Global connection cap** across all downloads, optional **global speed limiter**, and global backoff when archive.org rate-limits
- Configurable **Dock icon**: percentage at the top of the icon (default), live download speed, both, or off
- macOS notifications on completion, automatic resume on launch, and sleep prevention while downloading
- `archivedl://` URL scheme and a built-in update check against GitHub releases
- Small hover tooltips explaining every control and option
- Live progress, speed, ETA and scrolling speed graph
- Pause / cancel and resume — partial chunk files are kept on disk
- Persistent download history (completed downloads survive relaunch)
- Destination folder chooser with a configurable default save folder
- Automatic archive.org node probing and server rotation for fast, reliable transfers

## Requirements

- macOS 13 or later
- Building from source: Xcode or the Swift toolchain (`swift` 5.9+)

## Using the app

1. Open `ArchiveDL.app`.
2. Paste an archive.org link such as `https://archive.org/details/IDENTIFIER` (or just the identifier) and press **Fetch**.
3. Select the files you want, choose a destination folder and connection count, then click **Download Selected**.
4. Watch active transfers in the sidebar or open one for the live speed graph.

You can also drag a link from a browser, a `.webloc` file, or a text file containing a link onto the app window, or onto the `ArchiveDL.app` icon.

### Queue order

Queued downloads are listed top to bottom in the **Queue** section, and the top item starts next when an active slot opens. Files selected together are queued in the same order they appear in the file list (grouped by type, then alphabetically). Right-click a queued download — or open it and click **Move to Top** — to prioritize it; resuming a paused/failed download also puts it at the top of the queue.

### Settings

Open **ArchiveDL → Settings…** (⌘,) to change:

- **Default save folder** — used for new downloads (starts at `~/Downloads`, or your previous `settings.json` folder on first launch)
- **Default connections** — parallel connections per download; type a number or use the stepper (default 8, max 64)
- **Max active downloads at once** — how many run simultaneously; type a number or use the stepper (default 2, max 8)
- **Global max connections** — overall cap shared by every active download (default 24, max 128)
- **Speed limiter (MB/s)** — optional cap on total download speed across all active downloads; 0 = unlimited (applies live)
- **Dock icon** — Percent (default), Speed, Percent + Speed, or Off
- **Behavior** — resume active downloads on launch, notify when finished, check for updates on launch, and Check for Updates

### Politeness defaults

Defaults are chosen to be lighter on archive.org infrastructure: 8 connections per download, at most 2 active downloads at once (extras queue), a global cap of 24 simultaneous connections, at most 2 concurrent image-dimension probes, metadata caching, and jittered exponential backoff with `Retry-After` handling. A 429/503 from any download also pauses sibling workers briefly. All limits can be adjusted in Settings.

### History

Download history is stored at:

```
~/Library/Application Support/ArchiveDL/history.json
```

Interrupted downloads are resumed automatically on launch when **Resume active downloads when the app opens** is enabled; otherwise they appear as paused and can be resumed from the sidebar. Completed entries stay until you remove them or click **Clear History**. Removing a paused or failed download offers to delete its partial chunk files too.

## How it works

- **Chunk planning:** files are split into at least 8 MiB chunks, up to 128 chunks; boundaries do not depend on the connection count, so the connection count can change between runs and still resume.
- **Segmented range requests:** each chunk is fetched in 2 MiB Range segments over fresh connections, which avoids long-lived connection degradation.
- **Server selection:** the item's `workable_servers` metadata is read (plus `d1`/`d2`/`server` as fallbacks), each server is probed with a small Range request (~256 KiB), and the fastest node is used first. archive.org usually stores an item on one or two nodes, so the list is normally 1–2 servers; all parallel connections download from the chosen fastest node, and failed, timed-out or slow (>25 s) segments rotate to the other server. 429/503 responses are retried with exponential backoff and `Retry-After`.
- **Speed limiter:** when set, received data chunks are paced by a shared rate limiter across every download, so combined throughput stays at the configured total.
- **Resume:** chunks are written to `<destination>/.archive-dl/<name>.part0000`, `<name>.part0001`, … inside a hidden staging folder in the destination directory, with a `<name>.parts.json` control file. Rerunning the same download reuses the parts even if the redirect lands on a different archive.org node. Chunks are assembled only after all are complete and verified by size.
- **Integrity:** if archive.org lists an MD5 for the file, the assembled download is verified against it before the finished file is put in place; on mismatch the parts are kept for a retry.
- **Friendly failures:** a disk-space check runs before downloading, and common HTTP failures (401/403/404/429/5xx) are explained in plain language.

### Temporary files

- **While downloading:** all temporary files live in a hidden `.archive-dl` folder inside the destination directory (`<name>.partNNNN`, `<name>.parts.json`, `<name>.assembling`), so the destination stays clean. Part files left next to the output by older versions are moved into the folder automatically on the next run.
- **Successful download:** the finished file is moved into place and the staging folder is removed; only the finished file remains.
- **Interrupted/failed download:** the staging folder stays so a retry/resume works; it is removed once the download completes.
- **Hard kill during final assembly:** may leave `<name>.assembling` in the staging folder; safe to delete manually.

### Verify

Downloaded files should match archive.org's checksums (the metadata API exposes per-file `md5` and `sha1`):

```sh
md5 -q "downloaded-file"
curl -s "https://archive.org/metadata/IDENTIFIER/files" | \
  python3 -c 'import json,sys; [print(f.get("md5"), f.get("name")) for f in json.load(sys.stdin)["result"]]'
```

## Building from source

```sh
git clone https://github.com/flipflop1316/archive.org-dl.git
cd archive.org-dl
./scripts/build_app.sh          # builds ./ArchiveDL.app
./scripts/build_app.sh --zip    # also builds ArchiveDL.zip
```

The build script produces a **universal** (arm64 + x86_64) app bundle and is ad-hoc signed. If you download a release zip, macOS Gatekeeper may ask you to confirm on first launch (right-click → **Open**).

## Tests

```sh
swift test                              # unit tests
RUN_NETWORK_TESTS=1 swift test          # also runs live archive.org integration tests
```

Unit tests cover link parsing, chunk planning, resume validation, file assembly, MD5 checksums, partial-file cleanup, queue ordering, metadata parsing and version comparison. The opt-in network tests verify metadata lookup, image probing, MD5-verified multi-chunk download, single-connection download and cancel/resume against archive.org.

## Project layout

```
Sources/ArchiveDL/
  ArchiveDLApp.swift      App entry point, dock drop handling
  Models.swift            Link parsing, chunk planner, resume state, transfer models
  ArchiveClient.swift     Metadata API, range probe, server ranking
  DownloadEngine.swift    Parallel range downloader, segment streaming, assembly, throttling
  Checksum.swift          MD5 verification, partial-file cleanup, disk-space checks
  Limits.swift            Global connection cap and shared backoff
  DockTileController.swift Custom Dock icon (percent / speed)
  Notifications.swift     Completion notifications
  UpdateChecker.swift     GitHub release update check
  DownloadManager.swift   Concurrent jobs, queue, history persistence, settings
  Views/                  SwiftUI views (sidebar, file browser, speed graph, settings)
Resources/                Info.plist and app icon
scripts/                  build_app.sh, make_icon.swift
Tests/ArchiveDLTests/     Unit and opt-in network tests
```
