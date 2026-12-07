# Web version: router

A read-only page served by a small program on your own computer. It reuses `windows/Core`; there is no third copy of the parsers.

| Task | Read |
| --- | --- |
| Server, security, the JSON the page gets | `parts/server.md` |
| Layout, tabs, Simple view | `parts/page.md` |
| What may be done with each AI | `../providers/CONTEXT.md` |
| How files are read and warnings made | `../docs/map/parts/windows.md` |

Run: `bash web/run.sh`, then open the address it prints. Test: `dotnet run --project windows/SelfTest`.
