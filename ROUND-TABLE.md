# Round-Table Rules

Direct pushes to `main` are allowed only for small, low-risk changes. Larger or protected changes go through a branch + Pull Request (`gh pr create --fill`).

- max-files: 10
- max-lines: 300
- hold: .github/*
- hold: gate.json
- hold: ROUND-TABLE.md
- hold: AGENTS.md
- hold: */AGENTS.md
- hold: wrangler.*
- hold: */wrangler.*
- hold: package-lock.json
- hold: */package-lock.json
