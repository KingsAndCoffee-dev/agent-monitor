# Agent Monitor

A small, read-only macOS (13+) menu-bar app and floating panel that shows what the Antigravity and Claude Code command-line tools are doing.

## Install

    bash install.sh              # build, copy to ~/Applications, launch
    bash install.sh --login      # same, and start at login
    bash install.sh --uninstall  # remove the app and the login item

Build only: `bash build.sh`. Test the parsers: `build-output/AgentMonitor.app/Contents/MacOS/AgentMonitor --selftest`.

## Use

- Click the menu-bar icon to show or hide the panel. Right-click it to quit.
- The pin keeps the panel on top. Drag the header to move it.
- Icon color: red = error, yellow = not signed in, green = running, gray = idle or unknown.

## What the values mean

- **Error** means the newest saved result failed. It stays until a newer result appears or a run is active.
- **Running** is a guess from file activity: the last 60 s for Antigravity, 90 s for Claude Code.
- A saved run's start time is the file's save time minus the run's duration.
- **Cost today** counts only saved results in `/tmp/claude-*.json`.
- **Recent tokens** count only the last 256 KB of a session file. Repeated identical usage entries are counted once, so this is an estimate.
- Neither tool exposes a usage limit here, so none is shown.

## Privacy

The app itself makes no network calls. It keeps no prompts or Claude replies, and hides email addresses. It runs only `agy remote-control status` and `claude auth status`.
The Antigravity tab shows one short line of the last error or response.
