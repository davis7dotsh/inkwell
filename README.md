<p align="center">
  <img src="assets/icon.png" width="88" height="88" alt="Inkwell icon" />
</p>

<h1 align="center">Inkwell</h1>

<p align="center">
  Local-only floating notes for macOS. One panel, one note, plain <code>.md</code> files on disk.
</p>

<p align="center">
  <img src="assets/screenshots/editor.png" width="32%" alt="Inkwell editor with live-preview Markdown, task list, inline image, syntax-highlighted code, and Vim cursor" />
  <img src="assets/screenshots/search.png" width="32%" alt="Inkwell hybrid fuzzy and semantic search showing highlighted matches and pinned notes" />
  <img src="assets/screenshots/actions.png" width="32%" alt="Inkwell Command-K actions menu" />
</p>

## Features

- **Floating panel** — Stays on top across Spaces and fullscreen apps without switching apps. Lives in the menu bar (no Dock icon) and remembers its size, position, and zoom.
- **Hybrid live-preview Markdown** — Headings, formatting, links, clickable task lists, blockquotes, and syntax-highlighted code blocks render in place, revealing raw syntax only on the active line. ⌘-click a web or app link (like `codex://threads/…`) to open it.
- **Inline images** — Paste (`⌘V`) or drag-and-drop images straight into a note. Saved to `assets/` inside your notes folder with relative Markdown links; right-click an image to copy or remove it.
- **Local hybrid search (`⌘P`)** — Blends fuzzy title matching, SQLite FTS5 full-text search, pins (`⌘1`–`⌘0`), and recency with an on-device embedding model (`e5-small-v2`), so conceptual queries still find the right note.
- **One-keystroke multi-format copy (`⌘⇧C`)** — Copies the entire note at once as self-contained Markdown (base64 images), rich HTML, and—when the note includes images—a rendered PNG for chat apps.
- **Opt-in Vim mode** — Core modal editing (Normal, Insert, Visual, motions, operators, counts, `.` repeat, `/` search) toggleable in Settings.
- **Plain Markdown on disk** — Notes live as `.md` files in `~/Notes` (configurable) with autosave, external-edit watching, conflict copies, and crash recovery. No accounts, no cloud, no proprietary database.
- **Raycast & deeplinks** — Includes a [Raycast extension](raycast/README.md) in the repo and `inkwell://` URLs (`toggle`, `new`, `search`, `open?id=<note-id>`), plus a **Hide from screen capture** toggle in Settings.

## Getting started

Requires macOS 15+ (Apple Silicon), Xcode 26+, [`xcodegen`](https://github.com/yonaskolb/XcodeGen), and [`bun`](https://bun.sh). The first build downloads the bundled `e5-small-v2` search model (~130 MB).

```sh
git clone https://github.com/davis7dotsh/inkwell.git
cd inkwell
scripts/package.sh
```

1. Unzip `build/dist/Inkwell.zip`, drag `Inkwell.app` into `/Applications`, and launch it.
2. Inkwell lives in the menu bar and opens at login by default. Press `⌃⌥N` to toggle the panel, `⌃⌥⇧N` for a new note, or click the menu-bar icon. Configure hotkeys, Vim mode, open at login, and the notes folder (`~/Notes` by default) in **Settings (`⌘,`)**.
3. Inside the panel: `⌘P` search · `⌘K` actions · `⌘N` new note · `⌘⇧P` pin · `⌘⇧C` copy note · `⌘W` / `Esc` hide.
4. Optional: install the [Raycast extension](raycast/README.md) to trigger Inkwell from Raycast (e.g. binding `Hyper+\` to Toggle Notes).
