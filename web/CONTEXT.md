# Web version: router

Two web versions:
- **Web link** (`site/app/`, on GitHub Pages): the visitor picks files and the browser reads them.
- Nothing to install.
- **Download** (`web/Server/`): a small program on the visitor's computer that reuses `windows/Core` and shows everything.

| Task | Read |
| --- | --- |
| The web link page and what it can show | `parts/link.md` |
| Server, security, the JSON the page gets | `parts/server.md` |
| Layout, tabs, Simple view | `parts/page.md` |
| What may be done with each AI | `../providers/CONTEXT.md` |
| How files are read and warnings made | `../docs/map/parts/windows.md` |

Run: `bash web/run.sh`, then open the address it prints. Test: `dotnet run --project windows/SelfTest`.
