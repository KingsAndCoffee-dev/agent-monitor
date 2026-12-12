# Server

Files: `web/Server/Program.cs`, `Guard.cs`, `Page.cs`

- **Inputs:** a `Snapshot` from `windows/Core/Monitor.cs`.
- **Process:** `PageBuilder.Build` turns it into display text (`PageData`: tabs, simple cards, daemon, updated).
- **Output:** `GET /api/snapshot` plus three embedded files.

## Rules (tested in `windows/SelfTest`)
- Reads a tool only after the user answers yes in the terminal (`windows/Core/Consent.cs`); `--ask` asks again.
- Binds 127.0.0.1 only. GET only; the server changes nothing and never signs anyone in.
- `Host` and any `Origin` must be this server (blocks DNS rebinding and other websites).
- The data needs a per-run token, passed after `#` in the printed address.
- It opens your browser at the printed address unless started with `--no-open`.
- Never add paths, project keys, prompts or replies to `PageData`.
